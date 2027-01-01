// 💡 決まった支払い（定期・ローン・頭金・分割）を変える・消すときに、もう払った回を、もう一度引かない（docs/bill-and-debit-design.md §3）。
//   同じ 1 回の支払いでも、支払い方で「済んだ」の分かる場所が違う:
//   ・口座振替・手動払い・デビット … 確認待ちの ID（sub:・loan:・down:）か、デビットの明細・ローンの請求元の確定
//   ・カード払い … 入っている請求の印（card:）か、請求の確定
//   ⚠️ 支払い方だけを変えると、済んだ回が新しい支払い方の未処理としてもう一度出る（2026-12-24。口座振替で引いた定期を
//     カード払いにすると翌月の請求に入る・クレジットをデビットに直すと先月の分をもう一度聞く、など）
//   決まりは 2 つ:
//   ① 済んだ回が、数えた所から動くなら、その 1 回に済んだ印（handledDrawIds）を付け、どこで数えたか（settledAt。bill_link.dart）を残す。
//      印のある回は、どの支払い方・どのカードの請求にも入らない（CardBills・ForecastEngine）
//   ② まだの回が、処理済み・確定済みの請求に入るなら、別の 1 件（2 件目の請求）として聞く。混ぜると、引かれないまま見込みから消える
import '../expense/card_bills.dart';
import '../models/models.dart';
import '../pending/draw_ids.dart';
import '../rules/bill_link.dart';
import '../rules/billing_rules.dart';
import '../rules/card_type.dart';
import '../rules/date_keys.dart';
import '../rules/row_records.dart';
import 'household_calc.dart';
import 'household_state.dart';
import 'row_changes.dart' show withLostRows;
import 'settled_marks.dart';

/// [ids] の定期・ローン・分割を変える（[change] の中で変える・消す）
void changeCommitments(HouseholdState s, DateTime now, Set<String> ids, void Function() change) =>
    withLostRows(s, now, () => _changeCommitments(s, now, ids, change));

void _changeCommitments(HouseholdState s, DateTime now, Set<String> ids, void Function() change) {
  final before = PaymentUses(s, now, ids: ids), hidden = {for (final id in ids) if (_isPrepaid(s, id)) id};
  for (final MapEntry(:key, value: use) in before.byKey.entries) {
    if (use.open) {
      unmarkSettled(s, key); // 印はあっても、数えた請求の確定がなくなったもの
    } else if (s.handledDrawIds.contains(key) && !s.settledAt.containsKey(key)) {
      // デビットで処理した支払いの中身を残す（口座振替のときに処理して、あとからデビットに直したものは、まだ書いていない）
      if (before.rules.debitDueOf(key) case final due?) s.settledAt[key] = debitDueText(due);
    }
  }
  keepCounted(s, now, change);

  final after = PaymentUses(s, now, ids: ids);
  for (final MapEntry(:key, value: was) in before.byKey.entries) {
    final use = after.byKey[key], bill = was.bill;
    if (bill != null && use?.bill?.id != bill.id) linkMonthRows(s, before.calc.bills, bill.card, bill.month);
    if (was.open || use != null && !use.open && use.bill?.id == bill?.id) continue; // まだ・前と同じ所で済んでいる
    if (bill != null) pinConfirmed(s, before.calc.bills, bill);
    if (s.handledDrawIds.contains(key)) continue;
    // ⚠️ 消した支払いでも、数えた明細は残しておく。同じ額のほかの支払いのものとみなすと、そちらが引かれないまま消える
    final row = bill == null ? before.rules.debitRowOf(key) : null;
    // 確定のメールがなくなったら、まだに戻す（row_changes.dart）
    markSettled(s, key, bill?.id ?? (row == null ? before.confirmedBy[key] ?? '' : paymentRef(row)));
  }
  _noteLeft(s, before, after);
  askSeparately(s, now, before, {
    for (final e in before.byKey.entries) if (e.value.open) e.key,
    // プリペイドで払っていた（請求に出していない）支払いも、引いた請求に紛れさせない（2026-12-27。乱数のテスト）
    for (final e in after.byKey.entries)
      if (hidden.contains(e.value.id) && !before.byKey.containsKey(e.key) && !s.handledDrawIds.contains(e.key)) e.key,
  });
}

// 定期・ローン・分割 [id] は、プリペイドのカードで払っているか
bool _isPrepaid(HouseholdState s, String id) => [
      for (final x in s.subscriptions) if (x.id == id) x.method,
      for (final l in s.loans) if (l.id == id) ...[l.method, l.downPaymentMethod],
      for (final i in s.installments) if (i.id == id) i.cardName.trim(),
    ].any((card) => BillingRules.typeIn(s.cardTypes, card) == CardType.prepaid);

// まだのまま（中身の分からない）確定・分けておいた 1 件に入っていた支払いを、ほかの所に直した。またその請求に直したら、前と同じに入れる
// （enteredRef）
void _noteLeft(HouseholdState s, PaymentUses before, PaymentUses after) {
  for (final MapEntry(:key, value: was) in before.byKey.entries) {
    if (was.open && was.bill?.id != after.byKey[key]?.bill?.id) noteConfirmedPlace(s, was);
  }
}

/// 支払い [was] が、中身の分からない確定・分けておいた 1 件に入っていたなら、その請求を書いておく（enteredRef）
void noteConfirmedPlace(HouseholdState s, PaymentUse was) {
  if (was.bill case final bill? when bill.isConfirmed || bill.part > 1) putEnteredPlace(s.chargeLinks, was.charge!.ref, bill.month, bill.id);
}

/// 明細 [p] のカードを直す（[change] の中で直す）。直した明細は、直したとおりに数える（まだの利用が、処理済みの請求に紛れて消えないようにする）
void changeUsageCard(HouseholdState s, DateTime now, Payment p, void Function() change) =>
    withLostRows(s, now, () => _changeUsageCard(s, now, p, change));

void _changeUsageCard(HouseholdState s, DateTime now, Payment p, void Function() change) {
  final ref = paymentRef(p), before = PaymentUses(s, now, refs: {ref}), was = before.byKey[ref];
  final fromPrepaid = BillingRules.typeIn(s.cardTypes, p.cardName) == CardType.prepaid; // 請求に出していないので、was は null
  _keepPaidParts(s, before.calc.bills, _confirmedBills(s, before.calc.bills));
  if (was?.bill case final bill?) linkMonthRows(s, before.calc.bills, bill.card, bill.month);
  if (was != null && was.bill != null && !was.open) pinConfirmed(s, before.calc.bills, was.bill!);
  unmarkSettled(s, ref);
  change();
  _noteLeft(s, before, PaymentUses(s, now, refs: {ref}));
  if (was == null ? fromPrepaid : was.open) askSeparately(s, now, before, {ref});
}

