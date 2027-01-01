// 💡 以前の版で変えたカードの記録をそろえるときの、請求の番号・中身の見方（older_card_replay.dart・older_card_names.dart）
import 'dart:math';
import 'dart:typed_data';

import '../expense/card_bills.dart';
import '../models/models.dart';
import '../pending/draw_ids.dart';
import '../rules/bill_link.dart';
import 'household_state.dart';
import 'settled_marks.dart';

/// 履歴にある、確認待ちの [id] で引いた額（引いた記録が無ければ null。「入っている」と確かめただけのときなど）。
/// 💡 「実際は 0 円だった」も null（どの中身とも照らせない）
int? drawnFor(HouseholdState s, String id) => s.balanceHistory
    .where((e) => e.kind == BalanceEntryKind.draw && !e.recordOnly && e.sourceKey == id && e.amount != 0)
    .firstOrNull
    ?.amount;

String billOfLink(String link) => switch (parseBillLink(link)) {
      final l? => cardBillId(l.card, l.month, l.part),
      _ => '',
    };

// 使っていない請求の番号のうち、いちばん小さい 2 件目以降
String freeBillId(HouseholdState s, String card, DateTime month) {
  final used = {...s.handledDrawIds, ...s.settledAt.values, for (final link in placedLinks(s.chargeLinks)) billOfLink(link)};
  var part = 2;
  while (used.contains(cardBillId(card, month, part))) {
    part++;
  }
  return cardBillId(card, month, part);
}

void renameDrawId(HouseholdState s, String id, String to) => moveDrawIds(s, (key) => key == id ? to : key);

/// 請求の中身・銀行の確定の 1 つ
typedef BillUnit = ({String ref, int amount});

List<BillUnit> unitsOf(Iterable<BillCharge> charges) => [for (final c in charges) (ref: c.ref, amount: c.amount)];
int sumOf(Iterable<BillUnit> units) => units.fold(0, (sum, u) => sum + u.amount);

/// [units] の一部（空・全部も）のうち、合計が [amount] にいちばん近いもの
List<BillUnit> closestPart(List<BillUnit> units, int amount) => [units, const <BillUnit>[], ?closestUnits(units, amount)]
    .reduce((a, b) => (sumOf(b) - amount).abs() < (sumOf(a) - amount).abs() ? b : a);

/// [units] の一部（空・全部は除く）のうち、合計が [amount] にいちばん近いもの。1 つしか無ければ null
/// ⚠️ 前は、組み合わせの数で打ち切っていて、明細が 40 件ほどあると、先の方の明細しか見なかった（2026-12-26。独立レビュー F4）
List<BillUnit>? closestUnits(List<BillUnit> units, int amount) {
  if (units.length < 2) return null;
  // 💡 返金（マイナス）は「選ばない」方を選ぶとみなすと、プラスだけの組み合わせになる。選ぶもの・選ばないもののうち、少ない方で探す
  final sizes = [for (final u in units) u.amount.abs()], all = sizes.fold<int>(0, (sum, v) => sum + v);
  final target = (amount - units.fold<int>(0, (sum, u) => sum + min(0, u.amount))).clamp(0, all).toInt(), isRest = target * 2 > all;
  final goal = isRest ? all - target : target, limit = min(goal + sizes.reduce(max), all);
  List<BillUnit>? chosen(Set<int> picked) {
    final out = [for (final (i, u) in units.indexed) if ((picked.contains(i) != isRest) != (u.amount < 0)) u];
    return out.isEmpty || out.length == units.length ? null : out;
  }

  if (limit > 3000000) return null; // カードの請求では起きない
  final last = Int32List(limit + 1)..[0] = -1; // 合計 → 最後に足したもの（1 から。0 は作れない）
  var reached = 0;
  for (var i = 0; i < sizes.length && (last[goal] == 0 || goal == 0); i++) {
    final size = sizes[i];
    if (size == 0) continue;
    reached = min(reached + size, limit);
    for (var sum = reached; sum >= size; sum--) {
      if (last[sum] == 0 && last[sum - size] != 0) last[sum] = i + 1;
    }
  }
  for (var gap = 0; gap <= all; gap++) {
    for (final sum in {goal - gap, goal + gap}) {
      if (sum < 0 || sum > limit || last[sum] == 0) continue;
      final picked = <int>{};
      for (var left = sum; left > 0; left -= sizes[last[left] - 1]) {
        picked.add(last[left] - 1);
      }
      if (chosen(picked) case final part?) return part;
    }
  }
  return null;
}
