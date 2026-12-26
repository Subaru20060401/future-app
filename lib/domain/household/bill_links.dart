// 💡 カードの設定（締め日・引落日・一覧から外す・支払い方）と名前だけを変えたときに、もう処理した請求を動かさない（docs/bill-and-debit-design.md §4）。
//   決まりは 1 つ: 「処理済み（引いた・残高に入っていると確かめた）と、銀行の確定が来た請求は、中身・月・処理の状態をそのままにする。
//   まだの請求は、いまの設定で計算し直す」。
//   ⚠️ 以前は、請求の中身を毎回いまの設定から決め直していた。締め日を変える・締め日の違うカードにまとめると、もう引いた利用が次の請求に入って
//     もう一度引かれた（F3）。2 枚とも処理済みの請求をまとめると、処理済みの印が 1 つになり、片方だけ取り消せなかった（F2。2026-12-24）
//   ・そのままにする中身は、行き先（chargeLinks）に書く。設定どおりの行き先なら書かない
//   ・同じ月に、処理の状態の違う請求が 2 つあるときは、2 件目の請求（card:カード:yyyy-MM#2）にする
//   ・⚠️ 設定の間違いを直したときまで動かさないと、引かれていない利用を引いたことにしてしまう。処理したときの額（銀行の確定・本人が
//     確かめた額）が、新しい設定で数えた額の方に近ければ、新しい設定の中身にする（_fitsNewSettings）
//   ⚠️ 明細・分割・ローンそのものを直したとき（カード・日付）は、直したとおりに数える
import '../expense/card_bills.dart';
import '../models/models.dart';
import '../pending/draw_ids.dart';
import '../rules/bill_link.dart';
import '../rules/billing_rules.dart';
import '../rules/card_type.dart';
import '../rules/date_keys.dart';
import 'commitment_changes.dart';
import 'debit_ledger.dart';
import 'household_calc.dart';
import 'household_state.dart';
import 'row_changes.dart';
import 'settled_marks.dart';

/// [card] の設定を変える（[change] の中で変える）
void changeCardSettings(HouseholdState s, DateTime now, String card, void Function() change) =>
    withLostRows(s, now, () => _changeCardSettings(s, now, card, change));

// [asBilled]: デビットのカードを、請求のあるカードとして変えているところ（_asBilled）
void _changeCardSettings(HouseholdState s, DateTime now, String card, void Function() change, {bool asBilled = false}) {
  final type = BillingRules(s.view()).typeOf(card);
  if (!type.hasBill) return _asBilled(s, now, {card}, () => _changeCardSettings(s, now, card, change, asBilled: true), after: (card, type));

  pinConfirmedBills(s, now, {card});
  changeRows(s, now, () => _changeSettings(s, now, card, change, asBilled: asBilled)); // 確定の月が変わることがある
}

void _changeSettings(HouseholdState s, DateTime now, String card, void Function() change, {required bool asBilled}) {
  final before = _CardBefore(s, now, card);
  change();
  _dropLinks(s, {card});
  before.pinRowMonths(s, card, before.handled, asBilled: asBilled);
  final after = HouseholdCalc(s.view(), now);
  final fits = {for (final b in before.known) if (_fitsNewSettings(before, b, after)) b.id};
  _Keeper(s, now, card, [before], [
    for (final b in before.known)
      if (!fits.contains(b.id)) (bill: b, part: b.part, handled: before.isHandled(b)),
  ]).run(fits: fits);
}

// 💡 デビットに直しても、クレジットの頃に処理した請求（処理済みの印・行き先）は残る。締め日・名前を変えるときは、請求のあるカードとして
//   変えてから、支払い方を戻す。⚠️ デビットのまま変えると、請求が無いように見えて記録が崩れ、クレジットに戻したときに、
//   引いた利用がもう一度出る・まだの利用が引かれないまま消える（2026-12-24）
void _asBilled(HouseholdState s, DateTime now, Set<String> cards, void Function() change, {required (String card, CardType type) after}) {
  for (final c in cards) {
    s.cardTypes[c] = CardType.credit;
  }
  final counted = {for (final c in cards) ..._uncountInBills(s, c)};
  change();
  final places = _placesInBills(s, now, after.$1)..removeWhere((ref, _) => !counted.contains(ref));
  cards.forEach(s.cardTypes.remove);
  _putType(s, after.$1, after.$2);
  if (after.$2 == CardType.debit) _countInBills(s, places);
}

