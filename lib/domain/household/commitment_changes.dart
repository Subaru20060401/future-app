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
  final before = PaymentUses(s, now, ids: ids);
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
  askSeparately(s, now, before, {for (final e in before.byKey.entries) if (e.value.open) e.key});
}

/// 明細 [p] のカードを直す（[change] の中で直す）。直した明細は、直したとおりに数える（まだの利用が、処理済みの請求に紛れて消えないようにする）
void changeUsageCard(HouseholdState s, DateTime now, Payment p, void Function() change) =>
    withLostRows(s, now, () => _changeUsageCard(s, now, p, change));

void _changeUsageCard(HouseholdState s, DateTime now, Payment p, void Function() change) {
  final ref = paymentRef(p), before = PaymentUses(s, now, refs: {ref}), was = before.byKey[ref];
  _keepPaidParts(s, before.calc.bills, _confirmedBills(s, before.calc.bills));
  if (was?.bill case final bill?) linkMonthRows(s, before.calc.bills, bill.card, bill.month);
  if (was != null && was.bill != null && !was.open) pinConfirmed(s, before.calc.bills, was.bill!);
  unmarkSettled(s, ref);
  change();
  if (was != null && was.open) askSeparately(s, now, before, {ref});
}

/// 確認待ちの [id] の処理を取り消す（まだに戻す）。その請求・その確定で数えたことにしてある支払いも、まだに戻す
void reopenDraw(HouseholdState s, DateTime now, String id) => withLostRows(s, now, () => _reopenDraw(s, now, id));

void _reopenDraw(HouseholdState s, DateTime now, String id) {
  final before = PaymentUses(s, now), row = isOwnPayer(id) ? _cardRowPaidBy(s, before.rules, id) : null;
  final use = before.rules.debitRowOf(id); // デビットで払った、その利用の明細（もう届いている）
  unmarkSettled(s, id);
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
  askSeparately(s, now, before, {id, ...releaseMarks(s, places), ...releaseMovedOut(s, now, id)});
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
  if (bill == null || bills.includesMoved(bill)) return const {};
  marks.removeAll({for (final c in bill.contents) c.key});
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
  counted.forEach((key, at) => markSettled(s, key, at.id));
  // どの請求の確定かも残す（同じ月に 2 件あるとき、中身が動いたあとの額で決め直すと、ほかの 1 件の確定になって、そちらが消える）
  // （見込みで引いてある請求には書かない。書くと、あとから来たもう 1 通も、引いた分に入っていたことになる）
  for (final at in counted.values.toSet()) {
    if (!bills.isHandled(at)) _linkRows(s, bills, at);
  }
}

/// 明細・支払いを足す・消す・作り直す（[change]）。確定の額とぴったり合っていた請求が、それで合わなくなったら、合っていたうちの中身の
/// 全部に、その確定で数えたことを残す。
/// ⚠️ 残さないと、買い物が 1 件増えただけで、残りの中身が済んでいると分からなくなり、支払い方を直したときに、もう払った分をもう一度引く
///   （2026-12-26。以前は、直す・消す操作の一部だけがしていた）
T keepCounted<T>(HouseholdState s, DateTime now, T Function() change) {
  final bills = HouseholdCalc(s.view(), now).bills;
  final confirmed = _confirmedBills(s, bills);
  _keepPaidParts(s, bills, confirmed);
  // 💡 見込みで引いてある請求も（取り消すと、確定の方で見る。そのときには、中身が増えていて、何の分だったか分からない）
  Map<String, CardBill> countedIn(CardBill b) => !bills.isHandled(b)
      ? countedInConfirmation(bills, b)
      : {if (bills.isExplained(b)) for (final c in b.contents) c.key: b};
  final known = [
    for (final b in confirmed)
      if (countedIn(b) case final counted when counted.isNotEmpty) (bill: b, counted: counted),
  ];
  final result = change();
  if (known.isEmpty) return result;
  final after = HouseholdCalc(s.view(), now).bills;
  for (final (:bill, :counted) in known) {
    final at = after.ofCard(bill.card, bill.month).where((b) => b.id == bill.id).firstOrNull;
    if (at == null || after.isExplained(at)) continue;
    // 確定の方が変わった（なくなった・額が変わった）なら、何の分だったかは、もう言えない
    if (!bill.rows.every((p) => at.rows.any((r) => paymentRef(r) == paymentRef(p) && r.amount == p.amount))) continue;
    _pinCounted(s, bills, counted);
  }
  return result;
}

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