/// 確認待ちの [id] の処理を取り消す（まだに戻す）。その請求・その確定で数えたことにしてある支払いも、まだに戻す。
/// [entry]: 引いたときの、入出金の履歴の行（ID）。印と一緒に消す。⚠️ 先に消すと、0 円で済ませた・違う額で引いた請求を、取り消す前の姿を見る
///   ところで「見込みの額を引いた」とみなして、そう書き留めてしまい、確定の 5,828 円が引かれないまま消えた（2027-01-01。独立レビューの乱数）
void reopenDraw(HouseholdState s, DateTime now, String id, {String? entry}) => withLostRows(s, now, () => _reopenDraw(s, now, id, entry));

void _reopenDraw(HouseholdState s, DateTime now, String id, String? entry) {
  final before = PaymentUses(s, now), row = isOwnPayer(id) ? _cardRowPaidBy(s, before.rules, id) : null;
  final use = before.rules.debitRowOf(id); // デビットで払った、その利用の明細（もう届いている）
  final charged = _chargedElsewhere(s, before, id);
  s.balanceHistory.removeWhere((e) => e.id == entry);
  unmarkSettled(s, id);
  if (charged != null) {
    for (final key in charged.keys) {
      markSettled(s, key, charged.at);
    }
    // 充てていたのがこの処理だけなら、確定の全部が、まだに戻る（⚠️ 書かないと、その確定の来ている請求を見込みで引いてあるとき、その分とみなして消える）
    final to = before.calc.bills.idOfRow(charged.row);
    if (!s.rowPayments.containsKey(charged.at) && s.handledDrawIds.contains(to)) putNoPayment(s, charged.at, to, const {});
    return;
  }
  // 払ったあとで支払い方を直していても、その利用で払ったことは変わらない（⚠️ いまの支払い方でも聞くと、利用と両方で引く。2026-12-26）。
  // 支払い方がそのままなら、額と日付から、また対応する（違う額で引いたのなら、別の利用）
  final rules = BillingRules(s.view());
  if (use != null && rules.debitDueOf(id)?.card != use.cardName && rules.amountOf(id) == use.amount) return markSettled(s, id, paymentRef(use));
  // 先に払ってあった分を、あとで届いたカードの確定に充てた支払い（row_changes.dart）: 充てた分だけ外す。支払いは、その確定で数える
  if (row != null) {
    final bills = HouseholdCalc(s.view(), now).bills, at = bills.idOfRow(row);
    return markSettled(s, id, isOutsideDrawn(bills, at, id) ? bankDrawId(row) : at);
  }
  // なくなっている間に払った支払いを取り消すなら、戻ってきた利用で払ったことにする（row_changes.dart）
  for (final p in s.payments) {
    if (p.source == PaymentSource.bank) continue;
    final ref = paymentRef(p), counted = parseRowTrace(s.rowTraces[ref])?.counted ?? const <String, String>{};
    if (counted.containsKey(id) && !s.settledAt.containsValue(ref)) return markSettled(s, id, ref);
  }
  // 確定がもう無ければ（本人が消した）、その確定で済ませたことにしてあった請求も
  final places = {id, ?bankRowId(id)}..removeAll(confirmedMarks(s, now).keys);
  final keys = {id, ...releaseMarks(s, places), ...releaseMovedOut(s, now, id)};
  // 見込みで引いたあとで Amazonマスターに直して、三井住友の確定に入ったことになった請求（_noteDrawnAmazon）: 直したときにまだだったのと同じに、
  // 額で決める。⚠️ 入っていることにしていて、5,700 円の確定に、まだに戻した 31,077 円が入って、引かれないまま消えた（2026-12-27）
  final bill = parseCardBillId(id), isNew = bill != null && s.chargeLinks.remove(enteredRef(id, bill.month)) != null;
  if (isNew) {
    for (final b in HouseholdCalc(s.view(), now).bills.ofCard(bill.card, bill.month)) {
      if (b.id == id && b.covered) keys.addAll([for (final c in b.contents) c.key]);
    }
  }
  askSeparately(s, now, before, keys, newlyCovered: isNew ? id : null);
}

/// 請求 [billId] で数えたと記録してあって、もうほかの所に動かした支払いが、いまの確定に入っていなさそう（CardBills.includesMoved）なら、
/// まだに戻す: 見込みを引いて、動かして、確定が届いてから、見込みを取り消した・2 通の確定の片方がなくなった。
/// ⚠️ 確定が来ているだけで「確定で数えた」とみなすと、返した分をもう誰も引かない
Set<String> releaseMovedOut(HouseholdState s, DateTime now, String billId) {
  final at = parseCardBillId(billId);
  final marks = {for (final e in s.settledAt.entries) if (e.value == billId) e.key};
  if (at == null || marks.isEmpty) return const {};
  final bills = HouseholdCalc(s.view(), now).bills;
  final bill = bills.ofCard(at.card, at.month).where((b) => b.id == billId).firstOrNull;
  if (bill == null) return const {};
  marks.removeAll({for (final c in bill.contents) c.key});
  // 動かした支払いの一部だけで、確定の額とぴったり合うなら、それだけが入っている（⚠️ 全部か、1 つも入っていないかの、どちらかに決めていて、確定の
  //   6,000 円をもう一度聞くか、入っていない 3,000 円が消えた。2026-12-27。乱数）
  final part = bills.movedInto(bill, marks) ?? (bills.includesMoved(bill) ? {...marks} : const <String>{});
  marks.removeAll(part);
  // 三井住友の確定で数えることになった、Amazonマスターの請求の分は、その確定の方に残す（⚠️ 請求の中身が全部動くと、請求ごと見えなくなる。その分が
  //   確定の「余り」に見えて、まだの 2,000 円が入って消えた。2026-12-27。乱数）
  final rows = bill.rows.isEmpty ? bills.confirmationOf(bill)?.rows ?? const <Payment>[] : const <Payment>[];
  final to = rows.where((p) => bills.settledPartOf(p) < p.amount).firstOrNull;
  if (to != null) {
    for (final key in part) {
      markSettled(s, key, bankDrawId(to));
    }
  }
  for (final key in marks) {
    unmarkSettled(s, key);
  }
  return marks;
}