// ── デビットのカードの、クレジットの頃の請求で数えた利用 ──
// 💡 デビットの間だけ、その利用に「どの請求・どの確定で数えたか」の印（settledAt）を付けて、残高から引かないようにする
//   （BillingRules.isCountedInBill）。請求の処理を取り消す・まだ引いていない確定のメールがなくなると、印が外れて、デビットの利用として数える

// 利用 → 数えた請求・確定（請求のあるカードとして見る）
Map<String, String> _placesInBills(HouseholdState s, DateTime now, String card) {
  final before = _CardBefore(s, now, card), out = <String, String>{};
  for (final b in before.settled) {
    // 額の合わない確定は、中身がどこまで入っているか分からない。その確定がある間だけ、入っているとみなす
    final row = before.isHandled(b) ? null : before.calc.bills.confirmationOf(b)?.rows.firstOrNull;
    for (final c in b.charges) {
      if (c.kind == ChargeKind.usage) out[c.ref] = row == null ? b.id : bankDrawId(row);
    }
  }
  return out;
}

void _countInBills(HouseholdState s, Map<String, String> places) {
  final rules = BillingRules(s.view());
  final due = {for (final p in s.payments) if (rules.isHandledAsDue(p)) paymentRef(p)}; // 確認待ちで処理した支払いの明細は、もともと引かない
  places.forEach((ref, at) {
    if (!due.contains(ref) && !s.handledDrawIds.contains(ref)) markSettled(s, ref, at);
  });
}

// 印を外して、設定から決まる請求に戻す。戻り値: 請求で数えていた利用
Set<String> _uncountInBills(HouseholdState s, String card) {
  final rules = BillingRules(s.view()), out = <String>{};
  for (final p in s.payments) {
    if (p.cardName != card || !rules.isCountedInBill(p)) continue;
    final ref = paymentRef(p), at = s.settledAt[ref]!;
    out.add(ref);
    // まだ引いていない請求の印は、クレジットのときにも付ける（pinConfirmed）ので、そのまま
    if (bankRowId(at) != null || s.handledDrawIds.contains(at) && at == rules.billIdOfUsage(p)) unmarkSettled(s, ref);
  }
  return out;
}

/// [card] の支払い方を変える（呼ぶ側で、分割払い・ローンに使っているカードをデビットなどに変えないことを確かめる）
void changeCardType(HouseholdState s, DateTime now, String card, CardType type) =>
    withLostRows(s, now, () => _keepAmazonOpen(s, now, {card}, () => _changeCardType(s, now, card, type)));

// [cards] の設定・名前を変えて（[change]）三井住友カードになったものに、もう確定が来ていたら、まだの Amazonマスターの分もその確定に
// 入っていたことになる。確定の額が、そのカードの分だけで合っているなら、入っていないので、別に聞く（⚠️ 引かれないまま消える）。
// デビットのカードを直したときの、使った日に数えていた利用も同じ（残高に戻って、その請求に入っていたことになる）
void _keepAmazonOpen(HouseholdState s, DateTime now, Set<String> cards, void Function() change) {
  final before = PaymentUses(s, now);
  bool isOpen(PaymentUse use) =>
      use.open && use.bill != null && !cards.contains(use.bill!.card) && before.rules.typeOf(use.bill!.card) == CardType.amazon;
  final open = {for (final e in before.byKey.entries) if (isOpen(e.value)) e.key};
  final debits = {
    for (final p in s.payments)
      if (cards.contains(p.cardName) && before.rules.isDebitUse(p) && !before.rules.isCountedInBill(p) && !before.rules.isHandledAsDue(p)) paymentRef(p),
  };
  change();
  for (final p in s.payments) {
    // 残高に戻していないもの（以前のデータの行。_clearReturned）は、引いたまま
    if (debits.contains(paymentRef(p)) && !s.foldedDebitKeys.contains(debitKeyOf(p))) open.add(paymentRef(p));
  }
  askSeparately(s, now, before, open);
}

