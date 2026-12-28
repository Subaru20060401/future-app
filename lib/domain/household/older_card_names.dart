// 💡 以前の版（公開中＝形式 1）でカードの名前を変えた・まとめた記録を、いまの版の記録とそろえる（docs/bill-and-debit-design.md §10-4）。
//   以前の版は、明細だけを張り替えて、処理済みの印・履歴は前の名前のまま残す。引いた請求がもう一度出るか、まだの請求が引かれないまま消える。
//   ・控えがある（いまの版が一度でも書いた）: 名前を変える前に戻してから、いまの版の手順（card_rename.dart）で変え直す。推測しない。
//     ⚠️ 以前は、つなぎ方をここで別に決めていて、名前を使い回した・請求が 2 件に分かれている・確定が来ているときに、まだの請求が消えた
//     （2026-12-26。独立レビュー F1〜F3）
//   ・控えが無い（以前の版だけで使ってきた）: 残っているのは、引いた額（履歴）と、いまの中身だけ。額の合うものどうしをつなぐ。
//     決められない分は、済みにしないで確認待ちに出し、前に引いた記録があると知らせる（unsureDraws）
//   ⚠️ 残高（currentBalance）・基準日・履歴の額は変えない
import 'dart:math';

import '../expense/card_bills.dart';
import '../models/models.dart';
import '../pending/draw_ids.dart';
import '../rules/bill_link.dart';
import '../rules/billing_rules.dart';
import '../rules/row_records.dart';
import 'household_calc.dart';
import 'household_state.dart';
import 'keys.dart';
import 'older_card_bills.dart';
import 'settled_marks.dart';

// ════════════ 控えが無いとき ════════════

/// 以前の版で名前を変えた・まとめたカードの記録を、引いた額と、いまの中身の額からつなぐ（[lostLinks]: 請求の中身の行き先の記録もない）
void joinOlderNames(HouseholdState s, DateTime now, {required bool lostLinks}) {
  final rules = BillingRules(s.view());
  final names = {for (final MapEntry(key: from, value: to) in s.cardAliases.entries) if (from != to) from: to};
  final reused = {for (final name in names.keys) if (rules.isCardInUse(name)) name}; // 前の名前を、いまはほかのカードに使っている
  final renamed = {for (final e in names.entries) if (!reused.contains(e.key)) e.key: e.value};
  _renameRecords(s, renamed);
  // 中身の行き先の記録がなくなった 2 件目の請求。⚠️ _settleReused が付ける番号（決まらないので聞く）は、これに入れない
  final parts = {if (lostLinks) for (final id in s.handledDrawIds) if ((parseCardBillId(id)?.part ?? 1) > 1) id};
  for (final card in reused) {
    _settleReused(s, now, card, names[card]!);
  }

  // 前の名前の請求の ID を、いまの名前の請求（カードと月）ごとに集める
  final months = <(String card, DateTime month), Set<String>>{};
  Set<String> of(String card, DateTime month) => months[(card, month)] ??= {};
  final cards = {...names.values}, linked = {for (final link in placedLinks(s.chargeLinks)) billOfLink(link)};
  for (final id in {...s.handledDrawIds, ...s.settledAt.values, ...linked}) {
    final bill = parseCardBillId(id);
    if (bill == null) continue;
    if (renamed[bill.card] case final to?) of(to, bill.month).add(id);
    if (!s.handledDrawIds.contains(id)) continue;
    if (parts.contains(id) && !linked.contains(id)) of(renamed[bill.card] ?? bill.card, bill.month).add(id);
    if (bill.part == 1 && cards.contains(bill.card)) of(bill.card, bill.month);
  }
  final bills = HouseholdCalc(s.view(), now).billing;
  for (final p in s.payments) {
    if (p.source == PaymentSource.bank && !p.infoOnly && cards.contains(p.cardName)) of(p.cardName, bills.billMonthOf(p).month);
  }

  final byCard = <String, List<_OldMonth>>{};
  for (final MapEntry(key: (card, month), value: ids) in months.entries) {
    (byCard[card] ??= []).add(_OldMonth(s, now, card, month, ids.toList()..sort()));
  }
  for (final list in byCard.values) {
    for (final m in list) {
      m.moveLinks();
    }
    final plans = [for (final m in list) m.plan()];
    final isOnlyRenamed = _onlyRenamed(plans);
    for (final p in plans) {
      final isBefore = _isBeforeBalance(p, s.balanceEnteredAt);
      if (isBefore && (p.isBlind || p.left.isEmpty) || p.left.isNotEmpty && !p.hasRival && isOnlyRenamed(p)) p.takeAll(withSubscriptions: isBefore || p.isBlind);
      p.apply();
    }
  }
}

