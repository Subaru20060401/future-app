// 💡 確定との差額（docs/bill-difference-proposal.md）の記録を書く所。読む方は bill_differences.dart。
//   見込みで処理した請求に確定が届いたら、実際に引いた額（履歴）を、その確定に充てたと書く（rowPayments）。確定の額との差は、埋めない。
//   ・足りない分は、「一部を処理した確定」の残りとして、いまある確認待ち・予想・取り消し・統合の仕組みで扱う（別の計算を作らない）
//   ・多い分も、引いた額のまま書く（いまの確定に充てる額は、読むときに決める。row_records.dart の fittedPayments）
//   ⚠️ 以前は、届いた確定の全額が済んだことにしていた。見込み 10,000 円を引いたあとで 14,000 円の確定が届いても、差の 4,000 円は
//     どこにも出なかった（2026-12-28。GPT 第 5 回レビュー H5。仕様の変更）
import 'dart:math';

import '../expense/card_bills.dart';
import '../models/models.dart';
import '../pending/draw_ids.dart';
import '../rules/difference_records.dart';
import '../rules/row_records.dart';
import 'household_calc.dart';
import 'household_state.dart';
import 'settled_marks.dart';

/// 届いた確定 [rows] のうち、もう見込みで処理した請求のものに、引いた額を充てる（明細を変えたあとに呼ぶ。changeRows）
void matchEstimates(HouseholdState s, DateTime now, List<Payment> rows) {
  bool isTarget(Payment p) => isAfterDifferences(p) && s.billDifferences[bankDrawId(p)] != knownConfirmation;
  if (!rows.any(isTarget) || !s.handledDrawIds.any((id) => parseCardBillId(id) != null)) return;
  final bills = HouseholdCalc(s.view(), now).bills, fresh = <String, List<Payment>>{};
  for (final p in rows) {
    if (isTarget(p) && bills.isAssumedPaid(p)) (fresh[bills.idOfRow(p)] ??= []).add(p);
    if (isTarget(p)) _dropDoubled(s, bills, p);
  }
  for (final MapEntry(key: id, value: rows) in fresh.entries) {
    final bill = bills.of(bills.billing.billMonthOf(rows.first).month).where((b) => b.id == id).firstOrNull;
    if (bill != null) _Matching(s, bills, bill, rows).write();
  }
}

// 戻ってきた確定 [p] に充てたと書いてある額が、なくなっている間に、代わりに届いた確定にも充ててあれば、[p] の方から外す
// （⚠️ 同じ 10,000 円を 2 通に充てると、10,000 円が引かれないまま消える）
void _dropDoubled(HouseholdState s, CardBills bills, Payment p) {
  final id = bankDrawId(p), paid = bills.recordedOf(p);
  if (parseDifferenceNote(s.billDifferences[id]) == null) return;
  for (final by in paid.keys.where((by) => parseCardBillId(by) != null).toList()) {
    final drawn = bills.drawnFor(by), beside = _paidIn(s, bills, by, except: [p]);
    if (drawn == null || beside == 0 || beside + paid[by]! <= drawn) continue;
    paid[by] = max(0, drawn - beside);
    s.rowPayments[id] = rowPaymentsText(paid);
    keepPaidAmounts(s);
  }
}

// 見込みの処理 [by] のうち、いまある確定（[except] を除く）に充てたと書いてある額（残高に戻した額も）
int _paidIn(HouseholdState s, CardBills bills, String by, {required List<Payment> except}) {
  var sum = 0;
  for (final p in s.payments) {
    if (p.source != PaymentSource.bank || p.infoOnly || except.contains(p)) continue;
    sum += bills.recordedOf(p)[by] ?? 0;
  }
  for (final text in s.billDifferences.values) {
    for (final back in parseDifferenceNote(text)?.returned.values ?? const <Map<String, int>>[]) {
      sum += back[by] ?? 0;
    }
  }
  return sum;
}

/// 以前の版で届いていた確定は、差額を聞かない（older_records.dart）。[seen]: いまの版の控えにある明細（いまの版で届いたので、そのまま）
void noteKnownConfirmations(HouseholdState s, List<Payment> seen) {
  final ids = {for (final p in seen) bankDrawId(p)};
  for (final p in s.payments) {
    if (isAfterDifferences(p) && !ids.contains(bankDrawId(p))) s.billDifferences.putIfAbsent(bankDrawId(p), () => knownConfirmation);
  }
}

/// 確定 [row]（ID）で多く引いていた [amount] 円を、残高に戻した（履歴の行 [entryId]）。あとから処理した分から減らす
void noteReturned(HouseholdState s, String row, int amount, String entryId) {
  final note = parseDifferenceNote(s.billDifferences[row])!, paid = parseRowPayments(s.rowPayments[row])!, back = <String, int>{};
  for (final by in paid.keys.toList().reversed) {
    final part = note.included.contains(by) ? 0 : min(paid[by]!, amount - back.values.fold<int>(0, (sum, v) => sum + v));
    if (part <= 0) continue;
    back[by] = part;
    paid[by] = paid[by]! - part;
  }
  putPayments(s, row, paid);
  _put(s, row, note, returned: {...note.returned, entryId: back});
  keepPaidAmounts(s);
}

