// 💡 カードの請求（ひと月に口座から落ちる 1 件ずつ）。docs/bill-and-debit-design.md §4
//   予想の行・確認待ち・カレンダー・引き落としの明細は、全部ここで作った請求から出す。
//   ⚠️ 以前は、予想は「利用月の支出の内訳」と「締め期間の集計」から、確認待ちは設定したカードの一覧から、カレンダーは銀行の確定の
//     合計から、と別々に作っていて、額・日・出る／出ないが食い違った（2026-12-24。F8・F9）
//   ・請求 1 件は「カード × 請求の月 × 何件目か」（ID は cardBillId）。ふだんは月に 1 件。2 件目以降は、2 枚をまとめる前に別々に落ちた請求、
//     処理したあとで分かった利用など、処理の状態を別に持つもの
//   ・中身が何月の請求に入るかは、カードの設定（締め日）から決まる。処理済みなどで動かしてはいけないものだけ、行き先を記録している（bill_link.dart）
//   ・銀行の確定が来ていれば、確定の額が正本（見込みの中身は足さない）
import '../household/debit_ledger.dart';
import '../household/household_data.dart';
import '../models/models.dart';
import '../pending/draw_ids.dart';
import '../rules/bill_link.dart';
import '../rules/billing_rules.dart';
import '../rules/card_type.dart';
import '../rules/date_keys.dart';
import '../rules/row_records.dart';
import 'expense.dart';

enum ChargeKind { usage, installment, loan, downPayment, subscription }

typedef BillDetail = ({String title, String subtitle, int amount});

/// 請求の中身 1 つ（見込み）
class BillCharge {
  const BillCharge(this.ref, this.kind, this.amount, this._detail, {String? key}) : key = key ?? ref;

  final String ref; // 見分け方（bill_link.dart）
  final String key; // 済んだ印（handledDrawIds）での見分け方。定期・ローン・頭金は、口座から払うときの確認待ちの ID と同じ
  final ChargeKind kind;
  final int amount;
  final (String, String) Function() _detail;

  BillDetail get detail {
    final (title, subtitle) = _detail();
    return (title: title, subtitle: subtitle, amount: amount);
  }
}

class CardBill {
  const CardBill({
    required this.card,
    required this.month,
    this.part = 1,
    this.kind = ExpenseKind.card,
    required this.date,
    this.charges = const [],
    this.subscriptions = const [],
    this.rows = const [],
    this.covered = false,
  });

  final String card;
  final DateTime month; // 請求の月（その月の 1 日）。休みで翌月に落ちても変わらない
  final int part; // その月の何件目か
  final ExpenseKind kind; // card か unassignedInstallment（カードを決めていない分割払い）
  final DateTime date; // 落ちる日（確定があれば、いちばん遅い確定の日。確定の 1 通ずつの日は rows）
  final List<BillCharge> charges; // 見込みの中身（カード払いの定期を除く）
  final List<BillCharge> subscriptions; // カード払いの定期（予想では 1 件ずつ別の行にする）
  final List<Payment> rows; // 銀行の引落確定
  final bool covered; // 額が、ほかの請求の確定に入っている

  String get id => cardBillId(card, month, part);
  bool get isConfirmed => rows.isNotEmpty || covered;

  /// 落ちる額（カード払いの定期は、確定に入っているときだけ含む）
  int get amount => rows.isNotEmpty ? _positive(rows.fold(0, (s, p) => s + p.amount)) : (covered ? 0 : _positive(_sum(charges)));

  /// 別に数えるカード払いの定期（確定があれば、その中）
  int get subscriptionAmount => isConfirmed ? 0 : _sum(subscriptions);

  int get total => amount + subscriptionAmount;

  /// 確定を見ないときの、中身の合計
  int get estimate => _positive(_sum(charges)) + _sum(subscriptions);

  bool get hasContents => charges.isNotEmpty || subscriptions.isNotEmpty;

  /// 中身の全部（見込み）
  List<BillCharge> get contents => [...charges, ...subscriptions];

  /// [keys]（BillCharge.key）を除いた請求
  CardBill without(Set<String> keys) => CardBill(
        card: card,
        month: month,
        part: part,
        kind: kind,
        date: date,
        charges: [for (final c in charges) if (!keys.contains(c.key)) c],
        subscriptions: [for (final c in subscriptions) if (!keys.contains(c.key)) c],
        rows: rows,
        covered: covered,
      );

  /// 確定の額に、中身に無い [extra] も入っていそうか（中身が分からない確定なら、入っている）。
  /// ⚠️ 入れると差が半分より小さくなるときだけ。少し近づくだけで入れると、別に引かれる支払いが、引かれないまま消える
  bool mayInclude(int extra) => rows.isNotEmpty && (!hasContents || (amount - estimate - extra).abs() * 2 < (amount - estimate).abs());

  static int _sum(List<BillCharge> list) => list.fold(0, (s, c) => s + c.amount);
  static int _positive(int v) => v > 0 ? v : 0; // 返金の方が多い月は、引き落とし無し
}

