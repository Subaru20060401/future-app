// 💡 カードの請求（ひと月に口座から落ちる 1 件ずつ）。docs/bill-and-debit-design.md §4
//   予想の行・確認待ち・カレンダー・引き落としの明細は、全部ここで作った請求から出す。
//   ⚠️ 以前は、予想は「利用月の支出の内訳」と「締め期間の集計」から、確認待ちは設定したカードの一覧から、カレンダーは銀行の確定の
//     合計から、と別々に作っていて、額・日・出る／出ないが食い違った（2026-12-24。F8・F9）
//   ・請求 1 件は「カード × 請求の月 × 何件目か」（ID は cardBillId）。ふだんは月に 1 件。2 件目以降は、2 枚をまとめる前に別々に落ちた請求、
//     処理したあとで分かった利用など、処理の状態を別に持つもの
//   ・中身が何月の請求に入るかは、カードの設定（締め日）から決まる。処理済みなどで動かしてはいけないものだけ、行き先を記録している（bill_link.dart）
//   ・銀行の確定が来ていれば、確定の額が正本（見込みの中身は足さない）
import 'dart:math';

import '../household/debit_ledger.dart';
import '../household/household_data.dart';
import '../models/models.dart';
import '../pending/draw_ids.dart';
import '../rules/bill_link.dart';
import '../rules/billing_rules.dart';
import '../rules/card_type.dart';
import '../rules/date_keys.dart';
import '../rules/difference_records.dart';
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
    this.coveredBy,
  });

  final String card;
  final DateTime month; // 請求の月（その月の 1 日）。休みで翌月に落ちても変わらない
  final int part; // その月の何件目か
  final ExpenseKind kind; // card か unassignedInstallment（カードを決めていない分割払い）
  final DateTime date; // 落ちる日（確定があれば、いちばん遅い確定の日。確定の 1 通ずつの日は rows）
  final List<BillCharge> charges; // 見込みの中身（カード払いの定期を除く）
  final List<BillCharge> subscriptions; // カード払いの定期（予想では 1 件ずつ別の行にする）
  final List<Payment> rows; // 銀行の引落確定
  final String? coveredBy; // 額が、ほかの請求の確定に入っているなら、その請求の ID

  String get id => cardBillId(card, month, part);
  bool get covered => coveredBy != null;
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
        coveredBy: coveredBy,
      );

  /// 確定の額に、中身に無い [extra] も入っていそうか（中身が分からない確定なら、入っている）。
  /// ⚠️ 入れると差が半分より小さくなって、確定の額をはみ出さないときだけ。少し近づくだけで入れると、別に引かれる支払いが、引かれないまま消える
  /// [paid]: もう引いた確定。中身が分からなくても、額で入っていたと言えるときだけ（⚠️ 7,900 円の確定を引いたあとで締め日を変えると、そこに入った
  /// まだの 38,610 円が、引かれないまま消えた。2026-12-27。乱数のテスト）
  bool mayInclude(int extra, {bool paid = false}) =>
      rows.isNotEmpty &&
      !_isOver(amount - estimate, estimate, extra) &&
      (!hasContents && !paid || (amount - estimate - extra).abs() * 2 < (amount - estimate).abs());

  /// 確定の額が、中身に [extra] を足した額とほぼ同じか（足す前より近い）。使っているカードどうしをまとめるときは、こちらで見る
  /// （⚠️ 確定は、ふつう 1 枚ごとに届く。近づくだけで入れると、もう 1 枚のまだの 2,698 円が、7,040 円の確定に紛れて、引かれないまま消えた。
  /// 2026-12-27。乱数のテスト）
  bool isNearly(int extra) => mayInclude(extra, paid: true) && (amount - estimate - extra).abs() <= confirmedMargin(estimate + extra);

  static int _sum(List<BillCharge> list) => list.fold(0, (s, c) => s + c.amount);
  static int _positive(int v) => v > 0 ? v : 0; // 返金の方が多い月は、引き落とし無し
}

/// 見込みの中身 [estimate] 円の確定で、額がどこまで違っていてよいか。💡 分割の手数料・ローンの端数・割引で、数円〜数百円はずれる
int confirmedMargin(int estimate) => min(1000, max(100, estimate ~/ 20));

// 中身 [estimate] 円の確定（差は [gap] 円）に、もう [extra] 円は入りきらないか。⚠️ 17,900 円の確定（分かっている中身は 11,000 円）に、まだの
//   20,000 円を移すと、入っているかもしれないとみなして、引かれないまま消えた（2026-12-27。独立レビュー）
bool _isOver(int gap, int estimate, int extra) => extra - gap > confirmedMargin(estimate + extra);

class CardBills with HouseholdView {
  CardBills(this.data, this.now, this.billing, this.expense)
      : _countedAt = _countedPlaces(data, billing),
        _enteredAt = {for (final e in data.chargeLinks.entries) if (refOfEntered(e.key) != null) e.key: e.value};

  @override
  final HouseholdData data;
  final DateTime now;
  final BillingRules billing;
  final ExpenseCalc expense;

  final Map<String, List<CardBill>> _memo = {};
  final Map<String, RowPayments> _settledRows = {}; // 確定の行（bankDrawId）→ 見込みの方で処理した分（請求の ID → 額）
  final Map<String, String> _billOfRow = {}; // 確定の行（bankDrawId）→ 請求の ID
  final Map<String, Set<String>> _apart = {}; // 三井住友の、確定の来ている請求の ID → その確定に入っていない Amazonマスターの請求の ID
  final Map<String, Set<String>> _over = {}; // 同じく → それだけでも入りきらないもの（overIn）
  final Map<String, List<BillCharge>> _settledElsewhere = {}; // 請求の ID → いまはここに入る設定だが、ほかの所で済んだ支払い

  /// [month] の請求の全部（設定したカードの順、そのあとに、設定していないカードなど）
  List<CardBill> of(DateTime month) => _memo[monthKey(month)] ??= _build(DateTime(month.year, month.month));

  /// [card] の [month] の請求（ふだんは 0 か 1 件）
  List<CardBill> ofCard(String card, DateTime month) => [for (final b in of(month)) if (b.card == card) b];

  /// 利用の明細 [p] が入っている請求（銀行の確定・記録のみ・請求の無いカードは null）
  CardBill? billOf(Payment p) => p.source == PaymentSource.bank
      ? null
      : ofCard(p.cardName, billing.billMonthOfUsage(p)).where((b) => b.charges.any((c) => c.ref == paymentRef(p))).firstOrNull;

  bool isHandled(CardBill b) => handledDrawIds.contains(b.id);

