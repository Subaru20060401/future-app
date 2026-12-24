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
import 'household_calc.dart';
import 'household_state.dart';

/// [ids] の定期・ローン・分割を変える（[change] の中で変える・消す）
void changeCommitments(HouseholdState s, DateTime now, Set<String> ids, void Function() change) {
  final before = _Uses(s, now, ids: ids);
  for (final MapEntry(:key, value: use) in before.byKey.entries) {
    if (use.open) {
      _unmark(s, key); // 印はあっても、数えた請求の確定がなくなったもの
    } else if (s.handledDrawIds.contains(key) && !s.settledAt.containsKey(key)) {
      // デビットで処理した支払いの中身を残す（口座振替のときに処理して、あとからデビットに直したものは、まだ書いていない）
      if (before.rules.debitDueOf(key) case final due?) s.settledAt[key] = debitDueText(due);
    }
  }
  change();

  final after = _Uses(s, now, ids: ids);
  for (final MapEntry(:key, value: was) in before.byKey.entries) {
    final use = after.byKey[key], bill = was.bill;
    if (was.open || use != null && !use.open && use.bill?.id == bill?.id) continue; // まだ・前と同じ所で済んでいる
    if (bill != null) _pinConfirmed(s, before.calc.bills, bill);
    if (s.handledDrawIds.contains(key)) continue;
    // ⚠️ 消した支払いでも、数えた明細は残しておく。同じ額のほかの支払いのものとみなすと、そちらが引かれないまま消える
    final row = bill == null ? before.rules.debitRowOf(key) : null;
    _mark(s, key, bill?.id ?? (row == null ? '' : paymentRef(row)));
  }
  _askSeparately(s, now, before, {for (final e in before.byKey.entries) if (e.value.open) e.key});
}

/// 明細 [p] のカードを直す（[change] の中で直す）。直した明細は、直したとおりに数える（まだの利用が、処理済みの請求に紛れて消えないようにする）
void changeUsageCard(HouseholdState s, DateTime now, Payment p, void Function() change) {
  final ref = paymentRef(p), before = _Uses(s, now, refs: {ref}), was = before.byKey[ref];
  if (was != null && was.bill != null && !was.open) _pinConfirmed(s, before.calc.bills, was.bill!);
  _unmark(s, ref);
  change();
  if (was != null && was.open) _askSeparately(s, now, before, {ref});
}

/// 確認待ちの [id] の処理を取り消す（まだに戻す）。その請求で数えたことにしてある支払いも、まだに戻す
void reopenDraw(HouseholdState s, DateTime now, String id) {
  final before = _Uses(s, now);
  _unmark(s, id);
  _askSeparately(s, now, before, {id, if (!_confirmedMarks(s, now).contains(id)) ..._releaseMarks(s, {id})});
}

/// 明細を作り直す・消す・確定が何月の請求かを変える（[change]）。支払いを数えた請求に確定がなくなったら（メールがなくなった・ほかの月の
/// 請求だったなど）、その支払いを、まだに戻す
T changeRows<T>(HouseholdState s, DateTime now, T Function() change) {
  final counted = _confirmedMarks(s, now);
  final result = change();
  if (counted.isEmpty) return result;
  final gone = counted.difference(_confirmedMarks(s, now));
  if (gone.isEmpty) return result;
  final before = _Uses(s, now);
  _askSeparately(s, now, before, _releaseMarks(s, gone));
  return result;
}

// 支払いを数えたと記録してある請求のうち、確定が来ているもの
Set<String> _confirmedMarks(HouseholdState s, DateTime now) {
  final marks = {for (final at in s.settledAt.values) if (!s.handledDrawIds.contains(at) && parseCardBillId(at) != null) at};
  if (marks.isEmpty) return marks;
  final bills = HouseholdCalc(s.view(), now).bills;
  return marks..retainWhere((at) {
    final (:card, :month, :part) = parseCardBillId(at)!;
    return bills.isConfirmedAt(card, month, part);
  });
}