class CardBills with HouseholdView {
  CardBills(this.data, this.now, this.billing, this.expense) : _countedAt = _countedPlaces(data, billing);

  @override
  final HouseholdData data;
  final DateTime now;
  final BillingRules billing;
  final ExpenseCalc expense;

  final Map<String, List<CardBill>> _memo = {};
  final Map<String, RowPayments> _settledRows = {}; // 確定の行（bankDrawId）→ 見込みの方で処理した分（請求の ID → 額）
  final Map<String, String> _billOfRow = {}; // 確定の行（bankDrawId）→ 請求の ID

  /// [month] の請求の全部（設定したカードの順、そのあとに、設定していないカードなど）
  List<CardBill> of(DateTime month) => _memo[monthKey(month)] ??= _build(DateTime(month.year, month.month));

  /// [card] の [month] の請求（ふだんは 0 か 1 件）
  List<CardBill> ofCard(String card, DateTime month) => [for (final b in of(month)) if (b.card == card) b];

  /// 利用の明細 [p] が入っている請求（銀行の確定・記録のみ・請求の無いカードは null）
  CardBill? billOf(Payment p) => p.source == PaymentSource.bank
      ? null
      : ofCard(p.cardName, billing.billMonthOfUsage(p)).where((b) => b.charges.any((c) => c.ref == paymentRef(p))).firstOrNull;

  bool isHandled(CardBill b) => handledDrawIds.contains(b.id);

  /// 確定が来ている請求 [b] の中身（その確定で数えたと記録してあって、もうほかの所にある支払いも足す）が、確定の額とぴったり合うか
  /// （中身はもう引かれたと言える）。
  /// 💡 通知の来ない利用があると合わない。そのときは、中身がどこまで入っているかは分からない（確定の額だけが正しい）
  bool isExplained(CardBill b) {
    if (!b.isConfirmed) return false;
    final month = of(b.month), own = month.where((x) => x.card == b.card), type = billing.typeOf(b.card);
    if (b.rows.isNotEmpty && b.amount == b.estimate + _countedOutside([b])) return true;
    if (type == CardType.smbc && _includesAmazon(b)) return true;
    if (type == CardType.amazon && b.rows.isEmpty) return month.any((x) => _isSmbcRow(x) && _includesAmazon(x));
    return own.length > 1 && own.fold(0, (s, x) => s + x.amount) == _estimateOf(own) + _countedOutside(own); // 2 件の合計として届いた
  }

  static int _estimateOf(Iterable<CardBill> bills) => bills.fold(0, (s, x) => s + x.estimate);

  // 三井住友の確定 [smbc] に、Amazonマスターの分も入っている（合わせると、ぴったり合う）
  bool _includesAmazon(CardBill smbc) {
    if (smbc.rows.isEmpty) return false;
    final all = _withAmazon(smbc);
    return smbc.amount == _estimateOf(all) + _countedOutside(all);
  }

  List<CardBill> _withAmazon(CardBill smbc) =>
      [smbc, ...of(smbc.month).where((x) => billing.typeOf(x.card) == CardType.amazon && x.covered)];

  /// 請求 [b] の確定に、「この請求で数えた」と記録してあって、もうほかの所にある支払いも入っていそうか（入れると、差が半分より小さくなる）。
  /// 残っている中身は、その全部か、この確定で数えたと記録してあるものだけ（ほかは、あとから増えた）の、合う方
  bool includesMoved(CardBill b) {
    final at = confirmationOf(b);
    if (at == null) return false;
    final groups = [
      [at],
      ofCard(at.card, at.month),
      if (billing.typeOf(at.card) == CardType.smbc) _withAmazon(at),
    ];
    int? without, including;
    for (final g in groups) {
      final keys = {for (final x in g) ..._countedKeys(x.id, x.rows)};
      final counted = [for (final x in g) for (final c in x.contents) if (keys.contains(c.key)) c.amount].fold(0, (s, v) => s + v);
      final confirmed = g.fold(0, (s, x) => s + x.rows.fold(0, (s, p) => s + p.amount)), moved = _countedOutside(g);
      for (final contents in [_estimateOf(g), counted]) {
        final gap = confirmed - contents;
        if (without == null || gap.abs() < without) without = gap.abs();
        if (including == null || (gap - moved).abs() < including) including = (gap - moved).abs();
      }
    }
    return including! * 2 < without!;
  }

  // 請求 [bills] の確定で数えたと記録してある支払いのうち、[bills] の中身に無いもの（別のカード・口座振替に直した）の合計
  int _countedOutside(Iterable<CardBill> bills) => _countedBeside(
      {for (final b in bills) b.id: b.rows}, {for (final b in bills) for (final c in b.contents) c.key});

  int _countedBeside(Map<String, List<Payment>> rowsById, Set<String> contents) {
    final keys = {for (final MapEntry(key: id, value: rows) in rowsById.entries) ..._countedKeys(id, rows)}..removeAll(contents);
    return keys.fold(0, (sum, key) => sum + (billing.amountOf(key) ?? 0));
  }