// 請求のほかの記録（ゴミ箱・支払い方・請求の月・どこで数えたか・なくなった明細の覚え書き）
void _renameRecords(HouseholdState s, Map<String, String> renamed) {
  String cardOf(String card) => renamed[card] ?? card;
  s.trashedPayments = [for (final p in s.trashedPayments) p.copyWith(cardName: cardOf(p.cardName))];
  // 💡 名前から「デビット」が消えたカードの支払い方は決めない（記録が無い）。以前の版と同じく請求のカードとして、残高から引いてあった利用を
  //   残高に戻し、請求で 1 回だけ引く（gpt_migration_test・settled_marks_test。デビットに直せば、残高から 1 回だけ引いた形に戻る）
  for (final MapEntry(key: from, value: to) in renamed.entries) {
    final type = s.cardTypes.remove(from);
    if (type != null && !s.cardTypes.containsKey(to)) s.cardTypes[to] = type;
    for (final key in [for (final k in s.bankBillMonths.keys) if (k.startsWith('$from|')) k]) {
      s.bankBillMonths.putIfAbsent('$to|${key.substring(from.length + 1)}', () => s.bankBillMonths[key]!);
      s.bankBillMonths.remove(key);
    }
  }
  s.settledAt.updateAll((_, at) => switch (parseDebitDue(at)) {
        final due? when renamed.containsKey(due.card) => debitDueText((card: cardOf(due.card), amount: due.amount, date: due.date)),
        _ => at,
      });
  s.rowTraces.updateAll((_, text) => switch (parseRowTrace(text)) {
        final t? when t.row != null && renamed.containsKey(t.row!.cardName) => rowTraceText((
            beside: t.beside,
            separate: t.separate,
            counted: t.counted,
            bill: t.bill,
            total: t.total,
            row: t.row!.copyWith(cardName: cardOf(t.row!.cardName)),
          )),
        _ => text,
      });
  // メールの ID の無い確定（bank:カード|…）は、内容が見分け方なので、そのまま付け替えられる
  moveDrawIds(s, (id) => renamed.entries.fold(id, (id, e) => id.startsWith('bank:') ? renameCardInDrawId(id, e.key, e.value) : id));
}

// 前の名前 [name] を、いまはほかのカードに使っている（入れ替えた・新しいカードに付けた）。その名前の処理済みの印は、前のカード（いまの
// [to]）のものか、いまのカードのものか、引いた額で決める。
// 💡 差が半分より小さくなる方。決められなければ、どちらも、前に処理した記録があると知らせて聞く
void _settleReused(HouseholdState s, DateTime now, String name, String to) {
  for (final id in s.handledDrawIds.toList()) {
    final bill = parseCardBillId(id);
    if (bill == null || bill.card != name || bill.part != 1) continue;
    final bills = HouseholdCalc(s.view(), now).bills, first = cardDrawId(to, bill.month);
    int totalOf(String card) => bills.ofCard(card, bill.month).where((b) => b.part == 1).fold(0, (sum, b) => sum + b.total);
    final here = totalOf(name), there = totalOf(to), drawn = drawnFor(s, id);
    if (there == 0 || s.handledDrawIds.contains(first)) continue; // 前のカードの請求は無い・そちらも済んでいる
    if (here == 0) {
      renameDrawId(s, id, first);
      continue;
    }
    final a = drawn == null ? 0 : (drawn - here).abs(), b = drawn == null ? 0 : (drawn - there).abs();
    if (a * 2 < b) continue;
    if (b * 2 < a) {
      renameDrawId(s, id, first);
      continue;
    }
    final mark = freeBillId(s, to, bill.month);
    renameDrawId(s, id, mark);
    s.unsureDraws[id] = s.unsureDraws[first] = mark;
  }
}