// 請求 [bills]（ID）で数えた支払いの印を外す
Set<String> _releaseMarks(HouseholdState s, Set<String> bills) {
  final keys = {for (final e in s.settledAt.entries) if (bills.contains(e.value)) e.key};
  for (final key in keys) {
    _unmark(s, key);
  }
  return keys;
}

/// 明細 [gone] がなくなった・消したとき。その明細で数えていた支払いは、お金をもう引いてあれば（[isPaid]）済んだまま、
/// まだならもう一度聞く。[rules]: なくなる前の判定
void settleGoneRows(HouseholdState s, BillingRules rules, Iterable<Payment> gone, bool Function(Payment p) isPaid) {
  for (final p in gone) {
    final ref = paymentRef(p), paid = isPaid(p);
    final keys = {
      if (!rules.isHandledAsDue(p))
        for (final id in rules.spentDrawIds) if (rules.debitRowOf(id)?.id == p.id) id,
      for (final e in s.settledAt.entries) if (e.value == ref) e.key,
    };
    for (final key in keys) {
      paid ? _mark(s, key, ref) : _unmark(s, key);
    }
  }
}

/// 明細の見分け方が変わったとき（手入力がメールに置き換わったなど）、行き先と済んだ印を引き継ぐ
void movePaymentRef(HouseholdState s, String from, String to) {
  final link = s.chargeLinks.remove(from);
  if (link != null) s.chargeLinks.putIfAbsent(to, () => link);
  final at = s.settledAt[from];
  if (s.handledDrawIds.contains(from)) _mark(s, to, at ?? '');
  _unmark(s, from);
  s.settledAt.updateAll((_, v) => v == from ? to : v);
}

/// デビットの頃に、確認待ちで処理した支払いの明細だったもの [paid] を、カードの請求に入れない（[card] のほかの利用は、請求に入れる）
void markUsageSettled(HouseholdState s, String card, List<Payment> paid) {
  for (final p in s.payments) {
    if (p.cardName == card && s.settledAt[paymentRef(p)] == '') _unmark(s, paymentRef(p));
  }
  for (final p in paid) {
    _mark(s, paymentRef(p), '');
  }
}

void _mark(HouseholdState s, String key, String at) {
  s.handledDrawIds.add(key);
  s.settledAt[key] = at;
}

void _unmark(HouseholdState s, String key) {
  s.handledDrawIds.remove(key);
  s.settledAt.remove(key);
}

// 💡 確定の額と中身がぴったり合う請求（まだ処理していない確定も）から 1 つが動くと、残りの額が合わなくなり、残りも済んでいると
//   分からなくなる。動く前に、中身の全部に、この請求で数えたことを残す（2 本続けて直すと、2 本目をもう一度引いていた。2026-12-24）。
//   三井住友の 1 通の確定には Amazonマスターの分も入っているので、その全部に残す
void _pinConfirmed(HouseholdState s, CardBills bills, CardBill bill) {
  if (!bills.isExplained(bill)) return;
  for (final b in bills.sharing(bill)) {
    final at = bills.isHandled(b) || !bills.isExplained(b) ? null : bills.confirmationOf(b);
    if (at == null || bills.isHandled(at)) continue;
    for (final c in b.contents) {
      _mark(s, c.key, at.id);
    }
    // どの請求の確定かも残す（同じ月に 2 件あるとき、中身が動いたあとの額で決め直すと、ほかの 1 件の確定になって、そちらが消える）
    _linkRows(s, bills, at);
  }
}

// もう来ている確定の行に、請求 [bill] のものだと書く（書いてあれば、そのまま。2 件の合計として届いた確定なら、額で決めたままにする）
void _linkRows(HouseholdState s, CardBills bills, CardBill bill) {
  if (bills.ofCard(bill.card, bill.month).any((b) => b.part > 1 && b.covered)) return;
  for (final p in bill.rows) {
    s.chargeLinks.putIfAbsent(paymentRef(p), () => billLinkText((card: bill.card, month: bill.month, part: bill.part, date: null)));
  }
}