  /// 請求 [b] で引いた・確定で数えたと記録してある支払いのうち、もう中身に無いものの合計
  int movedOutOf(CardBill b) => isHandled(b) ? _movedOutOf(b.id, {for (final c in b.contents) c.key}) : _countedOutside([b]);

  bool _isSmbcRow(CardBill b) => b.rows.isNotEmpty && billing.typeOf(b.card) == CardType.smbc;

  /// 請求 [b] の額が入っている確定のある請求（ふつうは自分。Amazonマスターなら三井住友・2 件の合計として届いた確定なら、その 1 件）
  CardBill? confirmationOf(CardBill b) {
    if (b.rows.isNotEmpty || !b.covered) return b.isConfirmed ? b : null;
    final all = of(b.month), smbc = all.where(_isSmbcRow);
    return all.where((o) => o.card == b.card && o.rows.isNotEmpty).firstOrNull ?? smbc.where(_includesAmazon).firstOrNull ?? smbc.firstOrNull;
  }

  /// [card] の [month] の [part] 件目に来ている確定の額が、何の分か分かっているか（新しく入ってきた支払いは、その確定に入っていないと言える）。
  /// 中身とぴったり合うか、中身の 1 つずつに「この確定で数えた」と記録してある（そのあとで一部を別のカードに直した請求）。
  /// 💡 三井住友の確定には Amazonマスターの分も入っているので、2 枚で 1 通として見る（Amazonマスターの請求がまだ無い月も）
  bool isAccounted(String card, DateTime month, int part) {
    final all = of(month), type = billing.typeOf(card), smbc = [for (final b in all) if (_isSmbcRow(b)) b];
    bool known(CardBill b) {
      final at = confirmationOf(b);
      return isExplained(b) || at != null && _isCountedAt(at.id, at.rows);
    }

    bool byAmazon() => all.any((b) => billing.typeOf(b.card) == CardType.amazon && b.covered && known(b));
    final own = all.where((b) => b.card == card && b.part == part).firstOrNull;
    if (own != null && !(own.covered && type == CardType.amazon)) return known(own);
    // Amazonマスターの分も入っているか、三井住友の分だけでちょうど合えば、分かっている
    return type == CardType.amazon && smbc.isNotEmpty && (byAmazon() || smbc.every(known));
  }

  // 請求・確定 → 「この確定で数えた」と記録してある支払い（引いた請求から動かした支払いの記録は、確定の額とは関係が無い）。
  // 💡 作ったときに決める（変える前の計算 PaymentUses に、変えたあとで聞くため。渡されるデータは、変えると中身も変わる）
  // ⚠️ デビットに直したカードの利用が確定（bank:…）を指すのは、入っているとみなしているだけ（bill_links.dart の _placesInBills）。
  //   中身が分かっているとは言えない（2026-12-26。クレジットに戻すと、確定に入っている定期を別に聞いていた）
  final Map<String, Set<String>> _countedAt;

  static Map<String, Set<String>> _countedPlaces(HouseholdData data, BillingRules billing) {
    final handled = data.handledDrawIds, unsure = {for (final p in data.payments) if (billing.isDebitUse(p)) paymentRef(p)};
    final out = <String, Set<String>>{};
    for (final MapEntry(key: key, value: at) in data.settledAt.entries) {
      if (!handled.contains(key) || handled.contains(at) || bankRowId(at) != null && unsure.contains(key)) continue;
      (out[at] ??= {}).add(key);
    }
    return out;
  }

  // 請求 [id] か、その確定 [rows] の 1 通で数えた支払い（BillCharge.key）
  Set<String> _countedKeys(String id, Iterable<Payment> rows) => {...?_countedAt[id], for (final p in rows) ...?_countedAt[bankDrawId(p)]};
  bool _isCountedAt(String id, Iterable<Payment> rows) => _countedKeys(id, rows).isNotEmpty;

  /// [card] の [month] の [part] 件目に来ている確定の明細（Amazonマスターなら、入っている三井住友の確定）。来ていなければ null
  List<Payment>? confirmingRowsOf(String card, DateTime month, int part) {
    final b = ofCard(card, month).where((b) => b.part == part && b.isConfirmed).firstOrNull;
    return b == null ? null : confirmationOf(b)?.rows ?? b.rows;
  }

  /// [b] と同じ確定に入っているかもしれない請求（同じ月の、同じカードの 2 件目・三井住友と Amazonマスター）
  Iterable<CardBill> sharing(CardBill b) {
    bool family(CardBill x) => const {CardType.smbc, CardType.amazon}.contains(billing.typeOf(x.card));
    return of(b.month).where((o) => o.card == b.card || family(o) && family(b));
  }

  /// 銀行の確定 [row] が入る請求の ID
  String idOfRow(Payment row) {
    final month = billing.billMonthOf(row).month;
    of(month);
    return _billOfRow[bankDrawId(row)] ?? cardBillId(row.cardName, month, 1);
  }