void _changeCardType(HouseholdState s, DateTime now, String card, CardType type) {
  void put() => _putType(s, card, type);
  final before = BillingRules(s.view()).typeOf(card);
  if (before.settlesLike(type)) return changeCardSettings(s, now, card, put);
  // プリペイドは、請求はあるが口座からは引かないカードとして見る: 記録はクレジットのまま残し、デビットとの間はクレジットを通す。
  //   ⚠️ 通さないと、請求で引いた利用・確認待ちで処理した利用が分からなくなり、もう一度引く（2026-12-24）
  if (before == CardType.prepaid) {
    s.cardTypes[card] = CardType.credit;
    return changeCardType(s, now, card, type);
  }
  if (before == CardType.debit && type == CardType.prepaid) {
    changeCardType(s, now, card, CardType.credit);
    return changeCardType(s, now, card, type);
  }

  // 定期・ローンの済んだ回も、支払い方が変わっても済んだまま（commitment_changes.dart）
  final commitments = {
    for (final x in s.subscriptions) if (x.method == card) x.id,
    for (final l in s.loans) if (l.method == card || l.downPaymentMethod == card) l.id,
    for (final i in s.installments) if (i.cardName.trim() == card) i.id,
  };
  if (before.hasBill) {
    // 💡 請求で数えた利用は、請求の方で引いた（引く）。デビットにしても、残高からは引かない。戻すときはその逆。
    //   まだの利用は、新しい支払い方で数える（デビットなら使った日に、クレジットなら請求で引く）
    pinConfirmedBills(s, now, {card});
    final places = _placesInBills(s, now, card);
    changeCommitments(s, now, commitments, put);
    if (type != CardType.debit) return;
    _clearReturned(s, now, card);
    _countInBills(s, places);
  } else {
    final rules = BillingRules(s.view());
    final paid = [for (final p in rules.payments) if (p.cardName == card && rules.isHandledAsDue(p)) p];
    changeCommitments(s, now, commitments, put);
    _uncountInBills(s, card);
    _clearReturned(s, now, card);
    markUsageSettled(s, card, paid); // 確認待ちで処理した支払いの明細は、もう引いてある
  }
}

// 💡 デビットでなくなったカードの台帳の行（請求で引くことにした利用）は、いまの残高には戻してある。残高（currentBalance）の方へ移して、
//   行を消す。いまの残高は変わらない。デビットに直すときにも呼ぶ（公開中の版で名前を変えたカードの行が残っている）。
//   ⚠️ 残したままだと、またデビットに直したときに「請求で引いた利用」の行と見分けられず、同じ利用を残高から 2 回引く。メールが
//     なくなったときに「引いたまま」の印が付いて、残高が減る（2026-12-24）
void _clearReturned(HouseholdState s, DateTime now, String card) {
  if (s.balanceEnteredAt == null && s.balanceStartedAt == null) return; // 以前のデータの行は、残高に戻していない（_debitsNotFolded）
  s.currentBalance += clearCardInDebitLedger(s.foldedDebitKeys, card, HouseholdCalc(s.view(), now).forecast.afterSnapshot);
}

// 名前から決まる既定と同じなら書かない
void _putType(HouseholdState s, String card, CardType type) =>
    type == CardType.ofName(card) ? s.cardTypes.remove(card) : s.cardTypes[card] = type;

/// [from] を [to] にまとめる（[to] がまだ無ければ名前の変更）。[rename] の中で名前を張り替える。
///   [rename] に渡す関数: 確認待ちの ID（処理済みの印・履歴）の、まとめたあとの ID
void mergeCardBills(HouseholdState s, DateTime now, String from, String to, void Function(String Function(String id) newId) rename) =>
    withLostRows(s, now, () => _keepAmazonOpen(s, now, {from, to}, () => _mergeCardBills(s, now, from, to, rename)));