/// 1 回の処理（[mark]）か、銀行の確定（[rows]。見込みで引いたあとで届いたものなら両方）と、その中身
class _Settled {
  _Settled(this.mark, {this.rows = const [], this.drawn});

  final String? mark; // 処理済みの印（確定だけなら null）
  final List<Payment> rows;
  final int? drawn;
  List<BillUnit> contents = const [];

  /// 済んだ額（「残高はそのまま」なら、分からない＝null）
  int? get amount => rows.isEmpty ? drawn : rows.fold<int>(0, (sum, p) => sum + p.amount);
}

/// カード 1 枚の、1 か月の請求（名前を変えたあと）
class _OldMonth {
  _OldMonth(this.s, this.now, this.card, this.month, this.ids) : first = cardDrawId(card, month);

  final HouseholdState s;
  final DateTime now;
  final String card;
  final DateTime month;
  final List<String> ids; // 前の名前の請求・中身の分からない 2 件目
  final String first; // 1 件目の請求（行き先の記録の無い中身は、全部ここに入る）

  /// 中身の行き先が分かっている、前の名前の請求: 番号だけを付け替える。
  /// ⚠️ 1 件目にしない。前の 1 件目の中身（行き先の記録が無い）と混ざって、確定・済んだ分に紛れる（2026-12-26。独立レビュー F2）。
  ///   引いた 1 件目には、行き先の記録の無い中身もあるので、1 件目に集めて、引いた額で分ける（[plan]）
  void moveLinks() {
    for (final id in ids) {
      if (!placedLinks(s.chargeLinks).any((link) => billOfLink(link) == id)) continue;
      final isDrawn = parseCardBillId(id)!.part == 1 && s.handledDrawIds.contains(id);
      final isFirst = isDrawn || parseCardBillId(id)!.part == 1 && !s.handledDrawIds.contains(first);
      final to = isFirst ? first : freeBillId(s, card, month), part = parseCardBillId(to)!.part;
      s.chargeLinks.updateAll((_, link) => switch (parseBillLink(link)) {
            final l? when billOfLink(link) == id => billLinkText((card: card, month: month, part: part, date: l.date)),
            _ => link,
          });
      if (!isDrawn) renameDrawId(s, id, to);
    }
  }

  /// 消した明細のうち、この請求に入っていたもの。⚠️ 済んだ額を、残っている中身だけで説明しない。引いた方の明細を消してから、もう 1 枚をまとめると、
  /// 額の近いまだの請求が、引いた請求に見える（2026-12-28。GPT 第 6 回レビュー F4）
  /// 💡 ゴミ箱を空にしても、消した明細のカード・額・日は残っている（deletedDupKeys）。分割・ローンを消した跡は、以前の版のデータには無い
  late final List<BillUnit> deleted = () {
    final rules = BillingRules(s.view()), out = <BillUnit>[], seen = <String>{};
    void add(Payment p) {
      if (p.cardName != card || p.source == PaymentSource.bank || p.infoOnly || rules.billMonthOfUsage(p) != month) return;
      out.add((ref: 'deleted:${out.length}', amount: p.amount));
    }

    for (final p in s.trashedPayments) {
      seen.add(paymentDupKey(p.cardName, p.amount, p.paymentDate, p.source));
      add(p);
    }
    for (final key in s.deletedDupKeys) {
      if (seen.contains(key)) continue;
      if (parseDupKey(key) case final p?) add(p);
    }
    return out;
  }();

  /// 済んだ額 [amount] を、消した明細だけで説明できるか（1 割以内。見込みと違う額で引くこともある）
  bool canBeDeleted(int amount) => deleted.isNotEmpty && (sumOf(closestPart(deleted, amount)) - amount).abs() * 10 <= amount.abs();