  /// 銀行の確定 [row] を済ませた処理と、その額（確認待ちの ID → 円）。合計が [row] の額に足りなければ、残りはまだ。
  /// ・確定そのものを処理した … bank:…。ほかの処理と合わせて 1 通になるときは、1 回ごとの額を記録してある（rowPayments）
  /// ・処理したあとで確定が届いた … 見込みの方の処理（card:・loan:・down:）。もう一度引かない
  /// ⚠️ 以前は「bank:… が処理済みなら、全額が済んでいる」としか見ていなかった。見込みで 1 万円、残りの 3 万円を確定で引いたあと、
  ///   1 万円の方を取り消しても、まだに戻らなかった（2026-12-26。R3）
  RowPayments paymentsOf(Payment row) {
    final id = bankDrawId(row);
    // 台帳にある確定は、デビットの利用として、もう残高から引いてある（公開中の版。debit_ledger.dart）
    if (foldedDebitKeys.contains(debitKeyOf(row))) return {id: row.amount};
    final month = billing.billMonthOf(row).month;
    // 確定が別の月の請求だと分かったら、前の月の請求に払った分は充てない
    bool isValid(String by) => handledDrawIds.contains(by) && (parseCardBillId(by)?.month ?? month) == month;
    final recorded = {
      for (final e in (parseRowPayments(rowPayments[id]) ?? const <String, int>{}).entries)
        if (isValid(e.key)) e.key: e.value,
    };
    if (handledDrawIds.contains(id) && !recorded.containsKey(id)) {
      // 全額を引いた。記録があるのに自分の分が無いのは、この記録を知らない版（公開中）の端末で、残りを引いたとき
      return {...recorded, id: row.amount - recorded.values.fold(0, (s, v) => s + v)};
    }
    if (recorded.isNotEmpty) return recorded;
    of(month);
    if (_settledRows[id] case final paid?) return paid;
    // 口座払いのローンの請求。頭金と月々が 1 通で来ることもあるので、処理した方だけを外す
    final loan = billing.loanForBankBillingName(row.cardName);
    if (loan == null || !loan.isFromAccount) return const {};
    final down = billing.isDownPaymentBill(row, loan) ? loan.downPayment : 0;
    // ⚠️ 確定で数えたことにしてある月は、この確定を引いたことにはならない（同じ月のほかの 1 通が、引かれないまま消える）
    bool isDrawn(String key) => handledDrawIds.contains(key) && bankRowId(settledAt[key] ?? '') == null;
    return {
      for (final (key, amount) in [(downPaymentDrawId(loan.id), down), (loanDrawId(loan.id, month), row.amount - down)])
        if (amount > 0 && isDrawn(key)) key: amount,
    };
  }

  /// 銀行の確定 [row] のうち、もう処理した額
  int settledPartOf(Payment row) {
    final paid = paymentsOf(row).values.fold(0, (s, v) => s + v);
    return paid < row.amount || row.amount < 0 ? paid : row.amount;
  }

  /// 請求 [b] は、もう全部引いたか（見込みで処理した・来ている確定を全部処理した）
  bool isPaid(CardBill b) {
    if (isHandled(b)) return true;
    final at = confirmationOf(b);
    return at != null && at.rows.isNotEmpty && (isHandled(at) || at.rows.every((p) => settledPartOf(p) >= p.amount));
  }

  /// 予想の [bills] のうち、分割払いの分（確定した請求は、確定額に含まれて内訳が分からないので数えない）
  static int installmentPartOf(Iterable<CardBill> bills) => bills
      .where((b) => !b.isConfirmed && b.kind == ExpenseKind.card)
      .expand((b) => b.charges)
      .where((c) => c.kind == ChargeKind.installment)
      .fold(0, (s, c) => s + c.amount);

  /// 請求の中身（大きい順。合計は [CardBill.amount]）。確定があれば確定の明細
  List<BillDetail> detailOf(CardBill b) => [
        if (b.rows.isNotEmpty)
          for (final p in b.rows) expense.paymentDetailOf(p)
        else if (!b.covered)
          for (final c in b.charges) c.detail,
      ]..sort((x, y) => y.amount.compareTo(x.amount));

  // ════════════ 組み立て ════════════

  // 利用の明細（請求の月ごと）
  late final Map<String, List<({Payment payment, BillLink? link})>> _usage = () {
    final out = <String, List<({Payment payment, BillLink? link})>>{};
    for (final p in payments) {
      if (p.source == PaymentSource.bank || p.infoOnly || billing.excludedFromDraw(p.cardName)) continue;
      (out[monthKey(billing.billMonthOfUsage(p))] ??= []).add((payment: p, link: billing.linkOf(paymentRef(p), p.cardName)));
    }
    return out;
  }();

  // 銀行の確定（請求の月ごと）
  late final Map<String, List<Payment>> _rows = () {
    final out = <String, List<Payment>>{};
    for (final p in payments) {
      if (p.source == PaymentSource.bank && !p.infoOnly) (out[monthKey(billing.billMonthOf(p).month)] ??= []).add(p);
    }
    return out;
  }();

  // 月が動かないもの（確定・ローン・定期・分割の 2 回目から）の行き先
  BillLink? _linkIn(String ref, String card, DateTime month) {
    final link = billing.linkOf(ref, card);
    return link == null || link.month != month ? null : link;
  }