/// 支払い [key] は、見込みで引いた請求 [billId] に入っていないか。確定で数えるときは、請求ではなく、その確定の 1 通（bank:）で数えたと残す。
/// ⚠️ 請求の方に残すと、引いてある請求なので、確定がなくなっても済んだままになり、まだの支払いが確認待ちから消える
bool isOutsideDrawn(CardBills bills, String billId, String key) {
  final at = parseCardBillId(billId);
  final bill = at == null ? null : bills.ofCard(at.card, at.month).where((b) => b.id == billId).firstOrNull;
  return bill != null && bills.isHandled(bill) && !bill.contents.any((c) => c.key == key);
}

Payment? _cardRowPaidBy(HouseholdState s, BillingRules rules, String id) => s.payments
    .where((p) =>
        p.source == PaymentSource.bank &&
        (parseRowPayments(s.rowPayments[bankDrawId(p)])?.containsKey(id) ?? false) &&
        rules.loanForBankBillingName(p.cardName) == null)
    .firstOrNull;

// 見込みで引いた請求 [id] を三井住友の確定に充ててあって、もうその組でない（支払い方を直した・別のカードにまとめた）とき、その確定と、充てた支払い。
// 引いたのを取り消しても、その確定には入ったまま。⚠️ 見ないと、確定の 14,000 円と、その中の 4,000 円の両方を聞く（2026-12-27。独立レビュー）
({Payment row, String at, Set<String> keys})? _chargedElsewhere(HouseholdState s, PaymentUses before, String id) {
  final place = parseCardBillId(id);
  if (place == null) return null;
  final bill = before.calc.bills.ofCard(place.card, place.month).where((b) => b.id == id).firstOrNull;
  for (final p in s.payments) {
    if (p.source != PaymentSource.bank) continue;
    final paid = parseRowPayments(s.rowPayments[bankDrawId(p)]), amount = paid?[id];
    if (amount == null || bill != null && before.calc.bills.confirmationOf(bill) != null || p.cardName == place.card && place.part == 1) continue;
    final keys = {
      for (final c in bill?.contents ?? const <BillCharge>[]) c.key,
      for (final e in s.settledAt.entries) if (e.value == id) e.key,
    };
    int sumOfKeys(Iterable<String> keys) => keys.fold(0, (sum, key) => sum + (before.rules.amountOf(key) ?? 0));
    // 確定がなくなっている間に引いた分なら、何の分かは書いてある。⚠️ 見ないと、定期 980 円の分として充てたのに、額の近い別の買い物
    //   1,000 円をこの確定で払ったことにして、取り消すと 1,000 円がどこからも引かれなかった（2027-01-01。乱数）
    final note = parseRowTrace(s.rowTraces[paymentRef(p)]);
    final noted = {if (note != null && isPaidElsewhereNote(p, note)) for (final e in note.counted.entries) if (e.value == id) e.key};
    final left = amount - sumOfKeys(noted), sum = sumOfKeys(keys);
    if (noted.isNotEmpty && left <= 0) continue;
    if (keys.isNotEmpty && (sum - left).abs() <= confirmedMargin(sum)) return (row: p, at: bankDrawId(p), keys: keys);
  }
  return null;
}

/// 支払いを数えたと記録してある請求・確定のうち、確定が来ているもの（settledAt の値。処理済みの請求・確定を除く）→ その確定の明細
Map<String, List<Payment>> confirmedMarks(HouseholdState s, DateTime now) {
  bool isPlace(String at) => parseCardBillId(at) != null || bankRowId(at) != null;
  final marks = {for (final at in s.settledAt.values) if (!s.handledDrawIds.contains(at) && isPlace(at)) at};
  if (marks.isEmpty) return const {};
  final bills = HouseholdCalc(s.view(), now).bills;
  final rows = {for (final p in s.payments) if (p.source == PaymentSource.bank) bankDrawId(p): [p]};
  return {
    for (final at in marks)
      at: ?switch (parseCardBillId(at)) {
        (:final card, :final month, :final part) => bills.confirmingRowsOf(card, month, part),
        null => rows[at],
      },
  };
}

int sumOf(Iterable<Payment> rows) => rows.fold(0, (sum, p) => sum + p.amount);

/// デビットの頃に、確認待ちで処理した支払いの明細だったもの [paid] を、カードの請求に入れない（[card] のほかの利用は、請求に入れる）
void markUsageSettled(HouseholdState s, String card, List<Payment> paid) {
  for (final p in s.payments) {
    if (p.cardName == card && s.settledAt[paymentRef(p)] == '') unmarkSettled(s, paymentRef(p));
  }
  for (final p in paid) {
    markSettled(s, paymentRef(p), '');
  }
}

// 💡 確定の額と中身がぴったり合う請求（まだ処理していない確定も）から 1 つが動くと、残りの額が合わなくなり、残りも済んでいると
//   分からなくなる。動く前に、中身の全部に、この請求で数えたことを残す（2 本続けて直すと、2 本目をもう一度引いていた。2026-12-24）。
//   三井住友の 1 通の確定には Amazonマスターの分も入っているので、その全部に残す
void pinConfirmed(HouseholdState s, CardBills bills, CardBill bill) => _pinCounted(s, bills, countedInConfirmation(bills, bill));

void _pinCounted(HouseholdState s, CardBills bills, Map<String, CardBill> counted) {
  counted.forEach((key, at) {
    final place = _countedPlace(bills, at, key);
    // 見込みで引いた請求に来た確定の全部に、何円分がその見込みの分かを書く（⚠️ 書かないと、残りのまだの分まで、見込みで引いたことになって消える。
    // 数えた 1 通だけに書いていて、もう 1 通の 3,337 円が、支払い方を変えて戻しただけで消えた。2027-01-01。独立レビューの乱数）
    for (final p in place == at.id ? const <Payment>[] : at.rows) {
      if (!s.rowPayments.containsKey(bankDrawId(p))) putNoPayment(s, bankDrawId(p), at.id, bills.paymentsOf(p));
    }
    markSettled(s, key, place);
  });
  // どの請求の確定かも残す（同じ月に 2 件あるとき、中身が動いたあとの額で決め直すと、ほかの 1 件の確定になって、そちらが消える）
  // （見込みで引いてある請求には書かない。書くと、あとから来たもう 1 通も、引いた分に入っていたことになる）
  for (final at in counted.values.toSet()) {
    if (!bills.isHandled(at)) _linkRows(s, bills, at);
  }
}

// 支払い [key] を、請求 [at] に来ている確定で数えたと書くときの場所。見込みで引いてある請求（中身は [key] ではない）なら、その確定の、まだの 1 通
// （⚠️ 引いてある請求に書くと、確定がなくなっても済んだままになる。isOutsideDrawn。見込みで引いた分の 1 通に書くと、もう 1 通の 8,000 円が、
//   引いた分に入っていたことになって消える。2026-12-27。乱数のテスト）
String _countedPlace(CardBills bills, CardBill at, String key) => !bills.isHandled(at) || at.contents.any((c) => c.key == key)
    ? at.id
    : bankDrawId(at.rows.firstWhere((p) => bills.settledPartOf(p) < p.amount, orElse: () => at.rows.first));