  /// この名前にした（まとめた）カードのうち、処理した印も銀行の確定も無いものがある
  bool hasUnmarkedName(List<_Settled> settled) {
    final marked = {for (final g in settled) if (g.mark != null) parseCardBillId(g.mark!)!.card};
    final others = {card, for (final e in s.cardAliases.entries) if (e.value == card) e.key}.difference(marked);
    return others.length > settled.where((g) => g.mark == null).length; // 確定だけのものは、印の無いカードの 1 枚の分
  }

  /// 処理済みの印・銀行の確定が、いまの中身のどれに当たるかを決める（まだ変えない）
  _Plan plan() {
    final linked = {for (final link in placedLinks(s.chargeLinks)) billOfLink(link)};
    final marks = [
      for (final id in ids) if (s.handledDrawIds.contains(id) && !linked.contains(id)) id,
      if (s.handledDrawIds.contains(first)) first,
    ];
    final bill = HouseholdCalc(s.view(), now).bills.ofCard(card, month).where((b) => b.part == 1).firstOrNull;
    final charges = unitsOf(bill?.charges ?? const []), subscriptions = unitsOf(bill?.subscriptions ?? const []);
    final rows = [...?bill?.rows], settled = <_Settled>[];
    for (final id in marks) {
      // 見込みで引いたあとで、同じ額の確定が届いた
      final drawn = drawnFor(s, id), total = rows.fold(0, (sum, p) => sum + p.amount);
      final its = drawn == null || canBeDeleted(drawn) ? const <Payment>[] : (total == drawn ? [...rows] : rows.where((p) => p.amount == drawn).take(1).toList());
      rows.removeWhere(its.contains);
      settled.add(_Settled(id, rows: its, drawn: drawn));
    }
    if (rows.isNotEmpty) settled.add(_Settled(null, rows: rows));
    final p = _Plan(this, bill, settled, hasOther: marks.any((id) => id != first));
    settled.length == 1 ? p.divideOne(charges, subscriptions) : p.divide(charges, subscriptions);
    return p;
  }
}

/// 1 か月の分け方
class _Plan {
  _Plan(this.at, this.bill, this.settled, {required this.hasOther});

  final _OldMonth at;
  final CardBill? bill;
  final List<_Settled> settled;

  /// 前の名前（など）の請求を処理してある。無ければ、いまの名前の請求か確定だけなので、まとめたカードの分が残っているとは限らない
  final bool hasOther;

  /// どの処理・確定でも説明できない中身（まだかもしれない請求）と、同じくカード払いの定期
  List<BillUnit> left = const [], leftSubscriptions = const [];
  bool isExact = true; // 残りを除いた額が、済んだ額とぴったり合う
  bool hasRival = false; // 済んだ額を、消した明細でも説明できる（残っている中身が済んだとは言えない）
  bool isBlind = false; // 額の記録が無い（「残高はそのまま」で済ませた）ので、残りがあるかも分からない

  bool get isOwn => settled.any((g) => g.mark == at.first);
  bool get hasLeft => left.isNotEmpty || leftSubscriptions.isNotEmpty;

  // 💡 済んだと言えるのは、残っている記録（引いた額・確定の額）で説明できる中身だけ。説明できない中身は、まとめたもう 1 枚の、まだの請求かも
  //   しれないので、残す（知らせて聞く）。⚠️ 前は「ほかに候補が無いから」「定期は見込みに入っていないから」で、印 1 つから中身の全部を
  //   済みにしていて、引かれないまま消えた（2026-12-28。GPT 第 5 回レビュー R2・R3）

  void divideOne(List<BillUnit> charges, List<BillUnit> subscriptions) {
    final g = settled.single, amount = g.amount;
    // 「残高はそのまま」には額が無い。中身が 1 つだけでも、処理した方の明細はそのあとで消していて、残っているのはもう 1 枚の分かもしれない
    if (amount == null) {
      isBlind = true;
      _leave(const [], charges, subscriptions);
      return;
    }
    final (done: near, :isExact) = _explain(amount, charges, subscriptions, isConfirmed: g.rows.isNotEmpty);
    final done = _proven(near, amount);
    this.isExact = isExact;
    g.contents = done;
    _leave(done, charges, subscriptions);
  }