/// カード [cards] の設定・名前を変える前に: 確定の額と中身がぴったり合う請求の、中身の全部に、その確定で数えたことを残す。
/// 💡 2 枚をまとめて確定が 2 通になる・三井住友と Amazonマスターの組でなくなると、額からは、済んでいると分からなくなる
void pinConfirmedBills(HouseholdState s, DateTime now, Set<String> cards) {
  final bills = HouseholdCalc(s.view(), now).bills;
  for (var i = -13; i <= 3; i++) {
    for (final b in bills.of(DateTime(now.year, now.month + i))) {
      // 同じ確定に入っている、ほかのカードの請求も（三井住友の確定が、全部 Amazonマスターの分のときなど）
      if (bills.sharing(b).any((o) => cards.contains(o.card))) _pinConfirmed(s, bills, b);
    }
  }
}

// ② まだの [keys] が、処理済み・確定済みの請求に新しく入っていたら、別の 1 件にする。
//   ⚠️ 処理した請求は、引いた額が入れた中身とぴったり合うなら、もともと入っていた支払い（カードの間違いを直した）なので、そのまま入れる。
//     確定が来ているだけの請求は、確定の額が何の分か分かっているとき（入っていないと言えるとき）だけ分ける
void _askSeparately(HouseholdState s, DateTime now, _Uses before, Set<String> keys) {
  if (keys.isEmpty) return;
  final after = _Uses(s, now, keys: keys), bills = after.calc.bills;
  final entered = <String, List<BillCharge>>{}, byId = <String, CardBill>{};
  for (final MapEntry(:key, value: use) in after.byKey.entries) {
    final bill = use.bill;
    if (bill == null || !bills.isHandled(bill) && !bill.isConfirmed || before.byKey[key]?.bill?.id == bill.id) continue;
    byId[bill.id] = bill;
    (entered[bill.id] ??= []).add(use.charge!);
  }
  for (final MapEntry(key: id, value: list) in entered.entries) {
    final bill = byId[id]!;
    if (bills.isHandled(bill)) {
      if (_wasPaidIn(s, bill)) continue;
    } else {
      if (!before.calc.bills.isAccounted(bill.card, bill.month, bill.part)) continue;
    }
    final month = bills.ofCard(bill.card, bill.month);
    var part = 2;
    while (s.handledDrawIds.contains(cardBillId(bill.card, bill.month, part)) || month.any((b) => b.part == part && b.rows.isNotEmpty)) {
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
typedef _Use = ({String id, CardBill? bill, BillCharge? charge, bool open});

/// 支払いの 1 回ずつ（予想・確認待ちがさかのぼる 1 年と、処理済みの印のある月）。
/// キーは支払い方によらない: 定期は利用月・ローンは返済の月（確認待ちの ID と同じ形）、分割は何回目か、利用は明細（bill_link.dart）。
/// 印のある回（ほかの所で済んだもの）は、カードの請求には出てこない。
class _Uses {
  /// [ids]・[refs]・[keys] で絞る（どれも無ければ全部）
  _Uses(HouseholdState s, DateTime now, {this.ids, this.refs, this.keys}) : calc = HouseholdCalc(s.view(), now) {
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
  final Map<String, _Use> byKey = {};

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
    void add(String key, String id, {bool byBank = false}) {
      if (!_wants(key, id)) return;
      byKey[key] = (id: id, bill: null, charge: null, open: !byBank && !calc.data.handledDrawIds.contains(key) && !rules.isSpentByDebit(key));
    }

    bool fromAccount(String method) => method.isEmpty || method == kManualPayMethod || rules.isDebitCard(method);
    for (final x in calc.data.subscriptions) {
      if (x.isUsedIn(month) && fromAccount(x.method)) add(subDrawId(x.id, month), x.id);
    }
    for (final l in calc.data.loans) {
      final down = l.downPaymentDate;
      if (l.countIn(useMonth) > 0 && fromAccount(l.method)) {
        add(loanDrawId(l.id, month), l.id, byBank: rules.hasLoanBankBill(l, month));
      }
      if (l.hasDownPayment && down != null && down.year == month.year && down.month == month.month && fromAccount(l.downPaymentMethod)) {
        add(downPaymentDrawId(l.id), l.id, byBank: rules.hasDownPaymentBankBill(l, month));
      }
    }
  }
}