/// 明細・支払いを足す・消す・作り直す（[change]）。確定の額とぴったり合っていた請求が、それで合わなくなったら、合っていたうちの中身の
/// 全部に、その確定で数えたことを残す。
/// ⚠️ 残さないと、買い物が 1 件増えただけで、残りの中身が済んでいると分からなくなり、支払い方を直したときに、もう払った分をもう一度引く
///   （2026-12-26。以前は、直す・消す操作の一部だけがしていた）
T keepCounted<T>(HouseholdState s, DateTime now, T Function() change) {
  final bills = HouseholdCalc(s.view(), now).bills;
  final confirmed = _confirmedBills(s, bills), written = {...s.rowPayments.keys};
  final banks = {for (final p in s.payments) if (p.source == PaymentSource.bank) paymentRef(p)};
  _keepPaidParts(s, bills, confirmed);
  noteApart(s, bills);
  // 💡 見込みで引いてある請求も（取り消すと、確定の方で見る。そのときには、中身が増えていて、何の分だったか分からない）
  Map<String, CardBill> countedIn(CardBill b) => !bills.isHandled(b)
      ? countedInConfirmation(bills, b)
      : {if (bills.countsAll(b)) for (final c in b.contents) c.key: b, ...countedInConfirmation(bills, b)};
  final known = [
    for (final b in confirmed)
      if (countedIn(b) case final counted when counted.isNotEmpty) (bill: b, counted: counted),
  ];
  final result = change();
  // 💡 決まらないのは、見込みで引いた額が、どの確定の分か。見込みで引いた分の無い請求なら、中身が残っている確定とぴったり合うことは、もう 1 通が
  //   戻っても変わらない（⚠️ 飛ばすと、引いた確定の中身を、締め日・支払い方を変えただけで、もう一度引く。2027-01-01。独立レビュー）
  final back = _restoredBills(s, banks, [
    for (final b in confirmed)
      if (b.rows.any((p) => bills.paymentsOf(p).keys.any((by) => parseCardBillId(by) != null))) b,
  ]);
  for (final b in confirmed) {
    if (!back.contains(b.id)) continue;
    for (final p in b.rows) {
      if (!written.contains(bankDrawId(p))) s.rowPayments.remove(bankDrawId(p));
    }
  }
  if (known.every((k) => back.contains(k.bill.id))) return result;
  final after = HouseholdCalc(s.view(), now).bills;
  for (final (:bill, :counted) in known) {
    final at = after.ofCard(bill.card, bill.month).where((b) => b.id == bill.id).firstOrNull;
    if (at == null || back.contains(at.id) || after.countsAll(at)) continue;
    // 確定の方が変わった（なくなった・額が変わった）なら、何の分だったかは、もう言えない
    if (!bill.rows.every((p) => at.rows.any((r) => paymentRef(r) == paymentRef(p) && r.amount == p.amount))) continue;
    // 2 件の合計として届いたとみていたのに、もう 1 件の確定が別に届いた（戻った）なら、合っていたのは、たまたま
    final own = bills.ofCard(bill.card, bill.month), ownAfter = after.ofCard(bill.card, bill.month);
    if (bills.isPaidTogether(own) && bill.amount != bill.estimate && _rowsOf(ownAfter) > _rowsOf(own)) continue;
    _pinCounted(s, bills, counted);
  }
  return result;
}

// [confirmed]（変える前に、確定 [banks] の来ていた請求）のうち、なくなっていた確定が戻って、なくなる前と同じ確定がそろった請求の ID。
// 💡 どの処理が何円分か・何がどの確定に入っているかは、そろっていたときに決まっている。⚠️ そろっていない間の姿（9,000 円の確定がなくなっている間は、
//   残った 1,500 円の確定が、引いた 1,500 円の分に見える）を、戻る前に書き留めると、引いた 1,500 円が 2 通の両方に入って、残りが消える
//   （2027-01-01。乱数のテスト）
Set<String> _restoredBills(HouseholdState s, Set<String> banks, List<CardBill> confirmed) {
  if (s.rowTraces.isEmpty || confirmed.isEmpty) return const {};
  final back = <String, int>{}, totals = <String, Set<int>>{}; // 請求 → 戻ってきた確定の額・なくなったときの、その請求の確定の合計
  for (final p in s.payments) {
    final ref = paymentRef(p), t = p.source != PaymentSource.bank || banks.contains(ref) ? null : parseRowTrace(s.rowTraces[ref] ?? '');
    if (t == null || t.row?.amount != p.amount) continue;
    back.update(t.bill, (sum) => sum + p.amount, ifAbsent: () => p.amount);
    (totals[t.bill] ??= {}).add(t.total);
  }
  return {for (final b in confirmed) if (back[b.id] case final amount? when totals[b.id]!.contains(b.amount + amount)) b.id};
}

int _rowsOf(Iterable<CardBill> bills) => bills.fold(0, (n, b) => n + b.rows.length);

// 確定の来ている請求。見込みも確認待ちも、1 年より前にはさかのぼらない
List<CardBill> _confirmedBills(HouseholdState s, CardBills bills) {
  final oldest = DateTime(bills.now.year, bills.now.month - 13);
  final months = {for (final p in s.payments) if (p.source == PaymentSource.bank && !p.infoOnly) bills.billing.billMonthOf(p).month}
    ..removeWhere((m) => m.isBefore(oldest));
  return [for (final m in months) for (final b in bills.of(m)) if (b.rows.isNotEmpty) b];
}

// 確定 1 通のうち、もう済ませた額を残す（請求 [confirmed] の中身を変える前に呼ぶ）。⚠️ 残さないと、三井住友の分だけ引いてある確定の
//   残り（Amazonマスターの分）が、中身が変わっただけで済んだことになって消えるか、引いた分をもう一度引く（2026-12-26）
//   💡 なくなっている確定で数えた支払いが混ざっている間は、残さない（その確定が戻れば、混ざる前の形に戻る。混ざった形で残すと、
//     もう済んでいる確定の一部を、もう一度聞く）
void _keepPaidParts(HouseholdState s, CardBills bills, List<CardBill> confirmed) {
  final lost = <String, String>{}; // 支払い → それを数えていた、なくなっている確定の請求
  for (final value in s.rowTraces.values) {
    final t = parseRowTrace(value);
    if (t?.row?.source == PaymentSource.bank) t!.counted.forEach((key, _) => lost[key] = t.bill);
  }
  bool isMixed(CardBill bill) {
    final shared = bills.sharing(bill), ids = {for (final b in shared) b.id};
    return shared.any((b) => b.contents.any((c) => lost.containsKey(c.key) && !ids.contains(lost[c.key])));
  }

  for (final b in confirmed) {
    if (lost.isNotEmpty && isMixed(b)) continue;
    for (final p in b.rows) {
      keepRowPayments(s, bills, p, b.id);
    }
  }
}