/// 請求 [bill] と同じ確定で数えている支払い（BillCharge.key → 確定のある請求）。額がぴったり合わなければ、分からないので空
Map<String, CardBill> countedInConfirmation(CardBills bills, CardBill bill) {
  final out = <String, CardBill>{};
  if (!bills.isExplained(bill)) return out;
  for (final b in bills.sharing(bill)) {
    final at = bills.isHandled(b) || !bills.isExplained(b) ? null : bills.confirmationOf(b);
    if (at == null || bills.isHandled(at)) continue;
    for (final c in b.contents) {
      out[c.key] = at;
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
void linkPlacedRows(HouseholdState s, DateTime now) {
  if (!s.chargeLinks.values.any((v) => (parseBillLink(v)?.part ?? 1) > 1)) return;
  final bills = HouseholdCalc(s.view(), now).bills;
  for (final p in s.payments) {
    if (p.source != PaymentSource.bank || s.chargeLinks.containsKey(paymentRef(p))) continue;
    final month = bills.ofCard(p.cardName, bills.billing.billMonthOf(p).month);
    if (month.length < 2) continue;
    final bill = month.where((b) => b.rows.any((r) => r.id == p.id)).firstOrNull;
    if (bill == null || bill.part == 1 && bills.paymentsOf(p).isEmpty && !bills.isExplained(bill)) continue;
    _linkRows(s, bills, bill);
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
  if (s.chargeLinks.values.any((v) => (parseBillLink(v)?.part ?? 1) > 1)) {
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
  final isWhole = paid.keys.every((by) => by == billId || by == id) && bills.settledPartOf(row) == row.amount;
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
void askSeparately(HouseholdState s, DateTime now, PaymentUses before, Set<String> keys) {
  if (keys.isEmpty) return;
  final after = PaymentUses(s, now, keys: keys), bills = after.calc.bills;
  final entered = <String, List<BillCharge>>{}, byId = <String, CardBill>{};
  // なくなっている確定のうち、何の分か分かっていたもの
  final lost = {
    for (final MapEntry(key: ref, :value) in s.rowTraces.entries)
      if (parseRowTrace(value) case final t? when t.row?.source == PaymentSource.bank && t.counted.isNotEmpty) ref: t,
  };
  bool isLostFor(CardBill bill, String key) {
    final ids = {for (final b in bills.sharing(bill)) b.id}, its = lost.values.where((t) => ids.contains(t.bill));
    return its.isNotEmpty && !its.any((t) => t.counted.containsKey(key)); // 2 通なくなっていれば、どちらにも入っていないものだけ
  }

  for (final MapEntry(:key, value: use) in after.byKey.entries) {
    final bill = use.bill, was = before.byKey[key]?.bill;
    if (bill == null || !bills.isHandled(bill) && !bill.isConfirmed && !isLostFor(bill, key)) continue;
    // 前と同じ請求なら、そのまま（三井住友の確定に、新しく入ったことになった Amazonマスターの請求だけは見る）
    if (was?.id == bill.id && (!bill.covered || was!.covered || bills.isHandled(bill))) continue;
    byId[bill.id] = bill;
    (entered[bill.id] ??= []).add(use.charge!);
  }
  for (final MapEntry(key: id, value: list) in entered.entries) {
    final bill = byId[id]!;
    if (bills.isHandled(bill)) {
      if (_wasPaidIn(s, bill)) continue;
    } else if (bill.isConfirmed) {
      final was = before.calc.bills;
      final same = was.ofCard(bill.card, bill.month).where((b) => b.part == bill.part).firstOrNull;
      // 新しく三井住友の確定に入ったことになった Amazonマスターの請求は、いまの三井住友の請求で見る
      final isNew = bill.covered && same != null && !same.isConfirmed;
      if (!(isNew ? bills : was).isAccounted(bill.card, bill.month, bill.part)) continue;
      // 確定の額が、入ってきた支払いも合わせてぴったりになった（別のカードに直して、戻した）なら、その確定に入っている
      if (bills.isExplained(bill) && (same == null || !was.isExplained(same))) continue;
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
        s.handledDrawIds.contains(id) || month.any((b) => b.id == id && b.rows.isNotEmpty) || lost.values.any((t) => t.bill == id);
    while (isTaken(cardBillId(bill.card, bill.month, part))) {
      part++;
    }
    for (final c in list) {
      s.chargeLinks[c.ref] = billLinkText((card: bill.card, month: bill.month, part: part, date: null));
    }
    _linkRows(s, bills, bill);
  }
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
  PaymentUses(HouseholdState s, DateTime now, {this.ids, this.refs, this.keys}) : calc = HouseholdCalc(s.view(), now) {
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
          byKey[c.key] = (id: id, bill: b, charge: c, open: !marked && !calc.bills.isHandled(b) && !calc.bills.isExplained(b));
        }
      }
      _addFromAccount(m);
    }
  }

  final Set<String>? ids, refs, keys;
  final HouseholdCalc calc;
  final Map<String, PaymentUse> byKey = {};
  final Map<String, String> confirmedBy = {}; // ローンの請求元の確定で払っているもの → その確定（bankDrawId）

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
