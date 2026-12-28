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

/// 見込みで引いた額を、確定に充て直す。確定が届いた・なくなった・額が直った・ほかの月の請求になった（changeRows）・多く引いた分を戻したのを取り消した
/// ときに呼ぶ。[arrived]: 届いた確定。[touched]: なくなった確定などに充ててあった処理（その処理を充ててある、ほかの確定も見直す）
/// 💡 充てる額は、いつも「いまある確定・引いた履歴・残高に戻した額」から決め直す。⚠️ 変わった分だけを継ぎ足して直すと、組み合わせで漏れる:
///   確定がなくなっている間に引いた・差額を引いた確定を消して別の確定が届いた・戻したあとで確定が替わった、のどれも、差が消えるか
///   二重に聞いていた（2026-12-28。独立レビュー）
/// ⚠️ 明細が変わっていないのに呼ばない。支払い方を直して戻す途中など、見込みで引いたほかの請求の分に見えるだけのことがある
void matchEstimates(HouseholdState s, DateTime now, {List<Payment> arrived = const [], Set<String> touched = const {}}) {
  final isNew = arrived.any((p) => _isTarget(s, p));
  if (!isNew && touched.isEmpty || !s.handledDrawIds.any((id) => parseCardBillId(id) != null || bankRowId(id) != null)) return;
  final bills = HouseholdCalc(s.view(), now).bills;
  final rows = [
    for (final p in s.payments)
      if (_isTarget(s, p) && (arrived.contains(p) || _isNoted(s, p) && bills.recordedOf(p).keys.any(touched.contains))) p,
  ];
  final done = <String>{};
  for (final p in rows) {
    final id = bills.idOfRow(p), bill = done.add(id) ? bills.of(bills.billing.billMonthOf(p).month).where((b) => b.id == id).firstOrNull : null;
    if (bill != null) _Matching(s, bills, bill, arrived).write();
  }
}

bool _isTarget(HouseholdState s, Payment p) => isAfterDifferences(p) && s.billDifferences[bankDrawId(p)] != knownConfirmation;

bool _isNoted(HouseholdState s, Payment p) => parseDifferenceNote(s.billDifferences[bankDrawId(p)]) != null;