  /// 請求 [b] に入る設定だが、ほかの請求の見込みで引いてある支払い（引いたあとで、このカードに直した）→ その請求の ID ごとの合計
  Map<String, int> drawnElsewhere(CardBill b) {
    of(b.month);
    final out = <String, int>{};
    for (final c in _settledElsewhere[b.id] ?? const <BillCharge>[]) {
      final at = settledAt[c.key];
      if (at != null && parseCardBillId(at)?.month == b.month && drawnFor(at) != null) out[at] = (out[at] ?? 0) + c.amount;
    }
    return out;
  }

  /// 確定が来ている請求 [b] の中身（その確定で数えたと記録してあって、もうほかの所にある支払いも足す）が、確定の額とぴったり合うか
  /// （中身はもう引かれたと言える）。
  /// 💡 通知の来ない利用があると合わない。そのときは、中身がどこまで入っているかは分からない（確定の額だけが正しい）
  bool isExplained(CardBill b) {
    if (!b.isConfirmed) return false;
    final month = of(b.month), own = month.where((x) => x.card == b.card), type = billing.typeOf(b.card);
    if (b.rows.isNotEmpty && b.amount == b.estimate + _countedOutside([b])) return true;
    if (type == CardType.smbc && _includesAmazon(b)) return true;
    if (type == CardType.amazon && b.rows.isEmpty) return month.any((x) => x.id == b.coveredBy && _isSmbcRow(x) && _includesAmazon(x));
    return isPaidTogether(own);
  }

  /// 同じカードの同じ月の請求 [own] が、2 件の合計として届いた確定と、ぴったり合うか
  bool isPaidTogether(Iterable<CardBill> own) =>
      own.length > 1 && own.fold(0, (s, x) => s + x.amount) == _estimateOf(own) + _countedOutside(own);

  static int _estimateOf(Iterable<CardBill> bills) => bills.fold(0, (s, x) => s + x.estimate);

  // 三井住友の確定 [smbc] に、Amazonマスターの分も入っている（合わせると、ぴったり合う）
  bool _includesAmazon(CardBill smbc) {
    if (smbc.rows.isEmpty) return false;
    final all = _withAmazon(smbc);
    return smbc.amount == _estimateOf(all) + _countedOutside(all);
  }

  // [smbc] と、その確定に入っているかもしれない請求（Amazonマスターの分・2 件の合計として届いた、もう 1 件）。
  // ⚠️ 三井住友が 2 枚のとき、どちらの確定に入っているかは、額だけでは決まらないことがある。もう 1 枚の方に入っていることにした分も足して、合う方で
  //   見る（足さないと、余りが広く見えて、まだの家賃 5,706 円が入って消える。2026-12-27。乱数のテスト）
  List<CardBill> _withAmazon(CardBill smbc) =>
      [smbc, ...of(smbc.month).where((x) => x.coveredBy == smbc.id || x.covered && billing.typeOf(x.card) == CardType.amazon)];

  /// 確定の来ている請求 [b] を、その確定に入っているほかの請求（Amazonマスターの分など）・数えたと記録してあって、もうほかの所にある支払いと
  /// 合わせて、1 件として見る（[b] の中身だけの方が額に近ければ、[b] だけで）。
  /// ⚠️ [b] の中身だけで見ると、Amazonマスターの 4,100 円が入っている分まで「余り」に見えて、まだの 5,700 円が入って消える（2026-12-27。独立レビュー）
  CardBill wholeOf(CardBill b) {
    if (b.rows.isEmpty) return b;
    CardBill view(List<CardBill> group) => CardBill(card: b.card, month: b.month, date: b.date, rows: b.rows, charges: [
          for (final x in group) ...x.contents,
          if (_countedOutside(group) case final moved when moved != 0) BillCharge('', ChargeKind.usage, moved, () => ('', '')),
        ]);
    int gap(CardBill x) => (x.amount - x.estimate).abs();
    final own = view([b]), whole = view(_withAmazon(b));
    return gap(whole) < gap(own) ? whole : own;
  }

  // 請求 [b] の額が入っている確定の額と、その中身（数えたと記録してあって、もうほかの所にある支払いも足す）の差のうち、いちばん近いもの。
  // [has]: その数え方に [b] の中身も入っているか（三井住友の分だけで合うなら、Amazonマスターの分は入っていない）。[contents]: 中身の合計。
  // [isIn] の中身だけを数える
  ({int gap, bool has, int contents})? _gapOf(CardBill b, bool Function(CardBill b, BillCharge c) isIn) {
    final at = confirmationOf(b);
    if (at == null) return null;
    ({int gap, bool has, int contents})? best;
    for (final g in [
      [at],
      // 2 件の合計として届いた 1 通（⚠️ 別に分けてある 1 件は足さない。2 通の余り・別に引く支払いまで足すと、入りきるかを間違えて、まだの
      //   支払いが消える）
      [for (final x in ofCard(at.card, at.month)) if (x.id == at.id || x.covered) x],
      if (billing.typeOf(at.card) == CardType.smbc) _withAmazon(at),
    ]) {
      final out = [for (final x in g) for (final c in x.contents) if (!isIn(x, c)) c.amount].fold(0, (s, v) => s + v);
      final rowsOf = {for (final x in g) x.id: x.rows}, beside = _paidBeside(rowsOf, const {});
      var contents = _estimateOf(g) + _countedOutside(g) + _amountIn(beside) - out, gap = g.fold(0, (s, x) => s + x.amount) - contents;
      final moved = _nearer(gap, _drawnAndMoved(rowsOf, {for (final x in g) for (final c in x.contents) c.key}, beside));
      contents += moved;
      gap -= moved;
      if (best == null || gap.abs() < best.gap.abs()) best = (gap: gap, has: g.any((x) => x.id == b.id), contents: contents);
    }
    return best;
  }

  /// 請求 [b] の中身 [c] は、まだのまま、来ている確定に入れたものか（入っていると分かったわけではない。enteredRef）
  bool isEntered(CardBill b, BillCharge c) =>
      b.isConfirmed && _isSame(enteredPlaceOf(_enteredAt, c.ref, b.month, b.card), b) && !isHandled(b) && !isExplained(b);

  static bool _isSame(BillLink? at, CardBill b) => at != null && cardBillId(at.card, at.month, at.part) == b.id;

  bool _isKnownIn(CardBill b, BillCharge c) => !isEntered(b, c);