/// 残高に戻したのを取り消した（履歴の行 [entryId]）。無ければ何もしない
void undoReturned(HouseholdState s, String entryId) {
  for (final row in s.billDifferences.keys.toList()) {
    final note = parseDifferenceNote(s.billDifferences[row]), back = note?.returned[entryId];
    if (note == null || back == null) continue;
    final paid = {...?parseRowPayments(s.rowPayments[row])};
    back.forEach((by, amount) => paid[by] = (paid[by] ?? 0) + amount);
    putPayments(s, row, paid);
    _put(s, row, note, returned: {...note.returned}..remove(entryId));
    keepPaidAmounts(s);
  }
}

/// 確認待ちの [drawId] で引いた額の一部を、もう残高に戻してあるか（先に、戻した方を取り消してもらう）
bool hasReturned(HouseholdState s, String drawId) => s.billDifferences.values
    .any((text) => parseDifferenceNote(text)?.returned.values.any((back) => back.containsKey(drawId)) ?? false);

/// 確定 [row]（ID）で多く引いている [amount] 円は、そのままでよい
void noteKept(HouseholdState s, String row, int amount) {
  final note = parseDifferenceNote(s.billDifferences[row])!;
  _put(s, row, note, kept: note.kept + amount);
}

/// 確認待ちの [drawId]（確定 [row] の残り）は、「残高に入っている」と確かめただけ（引いていない）
void noteIncluded(HouseholdState s, Payment row, String drawId) {
  final id = bankDrawId(row), note = parseDifferenceNote(s.billDifferences[id]);
  if (note != null) _put(s, id, note, included: {...note.included, drawId});
}

void _put(HouseholdState s, String row, DifferenceNote n, {Set<String>? included, Map<String, Map<String, int>>? returned, int? kept}) =>
    s.billDifferences[row] = differenceNoteText(
        (drawnAt: n.drawnAt, included: included ?? n.included, returned: returned ?? n.returned, kept: kept ?? n.kept));

// 見込みで処理した額 [amount]。[at]: 引いた時刻（「残高に入っている」と確かめただけ・どこまでの分か決められないなら null）
typedef _Estimate = ({int amount, DateTime? at});

// 請求 1 つ（同じ確定に入っている Amazonマスターなども）で引いた額を、届いた確定 [fresh] に充てる
class _Matching {
  _Matching(this.s, this.bills, this.bill, this.fresh);

  final HouseholdState s;
  final CardBills bills;
  final CardBill bill;
  final List<Payment> fresh;

  late final Map<Payment, RowPayments> paid = {for (final p in bill.rows) p: fresh.contains(p) ? {} : _paidOf(p)};
  late final Map<String, _Estimate> estimates = _estimates();
  final Map<String, int> pool = {}; // 処理 → まだどの確定にも充てていない額

  // 前から届いていた確定に充ててある額（書いてあれば、引いた額のまま）
  RowPayments _paidOf(Payment p) => switch (bills.recordedOf(p)) { final recorded when recorded.isNotEmpty => {...recorded}, _ => {...bills.paymentsOf(p)} };

  DifferenceNote _noteOf(Payment p) => parseDifferenceNote(s.billDifferences[bankDrawId(p)]) ?? emptyDifferenceNote;

  Map<String, _Estimate> _estimates() {
    final by = {for (final p in fresh) ...bills.paymentsOf(p).keys}, moved = {for (final id in by) id: 0};
    final out = <String, _Estimate>{};
    for (final id in by) {
      final entries = _entriesOf(id), drawn = entries.fold(0, (sum, e) => sum + e.amount), rest = bills.paidByEstimate(id) ?? 0;
      if (entries.isEmpty || s.billDifferences[id] == mixedBill) {
        out[id] = (amount: max(drawn, rest), at: null);
        continue;
      }
      final own = bills.drawnFor(id) == null ? drawn : rest;
      moved[id] = drawn - own;
      out[id] = (amount: own, at: entries.map((e) => e.at).reduce((a, b) => a.isBefore(b) ? a : b));
    }
    // 引いたあとで別のカードに直した支払いは、届いた確定に入っていることも、いないこともある（確定の額に近い方）
    final gap = bill.amount - out.values.fold(0, (sum, e) => sum + e.amount), all = moved.values.fold(0, (sum, v) => sum + v);
    return (gap - all).abs() >= gap.abs() ? out : {for (final e in out.entries) e.key: (amount: e.value.amount + moved[e.key]!, at: e.value.at)};
  }