/// 以前の版で届いていた確定（ゴミ箱・メールがなくなったものも）は、差額を聞かない（older_records.dart）。
/// [seen]: いまの版の控えにある明細（いまの版で届いたので、そのまま）
void noteKnownConfirmations(HouseholdState s, List<Payment> seen) {
  final ids = {for (final p in seen) bankDrawId(p)};
  for (final p in [...s.payments, ...s.trashedPayments, for (final text in s.rowTraces.values) ?parseRowTrace(text)?.row]) {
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

/// 残高に戻したのを取り消した（履歴の行 [entryId]）。無ければ何もしない。
/// ⚠️ 戻したあとで確定が替わった・もう 1 通が届いたら、その確定の分になる（元の確定に足すだけだと、もう一度聞く）
void undoReturned(HouseholdState s, DateTime now, String entryId) {
  for (final row in s.billDifferences.keys.toList()) {
    final note = parseDifferenceNote(s.billDifferences[row]), back = note?.returned[entryId];
    if (note == null || back == null) continue;
    final paid = {...?parseRowPayments(s.rowPayments[row])};
    back.forEach((by, amount) => paid[by] = (paid[by] ?? 0) + amount);
    paid.removeWhere((by, _) => !s.handledDrawIds.contains(by)); // 以前の版で、もとの引き落としの方を取り消してあった
    putPayments(s, row, paid);
    _put(s, row, note, returned: {...note.returned}..remove(entryId));
    if (paid.isEmpty) s.billDifferences.remove(row);
    keepPaidAmounts(s);
    matchEstimates(s, now, touched: {...back.keys});
  }
}

/// 以前の版で、残高に戻した行を履歴から取り消してあれば、その記録も取り消す。
/// 💡 履歴が 300 件を超えると古い行から消えるので、いっぱいのときは、取り消したとは言えない
void undoGoneReturns(HouseholdState s, DateTime now) {
  if (s.balanceHistory.length >= 300) return;
  final entries = {for (final e in s.balanceHistory) e.id};
  for (final text in s.billDifferences.values.toList()) {
    for (final id in {...?parseDifferenceNote(text)?.returned.keys}) {
      if (!entries.contains(id)) undoReturned(s, now, id);
    }
  }
}

/// 確認待ちの [drawId] で引いた額の一部を、もう残高に戻してあるか（先に、戻した方を取り消してもらう）
bool hasReturned(HouseholdState s, String drawId) => s.billDifferences.values
    .any((text) => parseDifferenceNote(text)?.returned.values.any((back) => back.keys.any((by) => _isEntryOf(s, by, drawId))) ?? false);

// 履歴の行（[key] の引き落とし）は、処理 [by] で引いた行か（本人が消した確定で引いてあって、その請求の方を済みにしたなら、その確定の行。
// handOverDeleted）
bool _isEntryOf(HouseholdState s, String by, String key) {
  final row = bankRowId(s.settledAt[by] ?? '');
  return key == by || row != null && bankRowId(key) == row;
}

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
        (drawnAt: n.drawnAt, included: included ?? n.included, returned: returned ?? n.returned, kept: kept ?? n.kept, reopened: n.reopened));

// 見込みなどで処理した額 [amount]。[at]: 引いた時刻（「残高に入っている」と確かめただけ・どこまでの分か決められないなら null）
typedef _Payer = ({int amount, DateTime? at});

// 請求 [bill] の確定に、見込みで引いた額（同じ確定に入っている Amazonマスターなども）を充て直す
class _Matching {
  _Matching(this.s, this.bills, this.bill, this.arrived) {
    for (final p in bill.rows) {
      final recorded = bills.recordedOf(p), isAssumed = bills.isAssumedPaid(p);
      if (!_isTarget(s, p) || !isAssumed && !_isNoted(s, p) && !arrived.contains(p)) continue;
      final by = isAssumed || recorded.isEmpty && (_deletedDraws.isNotEmpty || bills.paymentsOf(p).keys.any(_isOffEstimate))
          ? bills.paymentsOf(p) // 一部だけ引いた請求でも、見込みの額で数えていて、引いた額と違うなら書く
          : {for (final e in recorded.entries) if (_isShared(p, e.key)) e.key: e.value};
      rows.add(p);
      was[p] = by;
      fixed[p] = {for (final e in recorded.entries) if (!by.containsKey(e.key)) e.key: e.value};
    }
    _findPayers();
  }

  final HouseholdState s;
  final CardBills bills;
  final CardBill bill;
  final List<Payment> arrived;

  final List<Payment> rows = []; // 充て直す確定
  final Map<Payment, RowPayments> was = {}; // いま充ててある額（充て直す分）
  final Map<Payment, RowPayments> fixed = {}; // 充て直さない分（その確定そのもの・定期など、どの確定の分か決まっている処理）
  final Map<String, _Payer> payers = {};

  // この請求の全部（同じ確定に入っている Amazonマスターなども）を、見込みで処理してあるか（違えば、残りは差額ではなく、確定のふつうの残り）
  late final bool _isWhole =
      bills.of(bill.month).every((b) => b.id != bill.id && b.coveredBy != bill.id || b.estimate <= 0 || bills.isHandled(b));
  late final Map<String, int> pool; // 処理 → まだどの確定にも充てていない額
  late final Map<Payment, RowPayments> paid = {for (final p in rows) p: {}};

  late final Set<String> _present = {for (final p in s.payments) if (p.source == PaymentSource.bank) bankDrawId(p)};

  // この請求の、もう無い確定（本人が消した）で引いた処理（残りを何回かに分けて引いてあれば、その全部）
  late final Set<String> _deletedDraws = {
    for (final t in s.rowTraces.values.map(parseRowTrace).nonNulls)
      if (t.row case final row? when t.bill == bill.id && row.source == PaymentSource.bank && !_present.contains(bankDrawId(row)))
        ...s.handledDrawIds.where((id) => bankRowId(id) == bankDrawId(row)),
  };

  // 確定 [p] に充ててある [by] は、ほかの確定にも充てうるもの（見込みで処理した、この請求の分・もう無い確定で引いた分）か
  bool _isShared(Payment p, String by) {
    if (bankRowId(by) case final row?) return row != bankDrawId(p);
    final other = bills.of(bill.month).where((b) => b.id == by).firstOrNull;
    return other == null || other.id == bill.id || other.card == bill.card || other.coveredBy == bill.id; // 中身が全部この確定に入って、もう無い請求も
  }

  // 請求 [by] に払った額は、見込みの額と違うか（一部を残高に戻した・消した確定の方で引いてある）
  bool _isOffEstimate(String by) => _returnedOf(by) > 0 || bankRowId(s.settledAt[by] ?? '') != null && _entriesOf(by).isNotEmpty;

  DifferenceNote _noteOf(Payment p) => parseDifferenceNote(s.billDifferences[bankDrawId(p)]) ?? emptyDifferenceNote;

  void _findPayers() {
    final cards = {for (final p in rows) ...was[p]!.keys.where((by) => bankRowId(by) == null)}, moved = <String, int>{};
    final seen = <String>{};
    for (final id in cards) {
      final own = _entriesOf(id), entries = [for (final e in own) if (seen.add(e.id)) e], drawn = entries.fold(0, (sum, e) => sum + e.amount);
      if (own.isNotEmpty && entries.isEmpty) continue; // 消した確定 1 通で、ほかの請求（Amazonマスターなど）と一緒に引いた。そちらで数えた
      if (entries.isEmpty || s.billDifferences[id] == mixedBill) {
        payers[id] = _payerWithoutEntry(id, entries.isEmpty ? null : max(drawn, bills.paidByEstimate(id) ?? 0));
        continue;
      }
      // 別のカードに直した支払いの分として、ほかの請求の確定に充ててある額は、もう使ってある
      final int left = drawn - _usedBy(id, inBill: false), stayed = min(left, bills.drawnFor(id) == null ? drawn : bills.paidByEstimate(id) ?? 0);
      moved[id] = left - stayed;
      payers[id] = (amount: stayed, at: entries.map((e) => e.at).reduce((a, b) => a.isBefore(b) ? a : b));
    }
    _findMovedIn();
    // もう無い確定（本人が消した）の、残りとして引いた分も、同じ請求に払った額（その確定で済ませたことにした請求の分は、上で数えた）
    // 💡 見込みの方は取り消してあれば、消した確定がどの請求のものだったかの覚え書き（rowTraces）で分かる
    final counted = {for (final id in cards) bankRowId(s.settledAt[id] ?? '')};
    final gone = {
      for (final p in rows) ...was[p]!.keys,
      if (cards.isEmpty) ..._deletedDraws,
      for (final MapEntry(key: row, value: text) in s.rowPayments.entries)
        if (parseRowPayments(text) case final paid? when !_present.contains(row) && (counted.contains(row) || paid.keys.any(cards.contains))) ...paid.keys,
    }.where((by) => bankRowId(by) != null && ![..._present, ...counted].contains(bankRowId(by)) && s.handledDrawIds.contains(by));
    for (final by in gone) {
      final entries = _entriesOf(by);
      payers[by] = entries.isEmpty ? _payerWithoutEntry(by, null) : (amount: entries.fold(0, (sum, e) => sum + e.amount), at: entries.first.at);
    }
    int gap() => bill.amount - [...fixed.values.map(_sum), for (final e in payers.values) e.amount].fold(0, (sum, v) => sum + v);
    // 引いたあとで別のカードに直した支払いは、届いた確定に入っていることも、いないこともある（確定の額に近い方）
    final all = moved.values.fold(0, (sum, v) => sum + v), left = gap();
    if ((left - all).abs() < left.abs()) moved.forEach((id, more) => payers[id] = (amount: payers[id]!.amount + more, at: payers[id]!.at));
    // まとめたカードの、別に引いた 1 件も、この確定に入っていそうか（入れると、差が半分より小さくなる）
    for (final b in bills.ofCard(bill.card, bill.month)) {
      final drawn = payers.containsKey(b.id) || b.rows.isNotEmpty || b.covered ? null : bills.drawnFor(b.id);
      if (drawn == null || !bills.isHandled(b)) continue;
      final int free = drawn - _usedBy(b.id) - _usedBy(b.id, inBill: false), left = gap();
      if (free > 0 && (left - free).abs() * 2 < left.abs()) payers[b.id] = (amount: drawn, at: _entriesOf(b.id).first.at);
    }
  }

  // ほかの請求の見込みで引いたあとで、このカードに直した支払いも、届いた確定に入っていそうか（入れると、いまの中身との差が半分より小さく
  // なる）。⚠️ 見ないと、A の 10,000 円を引いてから動画 3,000 円を B に直すと、A 7,000 円・B 3,000 円の確定で、3,000 円をもう一度聞く
  void _findMovedIn() {
    if (!rows.any(arrived.contains) && !rows.any((p) => was[p]!.isNotEmpty)) return;
    final gap = bill.amount - bills.of(bill.month).fold(0, (sum, b) => b.id == bill.id || b.coveredBy == bill.id ? sum + b.estimate : sum);
    bills.drawnElsewhere(bill).forEach((id, amount) {
      final free = min(amount, (bills.drawnFor(id) ?? 0) - _usedBy(id) - _usedBy(id, inBill: false));
      if (payers.containsKey(id) || free <= 0 || (gap - free).abs() * 2 >= gap.abs()) return;
      payers[id] = (amount: free + _usedBy(id), at: _entriesOf(id).first.at);
    });
  }

  // 履歴に、引いた行の無い処理 [by]: 「残高に入っている」と確かめただけ（[amount]。無ければ見込みの額）か、履歴の古い行が消えた（充ててある額）
  _Payer _payerWithoutEntry(String by, int? amount) {
    final before = [for (final p in rows) if (!arrived.contains(p)) was[p]![by] ?? 0].fold(0, (sum, v) => sum + v);
    if (amount != null) return (amount: max(amount, before), at: null);
    var most = 0;
    DateTime? at;
    s.billDifferences.forEach((row, text) {
      final note = parseDifferenceNote(text), paid = parseRowPayments(s.rowPayments[row])?[by];
      if (note == null || paid == null) return;
      most = max(most, paid);
      if (!note.included.contains(by)) at = note.drawnAt;
    });
    if (at != null || bankRowId(by) != null) return (amount: (before == 0 ? most : before) + _returnedOf(by), at: at);
    return (amount: max(before, bills.paidByEstimate(by) ?? 0), at: null);
  }

  // [by] で引いた、履歴の行
  List<BalanceEntry> _entriesOf(String by) => [
        for (final e in s.balanceHistory)
          if (e.sourceKey case final key? when e.kind == BalanceEntryKind.draw && !e.recordOnly && _isEntryOf(s, by, key)) e,
      ];

  // [by] のうち、残高に戻した額
  int _returnedOf(String by) => [
        for (final text in s.billDifferences.values)
          for (final back in parseDifferenceNote(text)?.returned.values ?? const <Map<String, int>>[]) back[by] ?? 0,
      ].fold(0, (sum, v) => sum + v);

  // [by] のうち、充て直す確定のほかで、もう使ってある額: この請求の、ほかの確定に充てた・残高に戻した。[inBill] が false なら、ほかの請求の
  // 確定に充てた額
  int _usedBy(String by, {bool inBill = true}) {
    var sum = inBill ? _returnedOf(by) : 0;
    for (final p in s.payments) {
      if (p.source != PaymentSource.bank || p.infoOnly || rows.contains(p) || bill.rows.contains(p) != inBill) continue;
      final recorded = bills.recordedOf(p);
      sum += (recorded.isEmpty && inBill ? bills.paymentsOf(p) : recorded)[by] ?? 0; // 記録の無い、前からの確定も
    }
    return sum;
  }

  static int _sum(RowPayments paid) => paid.values.fold(0, (sum, v) => sum + v);

  int _room(Payment p) => max(0, p.amount - _sum(fixed[p] ?? const {}) - _sum(paid[p]!));

  void _give(Payment p, String by, int amount) {
    if (amount == 0) return;
    paid[p]!.update(by, (v) => v + amount, ifAbsent: () => amount);
    pool[by] = pool[by]! - amount;
  }

  bool _isDrawn(String by) => payers[by]?.at != null;

  void write() {
    if (payers.isEmpty && was.values.every((paid) => paid.isEmpty)) return;
    // 「入っている」と確かめただけの分から先に充てる（余りは、本当に引いた分の「多く引いた額」になる）
    final all = {...payers};
    payers
      ..clear()
      ..addEntries([...all.entries.where((e) => e.value.at == null), ...all.entries.where((e) => e.value.at != null)]);
    pool = {for (final e in payers.entries) e.key: e.value.amount - _usedBy(e.key)};
    final plus = [for (final p in rows) if (p.amount > 0) p]..sort((a, b) => a.paymentDate.compareTo(b.paymentDate));
    // 払い戻しの確定は、全額をこの請求の分として、ほかの確定に充てる額を増やす
    for (final p in rows.where((p) => p.amount < 0)) {
      _give(p, payers.keys.first, p.amount);
    }
    pool.updateAll((_, amount) => max(0, amount));
    // 前と同じ確定（なくなって戻ってきた・前からある）、額の同じ確定、先に落ちる確定の順に。それでも余れば、前の版から届いている確定の残り
    for (final p in [...plus.where((p) => arrived.contains(p) && _isNoted(s, p)), ...plus.where((p) => !arrived.contains(p))]) {
      was[p]!.forEach((by, amount) => _give(p, by, min(amount, min(_room(p), pool[by] ?? 0))));
    }
    for (final by in payers.keys) {
      final same = plus.where((p) => _room(p) == p.amount && p.amount == pool[by]).firstOrNull;
      if (same != null) _give(same, by, pool[by]!);
    }
    final older = [for (final p in bill.rows) if (!rows.contains(p) && s.rowPayments.containsKey(bankDrawId(p))) p];
    for (final p in older) {
      paid[p] = {};
      fixed[p] = bills.recordedOf(p);
    }
    for (final p in [...plus, ...older]) {
      for (final by in payers.keys) {
        _give(p, by, min(_room(p), pool[by]!));
      }
    }
    // 引いた額が余れば、その確定で多く引いた額として書いておく（「そのまま」と答えた確定、前から多かった確定、無ければ最後の確定に）
    final over = plus.where((p) => _noteOf(p).kept > 0).firstOrNull ??
        plus.where((p) => _sum(was[p]!) + _sum(fixed[p]!) > p.amount && !arrived.contains(p)).firstOrNull ??
        plus.lastOrNull ??
        older.lastOrNull;
    for (final by in payers.keys.where(_isDrawn)) {
      if (over != null) _give(over, by, pool[by]!);
    }
    for (final p in [...rows, ...older]) {
      if (_isNoted(s, p) || paid[p]!.isNotEmpty || (was[p]?.isNotEmpty ?? false)) _record(p);
    }
  }

  void _record(Payment p) {
    final id = bankDrawId(p), note = _noteOf(p), record = {...fixed[p]!};
    paid[p]!.forEach((by, amount) => record.update(by, (v) => v + amount, ifAbsent: () => amount));
    if (payers.isEmpty) {
      // 充てる処理がもう無い（消した確定を戻した）
      record.isEmpty ? s.rowPayments.remove(id) : s.rowPayments[id] = rowPaymentsText(record);
      if (note.returned.isEmpty) s.billDifferences.remove(id);
      return;
    }
    if (paid[p]!.isEmpty) record[payers.keys.first] = 0; // この確定の一部を引いたものではない（putNoPayment と同じ）
    s.rowPayments[id] = rowPaymentsText(record, was: isPossiblePayments(record, amount: p.amount) ? null : _sum(record));
    final at = [for (final e in payers.values) e.at], times = at.nonNulls;
    bool isIncluded(String by) =>
        payers.containsKey(by) ? !_isDrawn(by) : note.included.contains(by) || isOwnPayer(by) && bills.drawnFor(by) == null;
    final included = {for (final by in record.keys) if (isIncluded(by)) by};
    int drawnIn(RowPayments paid) => paid.entries.fold(0, (sum, e) => included.contains(e.key) ? sum : sum + e.value);
    final moved = drawnIn({...?was[p], ...fixed[p]!}) - drawnIn(record); // ほかの確定の分に回した額は、もう「そのまま」ではない
    s.billDifferences[id] = differenceNoteText((
      drawnAt: at.contains(null) ? null : times.reduce((a, b) => a.isBefore(b) ? a : b),
      included: included,
      returned: note.returned,
      kept: moved > 0 ? min(note.kept, max(0, drawnIn(record) - p.amount)) : note.kept,
      reopened: _isNoted(s, p) ? note.reopened : !_isWhole,
    ));
  }
}
