// 💡 カードの名前を変える・2 枚を 1 枚にまとめる（家計データの全部の行き先を張り替える）。
//   画面からの操作（CardRepository）と、以前の版で変えた分のやり直し（older_card_names.dart）が、同じものを使う。
//   ⚠️ カード名は明細・分割・定期・ローン・予算・重複防止キーに「文字列として」散らばっている。1か所でも取りこぼすと、
//     金額が予想から消えたり、削除した明細が次の取り込みで復活したりする（test/card_alias_test.dart で全部の行き先を固定している）
import '../models/models.dart';
import '../rules/bill_link.dart';
import '../rules/row_records.dart';
import 'bill_links.dart';
import 'debit_ledger.dart';
import 'household_state.dart';
import 'settled_marks.dart';

/// [from] を [to] にする（[to] がもうあれば、まとめる）
/// 💡 引き落とし日・締め日を引き継ぐのと、もう処理した請求を動かさないのは mergeCardBills
void renameCard(HouseholdState s, DateTime now, String from, String to) =>
    mergeCardBills(s, now, from, to, (newId) => renameCardEverywhere(s, from, to, newId));

/// 名前だけを張り替える（請求の中身・処理の状態は見ない）。[newId]: 確認待ちの ID → 変えたあとの ID
void renameCardEverywhere(HouseholdState s, String from, String target, String Function(String drawId) newId) {
  // 次の取り込みで同じ名前が来ても、まとめ先に寄せる
  s.cardAliases[from] = target;
  // 前にまとめた名前が from を指していたら、その行き先も付け替える
  for (final k in s.cardAliases.keys.toList()) {
    if (s.cardAliases[k] == from) s.cardAliases[k] = target;
  }

  String renamed(String name) => name == from ? target : name;
  List<Payment> moved(List<Payment> list) => [for (final p in list) p.cardName == from ? p.copyWith(cardName: target) : p];
  s.payments = moved(s.payments);
  // ⚠️ ゴミ箱の中も。張り替えないと、戻したときに削除の記録（カード名が入る）が外れず、次の取り込みでまた消える
  s.trashedPayments = moved(s.trashedPayments);
  s.installments = [for (final i in s.installments) i.cardName == from ? i.copyWith(cardName: target) : i];
  s.subscriptions = [for (final sub in s.subscriptions) sub.method == from ? sub.copyWith(method: target) : sub];
  // ローンは「カード払い」のときだけカード名を持つ（'' は口座払い）
  s.loans = [
    for (final l in s.loans) l.copyWith(method: renamed(l.method), downPaymentMethod: renamed(l.downPaymentMethod)),
  ];
  // Amazon明細の付け替え先
  for (final k in s.amazonCardOverrides.keys.toList()) {
    if (s.amazonCardOverrides[k] == from) s.amazonCardOverrides[k] = target;
  }
  // 予算はラベル（＝カード名）がキー。両方にあれば足す
  final budget = s.budgets.remove(from);
  if (budget != null) s.budgets[target] = (s.budgets[target] ?? 0) + budget;
  // 分割の金利（まとめ先に設定があればそちらを優先）
  final rate = s.cardInterestRates.remove(from);
  if (rate != null) s.cardInterestRates.putIfAbsent(target, () => rate);
  // ⚠️ 重複防止キーはカード名を含む（paymentDupKey）。張り替えないと、
  //   削除した明細が復活し、分割へ移した明細がカードに戻る。
  _renameInDupKeys(s.deletedDupKeys, from, target);
  _renameInDupKeys(s.convertedPaymentKeys, from, target);
  renameInDebitLedger(s.foldedDebitKeys, from, target);
  renameInRowTraces(s, renamed);
  for (final MapEntry(:key, :value) in s.settledAt.entries.toList()) {
    final due = parseDebitDue(value);
    if (due != null && due.card == from) s.settledAt[key] = debitDueText((card: target, amount: due.amount, date: due.date));
  }
  for (final k in [for (final k in s.bankBillMonths.keys) if (k.startsWith('$from|')) k]) {
    s.bankBillMonths['$target|${k.substring(from.length + 1)}'] = s.bankBillMonths.remove(k)!;
  }
  // 💡 処理済みの請求と、その取り消しに使う履歴の行。⚠️ 張り替えないと、引いた請求が新しい名前で
  //   もう一度確認待ちに出る（押すと二重に引く。2026-12-24）
  moveDrawIds(s, newId);

  // 自分の画像: まとめ先に画像が無ければ持って行く（まとめ先の画像があればそれを使う）
  final icon = s.cardIcons.remove(from);
  if (icon != null) s.cardIcons.putIfAbsent(target, () => icon);

  // 設定側にも残っていたら消す（まとめ先へ寄せる）
  s.cardPaymentDays.remove(from);
  s.cardClosingDays.remove(from);
}

/// なくなった明細の覚え書き（RowTrace）の、明細のカード名を張り替える。
/// ⚠️ 張り替えないと、戻ってきたメールを「受け付けたときは違う内容だった、別の 1 件」とみなして、同じ買い物・確定が 2 件になる（同じ内容のメールが
///   2 通あるとき。2027-01-01。独立レビュー）
void renameInRowTraces(HouseholdState s, String Function(String card) cardOf) => s.rowTraces.updateAll((_, text) => switch (parseRowTrace(text)) {
      (row: final row?, :final beside, :final separate, :final counted, :final bill, :final total) when cardOf(row.cardName) != row.cardName =>
        rowTraceText((beside: beside, separate: separate, counted: counted, bill: bill, total: total, row: row.copyWith(cardName: cardOf(row.cardName)))),
      _ => text,
    });

void _renameInDupKeys(Set<String> keys, String from, String to) {
  final moved = <String>[];
  keys.removeWhere((k) {
    if (!k.startsWith('$from|')) return false;
    moved.add('$to|${k.substring(from.length + 1)}');
    return true;
  });
  keys.addAll(moved);
}