void _mergeCardBills(HouseholdState s, DateTime now, String from, String to, void Function(String Function(String id) newId) rename,
    {bool asBilled = false}) {
  final rules = BillingRules(s.view());
  if (!rules.canMerge(from, to)) throw ArgumentError('引かれ方の違うカードはまとめられない');
  if (!rules.typeOf(from).hasBill) {
    final type = _mergedType(s, rules, from, to, toIsCard: rules.isCardInUse(to));
    return _asBilled(s, now, {from, to}, () => _mergeCardBills(s, now, from, to, rename, asBilled: true), after: (to, type));
  }
  final fromIsCard = rules.isCardInUse(from), toIsCard = rules.isCardInUse(to);
  pinConfirmedBills(s, now, {from, to});
  _putType(s, to, _mergedType(s, rules, from, to, toIsCard: toIsCard));

  // 設定がある方の設定にそろえる（どちらにもあれば、まとめ先の設定になる）
  final hasFrom = s.cardPaymentDays.containsKey(from), hasTo = s.cardPaymentDays.containsKey(to);
  if (hasFrom != hasTo) {
    final (source, other) = hasFrom ? (from, to) : (to, from);
    _changeCardSettings(s, now, other, asBilled: asBilled, () {
      s.cardPaymentDays[other] = s.cardPaymentDays[source]!;
      final closing = s.cardClosingDays[source];
      closing == null ? s.cardClosingDays.remove(other) : s.cardClosingDays[other] = closing;
    });
  }

  final x = _CardBefore(s, now, from), y = _CardBefore(s, now, to);
  final used = <String>{for (final b in y.bills) b.id, ...y.handled};
  // ⚠️ 前の番号から探す。2 件目を 1 件目にすると、これからの利用（いつも 1 件目に入る）が処理済みに紛れて、引かれないまま消える
  int freePart(DateTime month, int part) {
    while (!used.add(cardBillId(to, month, part))) {
      part++;
    }
    return part;
  }

  final kept = [for (final b in y.settled) (bill: b, part: b.part, handled: y.isHandled(b))];
  final newIds = <String, String>{};
  for (final b in x.settled) {
    final part = _isSameBill(b, x, y, fromIsCard: fromIsCard, toIsCard: toIsCard) ? 1 : freePart(b.month, b.part);
    kept.add((bill: b, part: part, handled: x.isHandled(b)));
    newIds[b.id] = cardBillId(to, b.month, part);
  }
  for (final id in x.handled) {
    if (newIds.containsKey(id)) continue; // 中身がもう無い、処理済みの印
    final (card: _, :month, :part) = parseCardBillId(id)!;
    newIds[id] = cardBillId(to, month, freePart(month, part));
  }

  rename((id) => newIds[id] ?? renameCardInDrawId(id, from, to));
  s.cardTypes.remove(from);
  _dropLinks(s, {from, to});
  x.pinRowMonths(s, to, {...x.handled, ...y.handled}, asBilled: asBilled);
  _Keeper(s, now, to, [x, y], kept)
    ..run()
    ..keepCovered();
}

// 名前を変えた・まとめたあとの支払い方。
// 💡 引かれ方（請求か、使った時点か）は、必ず変える前のまま。⚠️ 名前から決め直すと、デビットの名前を変えただけでクレジットになり、
//   引いた利用をもう一度引く（F6）
CardType _mergedType(HouseholdState s, BillingRules rules, String from, String to, {required bool toIsCard}) {
  final type = rules.typeOf(from), target = rules.typeOf(to);
  if (toIsCard) {
    // 同じ 1 枚なので、片方が三井住友カードなら三井住友カード（Amazonマスターの分も確定に入っている）。本人が選んであれば、それを使う
    return type == CardType.smbc && target == CardType.credit && !s.cardTypes.containsKey(to) ? type : target;
  }
  // 新しい名前から種類が分かれば（「三井住友カード」に直したなど）、請求のあるカードどうしなら合わせる
  return type == CardType.credit && !s.cardTypes.containsKey(from) && target.hasBill ? target : type;
}

