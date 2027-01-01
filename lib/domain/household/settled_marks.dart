// 💡 済んだ支払いの印（handledDrawIds・settledAt・rowPayments）の付け外し。印を変えるときは、必ずここを通す。
//   ・handledDrawIds … もう済んだ支払い（確認待ちの ID・請求の中身）
//   ・settledAt … それをどこで数えたか（値の意味は bill_link.dart）
//   ・rowPayments … 銀行の確定 1 通を、どの処理が何円分済ませたか（row_records.dart）
//   ⚠️ 1 つだけ変えると食い違う。処理を取り消したのに「何円分を済ませた」が残る・見分け方（メールの ID・カードの名前）だけが変わって
//     印が外れる、など
import '../models/models.dart';
import '../pending/draw_ids.dart';
import '../rules/bill_link.dart';
import '../rules/billing_rules.dart';
import '../rules/difference_records.dart';
import '../rules/row_records.dart';
import 'household_state.dart';
import 'repair.dart' show InstallmentSources;

/// [key] を済んだことにする。[at]: どこで数えたか
void markSettled(HouseholdState s, String key, String at) {
  s.handledDrawIds.add(key);
  s.settledAt[key] = at;
}

/// [key] を、まだに戻す（確定に充てていた分も外す）
void unmarkSettled(HouseholdState s, String key) {
  s.handledDrawIds.remove(key);
  s.settledAt.remove(key);
  if (s.billDifferences[key] == mixedBill) s.billDifferences.remove(key);
  removePayer(s, key);
}

/// 済んだ支払い [from] の代わりになった [to] も、同じ所で済んでいる（まだなら何もしない）
void inheritMark(HouseholdState s, String from, String to) {
  if (!s.handledDrawIds.contains(from)) return;
  final at = s.settledAt[from] ?? '';
  unmarkSettled(s, from);
  markSettled(s, to, at);
}

/// 確定に充てる処理 [key] は、請求・確定の処理ではなく、中身の支払いそのもの（定期など）を引いたものか
bool isOwnPayer(String key) => parseCardBillId(key) == null && bankRowId(key) == null;

/// 済んでいる請求 [bill] は、確定 [row] の一部を引いたものではない、と書く（[paid]: いま分かっている、充てた処理と額）
void putNoPayment(HouseholdState s, String row, String bill, Map<String, int> paid) => putPayments(s, row, {bill: 0, ...paid});

/// 確定 [row] を済ませた処理と、引いた額を [paid] にする（空なら、記録ごとなくす）。[settled]: どこまで済んだと確かめたか（無ければ、そのまま）
void putPayments(HouseholdState s, String row, RowPayments paid, {Map<String, SettledAs>? settled}) {
  final old = parseRowRecord(s.rowPayments[row]);
  paid.isEmpty
      ? s.rowPayments.remove(row)
      : s.rowPayments[row] = rowPaymentsText(paid, was: old?.was, settled: settled ?? old?.settled ?? const {});
}

/// 何円分を済ませたかを書いてある確定 [row] に、処理 [key] の [amount] 円も書く（書いていない確定は、中身から決まるので、何もしない）
void addPayer(HouseholdState s, String row, String key, int amount) {
  final paid = parseRowPayments(s.rowPayments[row]);
  if (paid != null && amount > 0) putPayments(s, row, {...paid, key: amount});
}

/// いまの確定の額では、引いた額を説明できない記録（確定が減った・0 円や払い戻しになった・確定より多い額を打って引いた）に、説明できる確定の額
/// （済ませたときの額。無ければ、引いた額の合計）を書く。説明できるようになったら消す（元の額に戻れば、記録も元どおり）。変えたら true。
/// [before]: 変わる前の確定の額（確定の ID → 額）
///   ⚠️ 済ませた額は変えない（本人が残高から引いた事実。RowPayments）。書かないと、自分で書いたバックアップを、ありえない記録として断る
bool keepPaidAmounts(HouseholdState s, {Map<String, int> before = const {}}) {
  if (s.rowPayments.isEmpty) return false;
  var changed = false;
  // なくなった・ゴミ箱の確定の記録も（バックアップの確かめ＝_impossiblePaymentAt と同じ範囲）
  final amounts = {
    for (final p in [for (final text in s.rowTraces.values) ?parseRowTrace(text)?.row, ...s.trashedPayments, ...s.payments])
      if (p.source == PaymentSource.bank) bankDrawId(p): p.amount,
  };
  for (final MapEntry(key: id, value: amount) in amounts.entries) {
    final record = parseRowRecord(s.rowPayments[id]), paid = record?.paid, old = record?.was;
    if (paid == null || paid.isEmpty) continue;
    final was = isPossiblePayments(paid, amount: amount)
        ? null
        : [?old, ?before[id]].where((v) => isPossiblePayments(paid, amount: v)).firstOrNull ?? paid.values.fold<int>(0, (sum, v) => sum + v);
    if (was == old) continue;
    s.rowPayments[id] = rowPaymentsText(paid, was: was, settled: record!.settled);
    changed = true;
  }
  return changed;
}