  // 💡 ほかの所で済んだもの（口座・デビット・前のカードの請求で引いたあとで、このカードに直した）は、この請求の中身ではない。
  //   ⚠️ 処理済みの 2 件目の請求として残さない。あとから届いた確定が、その 2 件目のものとみなされて消える（2026-12-24）
  bool _isSettledElsewhere(String key, String billId) => handledDrawIds.contains(key) && settledAt[key] != billId;

  List<CardBill> _build(DateTime month) {
    final useMonth = DateTime(month.year, month.month - 1);
    final drafts = <String, Map<int, _Draft>>{};
    _Draft draft(String card, BillLink? link) {
      final d = (drafts[card] ??= {})[link?.part ?? 1] ??= _Draft();
      final date = link?.date;
      if (date != null && (d.date == null || date.isAfter(d.date!))) d.date = date;
      return d;
    }

    void add(String card, BillLink? link, BillCharge c) {
      if (_isSettledElsewhere(c.key, cardBillId(card, month, link?.part ?? 1))) return;
      final d = draft(card, link);
      (c.kind == ChargeKind.subscription ? d.subscriptions : d.charges).add(c);
    }

    final rows = _rows[monthKey(month)] ?? const <Payment>[];
    for (final p in rows) {
      final link = _linkIn(paymentRef(p), p.cardName, month), d = draft(p.cardName, link)..rows.add(p);
      if (link == null) d.late.add(p);
    }
    for (final (:payment, :link) in _usage[monthKey(month)] ?? const <({Payment payment, BillLink? link})>[]) {
      add(payment.cardName, link, BillCharge(paymentRef(payment), ChargeKind.usage, payment.amount, () {
        final d = expense.paymentDetailOf(payment);
        return (d.title, d.subtitle);
      }));
    }
    for (final i in installments) {
      final card = i.cardName.trim();
      if (card.isEmpty || billing.excludedFromDraw(card)) continue;
      final first = billing.firstBillMonthOf(i), start = i.startDate;
      // 何か月目の利用の分か（開始日の無い以前のデータは、前の月の分）
      final used = first == null || start == null
          ? useMonth
          : DateTime(start.year, start.month + (month.year - first.year) * 12 + month.month - first.month);
      final amount = i.amountIn(used, now: now);
      if (amount <= 0) continue;
      final ref = installmentPartRef(i.id, start == null ? monthKey(used) : i.countIn(used));
      add(card, _linkIn(ref, card, month),
          BillCharge(ref, ChargeKind.installment, amount, () => ('分割: ${i.name}', '分割 ${i.countLabelIn(used)}')));
    }
    for (final l in loans) {
      final n = l.countIn(useMonth);
      if (!l.isCardPayment || n == 0 || billing.excludedFromDraw(l.method)) continue;
      final ref = loanPartRef(l.id, n);
      add(l.method, _linkIn(ref, l.method, month),
          BillCharge(ref, ChargeKind.loan, l.amountForCount(n), () => ('ローン: ${l.name}', '$n/${l.totalCount}回目'), key: loanDrawId(l.id, month)));
    }
    for (final l in loans) {
      final d = l.downPaymentDate, card = l.downPaymentMethod;
      if (d == null || !l.hasDownPayment || l.isDownPaymentFromAccount || billing.excludedFromDraw(card)) continue;
      final link = billing.linkOf(downPaymentRef(l.id), card);
      if ((link?.month ?? billing.payMonthOf(card, d)) != month) continue;
      add(card, link,
          BillCharge(downPaymentRef(l.id), ChargeKind.downPayment, l.downPayment, () => ('頭金: ${l.name}', monthDay(d)), key: downPaymentDrawId(l.id)));
    }
    for (final s in subscriptions) {
      if (!s.isCardPayment || !s.isUsedIn(useMonth) || billing.excludedFromDraw(s.method)) continue;
      final ref = subscriptionRef(s.id, useMonth);
      add(s.method, _linkIn(ref, s.method, month),
          BillCharge(ref, ChargeKind.subscription, s.amount, () => ('定期: ${s.title}', '毎月${s.payDay}日'), key: subDrawId(s.id, useMonth)));
    }

    // 💡 Amazonマスターは三井住友の発行で、引き落としは三井住友の請求に含まれる。三井住友の確定があれば、別に数えない
    final smbcConfirmed = rows.any((p) => billing.typeOf(p.cardName) == CardType.smbc);
    // ⚠️ 先に、確定をそれぞれの請求に割り当てる（三井住友の 2 件目の確定まで、Amazonマスターの分も入った 1 件目のものとみなさない）
    final coveredOf = {for (final MapEntry(key: card, value: parts) in drafts.entries) card: _placeLateRows(parts)};
    final notInSmbc = smbcConfirmed ? _amazonNotInSmbc(month, drafts, coveredOf) : const <(String, int)>{};
    final out = <CardBill>[];
    for (final card in {...cardPaymentDays.keys.where(drafts.containsKey), ...drafts.keys}) {
      final parts = drafts[card]!;
      final inSmbc = smbcConfirmed && billing.typeOf(card) == CardType.amazon && parts.values.every((d) => d.rows.isEmpty);
      final covered = coveredOf[card]!;
      if (covered.isNotEmpty) {
        _settleLateRows(parts[1]!.late, {
          cardBillId(card, month, 1): parts[1]!.lateEstimate,
          for (final e in covered.entries) cardBillId(card, month, e.key): e.value.estimate,
        }, {for (final d in parts.values) ...d.keys});
      }
      for (final MapEntry(key: part, value: d) in parts.entries.toList()..sort((a, b) => a.key.compareTo(b.key))) {
        final id = cardBillId(card, month, part);
        for (final p in d.rows) {
          _billOfRow[bankDrawId(p)] = id;
          if (handledDrawIds.contains(id) && !(covered.isNotEmpty && d.late.contains(p))) _settledRows[bankDrawId(p)] = {id: p.amount};
        }
        out.add(CardBill(
          card: card,
          month: month,
          part: part,
          date: d.lastRowDate ?? d.date ?? billing.cardDrawDateOf(card, month),
          charges: d.charges,
          subscriptions: d.subscriptions,
          rows: d.rows,
          covered: inSmbc && !notInSmbc.contains((card, part)) || covered.containsKey(part),
        ));
      }
    }

    if (smbcConfirmed) _settleWithAmazon(month, drafts, out);

    // カードを決めていない分割払い。💡 どのカードの請求に入っているか分からないので、どれか 1 枚でも確定が来たら出さない
    //   （確定額に入っているかもしれない）
    final unassigned = [
      for (final i in installments)
        if (i.cardName.trim().isEmpty)
          if (i.amountIn(useMonth, now: now) case final amount when amount > 0)
            BillCharge(installmentPartRef(i.id, i.startDate == null ? monthKey(useMonth) : i.countIn(useMonth)), ChargeKind.installment, amount,
                () => (i.name, i.countLabelIn(useMonth))),
    ]..removeWhere((c) => _isSettledElsewhere(c.key, cardDrawId(kUnassignedInstallmentLabel, month)));
    if (unassigned.isNotEmpty && rows.isEmpty) {
      out.add(CardBill(
        card: kUnassignedInstallmentLabel,
        month: month,
        kind: ExpenseKind.unassignedInstallment,
        date: billing.cardDrawDateOf(kUnassignedInstallmentLabel, month),
        charges: unassigned,
      ));
    }
    return List.unmodifiable(out);
  }