/// 利用 [ref] を分割 [id] にしたとき。行き先を記録してあった利用なら、初回はその請求に入る
void inheritLink(HouseholdState s, String ref, String id) {
  final link = parseBillLink(s.chargeLinks.remove(ref) ?? '');
  if (link == null) return;
  s.chargeLinks[installmentRef(id)] = billLinkText((card: link.card, month: link.month, part: 1, date: null));
  if (link.part > 1 || link.date != null) s.chargeLinks[installmentPartRef(id, 1)] = billLinkText(link);
}

/// 分割を消したときに、行き先の記録を消す（カードを直したときは要らない。別のカードの行き先は使わない＝BillingRules.linkOf）
void forgetInstallmentLinks(HouseholdState s, String id) => s.chargeLinks.removeWhere((ref, _) => isRefOfInstallment(ref, id));

/// ローンの日付を直した・消したとき
void forgetLoanLinks(HouseholdState s, String id) => s.chargeLinks.removeWhere((ref, _) => isRefOfLoan(ref, id));

typedef _Kept = ({CardBill bill, int part, bool handled});

/// 変える前の、カード 1 枚の請求
class _CardBefore {
  _CardBefore(HouseholdState s, this.now, this.card) {
    calc = HouseholdCalc(s.view(), now);
    billing = calc.billing;
    handled = {
      for (final id in s.handledDrawIds)
        if (parseCardBillId(id)?.card == card) id,
    };
    months = {
      for (final id in handled) parseCardBillId(id)!.month,
      for (var i = -13; i <= 3; i++) DateTime(now.year, now.month + i),
    };
    bills = [for (final m in months) ...calc.bills.ofCard(card, m)];
    accounted = {for (final b in bills) if (calc.bills.isAccounted(b.card, b.month, b.part)) b.id};
    paid = {
      for (final e in s.balanceHistory.reversed)
        if (e.kind == BalanceEntryKind.draw && !e.recordOnly && handled.contains(e.sourceKey)) e.sourceKey!: e.amount,
    };
    firstMonths = {
      for (final i in s.installments)
        if (i.cardName.trim() == card) i.id: ?billing.firstBillMonthOf(i),
    };
    rows = [
      for (final p in s.payments)
        if (p.source == PaymentSource.bank && p.cardName == card)
          (payment: p, bill: billing.billMonthOf(p), handled: s.handledDrawIds.contains(bankDrawId(p))),
    ];
  }

  final DateTime now;
  final String card;
  late final HouseholdCalc calc;
  late final BillingRules billing;
  late final Set<String> handled; // 処理済みの請求の ID
  late final Set<DateTime> months; // 調べる請求の月（予想・確認待ちがさかのぼる 1 年と、処理済みの請求の月）
  late final List<CardBill> bills;
  late final Set<String> accounted; // 確定の額が、何の分か分かっている請求（ほかの支払いは入っていない）
  late final Map<String, int> paid; // 引いた額（請求の ID ごと。「入っている」と確かめただけなら無い）
  late final Map<String, DateTime> firstMonths; // 分割の初回の請求の月
  late final List<({Payment payment, ({DateTime month, BillMonthStatus status}) bill, bool handled})> rows;

  bool isHandled(CardBill b) => handled.contains(b.id);
  late final List<CardBill> settled = [for (final b in bills) if (isHandled(b) || b.isConfirmed) b];

  /// 中身がもう引かれたと分かっている請求（設定を変えても動かさない）: 処理済みのもの・確定の額が何の分か分かっているもの・
  /// 同じ月に 2 件以上あるうちの 1 件。
  /// ⚠️ 確定が来ているだけで額が合わない請求は、中身がどこまで入っているか分からないので、設定どおりに数える。残すと、締め日を
  ///   間違えて変えて戻しただけで、間違えていた間に入った利用がその請求に残り、引かれないまま消える（2026-12-24）
  late final List<CardBill> known = [
    for (final b in settled)
      if (isHandled(b) || accounted.contains(b.id) || bills.any((o) => o.month == b.month && o.part != b.part)) b,
  ];