/// 請求 [bill] と同じ確定で数えている、まだの支払い（BillCharge.key → 確定のある請求）。額が合わなければ、分からないので空。
/// 💡 三井住友の分だけを見込みで引いてあっても、確定の残りは Amazonマスターの分。⚠️ 引いてある請求に来た確定は見ないでいて、
///   Amazonマスターの支払い方を直すと、確定の残り 4,000 円と、Amazonマスターの 4,000 円の両方を聞いた（2026-12-27。独立レビュー）
Map<String, CardBill> countedInConfirmation(CardBills bills, CardBill bill) {
  final out = <String, CardBill>{};
  if (!bills.countsAll(bill)) return out;
  for (final b in bills.sharing(bill)) {
    final at = bills.isHandled(b) || !bills.countsAll(b) ? null : bills.confirmationOf(b);
    if (at == null || bills.isHandled(at) && at.id == b.id) continue;
    for (final c in b.contents) {
      if (!bills.isEntered(b, c)) out[c.key] = at;
    }
  }
  return out;
}

/// [card] の [month] に来ている確定に、いまどの請求のものとしているかを書く。
/// 💡 どの請求の確定かは、額で決めている。請求や確定が増える・なくなる前に書かないと、額の近いほかの請求の確定になる（払った確定が、
///   新しく分けた 1 件のものになって、そちらを聞かなくなり、もう払った請求をもう一度聞く。2026-12-26）
void linkMonthRows(HouseholdState s, CardBills bills, String card, DateTime month) {
  for (final b in bills.ofCard(card, month)) {
    _linkRows(s, bills, b);
  }
}

/// どの請求のものか決まった確定に、それを書く（同じ月に 2 件以上ある請求だけ）: もう済んだもの（引いた・見込みの方で引いた）・2 件目以降の
/// ものと分かったもの・額が中身とぴったり合うもの。決まらないもの（1 件目としてあるだけのもの）は、次の確定が届いたら見直す。
/// 確定が届いた・引いたときに呼ぶ。あとで中身が変わる（支払い方・金額を直す・買い物を足す）と、ほかの 1 件の確定とみなされて、もう引いた
/// 分・確定の来ている分をもう一度聞く
/// [fresh]: いま届いた確定
void linkPlacedRows(HouseholdState s, DateTime now, {Iterable<Payment> fresh = const []}) {
  final bills = HouseholdCalc(s.view(), now).bills;
  // ほかの確定に入っていないので別に聞いていた Amazonマスターの請求は、いま届いた確定にも入りきらないなら、入っていない（⚠️ 見ないと、
  //   もう 1 枚の三井住友の確定 10,000 円が届いただけで、別に聞いていた 7,000 円が消える。2026-12-27。独立レビュー）
  final asked = {
    for (final key in s.chargeLinks.keys)
      if (rowOfApart(key) case final ref?) ...apartFrom(s.chargeLinks, ref),
  };
  noteApart(s, bills, split: {
    if (asked.isNotEmpty)
      for (final p in fresh)
        for (final bill in bills.ofCard(p.cardName, bills.billing.billMonthOf(p).month))
          if (bill.rows.any((r) => r.id == p.id))
            for (final id in bills.overIn(bill))
              if (asked.contains(id) && bills.of(bill.month).any((b) => b.id == id && b.coveredBy == bill.id)) id: true,
  });
  if (!placedLinks(s.chargeLinks).any((v) => (parseBillLink(v)?.part ?? 1) > 1)) return;
  for (final p in s.payments) {
    if (p.source != PaymentSource.bank || s.chargeLinks.containsKey(paymentRef(p))) continue;
    final month = bills.ofCard(p.cardName, bills.billing.billMonthOf(p).month);
    if (month.length < 2) continue;
    final bill = month.where((b) => b.rows.any((r) => r.id == p.id)).firstOrNull;
    if (bill == null || bill.part == 1 && bills.paymentsOf(p).isEmpty && !bills.isExplained(bill)) continue;
    _linkRows(s, bills, bill);
  }
}

/// 三井住友の確定に入っていない Amazonマスターの請求を書いておく（apartRef）: 額から入っていないと言えるもの（CardBills.apartOf）と、
/// 別の 1 件に分けたもの [split]（請求の ID → 入っていないと決めたか。引いた請求・新しく確定に入ったことになった請求と分けただけなら false で、
/// いま入っていないことになっているときだけ書く。⚠️ 書かないと、別に聞いていた家賃 4,500 円が、ほかの支払いを直しただけで確定に紛れて消える。
/// 2026-12-27。手計算）。中身を変える前と、分けた・確定が届いたあとに呼ぶ。[lost]: いまはなくなっている確定
void noteApart(HouseholdState s, CardBills bills, {Map<String, bool> split = const {}, Iterable<Payment> lost = const []}) {
  final rules = bills.billing, oldest = DateTime(bills.now.year, bills.now.month - 13);
  final rows = [for (final p in s.payments.followedBy(lost)) if (p.source == PaymentSource.bank && !p.infoOnly && rules.typeOf(p.cardName) == CardType.smbc) p];
  bool isIn(String id, String card, DateTime month) => bills.ofCard(card, month).any((b) => b.id == id && b.covered);
  final amazon = {
    for (final MapEntry(key: id, value: isSure) in split.entries)
      if (parseCardBillId(id) case final at? when rules.typeOf(at.card) == CardType.amazon && (isSure || !isIn(id, at.card, at.month))) id: at.month,
  };
  for (final p in rows) {
    final month = rules.billMonthOf(p).month;
    if (month.isBefore(oldest)) continue; // 見込みも確認待ちも、1 年より前にはさかのぼらない
    final smbc = bills.ofCard(p.cardName, month).where((b) => b.rows.any((r) => r.id == p.id)).firstOrNull;
    final apart = {
      for (final e in amazon.entries) if (e.value == month) e.key,
      if (smbc != null) ...bills.apartOf(smbc),
    };
    apart.removeWhere((id) => id.contains('\n')); // 改行で区切るので、書けない（putEnteredPlace と同じ）
    if (apart.isEmpty) continue;
    s.chargeLinks[apartRef(paymentRef(p))] = {...apartFrom(s.chargeLinks, paymentRef(p)), ...apart}.join('\n');
  }
}

