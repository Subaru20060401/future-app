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
import '../rules/bill_link.dart' show paymentRef;
import '../rules/difference_records.dart';
import '../rules/row_records.dart';
import 'history_rows.dart' show kRecentHistoryRows;
import 'household_calc.dart';
import 'household_state.dart';
import 'settled_marks.dart';

/// 見込みで引いた額を、確定に充て直す。確定が届いた・なくなった・額が直った・ほかの月の請求になった（changeRows）・多く引いた分を戻したのを取り消した
/// ときに呼ぶ。[arrived]: 届いた確定。[back]: そのうち、なくなっていて戻ってきた確定（額も同じ）。[touched]: なくなった確定などに充ててあった処理（その処理を充ててある、ほかの確定も見直す）
/// 💡 充てる額は、いつも「いまある確定・引いた履歴・残高に戻した額」から決め直す。⚠️ 変わった分だけを継ぎ足して直すと、組み合わせで漏れる:
///   確定がなくなっている間に引いた・差額を引いた確定を消して別の確定が届いた・戻したあとで確定が替わった、のどれも、差が消えるか
///   二重に聞いていた（2026-12-28。独立レビュー）
/// ⚠️ 明細が変わっていないのに呼ばない。支払い方を直して戻す途中など、見込みで引いたほかの請求の分に見えるだけのことがある
void matchEstimates(HouseholdState s, DateTime now,
    {List<Payment> arrived = const [], Set<Payment> back = const {}, Set<String> touched = const {}}) {
  final ids = {for (final p in arrived) bankDrawId(p)};
  _countReturned(s, {
    for (final text in s.billDifferences.values)
      for (final paid in parseDifferenceNote(text)?.returned.values ?? const <Map<String, int>>[]) ...paid.keys.where((by) => ids.contains(bankRowId(by))),
  });
  final isNew = arrived.any((p) => _isTarget(s, p));
  if (!isNew && touched.isEmpty || !s.handledDrawIds.any((id) => parseCardBillId(id) != null || bankRowId(id) != null)) return;
  final bills = HouseholdCalc(s.view(), now).bills;
  // ⚠️ まだ何も書いていない確定も見る。もう 1 通がなくなると、見込みで引いた額が、いくらでも、残った確定の全額だったことになって、足りない分が消える
  //   （2,002 円引いて、確定が 3,854 円と 2,570 円。3,854 円のメールがなくなると、2,570 円が済んだことになった。2027-01-01。独立レビューの乱数）
  bool isTouched(Payment p) =>
      _isNoted(s, p) ? bills.recordedOf(p).keys.any(touched.contains) : bills.isAssumedPaid(p) && bills.paymentsOf(p).keys.any(touched.contains);
  final rows = [for (final p in s.payments) if (_isTarget(s, p) && (arrived.contains(p) || isTouched(p))) p];
  final done = <String>{};
  for (final p in rows) {
    final id = bills.idOfRow(p), bill = done.add(id) ? bills.of(bills.billing.billMonthOf(p).month).where((b) => b.id == id).firstOrNull : null;
    if (bill != null) _Matching(s, bills, bill, arrived, back).write();
  }
}

// 確定そのものを引いた処理 [draws] のうち、その確定がなくなっている間に、ほかの確定で「多く引いた」分として残高に戻したもの。払ったのは、引いた額から
// 戻した額を引いた分（戻したのを取り消したら、引いた額）
// ⚠️ 確定に書いてある額のままにすると、確定が戻ったときに全額が済んだことになり、残高に戻した分がどこからも引かれない（2027-01-01。独立レビュー）
void _countReturned(HouseholdState s, Iterable<String> draws) {
  for (final by in draws) {
    final id = bankRowId(by), row = s.payments.where((p) => p.source == PaymentSource.bank && bankDrawId(p) == id).firstOrNull;
    final record = parseRowRecord(s.rowPayments[id ?? '']);
    // まだ戻っていない確定は、何円分かを書いてあるときだけ（書いていなければ、戻ったときに決める）
    if (id == null || !s.handledDrawIds.contains(by) || row == null && record?.paid[by] == null) continue;
    final drawn = [for (final e in s.balanceHistory) if (e.sourceKey == by && e.kind == BalanceEntryKind.draw && !e.recordOnly) e.amount];
    if (drawn.isEmpty) continue; // 「残高に入っている」と確かめただけ（残高に戻すことは無い）
    final left = drawn.reduce((a, b) => a + b) - _returnedIn(s, by);
    if ((record == null ? row!.amount : record.paid[by]) == left) continue;
    putPayments(s, id, {...?record?.paid, by: left}, settled: {...?record?.settled}..remove(by));
  }
}