  // 済んだ額 [amount] で説明できる中身
  static ({List<BillUnit> done, bool isExact}) _explain(int amount, List<BillUnit> charges, List<BillUnit> subscriptions, {required bool isConfirmed}) {
    final all = [...charges, ...subscriptions];
    int gapOf(List<BillUnit> units) => (sumOf(units) - amount).abs();
    // 💡 以前の版の見込みには、カード払いの定期が入っていない（定期は別の行だった）。定期を除いた額と同じか、そちらの方が近いなら、定期のことは
    //   分からない。確定には入っている
    final whole = !isConfirmed && gapOf(charges) <= gapOf(all) ? charges : all, gap = gapOf(whole);
    if (gap == 0) return (done: whole, isExact: true);
    List<BillUnit>? part;
    for (final units in [charges, if (subscriptions.isNotEmpty) all]) {
      final closest = closestUnits(units, amount);
      if (closest != null && (part == null || gapOf(closest) < gapOf(part))) part = closest;
    }
    final apart = part == null ? null : gapOf(part);
    // 見込みで引いた額は、1 円まで合うときだけ済みとみなす（額が違えば、残して聞く）。
    // 💡 分割・ローンを消した跡は、以前の版のデータに無い。「見込みと少し違う額で引いた」のか「引いた方を消して、額の近いまだの請求が残った」のかは
    //   見分けられない。1 割以内なら済みとしていて、まだの請求が引かれないまま消えた（2026-12-28。GPT 第 6 回レビュー F4。本人の決定）
    if (!isConfirmed) return apart == 0 && amount != 0 ? (done: part!, isExact: true) : (done: const [], isExact: false);
    // 確定の額は、中身と少し違うのがふつう。全部が入っている（⚠️ 1 割より大きく違うなら、確定の方の明細がもう無いのかもしれない）
    final isNear = gap * 10 <= amount.abs();
    if (isNear && (apart == null || gap * 2 < apart)) return (done: whole, isExact: false);
    // 一部だけが入っている方が、額に合う。どちらとも言えないとき・全部では確定に入りきらないときも、どちらの説明でも済んでいる一部だけ
    final isOver = sumOf(whole) > amount;
    if (apart != null && apart * 2 < amount.abs() && (isNear || isOver || apart * 2 < gap)) return (done: part!, isExact: apart == 0);
    return (done: const [], isExact: false);
  }

  // 済んだ額 [amount] の中身とみなした [done] のうち、消した明細に置き換えても説明できるものを除く（どちらとも決められないので、残して聞く）
  List<BillUnit> _proven(List<BillUnit> done, int amount) {
    final deleted = at.deleted;
    if (done.isEmpty || deleted.isEmpty) return done;
    int gapOf(int sum) => (sum - amount).abs();
    bool isNear(int sum) => gapOf(sum) * 10 <= amount.abs();
    // 消した明細だけで説明できるなら、残っている中身が済んだと言えるものは無い
    if (at.canBeDeleted(amount)) {
      hasRival = true;
      return const [];
    }
    // 一部を置き換えても、同じくらい合うか（ぴったり合っている中身は、置き換えてもぴったり合うときだけ疑う）
    final isExact = gapOf(sumOf(done)) == 0, doubtful = <BillUnit>{};
    for (final gone in [deleted, if (deleted.length > 1) for (final d in deleted) [d]]) {
      final rest = closestPart(done, amount - sumOf(gone)), sum = sumOf(gone) + sumOf(rest);
      if (isExact ? gapOf(sum) == 0 : isNear(sum)) doubtful.addAll(done.where((u) => !rest.contains(u)));
    }
    hasRival |= doubtful.isNotEmpty;
    return [for (final u in done) if (!doubtful.contains(u)) u];
  }