/// 確定（[row] があれば、その 1 通だけ）に充てていた処理 [key] を外す
void removePayer(HouseholdState s, String key, {String? row}) {
  final only = row;
  for (final MapEntry(key: row, value: text) in s.rowPayments.entries.toList()) {
    final paid = parseRowPayments(text);
    if (only != null && row != only || paid == null || !paid.containsKey(key)) continue;
    // この記録を知らない版（公開中）の端末で残りを引いてあれば、確定そのものの分も書く。⚠️ 書かずに外すと、全額を引いたことになる
    if (s.handledDrawIds.contains(row) && !paid.containsKey(row)) {
      final whole = confirmedWhenPaid(text) ?? rowOfDrawId(s.view(), row)?.amount;
      if (whole != null) paid[row] = whole - paid.values.fold(0, (sum, v) => sum + v);
    }
    paid.remove(key);
    putPayments(s, row, paid);
    // 確定との差額の記録も（充てたものが無くなれば、ふつうの確定に戻る。見込みの処理の一部だけなら、残りはもう差額ではない）
    final note = parseDifferenceNote(s.billDifferences[row]);
    if (note == null) continue;
    paid.isEmpty && note.returned.isEmpty
        ? s.billDifferences.remove(row)
        : s.billDifferences[row] = differenceNoteText((
            drawnAt: note.drawnAt,
            included: {...note.included}..remove(key),
            returned: note.returned,
            kept: note.kept,
            reopened: note.reopened || bankRowId(key) != row, // その確定そのものの残りを取り消しただけなら、また差額として聞く
          ));
  }
}

/// 引いた請求を 2 枚まとめた請求 [key] の、片方の [amount] 円だけを取り消す（確定に充てた額を減らす。残りは、引いたまま）。
/// 充てた額が分からなければ、何もせずに false。⚠️ 全部を取り消すと、もう 1 枚の方で引いた分まで、もう一度聞く（2026-12-27。乱数のテスト）
bool reducePayer(HouseholdState s, String key, int amount) {
  for (final MapEntry(key: row, value: text) in s.rowPayments.entries.toList()) {
    final paid = parseRowPayments(text), all = paid?[key] ?? 0;
    if (paid == null || amount <= 0 || all <= amount) continue;
    putPayments(s, row, {...paid, key: all - amount});
    return true;
  }
  return false;
}

/// [places]（請求・確定の ID）で数えた支払いの印を外す。戻り値: 外した印
Set<String> releaseMarks(HouseholdState s, Set<String> places) {
  final keys = {for (final e in s.settledAt.entries) if (places.contains(e.value)) e.key};
  for (final key in keys) {
    unmarkSettled(s, key);
  }
  // 請求の印を外したら、その請求で数えていた支払いも（消した確定で済ませていた請求など）
  final bills = {for (final key in keys) if (parseCardBillId(key) != null) key};
  return bills.isEmpty ? keys : {...keys, ...releaseMarks(s, bills)};
}

/// 支払い [from] の「どの請求に入れてあったか」（enteredRef）を、[to] の記録にする
void moveEnteredRef(HouseholdState s, String from, String to) {
  for (final key in [for (final key in s.chargeLinks.keys) if (refOfEntered(key) == from) key]) {
    final at = s.chargeLinks.remove(key)!;
    s.chargeLinks['${key.substring(0, key.length - from.length)}$to'] = at;
  }
}

/// 明細の見分け方（paymentRef）が [from] から [to] に変わったとき（手入力がメールに置き換わったなど）、行き先・印・覚え書きを引き継ぐ
void movePaymentRef(HouseholdState s, String from, String to) {
  if (from == to) return;
  final link = s.chargeLinks.remove(from);
  if (link != null) s.chargeLinks.putIfAbsent(to, () => link);
  if (s.chargeLinks.remove(apartRef(from)) case final apart?) s.chargeLinks[apartRef(to)] = apart;
  moveEnteredRef(s, from, to);
  if (s.handledDrawIds.contains(from)) markSettled(s, to, s.settledAt[from] ?? '');
  unmarkSettled(s, from);
  s.settledAt.updateAll((_, v) => v == from ? to : v);
  if (s.keptRows.remove(from)) s.keptRows.add(to);
  _moveInTraces(s, (key) => key == from ? to : key);
}