  /// 請求 [b] の中身の 1 つ（[amount] 円）は、来ている確定で数えたと言えるか（中身の合計と確定の額の差が、その 5% まで・1,000 円まで）。
  /// 💡 分割の手数料・ローンの端数は見積もりなので、確定の額と数円〜数百円ずれるのがふつう。⚠️ ぴったり合うときだけにしていて、8,300 円の
  ///   回が入った 17,205 円の確定（見込みは 17,505 円）から、その分割を別のカードに直すと、もう一度引いていた（2026-12-27。独立レビュー）。
  /// ⚠️ 差が大きいのに数えたことにすると、間違えて移して戻しただけの、まだの支払いが、引かれないまま消える
  bool counts(CardBill b, int amount) {
    if (countsAll(b)) return true;
    final at = _gapOf(b, _isKnownIn);
    return at != null && at.has && at.gap.abs() <= 1000 && at.gap.abs() * 20 <= amount;
  }

  /// 請求 [b] の中身の全部（isEntered のものを除く）を、来ている確定で数えたと言えるか。差が、中身の合計の 5% まで・1,000 円まで（か 100 円
  /// まで）で、どの 1 つを除いても、差が倍より大きくなる（除いた方が合いそうなものがあれば、それは入っていないのかもしれない）
  bool countsAll(CardBill b) {
    if (isExplained(b)) return true;
    final at = _gapOf(b, _isKnownIn), known = [for (final c in b.contents) if (_isKnownIn(b, c)) c];
    // 三井住友と Amazonマスターの 1 通なら、2 枚の中身の合計で見る（⚠️ その 1 枚の中身だけで見ると、もう払った分をもう一度聞く。2026-12-27）
    if (at == null || !at.has || known.isEmpty || at.gap.abs() > confirmedMargin(at.contents)) return false;
    return known.every((c) => at.gap.abs() * 2 < (at.gap + c.amount).abs());
  }

  /// 来ている確定に、新しく入ってきた支払い（[amount] 円）は入っていないと言えるか（足すと、確定の額との差が倍より大きくなる・確定の額を
  /// はみ出す）。中身が 1 つも分からない確定なら、はみ出すときだけ。[entering]: もう中身に入っている、その支払い（BillCharge.key）
  bool excludes(CardBill b, int amount, {Set<String> entering = const {}}) {
    final at = _gapOf(b, (_, c) => !entering.contains(c.key));
    return at != null && (_isOver(at.gap, at.contents, amount) || at.contents != 0 && at.gap.abs() * 2 < (at.gap - amount).abs());
  }

  /// 請求 [b] に新しく入ってきた支払い（[amount] 円。[entering]＝BillCharge.key）は、確定の額に入りきらないか
  bool excludesOver(CardBill b, int amount, Set<String> entering) {
    final at = _gapOf(b, (_, c) => !entering.contains(c.key));
    return at != null && _isOver(at.gap, at.contents, amount);
  }