  // 💡 2 件に分けたあとで、確定が届いたとき（2 枚をまとめたあとなど）。どの請求の確定かは書かれていないので、額で決める:
  //   1 件目だけの額・ほかの 1 件だけの額・全部を合わせた額の、いちばん近いもの（1 件目でないと言えるのは、差が半分より小さくなるとき。
  //   はっきりしない確定を、処理済みの 1 件のものとみなすと、引かれないまま消える）。
  //   ・ほかの 1 件の額なら、その請求の確定にする
  //   ・全部を合わせた額なら、確定に入っている請求（2 件目以降）を返す
  //   ⚠️ 分けたときにもう来ていた確定は、どの請求のものかが分かっているので、見直さない（行き先が書いてある。bill_links.dart）
  static Map<int, _Draft> _placeLateRows(Map<int, _Draft> parts) {
    final first = parts[1];
    if (first == null || first.late.isEmpty) return const {};
    final others = {for (final e in parts.entries) if (e.key > 1 && e.value.rows.isEmpty) e.key: e.value};
    // 何通か届いていれば、まず 1 通ずつ、額がちょうど合う請求へ（合計だけで見ると、もう 1 通が届いたとたんに、合っていた方も外れる）
    if (first.late.length > 1) {
      for (final MapEntry(key: part, value: d) in others.entries.toList()) {
        bool fits(int amount) => amount > 0 && amount == d.estimate;
        final same = [for (final p in first.late) if (fits(p.amount)) p];
        if (same.length != 1 || fits(first.lateEstimate) || others.values.where((o) => fits(o.estimate)).length > 1) continue;
        d.rows.addAll(same);
        first.rows.remove(same.single);
        first.late.remove(same.single);
        others.remove(part);
      }
      if (_isEmptied(parts)) return const {};
    }
    if (others.isEmpty) return const {};
    final confirmed = first.late.fold(0, (s, p) => s + p.amount), base = first.lateEstimate;
    var gap = (confirmed - base).abs();
    _Draft? only;
    for (final d in others.values) {
      final g = (confirmed - d.estimate).abs();
      if (g < gap) (gap, only) = (g, d);
    }
    final all = (confirmed - others.values.fold(base, (s, d) => s + d.estimate)).abs(), first1 = (confirmed - base).abs();
    if (all < gap && all * 2 < first1) return others;
    if (only != null && gap * 2 < first1) {
      only.rows.addAll(first.late);
      first.rows.removeWhere(first.late.contains);
      first.late.clear();
      _isEmptied(parts);
    }
    return const {};
  }