/// 確認待ちの ID・請求の ID を [newId] に変える（カードの名前を変えた・確定のメールの ID が変わった）。履歴の行も
void moveDrawIds(HouseholdState s, String Function(String id) newId) {
  _moveDifferences(s, newId);
  final handled = {for (final id in s.handledDrawIds) newId(id)};
  s.handledDrawIds
    ..clear()
    ..addAll(handled);
  final marks = {for (final e in s.settledAt.entries) newId(e.key): parseDebitDue(e.value) == null ? newId(e.value) : e.value};
  s.settledAt
    ..clear()
    ..addAll(marks);
  final paid = <String, RowPayments>{}, was = <String, int>{}, settled = <String, Map<String, SettledAs>>{};
  for (final e in s.rowPayments.entries) {
    final to = paid[newId(e.key)] ??= {}, record = parseRowRecord(e.value);
    if (record == null) continue;
    if (record.was case final amount?) was[newId(e.key)] = amount;
    for (final p in record.paid.entries) {
      to[newId(p.key)] = (to[newId(p.key)] ?? 0) + p.value;
    }
    for (final MapEntry(key: by, value: c) in record.settled.entries) {
      (settled[newId(e.key)] ??= {})[newId(by)] = (
        amount: c.amount,
        drawn: c.drawn,
        rows: {for (final r in c.rows.entries) newId(r.key): r.value},
        until: switch (c.until) { final id? => newId(id), null => null },
      );
    }
  }
  s.rowPayments
    ..clear()
    ..addAll({for (final e in paid.entries) e.key: rowPaymentsText(e.value, was: was[e.key], settled: settled[e.key] ?? const {})});
  keepPaidAmounts(s);
  _moveInTraces(s, newId);
  final unsure = {for (final e in s.unsureDraws.entries) newId(e.key): newId(e.value)};
  s.unsureDraws
    ..clear()
    ..addAll(unsure);
  // 💡 取り消しに使う履歴の行。⚠️ 張り替えないと、取り消しても、まだに戻らない
  s.balanceHistory = [
    for (final e in s.balanceHistory)
      switch (e.sourceKey) {
        final key? when newId(key) != key => e.withSourceKey(newId(key)),
        _ => e,
      },
  ];
}

// 確定との差額の記録（difference_records.dart）の ID も変える。引いた請求と「残高に入っている」と確かめた請求が 1 つになるなら、それも書く
void _moveDifferences(HouseholdState s, String Function(String id) newId) {
  final drawn = {for (final e in s.balanceHistory) if (e.kind == BalanceEntryKind.draw && !e.recordOnly) e.sourceKey}, states = <String, Set<bool>>{};
  for (final id in s.handledDrawIds) {
    if (parseCardBillId(id) != null) (states[newId(id)] ??= {}).add(drawn.contains(id));
  }
  final moved = <String, String>{};
  s.billDifferences.forEach((key, text) {
    final note = parseDifferenceNote(text);
    moved[newId(key)] = note == null
        ? text
        : differenceNoteText((
            drawnAt: note.drawnAt,
            included: {for (final id in note.included) newId(id)},
            returned: {
              for (final MapEntry(key: entry, value: back) in note.returned.entries)
                entry: {for (final id in {for (final by in back.keys) newId(by)}) id: [for (final e in back.entries) if (newId(e.key) == id) e.value].fold(0, (a, b) => a + b)},
            },
            kept: note.kept,
            reopened: note.reopened,
          ));
  });
  s.billDifferences
    ..clear()
    ..addAll(moved)
    ..addAll({for (final e in states.entries) if (e.value.length > 1 && parseCardBillId(e.key) != null) e.key: mixedBill});
}

void _moveInTraces(HouseholdState s, String Function(String id) newId) {
  for (final MapEntry(:key, :value) in s.rowTraces.entries.toList()) {
    final t = parseRowTrace(value);
    if (t == null) continue;
    s.rowTraces[key] = rowTraceText((
      beside: t.beside,
      separate: t.separate,
      counted: {for (final e in t.counted.entries) newId(e.key): newId(e.value)},
      bill: newId(t.bill),
      total: t.total,
      row: t.row,
    ));
  }
}

/// 同じ明細のメールの ID が変わったとき（送り直しのメールの方が残った・読み取り方が変わった）、[from] の記録を全部 [to] に引き継ぐ。
/// [to] に前の記録（一度なくなったときの行き先・覚え書き）が残っていても、いまある明細 [from] の方が正しい
/// （⚠️ 前の方を使うと、確定が、同じ月の別の 1 件のものになる。2026-12-26）
void moveRowRecords(HouseholdState s, Payment from, Payment to) {
  if (from.sourceId == to.sourceId) return;
  if (to.sourceId.isNotEmpty) {
    s.chargeLinks
      ..remove(paymentRef(to))
      ..remove(apartRef(paymentRef(to)));
    s.rowTraces.remove(paymentRef(to));
  }
  movePaymentRef(s, paymentRef(from), paymentRef(to));
  final was = bankDrawId(from), now = bankDrawId(to);
  if (from.source == PaymentSource.bank) moveDrawIds(s, (id) => bankRowId(id) == was ? '$now${id.substring(was.length)}' : id);
  void move(Map<String, String> map, String from, String to) {
    final value = from.isEmpty || to.isEmpty ? null : map.remove(from);
    if (value != null) map.putIfAbsent(to, () => value);
  }

  final rules = BillingRules(s.view());
  move(s.bankBillMonths, rules.billRecordKey(from), rules.billRecordKey(to));
  move(s.paymentNotes, from.sourceId, to.sourceId);
  move(s.amazonCardOverrides, from.sourceId, to.sourceId);
  InstallmentSources.rename(s.installments, from.sourceId, to.sourceId);
}