  /// 請求 [b] に戻ってきた支払い [entering] は、確定の額に入りきるか
  bool fitsIn(CardBill b, List<BillCharge> entering) =>
      b.isConfirmed && !excludesOver(b, entering.fold(0, (s, c) => s + c.amount), {for (final c in entering) c.key});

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
      final confirmed = g.fold(0, (s, x) => s + x.rows.fold(0, (s, p) => s + p.amount));
      // 請求ではなく、その確定の 1 通で数えたと書いてあるもの（_pinCounted）は、入っていると分かっている（もう引いた確定でも）。
      // ⚠️ 動かした支払いと一緒に比べると、Amazonマスターの分 61,816 円だけの確定に、返した動画 14,604 円も入ったことになって消える（2026-12-27。乱数）
      final inside = {for (final x in g) for (final c in x.contents) c.key}, rows = [for (final x in g) ...x.rows];
      final sure = {for (final p in rows) ...?_countedAt[bankDrawId(p)]}..removeAll(inside);
      final outside = {for (final x in g) ..._countedKeys(x.id, x.rows)}..removeAll({...inside, ...sure});
      final int known = _sumOf(sure), moved = _sumOf(outside);
      for (final contents in [_estimateOf(g) + known, counted + known]) {
        final gap = confirmed - contents;
        if (without == null || gap.abs() < without) without = gap.abs();
        if (including == null || (gap - moved).abs() < including) including = (gap - moved).abs();
      }
    }
    return including! * 2 < without!;
  }

  /// 請求 [b] から動かした支払い [moved] のうち、来ている確定に入っているもの。残っている中身と合わせて、確定の額とぴったり合う組が 1 つだけあるとき
  /// （無い・いくつもある・多すぎるなら null）
  Set<String>? movedInto(CardBill b, Set<String> moved) {
    final at = confirmationOf(b);
    if (at == null || moved.isEmpty || moved.length > 8) return null;
    final g = billing.typeOf(at.card) == CardType.smbc ? _withAmazon(at) : [at], inside = {for (final x in g) for (final c in x.contents) c.key};
    final known = {for (final x in g) ..._countedKeys(x.id, x.rows)}..removeAll({...inside, ...moved});
    final rest = g.fold(0, (s, x) => s + x.rows.fold(0, (s, p) => s + p.amount)) - _estimateOf(g) - _sumOf(known);
    final keys = [...moved], fits = <Set<String>>[];
    for (var bits = 1; bits < 1 << keys.length; bits++) {
      final part = {for (var i = 0; i < keys.length; i++) if (bits & 1 << i != 0) keys[i]};
      if (_sumOf(part) == rest) fits.add(part);
    }
    return fits.length == 1 ? fits.single : null;
  }

  // 請求 [bills] の確定で数えたと記録してある支払いのうち、[bills] の中身に無いもの（別のカード・口座振替に直した）の合計
  int _countedOutside(Iterable<CardBill> bills) => _countedBeside(
      {for (final b in bills) b.id: b.rows}, {for (final b in bills) for (final c in b.contents) c.key});

  int _countedBeside(Map<String, List<Payment>> rowsById, Set<String> contents) {
    return _sumOf({for (final MapEntry(key: id, value: rows) in rowsById.entries) ..._countedKeys(id, rows)}..removeAll(contents));
  }

  int _sumOf(Iterable<String> keys) => keys.fold(0, (sum, key) => sum + (billing.amountOf(key) ?? 0));

  // 請求（ID → 確定の行 [rowsById]）か、その確定で引いてあって、そのあとで別のカード・口座振替に直した支払い（[contents] に無いもの）の合計。
  // 💡 直す前に届いていた確定には入っているが、直したあとで届いた確定には入っていない。どちらかは書かれていないので、差 [gap] が小さくなる
  //   ときだけ、確定に入っているとみなす（_nearer）。⚠️ 見ないと、引いた動画 3,000 円の分が「確定の余り」に見えて、まだの 2,000 円が入って
  //   消える（2026-12-27。独立レビュー）
  int _drawnAndMoved(Map<String, List<Payment>> rowsById, Set<String> contents, Map<String, int> beside) {
    final places = {
      for (final MapEntry(key: id, value: rows) in rowsById.entries) ...[
        id,
        for (final p in rows) ...?parseRowPayments(rowPayments[bankDrawId(p)])?.keys, // その確定に充てた、もう中身の無い請求も
      ],
    }..removeWhere((at) => bankRowId(at) != null || beside.containsKey(at)); // 確定の 1 通で数えたもの・ほかの請求の分は、入っていると分かっている
    return settledAt.entries
        .where((e) => places.contains(e.value) && handledDrawIds.contains(e.value) && handledDrawIds.contains(e.key) && !contents.contains(e.key))
        .fold(0, (sum, e) => sum + (billing.amountOf(e.key) ?? 0));
  }

  // 確定の行 [rowsById] に充てたと書いてある（rowPayments）、もうその組でない請求（Amazonマスターを別のカードにまとめた・支払い方を直した）→ 充てた額。
  // その分は、確定に入っていると分かっている。[others]: 入っているかを、これから決める請求。
  // ⚠️ 見ないと、全部引いた 7,000 円の確定の、別のカードにまとめた 4,000 円が「余り」に見えて、まだの 2,000 円が入って消える（2026-12-27。乱数）
  Map<String, int> _paidBeside(Map<String, List<Payment>> rowsById, Set<String> others) {
    final out = <String, int>{};
    for (final rows in rowsById.values) {
      for (final p in rows) {
        _chargedTo(p, _recordedOf(p)).forEach((by, amount) {
          if (parseCardBillId(by) == null || rowsById.containsKey(by) || others.contains(by) || !handledDrawIds.contains(by)) return;
          out[by] = (out[by] ?? 0) + amount;
        });
      }
    }
    return out;
  }

  // 確定 [row] の記録から、どの処理が何円分を済ませたか。請求を作っている途中で使うので、その 1 通の額だけを見る（recordedOf）
  RowPayments _recordedOf(Payment row) => switch (parseRowRecord(rowPayments[bankDrawId(row)])) {
        final r? => settledAmounts(r, (then) => _isIn(then, _stateOf([row]))),
        null => const {},
      };

  /// 確定 [row] の請求のいまの様子: 来ている確定（確定の ID → 額）と、多く引いた分を残高に戻した行（履歴の行の ID → 額）
  Map<String, int> stateOf(Payment row) {
    final id = idOfRow(row), bill = of(billing.billMonthOf(row).month).where((b) => b.id == id).firstOrNull;
    return _stateOf({row, ...?bill?.rows});
  }

  Map<String, int> _stateOf(Iterable<Payment> rows) => {
        for (final p in rows) ...{
          bankDrawId(p): p.amount,
          for (final MapEntry(key: entry, value: back) in (parseDifferenceNote(billDifferences[bankDrawId(p)])?.returned ?? const {}).entries)
            entry: back.values.fold(0, (sum, v) => sum + v),
        },
      };

  // いまの様子 [now] に、確かめたとき [then] に無かったものが無く、額も変わっていないか
  // 💡 ほかの確定がなくなった・戻したのを取り消しただけなら、残っているものについて確かめたことは変わらない
  static bool _isIn(Map<String, int> then, Map<String, int> now) => now.entries.every((e) => then[e.key] == e.value);

  /// 出ていた額と違う額で引いた処理で、いまも、出ていた額が済んだと言えるもの（SettledAs。確定の ID → 処理の ID）
  Map<String, Set<String>> get stillSettled => {
        for (final p in payments)
          if (p.source == PaymentSource.bank)
            if (parseRowRecord(rowPayments[bankDrawId(p)]) case final r? when r.settled.isNotEmpty)
              bankDrawId(p): {for (final by in r.settled.keys) if (isStillSettled(r, by, (then) => _isIn(then, stateOf(p)))) by},
      };

  /// 済ませた額 [paid] のうち、いまの確定 [row] に充てる分（確定の額があとから減っていれば、その額まで）
  static RowPayments _chargedTo(Payment row, RowPayments paid) =>
      paid.isEmpty || isPossiblePayments(paid, amount: row.amount) ? paid : fittedPayments(paid, row.amount);

  static int _amountIn(Map<String, int> paid) => paid.values.fold(0, (s, v) => s + v);

  static int _nearer(int gap, int moved) => (gap - moved).abs() < gap.abs() ? moved : 0;

  /// 請求 [b] で引いた・確定で数えたと記録してある支払いのうち、もう中身に無いものの合計
  int movedOutOf(CardBill b) => isHandled(b) ? _movedOutOf(b.id, {for (final c in b.contents) c.key}) : _countedOutside([b]);

  bool _isSmbcRow(CardBill b) => b.rows.isNotEmpty && billing.typeOf(b.card) == CardType.smbc;

  /// 請求 [b] の額が入っている確定のある請求（ふつうは自分。Amazonマスターなら三井住友・2 件の合計として届いた確定なら、その 1 件）
  CardBill? confirmationOf(CardBill b) {
    if (b.rows.isNotEmpty || !b.covered) return b.isConfirmed ? b : null;
    return of(b.month).where((o) => o.id == b.coveredBy).firstOrNull;
  }

  /// [card] の [month] の [part] 件目に来ている確定の額が、何の分か分かっているか（新しく入ってきた支払いは、その確定に入っていないと言える）。
  /// 中身とぴったり合うか、この確定で数えた支払いを全部記録してある（そのあとで一部を別のカードに直した請求。_isRecorded）。
  /// 💡 三井住友の確定には Amazonマスターの分も入っているので、2 枚で 1 通として見る（Amazonマスターの請求がまだ無い月も）
  bool isAccounted(String card, DateTime month, int part) {
    final all = of(month), type = billing.typeOf(card), smbc = [for (final b in all) if (_isSmbcRow(b)) b];
    bool known(CardBill b) {
      final at = confirmationOf(b);
      if (isExplained(b)) return true;
      if (at == null) return false;
      final group = billing.typeOf(at.card) == CardType.smbc ? _withAmazon(at) : [at];
      return _isRecorded(_countedKeys(at.id, at.rows), at.rows, [for (final x in group) for (final c in x.contents) c.key]);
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
  final Map<String, String> _enteredAt; // まだのまま、確定に入れた支払い（enteredRef）→ その請求

  static Map<String, Set<String>> _countedPlaces(HouseholdData data, BillingRules billing) {
    final handled = data.handledDrawIds, unsure = {for (final p in data.payments) if (billing.isDebitUse(p)) paymentRef(p)};
    final out = <String, Set<String>>{};
    for (final MapEntry(key: key, value: at) in data.settledAt.entries) {
      final isRow = bankRowId(at) != null; // その確定の 1 通で数えた、と書いてあるもの（_pinCounted）は、確定を引いたあとも、入っていると分かっている
      if (!handled.contains(key) || handled.contains(at) && !isRow || isRow && unsure.contains(key)) continue;
      (out[at] ??= {}).add(key);
    }
    return out;
  }

  // 請求 [id] か、その確定 [rows] の 1 通で数えた支払い（BillCharge.key）
  Set<String> _countedKeys(String id, Iterable<Payment> rows) => {...?_countedAt[id], for (final p in rows) ...?_countedAt[bankDrawId(p)]};

  // 確定 [rows]（いまの中身は [contents]）で数えた支払い [counted] を、全部記録してあるか: いまの中身のどれにも記録がある・記録した支払いの
  // 合計が、確定の額（何通かあれば、全部か、そのうちの 1 通）とほぼ同じ。
  // ⚠️ 1 つでも記録があれば全部、とみなしていて、引いた確定の家賃だけを別のカードに直すと、記録の無い Amazonマスターの 9,000 円は
  //   「入っていなかった」になり、もう一度引いた（2026-12-27。独立レビュー）
  bool _isRecorded(Set<String> counted, Iterable<Payment> rows, Iterable<String> contents) {
    if (counted.isEmpty) return false;
    if (contents.isNotEmpty && contents.every(counted.contains)) return true;
    var sum = 0;
    for (final key in counted) {
      final amount = billing.amountOf(key);
      if (amount == null) return true; // もう無い（ゴミ箱に入れた）支払い。合計では確かめられないので、記録のとおり
      sum += amount;
    }
    bool isWhole(int amount) => (amount - sum).abs() <= confirmedMargin(sum);
    return isWhole(rows.fold(0, (s, p) => s + p.amount)) || rows.any((p) => isWhole(p.amount));
  }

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
    final month = billing.billMonthOf(row).month, recorded = _chargedTo(row, recordedOf(row));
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

  /// 確定 [row] を済ませた処理と、済ませた額（記録から。もう処理済みでない・ほかの月の請求の処理は除く）。ふだんは引いた額。違う額を打って引いた
  /// ときは、確定がそのときのままなら、出ていた額
  RowPayments recordedOf(Payment row) => switch (parseRowRecord(rowPayments[bankDrawId(row)])) {
        final r? => {for (final e in settledAmounts(r, (then) => _isIn(then, stateOf(row))).entries) if (_isPayerOf(row, e.key)) e.key: e.value},
        null => const {},
      };

  // 確定が別の月の請求だと分かったら、前の月の請求に払った分は充てない
  bool _isPayerOf(Payment row, String by) {
    if (!handledDrawIds.contains(by)) return false;
    final month = billing.billMonthOf(row).month;
    return (parseCardBillId(by)?.month ?? month) == month;
  }

  /// 確定 [row] は、見込みで処理した請求のものなので、全額が済んだとみなしているだけか（どの処理が何円分かは、まだ書いていない）
  bool isAssumedPaid(Payment row) {
    if (foldedDebitKeys.contains(debitKeyOf(row)) || handledDrawIds.contains(bankDrawId(row)) || recordedOf(row).isNotEmpty) return false;
    final paid = paymentsOf(row);
    return paid.isNotEmpty && paid.keys.every((by) => parseCardBillId(by) != null) && _amountIn(paid) == row.amount;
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
      final id = cardBillId(card, month, link?.part ?? 1);
      if (_isSettledElsewhere(c.key, id)) return (_settledElsewhere[id] ??= []).add(c);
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
    final coveredOf = {
      for (final MapEntry(key: card, value: parts) in drafts.entries)
        card: _placeLateRows(
          parts,
          amazon: smbcConfirmed && billing.typeOf(card) == CardType.smbc ? _amazonFor(month, drafts, parts[1]?.late ?? const []) : const {0},
          // 請求の方に付けた印は、行き先の書いてある確定があれば、その確定で数えたもの
          counted: _countedBeside({if (parts[1] case final d?) d.rows.length > d.late.length ? '' : cardBillId(card, month, 1): d.late}, {
            for (final all in drafts.values)
              for (final d in all.values) ...d.keys,
          }),
        ),
    };
    final inSmbc = smbcConfirmed ? _amazonInSmbc(month, drafts, coveredOf) : const <(String, int), String>{};
    final out = <CardBill>[];
    for (final card in {...cardPaymentDays.keys.where(drafts.containsKey), ...drafts.keys}) {
      final parts = drafts[card]!;
      final covered = coveredOf[card]!;
      if (covered.isNotEmpty) {
        _settleLateRows(parts[1]!.late, {
          cardBillId(card, month, 1): parts[1]!.lateEstimate,
          for (final e in covered.entries) cardBillId(card, month, e.key): e.value.estimate,
        }, {for (final d in parts.values) ...d.keys}, [for (final d in parts.values) ...d.rows]);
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
          coveredBy: covered.containsKey(part) ? cardBillId(card, month, 1) : inSmbc[(card, part)],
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
  //   ・合わせた額なら、確定に入っている請求（2 件目以降）を返す。全部とは限らない（⚠️ 全部かどうかだけで見ると、あとから足した本 2,000 円が、
  //     もう引いた 20,000 円といっしょに、入っていることになって消える。2026-12-27。乱数のテスト）
  //   ⚠️ 分けたときにもう来ていた確定は、どの請求のものかが分かっているので、見直さない（行き先が書いてある。bill_links.dart）
  //   [amazon]: その確定に入っているはずの Amazonマスターの額（三井住友だけ）。入れて見た方が近ければ、入れて比べる（⚠️ 見ないと、確定 13,000 円
  //     〔三井 10,000 ＋ Amazon 3,000〕を、三井の 2 件 14,000 円の確定とみなして、別に聞いていた 4,000 円が消える。2026-12-27。手計算）
  //   [counted]: その確定で数えたと書いてある、もうどの請求の中身でもない支払い（別のカードに直したなど）
  static Map<int, _Draft> _placeLateRows(Map<int, _Draft> parts, {required Set<int> amazon, required int counted}) {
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
    final confirmed = first.late.fold(0, (s, p) => s + p.amount) - counted, base = first.lateEstimate;
    int gapOf(int contents) => [for (final beside in amazon) (confirmed - contents - beside).abs()].reduce(min);
    var gap = gapOf(base);
    _Draft? only;
    for (final d in others.values) {
      final g = gapOf(d.estimate);
      if (g < gap) (gap, only) = (g, d);
    }
    final first1 = gapOf(base);
    // Amazonマスターの分も入れて見た方が近ければ、入れて比べる
    final amounts = {for (final e in others.entries) ('', e.key): e.value.estimate};
    final all = [
      for (final beside in amazon) _notIn(confirmed - base - beside, base + beside, amounts),
    ].reduce((a, b) => b.gap < a.gap ? b : a);
    if (all.gap < gap && all.gap * 2 < first1 && all.left.length < others.length) {
      return {for (final e in others.entries) if (!all.left.contains(('', e.key))) e.key: e.value};
    }
    if (only != null && gap * 2 < first1) {
      only.rows.addAll(first.late);
      first.rows.removeWhere(first.late.contains);
      first.late.clear();
      _isEmptied(parts);
    }
    return const {};
  }

  // 三井住友の確定 [rows] に入っているかもしれない、Amazonマスターの額（0 円も）: 1 件目だけ・2 件目以降も（どちらも、入っていないと書いてあるもの
  // は除く。2 件目以降を見ないと、ほかのカードの確定に入っていないので別にしてあった 6,000 円の分だけ合わず、1,500 円を 2 回聞く）
  Set<int> _amazonFor(DateTime month, Map<String, Map<int, _Draft>> drafts, List<Payment> rows) {
    final estimates = {
      for (final MapEntry(key: card, value: parts) in drafts.entries)
        if (billing.typeOf(card) == CardType.amazon)
          for (final MapEntry(key: part, value: d) in parts.entries)
            if (d.rows.isEmpty && (parts[1]?.rows ?? const []).isEmpty && !_isApart(rows, cardBillId(card, month, part))) (card, part): d.estimate,
    };
    return {
      0,
      estimates.entries.fold(0, (s, e) => e.key.$2 == 1 ? s + e.value : s),
      estimates.values.fold(0, (s, v) => s + v),
    };
  }

  // 1 件目に何も残っていなければ、外す
  static bool _isEmptied(Map<int, _Draft> parts) {
    final d = parts[1]!;
    if (d.rows.isNotEmpty || d.charges.isNotEmpty || d.subscriptions.isNotEmpty) return false;
    parts.remove(1);
    return true;
  }

  // 💡 三井住友の確定に入っている、Amazonマスターの請求（カードと番号）→ その確定の来ている請求の ID。
  //   ・1 件目は、いつも入っている（Amazonマスターは三井住友の発行で、請求は 1 通にまとまる）
  //   ・2 件目以降（確定が来たあとで、別のカードの利用を Amazonマスターに直した・まとめたときなど）は、額で決める: その請求を除いた方が、
  //     差が半分より小さくなるなら、入っていない。確定で数えた支払いを記録してある月なら、額ではなく、その記録で決める
  //   ・入っていないと書いてあるもの（apartRef）は、その確定には入らない。1 件目も
  //   ⚠️ 三井住友が 2 枚あって確定が 2 通なら、どちらか 1 通に決める（Amazonマスターの分は、1 枚の請求にまとまる）。余りを足す・両方に
  //     入れると、どちらにも入りきらない、まだの 6,007 円が消える（2026-12-27）
  Map<(String, int), String> _amazonInSmbc(DateTime month, Map<String, Map<int, _Draft>> drafts, Map<String, Map<int, _Draft>> coveredOf) {
    final amazon = {
      for (final MapEntry(key: card, value: parts) in drafts.entries)
        if (billing.typeOf(card) == CardType.amazon)
          for (final MapEntry(key: part, value: d) in parts.entries)
            if (d.rows.isEmpty) (card, part): d, // 確定の来ている別のカードをまとめた 2 件目は、その確定で引く
    };
    if (amazon.isEmpty) return const {};
    final smbc = [
      for (final MapEntry(key: card, value: parts) in drafts.entries)
        if (billing.typeOf(card) == CardType.smbc)
          for (final MapEntry(key: part, value: d) in parts.entries)
            if (d.rows.isNotEmpty) (id: cardBillId(card, month, part), rows: d.rows, own: [d, if (part == 1) ...coveredOf[card]!.values]),
    ];
    String idOf((String, int) key) => cardBillId(key.$1, month, key.$2);
    bool hasOwnRows((String, int) key) => drafts[key.$1]![1]?.rows.isNotEmpty ?? false;
    final outOf = {for (final at in smbc) at.id: <String>{}}; // 確定の来ている請求 → その確定に、1 つだけでも入りきらないもの
    final maybeIn = <String, String>{}, out = <(String, int), String>{}; // maybeIn: 入っていないとは言えないもの → その確定
    // 合う方の 1 通に、全部入れる。その 1 通には入っていないと書いてあるものがあれば、残りの確定で、同じように決める（⚠️ 間違えて直した別のカードの
    //   分が 1 通目に合うと、2 通目に入っていた 4,000 円が、どの確定にも入っていないことになった。2026-12-27。独立レビュー）
    for (var rest = amazon; rest.isNotEmpty;) {
      ({String id, int better, int gap, Set<(String, int)> inside, Set<(String, int)> maybe, Map<(String, int), _Draft> its})? best;
      for (final at in smbc) {
        var its = {for (final e in rest.entries) if (!_isApart(at.rows, idOf(e.key))) e.key: e.value};
        if (its.isEmpty) continue;
        var found = _amazonIn(month, at.id, at.rows, at.own, its);
        // そのカードの確定が別に来ているなら、額がぴったり合うときだけ入れる（⚠️ 余りのある確定に、まだの 3,001 円が入って消える。
        //   2026-12-27。「直して戻す」のテスト）
        if (found.gap != 0 && its.keys.any(hasOwnRows)) {
          its = {for (final e in its.entries) if (!hasOwnRows(e.key)) e.key: e.value};
          if (its.isEmpty) continue;
          found = _amazonIn(month, at.id, at.rows, at.own, its);
        }
        outOf[at.id]!.addAll(found.over.map(idOf));
        if (best == null || found.better < best.better || found.better == best.better && found.gap < best.gap) {
          best = (id: at.id, better: found.better, gap: found.gap, inside: found.inside, maybe: found.maybe, its: its);
        }
      }
      if (best == null) break; // どの確定にも入っていないと、書いてある
      for (final key in best.maybe) {
        maybeIn[idOf(key)] = best.id;
      }
      for (final key in best.inside) {
        out[key] = best.id;
      }
      rest = {for (final e in rest.entries) if (!best.its.containsKey(e.key)) e.key: e.value};
    }
    _over.addAll(outOf);
    if (maybeIn.isEmpty) return const {};
    // 別に引くことにしたものは、どの確定にも入っていない。もう 1 通の方に入りきるものは、入りきらない方には入っていない（1 件目が、どちらにも
    // 入りきらないなら、分からない）
    final open = {for (final key in amazon.keys) if (!maybeIn.containsKey(idOf(key))) idOf(key)};
    outOf.forEach((id, over) => _apart[id] = {
          ...open,
          for (final x in over) if (maybeIn[x] case final at? when !outOf[at]!.contains(x)) x,
        });
    return out;
  }

  /// 三井住友の、確定の来ている請求 [smbc] に入っていないと、額から言える Amazonマスターの請求の ID
  Set<String> apartOf(CardBill smbc) {
    of(smbc.month);
    return _apart[smbc.id] ?? const {};
  }

  /// 三井住友の、確定の来ている請求 [smbc] に、それだけでも入りきらない Amazonマスターの請求の ID
  Set<String> overIn(CardBill smbc) {
    of(smbc.month);
    return _over[smbc.id] ?? const {};
  }

  // 請求 [billId] は、確定 [rows] のどれにも入っていないと書いてあるか（apartRef。引いた分を、もう 1 通の方に充ててあるときも同じ。⚠️ 見ないと、
  // 2 通の両方から 4,700 円を外して、確定の 4,700 円が引かれないまま消える。2026-12-27。乱数のテスト）
  bool _isApart(List<Payment> rows, String billId) =>
      rows.every((p) => apartFrom(chargeLinks, paymentRef(p)).contains(billId)) ||
      handledDrawIds.contains(billId) && _paidInRow.containsKey(billId) && !rows.any((p) => _paidInRow[billId]!.contains(bankDrawId(p)));

  // 引いた請求の ID → その分を充てた確定（rowPayments。いまある確定だけ）
  late final Map<String, Set<String>> _paidInRow = () {
    final rows = {for (final p in payments) if (p.source == PaymentSource.bank) bankDrawId(p)}, out = <String, Set<String>>{};
    for (final MapEntry(:key, :value) in rowPayments.entries) {
      if (!rows.contains(key)) continue;
      for (final by in parseRowPayments(value)?.keys ?? const <String>[]) {
        (out[by] ??= {}).add(key);
      }
    }
    return out;
  }();

  // 三井住友の請求 [id]（確定は [rows]・中身は [own]）に、Amazonマスターの請求 [amazon] のうち、入っているもの。
  // better: 入れると差がどれだけ変わるか（小さいほど合う）。over: それだけでも、入りきらないもの。maybe: 入っていないとは言えないもの
  ({int better, int gap, Set<(String, int)> inside, Set<(String, int)> maybe, Set<(String, int)> over}) _amazonIn(
      DateTime month, String id, List<Payment> rows, List<_Draft> own, Map<(String, int), _Draft> amazon) {
    // 1 件目と、0 円（返金の方が多い）のもの
    final sure = {for (final e in amazon.entries) if (e.key.$2 == 1 || e.value.estimate <= 0) e.key: e.value};
    final others = {for (final e in amazon.entries) if (!sure.containsKey(e.key)) e.key: e.value.estimate};
    final confirmed = rows.fold(0, (s, p) => s + p.amount);
    final rowsOf = {id: rows, for (final (card, part) in sure.keys) if (part == 1) cardBillId(card, month, 1): const <Payment>[]};
    final beside = _paidBeside(rowsOf, {for (final (card, part) in amazon.keys) cardBillId(card, month, part)});
    ({int amount, int moved, Set<String> keys}) contentsOf(List<_Draft> group) {
      final keys = {for (final d in group) ...d.keys};
      return (
        amount: group.fold(_countedBeside(rowsOf, keys) + _amountIn(beside), (s, d) => s + d.estimate),
        moved: _drawnAndMoved(rowsOf, keys, beside),
        keys: keys,
      );
    }

    final contents = contentsOf([...own, ...sure.values]), base = contentsOf(own);
    final alone = base.amount + _nearer(confirmed - base.amount, base.moved), was = (confirmed - alone).abs();
    final isKnown = _isRecorded({for (final e in rowsOf.entries) ..._countedKeys(e.key, e.value)}, rows, contents.keys);
    // 引いたあとで動かした支払い（_drawnAndMoved）は、入れた方が合うときだけ、確定に入っているとみなす
    ({int gap, Set<(String, int)> left}) without(int maybe) {
      ({int gap, Set<(String, int)> left}) at(int inside) => others.isEmpty || isKnown
          ? (gap: (confirmed - inside - maybe).abs(), left: {...others.keys})
          : _notIn(confirmed - inside, inside, others);
      final found = at(contents.amount - maybe);
      if (contents.moved == 0) return found;
      final moved = at(contents.amount + contents.moved - maybe);
      return moved.gap <= found.gap ? moved : found;
    }

    // 入っているかもしれないだけの、ほかの支払い（enteredRef）に押し出されただけなら、入っていないとは言えない
    final found = without(0), entered = {
      for (final MapEntry(key: (card, part), value: d) in {...sure, (parseCardBillId(id)!.card, parseCardBillId(id)!.part): own.first}.entries)
        for (final c in [...d.charges, ...d.subscriptions])
          if (enteredPlaceOf(_enteredAt, c.ref, month, card)?.part == part) c.key: c.amount,
    };
    final int maybe = entered.values.fold(0, (s, v) => s + v);
    final left = maybe == 0 ? found.left : found.left.intersection(without(maybe).left);
    return (
      better: found.gap - was,
      gap: found.gap,
      inside: {...sure.keys, ...others.keys.where((key) => !found.left.contains(key))},
      maybe: {...sure.keys, ...others.keys.where((key) => !left.contains(key))},
      over: {for (final e in amazon.entries) if (_isOver(confirmed - alone, alone, e.value.estimate)) e.key},
    );
  }

  // あと [rest] 円入る確定（中身は [contents] 円）に、[others]（請求 → 額。どれも 0 円より多い）のうち、入っていないもの（left）と、そのときの差（gap）
  static ({int gap, Set<(String, int)> left}) _notIn(int rest, int contents, Map<(String, int), int> others) {
    final keys = [...others.keys], total = others.values.fold(0, (s, v) => s + v), all = (rest - total).abs();
    // ⚠️ 1 件目だけで確定に余りが無いなら、入っていない（2026-12-27 まで、まだの請求が「入っている」になって消えた。総当たりのテスト）
    if (rest <= 0) return (gap: rest.abs(), left: keys.toSet());
    if (others.length > 6) return (gap: all, left: const {});
    ({int gap, Set<(String, int)> left})? best;
    for (var out = 1; out < 1 << keys.length; out++) {
      final left = {for (var i = 0; i < keys.length; i++) if (out & 1 << i != 0) keys[i]};
      final int inside = others.entries.fold(0, (s, e) => left.contains(e.key) ? s : s + e.value);
      final gap = (rest - inside).abs();
      if (_isOver(rest, contents, inside)) continue;
      if (best == null || gap < best.gap) best = (gap: gap, left: left);
    }
    // ⚠️ 入りきらない（確定の額をはみ出す）ものは、入っていない。除いた方が差が大きくなっても同じ（9,000 円の確定に、まだの家賃 11,000 円が
    //   「入っている」になって、引かれないまま消えた。2026-12-27。独立レビュー）
    return best != null && (_isOver(rest, contents, total) || best.gap * 2 < all) ? best : (gap: all, left: const {});
  }

  // 💡 三井住友とAmazonマスターの見込みを別々に処理したあとで、2 つを合わせた確定が届いたとき、処理した方の分だけ外す
  //   ⚠️ 以前は三井住友の印だけを見ていて、Amazonマスターだけ処理してあると全額をもう一度引き、三井住友だけ処理してあると
  //     Amazonマスターの分が引かれないまま消えた（2026-12-24）
  void _settleWithAmazon(DateTime month, Map<String, Map<int, _Draft>> drafts, List<CardBill> out) {
    final contents = {
      for (final parts in drafts.values)
        for (final d in parts.values) ...d.keys,
    };
    for (final MapEntry(key: card, value: parts) in drafts.entries) {
      if (billing.typeOf(card) != CardType.smbc) continue;
      for (final MapEntry(key: part, value: d) in parts.entries) {
        final id = cardBillId(card, month, part);
        final amazon = {for (final b in out) if (b.coveredBy == id && b.card != card && b.estimate > 0) b.id: b.estimate};
        if (amazon.isEmpty) continue;
        final total = amazon.values.fold(0, (s, v) => s + v);
        // どの請求のものか書いてある確定も同じ（⚠️ 見ないと、三井住友の分だけ引いてあるときに、全額済みとみなして、残りが消える）
        final isLinked = d.late.isEmpty, rows = isLinked ? d.rows : d.late;
        if (rows.isEmpty) continue;
        // 同じ確定に入っている、三井住友の 2 件目以降（_placeLateRows）
        final beside = {if (!isLinked) for (final b in out) if (b.coveredBy == id && b.card == card) b.id: b.estimate};
        // この確定で数えたと記録してある支払いも足す（⚠️ 足さないと、あとから Amazonマスターにまとめた別の請求で引いた分を、この確定から外す）
        var own = beside.values.fold((isLinked ? d.estimate : d.lateEstimate) + _countedBeside({id: rows}, contents), (s, v) => s + v);
        final confirmed = rows.fold(0, (s, p) => s + p.amount);
        if ((confirmed - own - total).abs() >= (confirmed - own).abs()) continue;
        if (own <= 0) own = confirmed - total; // 通知の来ないカード。Amazonマスターの残りの全部
        for (final p in rows) {
          if (!handledDrawIds.contains(bankDrawId(p))) _settledRows.remove(bankDrawId(p));
        }
        _settleLateRows(rows, {id: beside.values.fold(own, (s, v) => s - v), ...beside, ...amazon}, contents, [for (final d in parts.values) ...d.rows]);
      }
    }
  }

  // あとから届いた確定 [late] が、請求 [amounts]（ID → 見込みの額）を合わせたものなら、処理済みの分だけ、確定の行から外す
  //   （額の同じ行があれば、その行。残りは前から順に）
  //   💡 済ませた額は、引いたときの額（履歴）。⚠️ いまの見込みから数え直すと、定期の値段を直しただけで、もう引いた額が変わる。
  //     そのあとで別のカードに直した支払いの分は、この確定には入っていないので、除く
  //   [rows]: 同じカードの確定の全部（[late] のほかの、行き先の書いてあるものも）
  void _settleLateRows(List<Payment> late, Map<String, int> amounts, Set<String> contents, List<Payment> rows) {
    final due = {for (final e in amounts.entries) if (e.value > 0) e.key: e.value};
    final done = {for (final e in due.entries) if (handledDrawIds.contains(e.key)) e.key: switch (_drawn[e.key]) { final v? => v - _movedOutOf(e.key, contents) - _returnedOf(e.key), null => e.value } - _usedByOthers(e.key, rows)}
      ..removeWhere((_, amount) => amount <= 0);
    if (done.isEmpty) return;
    // もう 1 通の確定に充てたと記録してある分（rowPayments）は、もう使ってある。⚠️ late だけを見ない（行き先の書いてある確定に充ててあると、
    //   同じ額を 2 通に充てて、引かれないまま消えた。2026-12-28）
    for (final p in rows) {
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

  // 処理 [id] で引いた分のうち、多く引いた分として残高に戻した額。⚠️ 見ないと、6,970 円引いて 1,061 円を戻したあとの、もう 1 通の確定が、
  // 戻した 1,061 円の分だけ済んだことになって消える（2027-01-01。独立レビューの乱数）
  int _returnedOf(String id) => [
        for (final text in billDifferences.values)
          for (final back in parseDifferenceNote(text)?.returned.values ?? const <Map<String, int>>[]) back[id] ?? 0,
      ].fold(0, (sum, v) => sum + v);

  // 見込みで処理した請求 [id] の分として、ほかのカードの確定（[rows] のほか）に充てたと書いてある額。そのカードに直した支払いの分は、_movedOutOf が
  // 数えているので除く。
  // ⚠️ 見ないと、同じ額を、ほかのカードの確定と、この請求の確定の両方に数えて、引かれないまま消える（2027-01-01。独立レビューの乱数）
  int _usedByOthers(String id, List<Payment> rows) {
    final used = <String, int>{};
    for (final p in _rows[monthKey(parseCardBillId(id)!.month)] ?? const <Payment>[]) {
      final amount = rows.contains(p) ? null : _chargedTo(p, _recordedOf(p))[id];
      if (amount != null) used[p.cardName] = (used[p.cardName] ?? 0) + amount;
    }
    if (used.isEmpty) return 0;
    _settledElsewhere.forEach((at, charges) {
      final card = parseCardBillId(at)!.card;
      if (!used.containsKey(card)) return;
      used[card] = used[card]! - charges.fold(0, (sum, c) => settledAt[c.key] == id ? sum + c.amount : sum);
    });
    return used.values.fold(0, (sum, v) => v > 0 ? sum + v : sum);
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