  // 💡 銀行の確定が何月の請求かも、設定の引落日から決めている。設定を変えて決められなくなった・処理したあとで月が変わる・
  //   処理済みの月（[handledIds]）に移ってしまうものは、前の月のまま残す。
  //   前の月の中身とぴったり合っていて、移る先の月とは合わないものも（⚠️ 移すと、前の月の分をもう一度聞く。2026-12-26）。
  //   いまはデビットのカード（[asBilled]）なら、これからの支払いは請求に入らないので、移る先の月と合うとは言えない
  void pinRowMonths(HouseholdState s, String newCard, Set<String> handledIds, {required bool asBilled}) {
    final done = {for (final id in handledIds) ?parseCardBillId(id)?.month};
    final rules = BillingRules(s.view());
    late final bills = HouseholdCalc(s.view(), now).bills;
    bool isKnown(CardBills of, String card, DateTime month, Payment p) =>
        of.ofCard(card, month).any((b) => b.rows.any((x) => x.id == p.id) && of.isExplained(b));
    for (final r in rows) {
      if (r.bill.status != BillMonthStatus.matched) continue;
      final p = r.payment.copyWith(cardName: newCard), after = rules.billMonthOf(p);
      if (after.status == BillMonthStatus.matched) {
        if (after.month == r.bill.month) continue;
        final isMoved = isKnown(calc.bills, card, r.bill.month, r.payment) && (asBilled || !isKnown(bills, newCard, after.month, p));
        if (!r.handled && !done.contains(after.month) && !isMoved) continue;
      }
      s.bankBillMonths[rules.billRecordKey(p)] = monthKey(r.bill.month);
    }
  }
}

// 処理したときの額が、新しい設定で数えた額の方に合うか（設定の間違いを直した）。額が分からなければ、動かさない。
//   ⚠️ まだ引いていない利用が新しく入るなら、ぴったり同じ額のときだけ（近いだけで入れると、引かれないまま消える）。
//     入らないなら、差が半分より小さくなるとき
bool _fitsNewSettings(_CardBefore before, CardBill b, HouseholdCalc after) {
  final settled = b.rows.isNotEmpty ? b.amount : before.paid[b.id];
  if (settled == null || before.bills.any((o) => o.month == b.month && o.part != b.part)) return false;
  // その請求で数えて、もうほかの所に動かした支払いは、どちらの設定でも入っている
  final moved = before.calc.bills.movedOutOf(b);
  final next = after.bills.ofCard(b.card, b.month), fresh = next.fold(moved, (s, n) => s + n.estimate);
  final done = {for (final o in before.known) for (final c in [...o.charges, ...o.subscriptions]) c.ref};
  final entering = next.any((n) => [...n.charges, ...n.subscriptions].any((c) => !done.contains(c.ref)));
  final gap = (settled - fresh).abs(), was = (settled - b.estimate - moved).abs();
  return entering ? gap == 0 && was > 0 : gap * 2 < was;
}