  // 1 件目に何も残っていなければ、外す
  static bool _isEmptied(Map<int, _Draft> parts) {
    final d = parts[1]!;
    if (d.rows.isNotEmpty || d.charges.isNotEmpty || d.subscriptions.isNotEmpty) return false;
    parts.remove(1);
    return true;
  }

  // 💡 三井住友の確定に入っていない、Amazonマスターの 2 件目以降の請求（カードと番号）。確定が来たあとで、別のカードの利用を
  //   Amazonマスターに直した・まとめたときなど。額で決める: その請求を除いた方が、差が半分より小さくなるなら、入っていない。
  //   確定で数えた支払いを記録してある月なら、額ではなく、その記録で決める
  Set<(String, int)> _amazonNotInSmbc(DateTime month, Map<String, Map<int, _Draft>> drafts, Map<String, Map<int, _Draft>> coveredOf) {
    var rest = 0, recorded = false;
    final sure = <int>[], others = <(String, int), int>{};
    for (final MapEntry(key: card, value: parts) in drafts.entries) {
      final type = billing.typeOf(card);
      if (type != CardType.smbc && type != CardType.amazon) continue;
      for (final MapEntry(key: part, value: d) in parts.entries) {
        if (type == CardType.smbc && d.rows.isNotEmpty) {
          recorded = recorded || _isCountedAt(cardBillId(card, month, part), d.rows);
          rest += d.rows.fold(0, (s, p) => s + p.amount) - d.estimate;
        } else if (type == CardType.smbc && coveredOf[card]!.containsKey(part)) {
          rest -= d.estimate;
        } else if (type == CardType.amazon && d.rows.isEmpty) {
          part == 1 ? sure.add(d.estimate) : others[(card, part)] = d.estimate;
        }
      }
    }
    if (recorded) return others.keys.toSet(); // 確定で数えたものは、もうここには無い（_isSettledElsewhere）
    rest -= sure.fold(0, (s, v) => s + v);
    if (others.isEmpty || others.length > 6) return const {};
    final keys = [...others.keys], all = (rest - others.values.fold(0, (s, v) => s + v)).abs();
    var gap = all, best = const <(String, int)>{};
    for (var out = 1; out < 1 << keys.length; out++) {
      final left = {for (var i = 0; i < keys.length; i++) if (out & 1 << i != 0) keys[i]};
      final g = (rest - others.entries.fold(0, (s, e) => left.contains(e.key) ? s : s + e.value)).abs();
      if (g < gap) (gap, best) = (g, left);
    }
    return gap * 2 < all ? best : const {};
  }

  // 💡 三井住友とAmazonマスターの見込みを別々に処理したあとで、2 つを合わせた確定が届いたとき、処理した方の分だけ外す
  //   ⚠️ 以前は三井住友の印だけを見ていて、Amazonマスターだけ処理してあると全額をもう一度引き、三井住友だけ処理してあると
  //     Amazonマスターの分が引かれないまま消えた（2026-12-24）
  void _settleWithAmazon(DateTime month, Map<String, Map<int, _Draft>> drafts, List<CardBill> out) {
    final amazon = {for (final b in out) if (b.covered && billing.typeOf(b.card) == CardType.amazon) b.id: b.estimate}
      ..removeWhere((_, amount) => amount <= 0);
    if (amazon.isEmpty) return;
    final total = amazon.values.fold(0, (s, v) => s + v);
    final contents = {
      for (final parts in drafts.values)
        for (final d in parts.values) ...d.keys,
    };
    // 三井住友のカードが 2 枚以上あれば、合わせた額にいちばん近いもの
    ({String card, List<Payment> rows, int own, int gap})? best;
    for (final MapEntry(key: card, value: parts) in drafts.entries) {
      final d = parts[1];
      if (billing.typeOf(card) != CardType.smbc || d == null) continue;
      // どの請求のものか書いてある確定も同じ（⚠️ 見ないと、三井住友の分だけ引いてあるときに、全額済みとみなして、残りが消える）
      final isLinked = d.late.isEmpty, rows = isLinked ? d.rows : d.late;
      if (rows.isEmpty || !isLinked && parts.length > 1) continue;
      // この確定で数えたと記録してある支払いも足す（⚠️ 足さないと、あとから Amazonマスターにまとめた別の請求で引いた分を、この確定から外す）
      final own = (isLinked ? d.estimate : d.lateEstimate) + _countedBeside({cardBillId(card, month, 1): rows}, contents);
      final confirmed = rows.fold(0, (s, p) => s + p.amount), alone = (confirmed - own).abs(), gap = (confirmed - own - total).abs();
      if (gap < alone && (best == null || gap < best.gap)) best = (card: card, rows: rows, own: own, gap: gap);
    }
    if (best == null) return;
    final id = cardDrawId(best.card, month);
    var own = best.own;
    if (own <= 0) own = best.rows.fold(0, (s, p) => s + p.amount) - total; // 通知の来ないカード。Amazonマスターの残りの全部
    for (final p in best.rows) {
      if (!handledDrawIds.contains(bankDrawId(p))) _settledRows.remove(bankDrawId(p));
    }
    _settleLateRows(best.rows, {id: own, ...amazon}, contents);
  }