/// 請求 [ids] について、「確定に入っていない」と書いたもの（noteApart）を消す
void dropApart(HouseholdState s, Set<String> ids) {
  for (final key in [...s.chargeLinks.keys.where((key) => rowOfApart(key) != null)]) {
    final left = s.chargeLinks[key]!.split('\n').where((id) => !ids.contains(id));
    left.isEmpty ? s.chargeLinks.remove(key) : s.chargeLinks[key] = left.join('\n');
  }
}

/// 明細を戻して・変えて・なくす間（withLostRows）、来ている確定の行き先を、いまのまま動かさない。戻り値: 終わったら呼ぶ（その月の請求が
/// 前と同じなら、まだ決まっていなかった行き先は、書かないでおく）。
/// ⚠️ 戻した明細で額が変わると、来ている確定が、ほかの 1 件のものと見直されて、そのまま書き留められる（2026-12-26）
void Function() holdPlacedRows(HouseholdState s, DateTime now) {
  final held = <String, ({String link, String month})>{};
  String monthOf(CardBills bills, Payment p) => [
        for (final b in bills.ofCard(p.cardName, bills.billing.billMonthOf(p).month))
          '${b.id} ${[for (final r in b.rows) r.id]} ${[for (final c in b.contents) '${c.key}=${c.amount}']}',
      ].join('\n');
  if (placedLinks(s.chargeLinks).any((v) => (parseBillLink(v)?.part ?? 1) > 1)) {
    final bills = HouseholdCalc(s.view(), now).bills;
    for (final p in s.payments) {
      final ref = paymentRef(p);
      if (p.source != PaymentSource.bank || s.chargeLinks.containsKey(ref)) continue;
      final month = bills.ofCard(p.cardName, bills.billing.billMonthOf(p).month);
      if (month.length < 2 || month.any((b) => b.part > 1 && b.covered)) continue;
      final bill = month.where((b) => b.rows.any((r) => r.id == p.id)).firstOrNull;
      if (bill == null) continue;
      held[ref] = (link: billLinkText((card: bill.card, month: bill.month, part: bill.part, date: null)), month: monthOf(bills, p));
    }
    held.forEach((ref, at) => s.chargeLinks[ref] = at.link);
  }
  return () {
    final rows = [
      for (final p in s.payments)
        if (held[paymentRef(p)]?.link case final link? when s.chargeLinks[paymentRef(p)] == link) p, // 名前を変えたもの・消したものは、書いたまま
    ];
    if (rows.isEmpty) return;
    for (final p in rows) {
      s.chargeLinks.remove(paymentRef(p));
    }
    final bills = HouseholdCalc(s.view(), now).bills;
    for (final p in rows) {
      final at = held[paymentRef(p)]!;
      if (monthOf(bills, p) != at.month) s.chargeLinks[paymentRef(p)] = at.link;
    }
  };
}

// もう来ている確定の行に、請求 [bill] のものだと書く（書いてあれば、そのまま。2 件の合計として届いた確定なら、額で決めたままにする）
void _linkRows(HouseholdState s, CardBills bills, CardBill bill) {
  if (bills.ofCard(bill.card, bill.month).any((b) => b.part > 1 && b.covered)) return;
  for (final p in bill.rows) {
    keepRowPayments(s, bills, p, bill.id);
    s.chargeLinks.putIfAbsent(paymentRef(p), () => billLinkText((card: bill.card, month: bill.month, part: bill.part, date: null)));
  }
}

/// 確定 [row] を済ませた処理と額を、いまの形で残す（[billId] の請求だけで、全額を済ませているなら、要らない）。
/// ⚠️ 一部だけ（三井住友の分だけ引いてあり、Amazonマスターの分はまだ）なら、必ず残す。どの請求のものか書くと、全額済みになって、残りが消える
/// 💡 見込みで処理した分（Amazonマスターの分など）は、請求の中身から決めている。中身が動く・確定がどの請求のものか書くと、
///   決められなくなり、もう引いた分まで、もう一度引く（2026-12-26。R7）
void keepRowPayments(HouseholdState s, CardBills bills, Payment row, String billId) {
  final id = bankDrawId(row), paid = bills.paymentsOf(row);
  // 見込みで引いた請求だけで全額済みとみた。⚠️ まだの Amazonマスターの分があれば、残す（中身が減ると、それも入った確定に見えて、引いた分まで
  //   もう一度聞く。2026-12-27。「直して戻す」のテスト）
  bool isAlone() => !bills.of(bills.billing.billMonthOf(row).month).any((b) => b.coveredBy == billId && b.estimate > 0 && !bills.isHandled(b));
  final isWhole = paid.keys.every((by) => by == billId || by == id) && bills.settledPartOf(row) == row.amount && (!paid.containsKey(billId) || isAlone());
  if (s.rowPayments.containsKey(id) || paid.isEmpty || isWhole) return;
  s.rowPayments[id] = rowPaymentsText(paid);
}

/// カード [cards] の設定・名前を変える前に: 確定の額と中身がぴったり合う請求の、中身の全部に、その確定で数えたことを残す。
/// 💡 2 枚をまとめて確定が 2 通になる・三井住友と Amazonマスターの組でなくなると、額からは、済んでいると分からなくなる
void pinConfirmedBills(HouseholdState s, DateTime now, Set<String> cards) {
  final bills = HouseholdCalc(s.view(), now).bills;
  for (var i = -13; i <= 3; i++) {
    for (final b in bills.of(DateTime(now.year, now.month + i))) {
      // 同じ確定に入っている、ほかのカードの請求も（三井住友の確定が、全部 Amazonマスターの分のときなど）
      if (!bills.sharing(b).any((o) => cards.contains(o.card))) continue;
      for (final p in b.rows) {
        keepRowPayments(s, bills, p, b.id); // 見込みで処理した分も（名前・設定が変わると、中身からは決められなくなる）
      }
      pinConfirmed(s, bills, b);
    }
  }
}