// 💡 まとめる 2 枚の、同じ月の請求が、同じ 1 件か（銀行の表記の名前で来た確定と、その利用など）
bool _isSameBill(CardBill x, _CardBefore from, _CardBefore to, {required bool fromIsCard, required bool toIsCard}) {
  final y = to.bills.where((b) => b.month == x.month && b.part == 1).firstOrNull;
  if (y == null) return false;
  final xHandled = from.isHandled(x), yHandled = to.isHandled(y);
  if (x.covered && y.rows.isNotEmpty || y.covered && x.rows.isNotEmpty) return true; // Amazonマスターを三井住友カードにまとめた
  if (!yHandled && !y.isConfirmed) return !xHandled && x.mayInclude(y.estimate);
  // 確定は 1 通ずつ別に数える。⚠️ 中身が分かっている確定は、別の 1 件のまま（混ぜると、その確定だけがなくなったときに、
  //   その確定で数えていた支払いが分からなくなり、もう一度聞かないまま消える）
  if (x.rows.isNotEmpty && y.rows.isNotEmpty) return !xHandled && !yHandled && !from.accounted.contains(x.id);
  // 確定だけ（中身なし）の請求と、処理済みの請求。銀行の表記の名前なら、その請求の確定。
  // ⚠️ 使っているカードどうしなら、額が同じときだけ同じ請求とみなす（別の請求なら、処理済みに紛れて引かれないまま消える）
  bool isRowOf(CardBill row, bool handled, bool isCard, CardBill bill, _CardBefore of) =>
      row.rows.isNotEmpty && !handled && !row.hasContents && (!isCard || row.amount == (of.paid[bill.id] ?? bill.total));
  return isRowOf(x, xHandled, fromIsCard, y, to) || isRowOf(y, yHandled, toIsCard, x, from);
}

void _dropLinks(HouseholdState s, Set<String> cards) =>
    s.chargeLinks.removeWhere((_, link) => cards.contains(parseBillLink(link)?.card));

class _Keeper {
  _Keeper(this.s, this.now, this.card, this.before, this.kept);

  final HouseholdState s;
  final DateTime now;
  final String card;
  final List<_CardBefore> before;
  final List<_Kept> kept;

  late final Set<DateTime> _months = {for (final b in before) ...b.months};

  /// [fits]: 新しい設定の中身にする請求（処理済みのまま、中身だけ入れ替わる）
  void run({Set<String> fits = const {}}) {
    final fresh = HouseholdCalc(s.view(), now);
    final defaults = {
      for (final m in _months)
        for (final b in fresh.bills.ofCard(card, m))
          for (final c in [...b.charges, ...b.subscriptions]) c.ref: m,
    };
    for (final (:bill, :part, handled: _) in kept) {
      final date = bill.isConfirmed || bill.date == fresh.billing.cardDrawDateOf(card, bill.month) ? null : bill.date;
      for (final c in [...bill.charges, ...bill.subscriptions]) {
        _put(c, bill.month, part, date, fresh.billing, defaults);
      }
      if (part > 1) _linkRows(bill, part);
    }
    // 前のカードの請求などで済んだ回のある分割も、残りの回の月を動かさない
    for (final i in s.installments) {
      if (i.cardName.trim() == card && s.handledDrawIds.any((key) => isRefOfInstallment(key, i.id))) _keepFirstMonth(i.id, fresh.billing);
    }
    _keepRows();
    _keepOthersOut(fits, fresh.billing, defaults);
    _keepRows();
  }

  void _linkRows(CardBill bill, int part) {
    for (final p in bill.rows) {
      s.chargeLinks[paymentRef(p)] = billLinkText((card: card, month: bill.month, part: part, date: null));
    }
  }

  // 同じ月の請求が 2 件以上になるとき、もう来ている確定は 1 件目のものだと書いておく（あとから届いた確定と見分ける。
  // card_bills.dart の _placeLateRows）。2 件の合計として届いた確定だけは、書かずに額で決めたままにする
  void _keepRows() {
    final split = {
      for (final text in s.chargeLinks.values)
        if (parseBillLink(text) case final link? when link.card == card && link.part > 1) link.month,
    };
    for (final (:bill, :part, handled: _) in kept) {
      if (part != 1 || bill.rows.isEmpty || !split.contains(bill.month)) continue;
      final isTotal = before.any((b) => b.bills.any((o) => o.card == bill.card && o.month == bill.month && o.part > 1 && o.covered));
      if (!isTotal) _linkRows(bill, 1);
    }
  }

  void _put(BillCharge c, DateTime month, int part, DateTime? date, BillingRules billing, Map<String, DateTime> defaults) {
    if (c.kind == ChargeKind.installment) {
      // 💡 分割は、処理済みの回があれば初回の月を前のままにする（残りの回がずれると、同じ月に 2 回引くか、1 回抜ける）
      _keepFirstMonth(c.ref.substring(installmentRef('').length, c.ref.lastIndexOf(':')), billing);
    }
    final moves = (c.kind == ChargeKind.usage || c.kind == ChargeKind.downPayment) && defaults[c.ref] != month;
    if (moves || part != 1 || date != null) {
      s.chargeLinks[c.ref] = billLinkText((card: card, month: month, part: part, date: date));
    }
  }