  // 請求 [id] を引いた、履歴の行（本人が消した確定で引いてあって、その請求の方を済みにしたなら、その確定の行。handOverDeleted）
  List<BalanceEntry> _entriesOf(String id) {
    final row = bankRowId(s.settledAt[id] ?? '');
    return [
      for (final e in s.balanceHistory)
        if (e.sourceKey case final key? when e.kind == BalanceEntryKind.draw && !e.recordOnly && (key == id || row != null && bankRowId(key) == row)) e,
    ];
  }

  int _sum(RowPayments paid) => paid.values.fold(0, (sum, v) => sum + v);

  int _room(Payment p) => max(0, p.amount - _sum(paid[p]!));

  void _give(Payment p, String by, int amount) {
    if (amount == 0) return;
    paid[p]!.update(by, (v) => v + amount, ifAbsent: () => amount);
    pool[by] = pool[by]! - amount;
  }

  bool _isDrawn(String by) => estimates[by]?.at != null;

  void write() {
    final touched = {...fresh};
    estimates.forEach((by, e) {
      // 記録の無い、前からの確定（全額が済んだとみなしている分）も
      var used = _paidIn(s, bills, by, except: fresh);
      for (final p in bill.rows) {
        if (bills.recordedOf(p).isEmpty) used += paid[p]![by] ?? 0;
      }
      pool[by] = max(0, e.amount - used);
    });
    final first = estimates.keys.first, plus = [...fresh]..sort((a, b) => a.paymentDate.compareTo(b.paymentDate));
    // 払い戻しの確定は、全額をこの請求の分として、ほかの確定に充てる額を増やす
    for (final p in fresh.where((p) => p.amount < 0)) {
      _give(p, first, p.amount);
    }
    plus.removeWhere((p) => p.amount <= 0);
    // 先に届いた確定より多く引いていた分は、あとから届いたもう 1 通の分かもしれない
    final wanted = plus.fold(0, (sum, p) => sum + p.amount) - pool.values.fold<int>(0, (sum, v) => sum + v);
    for (final p in bill.rows) {
      if (fresh.contains(p) || wanted <= 0) continue;
      final note = _noteOf(p);
      var extra = min(wanted, _sum({for (final e in paid[p]!.entries) if (!note.included.contains(e.key)) e.key: e.value}) - p.amount);
      if (extra <= 0) continue;
      final kept = max(0, note.kept - extra);
      for (final by in paid[p]!.keys.where(_isDrawn).toList()) {
        final part = min(extra, paid[p]![by]!);
        if (part <= 0) continue;
        _give(p, by, -part);
        extra -= part;
      }
      _put(s, bankDrawId(p), note, kept: kept);
      touched.add(p);
    }
    // 額の同じ確定、無ければ先に落ちる確定から。それでも余れば、前から届いている確定の残り
    for (final by in estimates.keys) {
      final same = plus.where((p) => _room(p) == p.amount && p.amount == pool[by]).firstOrNull;
      if (same != null) _give(same, by, pool[by]!);
    }
    final older = [for (final p in bill.rows) if (!fresh.contains(p) && s.rowPayments.containsKey(bankDrawId(p))) p];
    for (final p in [...plus, ...older]) {
      for (final by in estimates.keys) {
        final part = min(_room(p), pool[by]!);
        if (part <= 0) continue;
        _give(p, by, part);
        touched.add(p);
      }
    }
    // 引いた額が余れば、その確定で多く引いた額として書いておく
    final last = plus.lastOrNull ?? older.lastOrNull ?? fresh.first;
    for (final by in estimates.keys.where(_isDrawn)) {
      if (pool[by]! <= 0) continue;
      _give(last, by, pool[by]!);
      touched.add(last);
    }
    touched.forEach(_record);
  }

  void _record(Payment p) {
    final id = bankDrawId(p), note = _noteOf(p);
    var record = {...paid[p]!}..removeWhere((_, amount) => amount == 0);
    if (record.isEmpty) record = {estimates.keys.first: 0}; // この確定の一部を引いたものではない（putNoPayment と同じ）
    if (record.values.any((v) => v < 0) && record.values.any((v) => v > 0)) record = {estimates.keys.first: _sum(record)}; // 払い戻しと合わせて 1 つ
    s.rowPayments[id] = rowPaymentsText(record, was: isPossiblePayments(record, amount: p.amount) ? null : _sum(record));
    final at = [for (final e in estimates.values) e.at], times = at.nonNulls;
    s.billDifferences[id] = differenceNoteText((
      drawnAt: at.contains(null) ? null : times.reduce((a, b) => a.isBefore(b) ? a : b),
      included: {...note.included, for (final by in record.keys) if (estimates.containsKey(by) && !_isDrawn(by)) by},
      returned: note.returned,
      kept: note.kept,
    ));
  }
}