// ② まだの [keys] が、処理済み・確定済みの請求に新しく入っていたら、別の 1 件にする。
//   ⚠️ 処理した請求は、引いた額が入れた中身とぴったり合うなら、もともと入っていた支払い（カードの間違いを直した）なので、そのまま入れる。
//     確定が来ているだけの請求は、確定の額が何の分か分かっているとき（入っていないと言えるとき）だけ分ける。
//     その確定がいまなくなっていても同じ（分けておかないと、戻ってきたときに、入っているとみなして消える）
//   [newlyCovered]: 三井住友の確定に、新しく入ったことになった請求の ID
void askSeparately(HouseholdState s, DateTime now, PaymentUses before, Set<String> keys, {String? newlyCovered}) {
  if (keys.isEmpty) return;
  final after = PaymentUses(s, now, keys: keys), bills = after.calc.bills;
  final entered = <String, List<BillCharge>>{}, byId = <String, CardBill>{}, apart = <String, bool>{};
  // なくなっている確定のうち、何の分か分かっていたもの
  final lost = {
    for (final MapEntry(key: ref, :value) in s.rowTraces.entries)
      if (parseRowTrace(value) case final t? when t.row?.source == PaymentSource.bank && t.counted.isNotEmpty) ref: t,
  };
  bool isLostFor(CardBill bill, String key) {
    final ids = {for (final b in bills.sharing(bill)) b.id}, its = lost.values.where((t) => ids.contains(t.bill));
    return its.isNotEmpty && !its.any((t) => t.counted.containsKey(key)); // 2 通なくなっていれば、どちらにも入っていないものだけ
  }

  // 同じ月に 2 件あるうちの、別の 1 件に入れてあったなら、そこへ戻す（来ている確定とは別にしておいた、まだの 1 件も）
  bool isPutBack(CardBill bill, BillCharge c) {
    final at = enteredPlaceOf(s.chargeLinks, c.ref, bill.month, bill.card);
    if (at == null || at.part == bill.part || at.month != bill.month) return false;
    final to = bills.ofCard(bill.card, bill.month).where((b) => b.part == at.part).firstOrNull;
    if (s.handledDrawIds.contains(cardBillId(at.card, at.month, at.part))) return false;
    if (to == null || !to.isConfirmed) {
      if (at.part == 1 || !bill.isConfirmed && !bills.isHandled(bill)) return false;
    } else if (!to.covered && bills.isAccounted(to.card, to.month, to.part) && bills.excludesOver(to, c.amount, const {})) {
      return false;
    }
    // ⚠️ どの請求の確定かも、分けたときと同じに書く（設定を変えると、書いてあったものは消える。書かないと、額の近い 2 件目の確定とみなして、
    //   もう引いた 1 件目をもう一度聞く。2026-12-27。独立レビュー）
    linkMonthRows(s, before.calc.bills, bill.card, bill.month);
    s.chargeLinks[c.ref] = billLinkText(at);
    _linkRows(s, bills, bill);
    if (to == null || !to.isConfirmed) apart[cardBillId(at.card, at.month, at.part)] = true;
    return true;
  }

  // 前は請求の無かったカード（デビット・プリペイド）か。⚠️ 変える前の請求には、デビットの利用が見えないので、比べられない（26,500 円の確定
  //   〔中身 23,000 円〕に、まだの家賃 24,000 円が入ったことになって、引かれないまま消えた。2026-12-27。独立レビュー）
  bool hadNoBill(CardBill bill) => !BillingRules.typeIn(before.cardTypes, bill.card).hasBill;

  for (final MapEntry(:key, value: use) in after.byKey.entries) {
    final bill = use.bill, was = before.byKey[key]?.bill;
    if (bill != null && was?.id != bill.id && isPutBack(bill, use.charge!)) continue;
    if (bill == null || !bills.isHandled(bill) && !bill.isConfirmed && !isLostFor(bill, key)) continue;
    // 前と同じ請求なら、そのまま（三井住友の確定に、新しく入ったことになった Amazonマスターの請求だけは見る）
    if (was?.id == bill.id && bill.id != newlyCovered && (!bill.covered || was!.covered || bills.isHandled(bill))) continue;
    byId[bill.id] = bill;
    (entered[bill.id] ??= []).add(use.charge!);
  }
  for (final MapEntry(key: id, value: list) in entered.entries) {
    final bill = byId[id]!;
    // 前にもこの確定に入れてあった（三井住友の確定の来た月の Amazonマスターの分は、額によらず入っているとみなす。docs §4）
    final again = [
      for (final c in list)
        if (enteredPlaceOf(s.chargeLinks, c.ref, bill.month, bill.card) case final at? when cardBillId(at.card, at.month, at.part) == id) c,
    ];
    if (again.isNotEmpty && !bills.isHandled(bill) &&
        (bill.covered || !before.calc.bills.isAccounted(bill.card, bill.month, bill.part) || bills.fitsIn(bill, again))) {
      list.removeWhere(again.contains);
      if (list.isEmpty) continue;
    }
    if (bills.isHandled(bill)) {
      if (_wasPaidIn(s, bill)) continue;
    } else if (bill.isConfirmed) {
      final was = before.calc.bills;
      final same = was.ofCard(bill.card, bill.month).where((b) => b.part == bill.part).firstOrNull;
      // 新しく三井住友の確定に入ったことになった Amazonマスターの請求は、いまの三井住友の請求で見る
      final isNew = hadNoBill(bill) || bill.covered && same != null && (!same.isConfirmed || id == newlyCovered), isIn = {for (final c in list) c.key};
      final added = list.fold(0, (sum, c) => sum + c.amount);
      // ⚠️ 前の中身からも除く（Amazonマスターから三井住友へ移した支払いは、前も同じ確定に入っている。2 回数えると、入りきらないように見える）
      final isOut = isNew || same == null ? bills.excludes(bill, added, entering: {...isIn, ...before.debits}) : was.excludes(same, added, entering: isIn);
      if (!(isNew ? bills : was).isAccounted(bill.card, bill.month, bill.part) && !isOut) {
        for (final c in list) {
          putEnteredPlace(s.chargeLinks, c.ref, bill.month, bill.id); // 入っているかもしれないので、聞かない（またほかの所へ直したら、まだのまま）
        }
        continue;
      }
      // 確定の額が、入ってきた支払いも合わせてぴったりになった（別のカードに直して、戻した）なら、その確定に入っている
      // （⚠️ 引いたのを取り消した Amazonマスターの分も。別の 1 件に分けると、確定の残り 4,000 円が、引かれないまま消える。2026-12-27）
      if (bills.isExplained(bill) && (isNew || same == null || !was.isExplained(same))) continue;
      // 三井住友の確定に入っていない Amazonマスターの分は、額だけでは決まらないことがある。確定で数えた支払いの方を記録しておく
      if (bill.rows.isEmpty) was.sharing(bill).forEach((b) => pinConfirmed(s, was, b));
    }
    linkMonthRows(s, before.calc.bills, bill.card, bill.month);
    // なくなっている確定にも、あるときと同じに書く（2 件になる前の形で見る）
    final gone = [for (final t in lost.values) if (t.bill == id) t.row!];
    if (gone.isNotEmpty) {
      final with0 = s.copy()..payments.addAll(gone);
      for (final c in list) {
        markSettled(with0, c.key, '');
      }
      final was = HouseholdCalc(with0.view(), now).bills;
      was.ofCard(bill.card, bill.month).where((b) => b.id == id).forEach((b) => _linkRows(s, was, b));
    }
    final month = bills.ofCard(bill.card, bill.month);
    var part = 2;
    bool isTaken(String id) =>
        s.handledDrawIds.contains(id) || month.any((b) => b.id == id && b.isConfirmed) || lost.values.any((t) => t.bill == id);
    while (isTaken(cardBillId(bill.card, bill.month, part))) {
      part++;
    }
    for (final c in list) {
      s.chargeLinks[c.ref] = billLinkText((card: bill.card, month: bill.month, part: part, date: null));
    }
    _linkRows(s, bills, bill);
    // 引いた請求とは別にしただけのもの（来ている確定に入っているかは、まだ見ていない）は、額で決める
    apart[cardBillId(bill.card, bill.month, part)] = !bills.isHandled(bill);
  }
  noteApart(s, HouseholdCalc(s.view(), now).bills, split: apart, lost: [for (final t in lost.values) t.row!]);
}