  void _keepFirstMonth(String id, BillingRules billing) {
    final first = [for (final b in before) ?b.firstMonths[id]].firstOrNull;
    final item = s.installments.where((i) => i.id == id).firstOrNull;
    if (first != null && item?.startDate != null && billing.payMonthOf(card, item!.startDate!) != first) {
      s.chargeLinks[installmentRef(id)] = billLinkText((card: card, month: first, part: 1, date: null));
    }
  }

  // 💡 まだの利用が、新しい設定で処理済みの請求に入ると、引かれないまま消える。前に入っていた月に残す（その月も処理済みなら、別の 1 件にする）。
  //   確定が来ているだけの請求は、確定の額に入っていそうなら、そのまま入れる
  void _keepOthersOut(Set<String> fits, BillingRules billing, Map<String, DateTime> defaults) {
    final own = <String, List<_Kept>>{};
    for (final k in kept) {
      (own[cardBillId(card, k.bill.month, k.part)] ??= []).add(k);
    }
    final settled = {
      ...own.keys,
      for (final id in s.handledDrawIds)
        if (parseCardBillId(id)?.card == card) id,
    };
    final home = {
      for (final b in before)
        for (final bill in b.bills)
          for (final c in [...bill.charges, ...bill.subscriptions]) c.ref: bill.month,
    };
    bool takes(String id, int extra) {
      final here = own[id];
      if (here == null || s.handledDrawIds.contains(id)) return false;
      final rows = [for (final k in here) ...k.bill.rows];
      if (here.any((k) => before.any((b) => b.accounted.contains(k.bill.id)))) return false;
      return CardBill(card: card, month: here.first.bill.month, date: now, rows: rows, charges: [for (final k in here) ...k.bill.contents])
          .mayInclude(extra); // 三井住友の確定に入っている Amazonマスター（rows が無い）は false。この利用も入っていたとは言えない
    }

    // 分割を前の月に戻すと残りの回も動くので、落ち着くまで（ふつうは 1 回）
    for (var round = 0; round < 5; round++) {
      final calc = HouseholdCalc(s.view(), now);
      var moved = false;
      for (final m in _months) {
        for (final b in calc.bills.ofCard(card, m)) {
          // 前に請求の無かった月の Amazonマスターも、三井住友の確定が来ていれば、入っている（引かれた）ことになる
          if (b.covered && b.part == 1) settled.add(b.id);
          if (!settled.contains(b.id) || fits.contains(b.id)) continue;
          final refs = {
            for (final k in own[b.id] ?? const <_Kept>[]) ...[
              for (final c in k.bill.charges) c.ref,
              for (final c in k.bill.subscriptions) c.ref,
            ],
          };
          final others = [for (final c in b.contents) if (!refs.contains(c.ref)) c];
          if (others.isEmpty || takes(b.id, others.fold(0, (sum, c) => sum + c.amount))) continue;
          for (final c in others) {
            final month = home[c.ref] ?? m;
            var part = 1;
            while (settled.contains(cardBillId(card, month, part))) {
              part++;
            }
            _put(c, month, part, null, billing, defaults);
          }
          moved = true;
        }
      }
      if (!moved) return;
    }
  }

  // 三井住友の確定に入っていた Amazonマスターの請求は、まとめて別のカードになっても、もう一度は引かない
  void keepCovered() {
    final calc = HouseholdCalc(s.view(), now);
    for (final k in kept) {
      if (!k.bill.covered) continue;
      final b = calc.bills.ofCard(card, k.bill.month).where((b) => b.part == k.part).firstOrNull;
      if (b != null && !b.isConfirmed) s.handledDrawIds.add(b.id);
    }
  }
}