// 処理 [by] で引いた分のうち、残高に戻した額
int _returnedIn(HouseholdState s, String by) => [
      for (final text in s.billDifferences.values)
        for (final back in parseDifferenceNote(text)?.returned.values ?? const <Map<String, int>>[]) back[by] ?? 0,
    ].fold(0, (sum, v) => sum + v);

bool _isTarget(HouseholdState s, Payment p) => isAfterDifferences(p) && s.billDifferences[bankDrawId(p)] != knownConfirmation;

bool _isNoted(HouseholdState s, Payment p) => parseDifferenceNote(s.billDifferences[bankDrawId(p)]) != null;

/// 以前の版で届いていた確定（ゴミ箱・メールがなくなったものも）は、差額を聞かない（older_records.dart）。
/// [seen]: いまの版の控えが知っている明細（paymentRef。いまの版で届いたので、そのまま）
void noteKnownConfirmations(HouseholdState s, Set<String> seen) {
  for (final p in [...s.payments, ...s.trashedPayments, for (final text in s.rowTraces.values) ?parseRowTrace(text)?.row]) {
    if (isAfterDifferences(p) && !seen.contains(paymentRef(p))) s.billDifferences.putIfAbsent(bankDrawId(p), () => knownConfirmation);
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
    _countReturned(s, back.keys.where((by) => bankRowId(by) != row));
    keepPaidAmounts(s);
    matchEstimates(s, now, touched: {...back.keys});
  }
}