// 引いた額が、いまの中身（移ってきた回も入れて）とぴったり合うか。
//   ⚠️ 近いだけでは入れない（ほかの支払いをあとから別のカードに移した請求では、近くても根拠にならない）
bool _wasPaidIn(HouseholdState s, CardBill bill) => s.balanceHistory
    .any((e) => e.kind == BalanceEntryKind.draw && !e.recordOnly && e.sourceKey == bill.id && e.amount == bill.estimate);

/// 支払いの 1 回。[id]: 定期・ローン・分割・明細の ID。[bill]・[charge]: 入っている請求（口座から払うなら null）。
/// [open]: このままだと（もう一度）引かれる
typedef PaymentUse = ({String id, CardBill? bill, BillCharge? charge, bool open});

/// 支払いの 1 回ずつ（予想・確認待ちがさかのぼる 1 年と、処理済みの印のある月）。
/// キーは支払い方によらない: 定期は利用月・ローンは返済の月（確認待ちの ID と同じ形）、分割は何回目か、利用は明細（bill_link.dart）。
/// 印のある回（ほかの所で済んだもの）は、カードの請求には出てこない。
class PaymentUses {
  /// [ids]・[refs]・[keys] で絞る（どれも無ければ全部）
  PaymentUses(HouseholdState s, DateTime now, {this.ids, this.refs, this.keys})
      : calc = HouseholdCalc(s.view(), now),
        cardTypes = {...s.cardTypes} {
    for (final p in s.payments) {
      if (rules.isDebitUse(p) && !rules.isCountedInBill(p) && !rules.isHandledAsDue(p)) debits.add(paymentRef(p));
    }
    final months = {
      for (var i = -13; i <= 3; i++) DateTime(now.year, now.month + i),
      for (final id in [...s.handledDrawIds, ...?keys])
        if (id.startsWith('sub:') || id.startsWith('loan:'))
          if (ids?.contains(id.substring(id.indexOf(':') + 1, id.lastIndexOf(':'))) ?? true)
            if (parseMonthKey(id.substring(id.lastIndexOf(':') + 1)) case final m?) ...[m, DateTime(m.year, m.month + 1)],
      for (final id in [...s.handledDrawIds, ...s.settledAt.values])
        if (parseCardBillId(id) case final bill?) bill.month,
    };
    for (final m in months) {
      for (final b in calc.bills.of(m)) {
        for (final c in b.contents) {
          final id = c.kind == ChargeKind.usage ? c.ref : _ownerOf(c);
          if (!_wants(c.key, id)) continue;
          final marked = s.handledDrawIds.contains(c.key) && b.isConfirmed; // この請求の確定で数えた
          final open = calc.bills.isEntered(b, c) || !calc.bills.isPaid(b) && !calc.bills.counts(b, c.amount);
          byKey[c.key] = (id: id, bill: b, charge: c, open: !marked && open);
        }
      }
      _addFromAccount(m);
    }
  }

  final Set<String>? ids, refs, keys;
  final HouseholdCalc calc;
  final Map<String, PaymentUse> byKey = {};
  final Map<String, String> confirmedBy = {}; // ローンの請求元の確定で払っているもの → その確定（bankDrawId）

  // 作ったときの、カードの支払い方の設定（⚠️ rules は、変えたあとの設定を見る。渡されるデータは、変えると中身も変わる）
  final Map<String, CardType> cardTypes;
  final Set<String> debits = {}; // 使った日に、残高から引いたデビットの利用

  BillingRules get rules => calc.billing;

  bool _wants(String key, String id) =>
      ids == null && refs == null && keys == null ||
      (ids?.contains(id) ?? false) ||
      (refs?.contains(id) ?? false) ||
      (keys?.contains(key) ?? false);

  static String _ownerOf(BillCharge c) =>
      c.ref.substring(c.ref.indexOf(':') + 1, c.kind == ChargeKind.downPayment ? c.ref.length : c.ref.lastIndexOf(':'));

  void _addFromAccount(DateTime month) {
    final useMonth = DateTime(month.year, month.month - 1);
    void add(String key, String id, {Payment? row}) {
      if (!_wants(key, id)) return;
      if (row != null) confirmedBy[key] = bankDrawId(row);
      byKey[key] = (id: id, bill: null, charge: null, open: row == null && !calc.data.handledDrawIds.contains(key) && !rules.isSpentByDebit(key));
    }

    bool fromAccount(String method) => method.isEmpty || method == kManualPayMethod || rules.isDebitCard(method);
    for (final x in calc.data.subscriptions) {
      if (x.isUsedIn(month) && fromAccount(x.method)) add(subDrawId(x.id, month), x.id);
    }
    for (final l in calc.data.loans) {
      final down = l.downPaymentDate;
      if (l.countIn(useMonth) > 0 && fromAccount(l.method)) {
        add(loanDrawId(l.id, month), l.id, row: rules.loanBankBills(l, month).firstOrNull);
      }
      if (l.hasDownPayment && down != null && down.year == month.year && down.month == month.month && fromAccount(l.downPaymentMethod)) {
        add(downPaymentDrawId(l.id), l.id, row: rules.loanBankBills(l, month).where((p) => rules.isDownPaymentBill(p, l)).firstOrNull);
      }
    }
  }
}