  // あとから届いた確定 [late] が、請求 [amounts]（ID → 見込みの額）を合わせたものなら、処理済みの分だけ、確定の行から外す
  //   （額の同じ行があれば、その行。残りは前から順に）
  //   💡 済ませた額は、引いたときの額（履歴）。⚠️ いまの見込みから数え直すと、定期の値段を直しただけで、もう引いた額が変わる。
  //     そのあとで別のカードに直した支払いの分は、この確定には入っていないので、除く
  void _settleLateRows(List<Payment> late, Map<String, int> amounts, Set<String> contents) {
    final due = {for (final e in amounts.entries) if (e.value > 0) e.key: e.value};
    final done = {for (final e in due.entries) if (handledDrawIds.contains(e.key)) e.key: switch (_drawn[e.key]) { final v? => v - _movedOutOf(e.key, contents), null => e.value }}
      ..removeWhere((_, amount) => amount <= 0);
    if (done.isEmpty) return;
    // もう 1 通の確定に充てたと記録してある分（rowPayments）は、もう使ってある
    for (final p in late) {
      parseRowPayments(rowPayments[bankDrawId(p)])?.forEach((by, amount) => done.update(by, (v) => v > amount ? v - amount : 0, ifAbsent: () => 0));
    }
    done.removeWhere((_, amount) => amount <= 0);
    final left = {
      for (final p in late)
        if (!_settledRows.containsKey(bankDrawId(p)) && !rowPayments.containsKey(bankDrawId(p))) p: p.amount,
    };
    void put(Payment p, String id, int amount) {
      final paid = _settledRows[bankDrawId(p)] ??= {};
      paid[id] = (paid[id] ?? 0) + amount;
      left[p] = left[p]! - amount;
    }

    for (final MapEntry(key: id, value: amount) in done.entries.toList()) {
      final same = left.keys.where((p) => p.amount == amount && left[p] == amount).firstOrNull;
      if (same == null) continue;
      put(same, id, amount);
      done.remove(id);
    }
    for (var MapEntry(key: id, value: amount) in done.entries) {
      for (final p in left.keys) {
        final part = amount < left[p]! ? amount : left[p]!;
        if (part <= 0) continue;
        put(p, id, part);
        amount -= part;
      }
    }
    if (due.keys.any((id) => !handledDrawIds.contains(id))) return;
    for (final p in left.keys) {
      if (left[p] != 0) put(p, due.keys.last, left[p]!); // 全部処理してある。見込みと確定の額の差は、聞かない
    }
  }

  // 請求 [id] で引いたあとで、別のカード・口座振替に直した支払いの合計（[contents]: まだ入っている支払い）
  int _movedOutOf(String id, Set<String> contents) => settledAt.entries
      .where((e) => e.value == id && handledDrawIds.contains(e.key) && !contents.contains(e.key))
      .fold(0, (sum, e) => sum + (billing.amountOf(e.key) ?? 0));

  /// 見込みで処理した請求 [id] に払った額（引いた額から、そのあとで動かした支払いを除く。「入っている」と確かめただけなら、見込みの額）。
  /// 見込みで処理した請求でなければ null
  int? paidByEstimate(String id) {
    final at = parseCardBillId(id);
    if (at == null || !handledDrawIds.contains(id)) return null;
    final month = of(at.month);
    if (_drawn[id] case final drawn?) return drawn - _movedOutOf(id, {for (final b in month) for (final c in b.contents) c.key});
    return month.where((b) => b.id == id).firstOrNull?.estimate;
  }

  /// 確認待ちの [id] で残高から引いた額（引いていなければ null。「入っている」と確かめただけのときも）
  int? drawnFor(String id) => _drawn[id];

  late final Map<String, int> _drawn = () {
    final out = <String, int>{};
    for (final e in balanceHistory) {
      final id = e.sourceKey;
      if (id != null && e.kind == BalanceEntryKind.draw && !e.recordOnly) out[id] = (out[id] ?? 0) + e.amount;
    }
    return out;
  }();
}

class _Draft {
  final List<BillCharge> charges = [], subscriptions = [];
  final List<Payment> rows = [];
  final List<Payment> late = []; // rows のうち、どの請求のものか書いていないもの
  DateTime? date;

  int get estimate => CardBill(card: '', month: DateTime(0), date: DateTime(0), charges: charges, subscriptions: subscriptions).estimate;

  Iterable<String> get keys => [...charges, ...subscriptions].map((c) => c.key);

  /// あとから届いた確定と比べる額（ほかの確定がもうあれば、中身はそちらに入っている）
  int get lateEstimate => rows.length > late.length ? 0 : estimate;

  DateTime? get lastRowDate {
    DateTime? last;
    for (final p in rows) {
      final d = DateTime(p.paymentDate.year, p.paymentDate.month, p.paymentDate.day);
      if (last == null || d.isAfter(last)) last = d;
    }
    return last;
  }
}