/// 以前の版で、残高に戻した行を履歴から取り消してあれば、その記録も取り消す。
/// 💡 以前の版は、300 件より古い行を消す。いっぱいなら、控えにあった行（[kept]。消されていれば、もう戻してある＝history_rows.dart）のほかは、
///   取り消したとは言えない
void undoGoneReturns(HouseholdState s, DateTime now, {Iterable<BalanceEntry> kept = const []}) {
  final isFull = s.balanceHistory.length >= kRecentHistoryRows, known = {for (final e in kept) e.id};
  final entries = {for (final e in s.balanceHistory) e.id};
  for (final text in s.billDifferences.values.toList()) {
    for (final id in {...?parseDifferenceNote(text)?.returned.keys}) {
      if (!entries.contains(id) && (!isFull || known.contains(id))) undoReturned(s, now, id);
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

/// 確定 [row] の確認待ち [drawId]（出ていた額 [covers]）を処理した。[drawn]: 引いた額（引かずに「残高に入っている」と確かめただけなら null）。
/// [bills]: 処理する前の計算。💡 一部だけが済んでいた確定なら、どの処理が何円分かを書く（全額を 1 回で処理したなら、確定の印だけで分かる）
/// ⚠️ 出ていた額と違う額を打って引いたら、引いた額と、済んだと確かめた額を、別々に書く（SettledAs）
void notePaid(HouseholdState s, CardBills bills, Payment row, String drawId, {required int covers, required int? drawn}) {
  final id = bankDrawId(row), paid = bills.paymentsOf(row), record = parseRowRecord(s.rowPayments[id]), still = bills.stillSettled[id] ?? const {};
  if (paid.isNotEmpty) {
    putPayments(s, id, {for (final e in paid.entries) e.key: record?.paid[e.key] ?? e.value, drawId: drawn ?? covers}, settled: {
      // 確定が変わったあとの残りも処理した。元の確定に戻っても、前に確かめた額では数えない（この処理の分だけ、多く引いている）
      for (final MapEntry(key: by, value: c) in (record?.settled ?? const <String, SettledAs>{}).entries)
        by: still.contains(by) || paid.containsKey(c.until) ? c : (amount: c.amount, drawn: c.drawn, rows: c.rows, until: drawId),
      if (drawn != null && drawn != covers) drawId: (amount: covers, drawn: drawn, rows: bills.stateOf(row), until: null),
    });
    keepPaidAmounts(s);
  }
  final note = parseDifferenceNote(s.billDifferences[id]);
  if (note != null && drawn == null) _put(s, id, note, included: {...note.included, drawId});
}

/// カードの設定・支払い方・名前を変える・まとめる（[change]）。確定が変わったわけではないので、済んだと確かめた額（SettledAs）は、そのまま。
/// ⚠️ 2 枚をまとめると、1 つの請求に確定が増える。もう 1 通が届いたのとみなすと、打って引いた額との差を、まとめただけで聞く
T keepSettled<T>(HouseholdState s, DateTime now, T Function() change) {
  bool has(Payment p) => p.source == PaymentSource.bank && (parseRowRecord(s.rowPayments[bankDrawId(p)])?.settled.isNotEmpty ?? false);
  if (!s.payments.any(has)) return change();
  // 💡 名前を変えると ID も変わるので、明細と、記録の何番目かで見る（名前を変えても、順番は変わらない）
  Map<String, Set<int>> still(CardBills bills) => {
        for (final p in s.payments.where(has))
          p.id: {
            for (final (n, by) in parseRowRecord(s.rowPayments[bankDrawId(p)])!.settled.keys.indexed)
              if (bills.stillSettled[bankDrawId(p)]?.contains(by) ?? false) n,
          },
      };
  final before = still(HouseholdCalc(s.view(), now).bills);
  final result = change();
  final bills = HouseholdCalc(s.view(), now).bills, after = still(bills);
  for (final p in s.payments.where(has)) {
    final lost = (before[p.id] ?? const <int>{}).difference(after[p.id]!);
    if (lost.isEmpty) continue;
    final id = bankDrawId(p), r = parseRowRecord(s.rowPayments[id])!, rows = bills.stateOf(p);
    putPayments(s, id, r.paid, settled: {
      for (final (n, MapEntry(key: by, value: c)) in r.settled.entries.indexed)
        by: lost.contains(n) ? (amount: c.amount, drawn: c.drawn, rows: rows, until: c.until) : c,
    });
  }
  return result;
}

void _put(HouseholdState s, String row, DifferenceNote n, {Set<String>? included, Map<String, Map<String, int>>? returned, int? kept}) =>
    s.billDifferences[row] = differenceNoteText(
        (drawnAt: n.drawnAt, included: included ?? n.included, returned: returned ?? n.returned, kept: kept ?? n.kept, reopened: n.reopened));

// 見込みなどで処理した額 [amount]。[at]: 引いた時刻（「残高に入っている」と確かめただけ・どこまでの分か決められないなら null）
typedef _Payer = ({int amount, DateTime? at});

// 請求 [bill] の確定に、見込みで引いた額（同じ確定に入っている Amazonマスターなども）を充て直す
class _Matching {
  _Matching(this.s, this.bills, this.bill, this.arrived, this.back) {
    for (final p in bill.rows) {
      final recorded = bills.recordedOf(p), isAssumed = bills.isAssumedPaid(p);
      if (!_isTarget(s, p) || !isAssumed && !_isNoted(s, p) && !arrived.contains(p)) continue;
      final by = isAssumed || recorded.isEmpty && (_deletedDraws.isNotEmpty || bills.paymentsOf(p).keys.any(_isOffEstimate))
          ? bills.paymentsOf(p) // 一部だけ引いた請求でも、見込みの額で数えていて、引いた額と違うなら書く
          : {for (final e in recorded.entries) if (_isShared(p, e.key)) e.key: e.value, if (recorded.isNotEmpty && arrived.contains(p)) ..._drawnSince(p)};
      rows.add(p);
      was[p] = by;
      // 全部を 1 回で引いた確定には、何円分かを書いていない。⚠️ 見ないと、ほかで多く引いた分をここに充てて、多いことが見えなくなる（2027-01-01。
      // 独立レビューの乱数）
      final id = bankDrawId(p), own = s.handledDrawIds.contains(id) && !recorded.containsKey(id) ? bills.paymentsOf(p)[id] : null;
      fixed[p] = {for (final e in recorded.entries) if (!by.containsKey(e.key)) e.key: e.value, id: ?own};
    }
    // ほかの請求の見込みで引いた分も入っている確定には、この請求の分（Amazonマスターなど）も書く。
    // ⚠️ 直した支払いの分だけを書くと、もう引いた Amazonマスターの分が入っていないことになって、もう一度聞く（2027-01-01。独立レビューの乱数）
    if (_movedIn.isNotEmpty) {
      for (final p in rows.where((p) => was[p]!.isEmpty && fixed[p]!.isEmpty)) {
        was[p] = {...bills.paymentsOf(p)}..remove(bankDrawId(p));
      }
    }
    _findPayers();
  }

  final HouseholdState s;
  final CardBills bills;
  final CardBill bill;
  final List<Payment> arrived;
  final Set<Payment> back;

  final List<Payment> rows = []; // 充て直す確定
  final Map<Payment, RowPayments> was = {}; // いま充ててある額（充て直す分）
  final Map<Payment, RowPayments> fixed = {}; // 充て直さない分（その確定そのもの・定期など、どの確定の分か決まっている処理）
  final Map<String, _Payer> payers = {};

  // なくなっていた確定が戻ってきただけか。💡 何が入っているかは、なくなる前に決まっている（なくなっている間に変えても、withLostRows が、
  //   戻してから変える）。⚠️ 初めて届いた確定と同じに見ると、なくなっている間に引いた別の請求を、額が近いだけでこの確定に充てる。その処理を
  //   取り消すと、どこからも引かれない（2027-01-01）
  late final bool _isBack = rows.every(back.contains);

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

  // 戻ってきた確定 [p] の、なくなる前の記録に無い処理: なくなっている間に、見込みで引いたこの請求の分（いまは 0 円で、額はこれから決める）。
  // 入っていないと決めた処理は、0 円と書いてある（putNoPayment）ので、ここには入らない
  // ⚠️ 見ないと、一部を引いた確定を消して、残りを見込みで引いてから戻すと、その分をもう一度聞く（2027-01-01。独立レビューの乱数）
  RowPayments _drawnSince(Payment p) {
    final written = parseRowPayments(s.rowPayments[bankDrawId(p)]) ?? const <String, int>{};
    return {
      for (final b in bills.of(bill.month))
        if ((b.id == bill.id || b.coveredBy == bill.id) && bills.isHandled(b) && !written.containsKey(b.id)) b.id: 0,
    };
  }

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
      // 戻ってきた確定に書いてある額は、そのまま（⚠️ 見ないと、なくなっている間に中身を別のカードに直した・デビットに変えたとき、もう一度聞く）
      final int left = drawn - _usedBy(id, inBill: false) - _usedByLost(id);
      final stayed = min(left, bills.drawnFor(id) == null ? drawn : max(bills.paidByEstimate(id) ?? 0, _sumOf(_writtenBack(id))));
      moved[id] = left - stayed;
      payers[id] = (amount: stayed, at: entries.map((e) => e.at).reduce((a, b) => a.isBefore(b) ? a : b));
    }
    _movedIn.forEach((id, free) => payers.putIfAbsent(id, () => (amount: free + _usedBy(id), at: _entriesOf(id).first.at)));
    // もう無い確定（本人が消した）の、残りとして引いた分も、同じ請求に払った額（その確定で済ませたことにした請求の分は、上で数えた）
    // 💡 見込みの方は取り消してあれば、消した確定がどの請求のものだったかの覚え書き（rowTraces）で分かる
    final counted = {for (final id in cards) bankRowId(s.settledAt[id] ?? '')};
    final gone = {
      for (final p in rows) ...was[p]!.keys,
      if (cards.isEmpty && !_isBack) ..._deletedDraws,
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
    for (final b in _isBack ? const <CardBill>[] : bills.ofCard(bill.card, bill.month)) {
      final drawn = payers.containsKey(b.id) || b.rows.isNotEmpty || b.covered ? null : bills.drawnFor(b.id);
      if (drawn == null || !bills.isHandled(b)) continue;
      final int free = drawn - _usedBy(b.id) - _usedBy(b.id, inBill: false), left = gap();
      if (free > 0 && (left - free).abs() * 2 < left.abs()) payers[b.id] = (amount: drawn, at: _entriesOf(b.id).first.at);
    }
  }

  // ほかの請求の見込みで引いたあとで、このカードに直した支払いも、届いた確定に入っていそうか（入れると、いまの中身との差が半分より小さく
  // なる）→ その請求の処理と、入っている額。⚠️ 見ないと、A の 10,000 円を引いてから動画 3,000 円を B に直すと、A 7,000 円・B 3,000 円の確定で、
  // 3,000 円をもう一度聞く
  late final Map<String, int> _movedIn = () {
    final out = <String, int>{};
    if (!rows.any(arrived.contains) && rows.every((p) => was[p]!.isEmpty)) return out;
    final all = bill.amount - bills.of(bill.month).fold(0, (sum, b) => b.id == bill.id || b.coveredBy == bill.id ? sum + b.estimate : sum);
    bills.drawnElsewhere(bill).forEach((id, amount) {
      // この確定に、もう充てて書いてある分は数えない（⚠️ 数えると、もとの請求の確定の額が直っただけで、同じ支払いを 2 回充てて、多く引いたことに
      // なる。2027-01-01。独立レビュー）
      final written = _sumOf([for (final by in fixed.values) by[id] ?? 0]), gap = all - written;
      final free = min(amount, (bills.drawnFor(id) ?? 0) - _usedBy(id) - _usedBy(id, inBill: false)) - written;
      if (free > 0 && (gap - free).abs() * 2 < gap.abs()) out[id] = free;
    });
    return out;
  }();

  // 履歴に、引いた行の無い処理 [by]: 「残高に入っている」と確かめただけ（[amount]。無ければ見込みの額）か、履歴の古い行が消えた（充ててある額）
  _Payer _payerWithoutEntry(String by, int? amount) {
    final now = [for (final p in rows) if (!arrived.contains(p)) was[p]![by] ?? 0].fold(0, (sum, v) => sum + v);
    // 戻ってきた確定に書いてある額も見る（⚠️ 見ないと、なくなっている間に中身を別のカードに直したとき、「入っている」と確かめた分を、もう一度聞く。
    // 足すと、代わりに来ていた確定と、2 回数える）
    final before = [now, ..._writtenBack(by)].reduce(max);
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

  // なくなっていて戻ってきた確定 1 通ごとに、[by] の分として書いてある額
  List<int> _writtenBack(String by) => [for (final p in rows) if (back.contains(p) && !bills.isAssumedPaid(p)) was[p]![by] ?? 0];

  // [by] で引いた、履歴の行
  List<BalanceEntry> _entriesOf(String by) => [
        for (final e in s.balanceHistory)
          if (e.sourceKey case final key? when e.kind == BalanceEntryKind.draw && !e.recordOnly && _isEntryOf(s, by, key)) e,
      ];

  int _returnedOf(String by) => _returnedIn(s, by);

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

  // [by] のうち、いまなくなっている、ほかのカードの確定に充ててある額（そのカードに直した支払いの分）。
  // ⚠️ 見ないと、なくなっている間だけ空いているように見えて、この請求の確定に充ててしまい、戻ると 2 回数えて、残りが消える（2027-01-01。
  // 独立レビューの乱数）
  int _usedByLost(String by) => _sumOf([
        for (final t in s.rowTraces.values.map(parseRowTrace).nonNulls)
          if (t.row case final row? when row.source == PaymentSource.bank && row.cardName != bill.card && !_present.contains(bankDrawId(row)))
            parseRowPayments(s.rowPayments[bankDrawId(row)])?[by] ?? 0,
      ]);

  static int _sumOf(Iterable<int> amounts) => amounts.fold(0, (sum, v) => sum + v);
  static int _sum(RowPayments paid) => _sumOf(paid.values);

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
    // 充て直さない分は、書いてあるまま（[fixed] は、出ていた額で数えることがある。SettledAs）
    final id = bankDrawId(p), note = _noteOf(p), old = parseRowRecord(s.rowPayments[id]), settled = old?.settled ?? const <String, SettledAs>{};
    final record = {for (final e in fixed[p]!.entries) e.key: old?.paid[e.key] ?? e.value};
    paid[p]!.forEach((by, amount) => record.update(by, (v) => v + amount, ifAbsent: () => amount));
    if (payers.isEmpty) {
      // 充てる処理がもう無い（消した確定を戻した）
      final isWhole = record.length == 1 && record[id] == p.amount && settled.isEmpty; // 確定の印だけで分かる
      record.isEmpty || isWhole ? s.rowPayments.remove(id) : s.rowPayments[id] = rowPaymentsText(record, settled: settled);
      if (note.returned.isEmpty) s.billDifferences.remove(id);
      return;
    }
    // 見込みで引いた分は、この確定に入っていなければ、0 円と書く（putNoPayment と同じ）。⚠️ 書かないと、充ててあるほかの処理（消した確定の分・
    // Amazonマスター）を取り消したときに記録が無くなり、見込みで全額を引いたことになって、確定がどこからも聞かれない（2027-01-01。乱数のテスト）
    for (final by in payers.keys.where((by) => bankRowId(by) == null)) {
      record[by] ??= 0;
    }
    if (record.isEmpty) record[payers.keys.first] = 0;
    s.rowPayments[id] = rowPaymentsText(record, was: isPossiblePayments(record, amount: p.amount) ? null : _sum(record), settled: settled);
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