  void divide(List<BillUnit> charges, List<BillUnit> subscriptions) {
    final isSubscription = {for (final u in subscriptions) u.ref};
    var rest = [...charges, ...subscriptions];
    final known = [for (final g in settled) if (g.amount != null) g], unknown = [for (final g in settled) if (g.amount == null) g];
    List<BillUnit> without(List<BillUnit> units, List<BillUnit> part) => [for (final u in units) if (!part.contains(u)) u];
    void leave(List<BillUnit> units) {
      left = [for (final u in units) if (!isSubscription.contains(u.ref)) u];
      leftSubscriptions = [for (final u in units) if (isSubscription.contains(u.ref)) u];
    }

    // 額とぴったり合う中身（以前の版の見込みには定期が入っていないので、まず、定期を除いて）
    List<BillUnit>? exact(int amount) {
      for (final units in [[for (final u in rest) if (!isSubscription.contains(u.ref)) u], rest]) {
        if (units.isNotEmpty && sumOf(units) == amount) return units;
        final part = closestUnits(units, amount);
        if (part != null && sumOf(part) == amount) return part;
      }
      return null;
    }

    // どのカードの請求も処理してあるなら、中身は全部、そのどれかに入っている
    final isAllHandled = !at.hasUnmarkedName(settled);
    if (!isAllHandled && unknown.isEmpty) {
      final done = known.fold(0, (sum, g) => sum + g.amount!), part = sumOf(rest) > done ? exact(done) : null;
      if (part != null) {
        leave(without(rest, part));
        rest = part;
      }
    }
    for (final g in known) {
      var part = exact(g.amount!);
      if (part != null && !isAllHandled) part = _proven(part, g.amount!);
      if (part == null || part.isEmpty) continue;
      g.contents = part;
      rest = without(rest, part);
    }
    final unmatched = [for (final g in known) if (g.contents.isEmpty) g];
    if (!isAllHandled && rest.isNotEmpty) {
      // 済ませたあとで、印の無いカードをまとめたのかもしれない（⚠️ 前は済みにしていて、引かれないまま消えた。2026-12-26。独立レビュー 6）
      isBlind = unknown.isNotEmpty;
      isExact = false;
      var done = const <BillUnit>[];
      if (!isBlind && unmatched.isNotEmpty) {
        final amount = unmatched.fold(0, (sum, g) => sum + g.amount!);
        done = _explain(amount, [for (final u in rest) if (!isSubscription.contains(u.ref)) u],
            [for (final u in rest) if (isSubscription.contains(u.ref)) u], isConfirmed: unmatched.any((g) => g.rows.isNotEmpty)).done;
        done = _proven(done, amount);
        unmatched.first.contents = done;
      }
      leave([...left, ...leftSubscriptions, ...without(rest, done)]);
      return;
    }
    // 残りは、額の分からない処理のもの。無ければ、額の合わなかった 1 つのもの（それも決まらなければ、1 件目にそのまま）
    final others = unknown.isNotEmpty ? unknown : unmatched;
    if (unknown.isNotEmpty || others.length == 1) others.first.contents = rest;
  }

  void _leave(List<BillUnit> done, List<BillUnit> charges, List<BillUnit> subscriptions) {
    left = [for (final u in charges) if (!done.contains(u)) u];
    leftSubscriptions = [for (final u in subscriptions) if (!done.contains(u)) u];
  }

  /// 残りも、済んだ請求の中身とみなす。[withSubscriptions]: カード払いの定期も
  /// 💡 定期は、以前の版では処理した額に入っていないので、「毎月同じように合わない」などの理由では、済んだと言えない
  void takeAll({required bool withSubscriptions}) {
    final to = settled.where((g) => g.amount == null).firstOrNull ?? settled.last;
    to.contents = [...to.contents, ...left, if (withSubscriptions) ...leftSubscriptions];
    left = const [];
    if (withSubscriptions) leftSubscriptions = const [];
  }

  void apply() {
    if (settled.isEmpty) return;
    final s = at.s;
    // 1 件目に残すもの: まだの分・確定・いまの名前の請求
    final stays = hasLeft
        ? null
        : settled.where((g) => g.mark == null).firstOrNull ?? settled.where((g) => g.mark == at.first).firstOrNull ?? settled.first;
    final ids = Map<_Settled, String>.identity();
    for (final g in settled) {
      if (identical(g, stays)) continue;
      // もう 2 件目の番号なら、そのまま
      final isPart = g.mark != null && g.mark != at.first && parseCardBillId(g.mark!)!.card == at.card;
      final to = ids[g] = isPart ? g.mark! : freeBillId(s, at.card, at.month);
      if (g.mark != null && !isPart) renameDrawId(s, g.mark!, to);
      _link(g, to);
    }
    if (stays != null) {
      ids[stays] = at.first;
      final mark = stays.mark;
      // 中身がもう無い 2 件目は、そのまま
      if (mark != null && mark != at.first && (bill != null || parseCardBillId(mark)!.card != at.card)) renameDrawId(s, mark, at.first);
      if (settled.length > 1 && stays.rows.isNotEmpty) _linkRows(stays, 1); // あとから届いた確定と見分ける（card_bills.dart の _placeLateRows）
    }

    // まだの請求・まだの確定が、前に処理した分に入っていたかもしれないと知らせる
    final marks = [for (final g in settled) if (g.mark != null) g];
    final marked = (isBlind ? marks.where((g) => g.amount == null).firstOrNull : null) ?? marks.firstOrNull;
    final open = settled.where((g) => g.mark == null && g.rows.any((p) => !s.handledDrawIds.contains(bankDrawId(p)))).firstOrNull;
    if (marked != null && open != null) s.unsureDraws[ids[open]!] = ids[marked]!;
    if (hasLeft) s.unsureDraws[at.first] = marked != null ? ids[marked]! : bankDrawId(settled.first.rows.first);
  }

  void _linkRows(_Settled g, int part) {
    for (final p in g.rows) {
      at.s.chargeLinks[paymentRef(p)] = billLinkText((card: at.card, month: at.month, part: part, date: null));
    }
  }

  void _link(_Settled g, String to) {
    final part = parseCardBillId(to)!.part;
    _linkRows(g, part);
    for (final u in g.contents) {
      at.s.chargeLinks[u.ref] = billLinkText((card: at.card, month: at.month, part: part, date: null));
    }
  }
}

// 残高を入力した日より前の引き落とし（どのカードの分でも、済んでいてもまだでも、いまの残高・見込みは変わらない）
bool _isBeforeBalance(_Plan p, DateTime? enteredAt) =>
    p.bill != null && enteredAt != null && p.bill!.date.isBefore(DateTime(enteredAt.year, enteredAt.month, enteredAt.day));

// 名前を変えただけ（2 枚をまとめたのではない）なので、[_Plan.left] は残っていないと言えるか。
// 💡 見込みと違う額で引いた・確定の額が中身と合わないのも、まとめたカードの分が残っているのも、記録の上では同じ形になる。残りが
//   あるとは限らないが、済みにすると引かれないまま消えるので、分からなければ聞く。聞かなくてよいと言えるのは:
//   ・同じような残りが、3 か月以上離れた月にもある・いまの名前だけで何か月も処理してきた（まとめたときに残っていた請求なら、
//     まとめる直前の 1〜2 か月だけ。以前の版は、62 日より前の請求を聞かない）
//   ・前の名前を使い終えてから、いまの名前を使い始めている
bool Function(_Plan p) _onlyRenamed(List<_Plan> plans) {
  final from = [for (final p in plans) if (p.hasOther) p.at.month], own = [for (final p in plans) if (p.isOwn) p.at.month];
  bool isLong(Iterable<DateTime> months) {
    if (months.isEmpty) return false;
    final all = [for (final m in months) m.year * 12 + m.month];
    return all.reduce(max) - all.reduce(min) >= 3;
  }

  // 前の名前の請求と、いまの名前の請求を、同じ頃に処理している
  final wereTwo = from.any((m) => own.any((o) => !o.isAfter(m)));
  final isHabit = !wereTwo && isLong([for (final p in plans) if (p.left.isNotEmpty && !p.isBlind) p.at.month]);
  return (p) {
    if (p.isBlind) {
      return !p.hasOther && !wereTwo && (from.isNotEmpty || isLong(own));
    }
    return isHabit || !p.hasOther && !wereTwo && from.isNotEmpty && !p.isExact;
  };
}

