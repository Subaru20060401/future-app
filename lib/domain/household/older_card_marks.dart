// 💡 控えのあとで、以前の版が処理したカードの請求の印（docs/bill-and-debit-design.md §10-4）。
//   印に残っているのは、そのときのカードの名前・月・引いた額だけ。そのあとで名前を変えた・まとめた・締め日を変えた・中身を移すと、
//   どの支払いを済ませたのかは、印だけでは分からない。
//   ・ありえた中身（どのカードがもうまとまっていたか・移す前か後か・どの締め日か）を全部挙げて、引いた額と合うものを選ぶ
//   ・どれでも済んでいる支払いは、済みにする。どちらとも言えない支払いは、済みにしないで、前に処理した記録があると知らせて聞く
//   ⚠️ 前は「新しい名前の印なら、変えたあとの請求の全部」とみなしていて、引いたあとでまとめた、まだの請求が、引かれないまま消えた
//     （2026-12-26。独立レビュー 2 回目の 3・4・7・8）
import 'dart:math';

import '../expense/card_bills.dart';
import '../models/models.dart';
import '../pending/draw_ids.dart';
import '../rules/bill_link.dart';
import 'household_calc.dart';
import 'household_state.dart';
import 'older_card_bills.dart';
import 'settled_marks.dart';

/// やり直しの、どこで済みにするか: 変える前（そのカードの請求の全部）・名前を変えたあと・全部変えたあと
enum ReplayStage { before, renamed, after }

/// ありえた中身の 1 つ。[amounts]: 以前の版で見えていた額（カード払いの定期は、以前の版の見込みには入っていないので、除いた額も）。
/// [name]: いまの名前。[card]: 変える前の 1 枚だけの請求なら、そのカード
typedef _Guess = ({String name, Set<String> refs, Set<int> amounts, ReplayStage stage, String? card});

/// 印 1 つについて決めたこと。[card]: いまの名前。[refs]: 済みにする支払い。[unsure]: 知らせて聞く支払い
typedef _Decision = ({String id, String card, DateTime month, ReplayStage stage, String? from, Set<String> refs, Set<String> unsure});

/// 以前の版で変えたカードの名前など（older_card_replay.dart が渡す）
abstract interface class CardChanges {
  /// 控えのときにあったカード
  Set<String> get cards;

  /// 控えのときの名前 [name] のカードの、いまの名前
  String nameNow(String name);

  /// 以前の版で [card] にまとめたが、引かれ方が違うので、別のままにしたカード
  List<String> apartFrom(String card);

  /// 控えのあとで作った、いまの名前 [card] のカード（やり直すあいだの名前。無ければ null）
  String? newCardOf(String card);

  /// 以前の版で、2 枚以上を、いまの名前 [card] にまとめた（かもしれない）。控えのあとで増えた支払いが、どのカードのものだったか分からない
  bool isMerged(String card);

  /// 控えに無かった名前 [card]。名前を変えただけなのか、控えのあとで作ったカードにまとめたのかは、残っていない
  bool isMaybeMerged(String card);

  /// 名前 [name] だったカードを、控えのあとで、以前の版で変えていれば、いまの名前（名前を使い回したときは、最後に変えたカード）
  String? aliasOf(String name);

  /// 名前 [name] を、控えのあとで、以前の版で一度は空けた（ほかのカードが、その名前になっていたかもしれない）
  bool wasVacated(String name);

  /// 締め日・引落日を変えた
  bool hasNewDays(String card);

  /// 本人が別のカード・支払い方に移した支払い [ref]（何回目かまで付いていてもよい）
  bool isMoved(String ref);

  /// 口座振替・手動で払っていたのを、以前の版でカード払いにした支払い
  bool isFromAccount(String ref);

  /// 控えのあとで増えた支払いか
  bool isNew(String ref);

  /// 以前の版が処理した印か
  bool isLater(String id);

  /// 控えのあとで、以前の版で消した利用・分割・ローン・定期があるか
  bool get hasRemoved;

  /// それを、控えのときの姿で [s] に戻す
  void addRemoved(HouseholdState s);

  /// 控えのあとで、以前の版で分割払いにした買い物（分割の ID → もとの明細）
  Map<String, Payment> get convertedRows;
}

class LaterMarks {
  /// [seen]: 以前の版で見えていた、全部変えたあとの請求（いまの名前・設定）
  LaterMarks(this.s, this.now, this.changes, this.seen) {
    final ids = {for (final id in s.handledDrawIds) if (changes.isLater(id) && _isUnclear(id)) id};
    if (ids.isEmpty) return;
    moveDrawIds(s, (id) => ids.contains(id) ? _held(id) : id);
    _was = HouseholdCalc(s.view(), now).bills;
    _shown = shownInOldVersion(s, now);
    final hasRemoved = changes.hasRemoved, rows = changes.convertedRows;
    _shownBefore = [
      for (final (gone, whole) in [(true, false), (false, true), (true, true)])
        if ((!gone || hasRemoved) && (!whole || rows.isNotEmpty))
          shownInOldVersion(_before(gone: gone, whole: whole), now),
    ];
    // 額の分かるものから決める（先に決めた支払いは、もう済んでいる）
    for (final id in [...ids]..sort((a, b) => (drawnFor(s, _held(a)) == null ? 1 : 0) - (drawnFor(s, _held(b)) == null ? 1 : 0))) {
      final d = _decide(id);
      if (d == null) {
        renameDrawId(s, _held(id), id);
        continue;
      }
      _paid.addAll(d.refs);
      _decisions.add(d);
    }
    apply(ReplayStage.before);
  }

  final HouseholdState s;
  final DateTime now;
  final CardChanges changes;
  final CardBills seen;
  late final CardBills _was, _shown;
  late final List<CardBills> _shownBefore; // 控えのあとで消した買い物が、まだあったとき・分割にした買い物が、まだ 1 回払いだったとき
  final List<_Decision> _decisions = [];
  final Set<String> _paid = {};

  // 控えのあとで消したものが、まだあった（[gone]）・分割にした買い物が、まだ 1 回払いだった（[whole]）ときの姿
  HouseholdState _before({required bool gone, required bool whole}) {
    final was = s.copy(), rows = changes.convertedRows;
    if (gone) changes.addRemoved(was);
    if (whole) {
      was
        ..payments = [...was.payments, ...rows.values]
        ..installments = [for (final i in was.installments) if (!rows.containsKey(i.id)) i];
    }
    return was;
  }

  static String _held(String id) => 'later:$id';
  static String _note(String id) => 'unsure:$id';

  /// 以前の版で見えていた請求（中身の行き先・1 回ずつの済んだ印は、以前の版は読めない）
  static CardBills shownInOldVersion(HouseholdState s, DateTime now) => HouseholdCalc(
          (s.copy()
                ..chargeLinks.clear()
                ..settledAt.clear()
                ..handledDrawIds.clear())
              .view(),
          now)
      .bills;

  // 名前・設定・中身を変えたカードの印か。ほかのカードの印は、そのまま読める
  bool _isUnclear(String id) {
    final bill = parseCardBillId(id);
    if (bill == null) return false;
    final x = bill.card;
    if (!changes.cards.contains(x)) return true;
    return changes.nameNow(x) != x ||
        (changes.aliasOf(x) ?? x) != x ||
        changes.hasNewDays(x) ||
        changes.isMerged(x) || // ⚠️ 控えのあとで作ったカードをまとめたのも（引いたあとでまとめた、まだの請求が消える。2026-12-27）
        changes.apartFrom(x).isNotEmpty ||
        _contentsOf(seen, x, bill.month).any((u) => changes.isMoved(u.ref)) ||
        _hasMoved(x);
  }

  // 本人がほかのカードに移した中身が、控えのときにあったカードか
  bool _hasMoved(String x) =>
      s.payments.any((p) => p.cardName == x && changes.isMoved(paymentRef(p))) ||
      s.installments.any((i) => i.cardName == x && changes.isMoved(installmentRef(i.id))) ||
      s.loans.any((l) => l.method == x && changes.isMoved(loanRef(l.id)) || l.downPaymentMethod == x && changes.isMoved(downPaymentRef(l.id))) ||
      s.subscriptions.any((c) => c.method == x && changes.isMoved(subscriptionAllRef(c.id)));

  /// いまの名前が [name] のカードの、控えのときの名前
  List<String> _origins(String name) => [for (final card in changes.cards) if (changes.nameNow(card) == name) card];

  static List<BillUnit> _contentsOf(CardBills bills, String card, DateTime month) =>
      [for (final b in bills.ofCard(card, month)) ...unitsOf(b.contents)];

  // まだの支払い（いまの版の記録で見て）
  // ⚠️ 口座から移してきた支払いは、移す前のカードの請求には無い。済んだとみなすと、移してきたローンの 9,005 円も入った 16,309 円を引いたのに、
  //   ローンだけをもう一度聞く（2026-12-27。乱数のテスト）。口座で払い済みなら、移したあとの請求に出ないので、_settle で外れる
  bool _isOpen(String ref, DateTime month) => !_paid.contains(ref) && (changes.isFromAccount(ref) || (_openIn[month] ??= {
        for (var i = -2; i <= 2; i++)
          for (final b in _was.of(DateTime(month.year, month.month + i)))
            if (!_was.isPaid(b)) for (final c in b.contents) c.ref,
      }).contains(ref));
  final Map<DateTime, Set<String>> _openIn = {};

  // [cards] の [month] の請求の中身と額（[bills] で見えていた）。[keep]: 数える中身
  ({Set<String> refs, Set<int> amounts}) _sumOf(CardBills bills, Iterable<String> cards, DateTime month, [bool Function(String ref)? keep]) {
    final refs = <String>{};
    var usage = 0, subscriptions = 0, rows = 0, hasRows = false;
    for (final card in cards) {
      for (final b in bills.ofCard(card, month)) {
        bool wants(BillCharge c) => keep == null || keep(c.ref);
        refs.addAll([for (final c in b.contents) if (wants(c)) c.ref]);
        usage += sumOf(unitsOf(b.charges.where(wants)));
        subscriptions += sumOf(unitsOf(b.subscriptions.where(wants)));
        if (b.rows.isNotEmpty && keep == null) (rows, hasRows) = (rows + b.amount, true);
      }
    }
    return (refs: refs, amounts: {usage, usage + subscriptions, if (hasRows) rows});
  }

  // 印 [x]・[month]（[drawn] を引いた）が、どの支払いのものだったか、ありえるもの全部
  List<_Guess> _guessesOf(String x, DateTime month, int? drawn) {
    final isKept = changes.cards.contains(x), isInUse = seen.billing.isCardInUse(x);
    final groups = <(String, List<String>)>[]; // いまの名前と、そのときまとまっていたカード（控えのときの名前）
    void addGroups(String name, List<String> always, List<String> others) {
      final some = others.take(6).toList(), hasNew = changes.newCardOf(name) != null || changes.isMerged(name);
      for (var bits = 0; bits < 1 << some.length; bits++) {
        final group = [...always, for (final (i, card) in some.indexed) if (bits & 1 << i != 0) card];
        if (group.isNotEmpty || hasNew) groups.add((name, group)); // 空: 控えのあとで作ったカードだけのとき
      }
    }

    // いまの名前が [name] のカードと、以前の版でまとめたが、別のままにしたカード（以前の版の請求には、合わせて出ていた）
    List<String> mergedInto(String name) => [..._origins(name), ...changes.apartFrom(name)];
    if (isKept) addGroups(changes.nameNow(x), [x], mergedInto(changes.nameNow(x))..remove(x));
    // 控えに無い名前・ほかのカードに使い回した名前（いまそのカードが使っているか、そのあとで変えた）
    for (final name in {if (isInUse) x, ?changes.aliasOf(x)}) {
      if (!isKept || name != changes.nameNow(x)) addGroups(name, const [], mergedInto(name));
    }
    for (final card in changes.apartFrom(changes.nameNow(x))) {
      groups.add((card, [card])); // まとめたあとで引いたのかもしれない
    }
    // 名前を入れ替えて、また元に戻した・まとめた: 引いたときは、ほかのカードがこの名前だったのかもしれない
    if (isKept && changes.wasVacated(x)) {
      for (final card in mergedInto(changes.nameNow(x))) {
        if (card != x) groups.add((changes.nameNow(card), [card]));
      }
    }

    final out = <_Guess>[];
    for (final (name, group) in groups) {
      final extra = changes.newCardOf(name), all = [...group, ?extra];
      // 控えのあとで増えた支払いが、そのときもう入っていたかも分からない。カードが 1 枚だけなら、入っていなくても、その請求に入る（いまの版と同じ）
      final isOne = !changes.isMerged(name);
      // 引いてから、中の買い物を消した・分割にしたのかもしれないので、その前の額も（⚠️ 残りの中身の額だけで比べると、まとめた相手の・移した、
      // まだの支払いも入れた方が合って、引かれないまま消える。2026-12-27。乱数のテスト）
      ({Set<String> refs, Set<int> amounts}) shown([bool Function(String ref)? keep]) {
        final sum = _sumOf(_shown, all, month, keep), before = {for (final bills in _shownBefore) ..._sumOf(bills, all, month, keep).amounts}..remove(0);
        return (refs: sum.refs, amounts: {if (sum.refs.isNotEmpty || before.isEmpty) ...sum.amounts, ...before});
      }

      final whole = shown(), old = shown((ref) => !changes.isNew(ref));
      final ReplayStage stage = group.length == 1 && all.length == 1 ? ReplayStage.before : ReplayStage.renamed;
      void add(({Set<String> refs, Set<int> amounts}) sum, ReplayStage stage, [Set<int> more = const {}]) {
        // 💡 中身は、処理したあとで全部消したのかもしれない。⚠️ 候補から外すと、残っている、まとめたもう 1 枚の、まだの支払いだけが候補に
        //   なって、引かれないまま済みになる（2026-12-28。GPT 第 5 回レビュー R3）
        if (sum.refs.isEmpty && !sum.amounts.any((a) => a != 0)) return;
        out.add((name: name, refs: sum.refs, amounts: {...sum.amounts, ...more}, stage: stage, card: stage == ReplayStage.before ? group.single : null));
      }

      if (all.isEmpty) add(_sumOf(_shown, _origins(name), month, changes.isNew), ReplayStage.renamed);
      add(whole, stage, {if (isOne) ...old.amounts}..remove(0));
      if (!isOne && old.refs.length != whole.refs.length) add(old, ReplayStage.renamed);
      // 本人が中身を移したあと
      final left = shown((ref) => !changes.isMoved(ref)), came = _sumOf(seen, [name], month, changes.isMoved);
      if (left.refs.length != whole.refs.length || came.refs.isNotEmpty) {
        // 移した先のカードを、まだまとめていないとき
        if (left.refs.isNotEmpty && came.refs.isNotEmpty) out.add((name: name, refs: left.refs, amounts: left.amounts, stage: ReplayStage.after, card: null));
        add((refs: {...left.refs, ...came.refs}, amounts: {for (final a in left.amounts) for (final b in came.amounts) a + b}), ReplayStage.after);
      }
      // 中身を 1 つずつ移している途中で引いた（⚠️ 全部を移したあとの請求には、引いたときの中身が残っていない。移してから引いた残りの額なのに、
      // 移した定期・ローンまで済んだことになって、引かれないまま消えた。2026-12-27。乱数のテスト）
      final moved = drawn == null ? const <String>[] : whole.refs.where(changes.isMoved).take(6).toList();
      for (var bits = 1; bits < (1 << moved.length); bits++) {
        final gone = {for (final (i, ref) in moved.indexed) if (bits & 1 << i != 0) ref};
        if (gone.length < whole.refs.length) add(shown((ref) => !gone.contains(ref)), ReplayStage.renamed);
      }
    }
    // いまの締め日・引落日で（変えた・締め日の違うカードをまとめた）
    for (final name in {for (final (name, _) in groups) name}) {
      for (final all in {[name], if (changes.apartFrom(name) case final apart when apart.isNotEmpty) [name, ...apart]}) {
        final sum = _sumOf(seen, all, month);
        if (sum.refs.isNotEmpty) out.add((name: name, refs: sum.refs, amounts: sum.amounts, stage: ReplayStage.after, card: null));
      }
    }
    return out;
  }

  // どのカードのものか分からない（もう無い名前で、変えた記録もない）なら null
  _Decision? _decide(String id) {
    final bill = parseCardBillId(id)!, x = bill.card, month = bill.month, drawn = drawnFor(s, _held(id)), guesses = _guessesOf(x, month, drawn);
    final name = changes.cards.contains(x) ? changes.nameNow(x) : (seen.billing.isCardInUse(x) ? x : changes.aliasOf(x));
    if (name == null) return null;
    Set<String> openOf(_Guess g) => {for (final ref in g.refs) if (_isOpen(ref, month)) ref};
    _Decision decide(Set<String> refs, Set<String> unsure, {String? card, ReplayStage stage = ReplayStage.renamed, String? from}) => refs.isEmpty
        ? (id: id, card: card ?? name, month: month, stage: ReplayStage.after, from: null, refs: refs, unsure: unsure.isEmpty ? _nearby(name, month, drawn) : unsure)
        : refs.any(changes.isFromAccount) // カードの請求に入るのは、移したあと
            ? (id: id, card: card ?? name, month: month, stage: ReplayStage.after, from: null, refs: refs, unsure: unsure.difference(refs))
            : (id: id, card: card ?? name, month: month, stage: stage, from: from, refs: refs, unsure: unsure.difference(refs));
    if (guesses.isEmpty) return decide(const {}, _nearby(name, month, drawn, withOld: changes.hasNewDays(name)));

    final amounts = _amountsOf(guesses, month);
    final everything = {for (final g in guesses) ...openOf(g)};
    var match = guesses;
    if (drawn != null) {
      int gapOf(_Guess g) => g.amounts.map((a) => (a - drawn).abs()).reduce(min);
      final near = guesses.map(gapOf).reduce(min), nearest = [for (final g in guesses) if (gapOf(g) == near) g];
      if (near == 0) {
        // 💡 もう済んでいる支払いを、以前の版がもう一度聞いたのでもありえる。まだの支払いだけのものがあれば、そちら（合計の額は、どちらでも同じ）
        final fresh = [for (final g in nearest) if (openOf(g).length == g.refs.length) g];
        match = fresh.isEmpty ? nearest : fresh;
      } else {
        final isNear = near * 10 <= drawn.abs(), other = isNear ? null : _otherCard(drawn, month, guesses);
        if (other != null) return decide(other.refs, everything, stage: ReplayStage.before, from: other.card);
        // 見込みと違う額で引くことはある。1 割より大きく違って、中身の一部とぴったり合うなら、その一部だけを引いた
        // （⚠️ まとめたカードなら、1 割より近くても。あとから増えた・まとめた、まだの支払いも入っている。2026-12-26。乱数のテスト）
        final part = isNear && !changes.isMerged(name) ? null : closestUnits([for (final e in amounts.entries) (ref: e.key, amount: e.value)], drawn);
        if (part != null && sumOf(part) == drawn) {
          return decide({for (final u in part) if (_isOpen(u.ref, month)) u.ref}, everything, card: nearest.first.name);
        }
        // いちばん近いものが、もう済んだ支払いだけなら、それではない
        final nearby = isNear && nearest.any((g) => openOf(g).isNotEmpty) ? const <String>{} : _nearby(name, month, drawn);
        if (nearby.isNotEmpty) return decide(nearby.intersection(everything), nearby);
        // 引いた額と大きく違い、一部とも合わない。まとめたカードなら、控えのあとで増えた、ほかのカードのまだの支払いが混ざっている
        if (!isNear && changes.isMerged(name) && everything.any(changes.isNew)) {
          return decide(guesses.map(openOf).reduce((a, b) => a.intersection(b))..removeWhere(changes.isNew), everything);
        }
        final open = openOf(nearest.first);
        if (guesses.every((g) => gapOf(g) > near * 2 || _isSame(openOf(g), open))) match = nearest;
      }
    }

    // 額の分からない印（「残高はそのまま」）で、控えのあとで増えた支払いも済んだと言えるのは、カードが 1 枚だけのとき。
    // 💡 残高を入力した日より前の引き落としは、どちらでも、いまの残高・見込みは変わらない
    if (drawn == null && changes.isMerged(name) && everything.any(changes.isNew)) {
      final dates = [for (final b in [...seen.ofCard(name, month), ..._shown.ofCard(x, month)]) b.date], day = s.balanceEnteredAt;
      if (day == null || dates.any((d) => !d.isBefore(DateTime(day.year, day.month, day.day)))) {
        final sure = guesses.map(openOf).reduce((a, b) => a.intersection(b))..removeWhere(changes.isNew);
        return decide(sure, everything);
      }
      return decide(everything, const {});
    }

    final opens = [for (final g in match) openOf(g)], first = opens.first;
    int total(Set<String> refs) => refs.fold(0, (sum, ref) => sum + (amounts[ref] ?? 0));
    if (opens.every((o) => _isSame(o, first)) || drawn != null && opens.every((o) => total(o) == total(first))) {
      // 締め日を変える前と後で同じ中身なら、変えたあとのもの（取り消したときに、いまの引落日で出る）。同じ額の別の請求なら、どれでも残りは同じ。
      // ⚠️ 本人が中身を移す前と後で同じなら、移す前（移してからだと、もう済んでいる支払いを移した先で、もう一度聞く。2026-12-27）
      final same = [for (final (i, g) in match.indexed) if (_isSame(opens[i], first)) g];
      final g = same.where((g) => g.stage == ReplayStage.after && changes.hasNewDays(g.name)).lastOrNull ?? same.first;
      final unsure = {if (changes.isMaybeMerged(name)) ...everything.where(changes.isNew)};
      return decide(first, unsure, card: g.name, stage: g.stage, from: g.card);
    }
    return decide(opens.reduce((a, b) => a.intersection(b)), everything, card: match.first.name);
  }

  // 名前を何度も入れ替えたカード: 印の名前を、そのときはほかのカードが使っていた（控えには、控えのときの名前しか無い）。
  // 引いた額とぴったり合う、同じ月のまだの請求が、ほかのカードに 1 つだけあれば、それ（変える前の名前）
  ({String card, Set<String> refs})? _otherCard(int drawn, DateTime month, List<_Guess> guesses) {
    final known = {for (final g in guesses) ...g.refs}, same = <({String card, Set<String> refs})>[];
    for (final card in {for (final b in _shown.of(month)) b.card}) {
      final sum = _sumOf(_shown, [card], month);
      if (!sum.amounts.contains(drawn) || sum.refs.isEmpty || sum.refs.any((ref) => known.contains(ref) || !_isOpen(ref, month))) continue;
      same.add((card: card, refs: sum.refs));
    }
    return same.length == 1 ? same.single : null;
  }

  // 引いたときの締め日・引落日が残っていない印（控えのあとで作ったカード・何度か変えた）: いまの設定では前後の月に入る。引いた額と
  // ぴったり合う、控えのあとで増えたまだの支払いが、前後の月（とこの月）にあれば、それ（前後の月のものは、済みにはせず、知らせて聞く）。
  // [withOld]: 控えのときからある支払いも（締め日を変えたカードの、中身が 1 つも見つからない印）
  Set<String> _nearby(String name, DateTime month, int? drawn, {bool withOld = false}) {
    if (drawn == null) return const {};
    for (final i in const [1, -1]) {
      List<BillUnit> openIn(DateTime at) => [for (final u in _contentsOf(seen, name, at)) if ((withOld || changes.isNew(u.ref)) && _isOpen(u.ref, at)) u];
      final units = openIn(DateTime(month.year, month.month + i)), here = openIn(month);
      for (final all in [units, if (here.isNotEmpty) [...here, ...units]]) {
        final part = sumOf(all) == drawn ? all : closestUnits(all, drawn);
        if (part != null && part.isNotEmpty && sumOf(part) == drawn) return {for (final u in part) u.ref};
      }
    }
    return const {};
  }

  // [guesses] の支払いと、その額
  Map<String, int> _amountsOf(List<_Guess> guesses, DateTime month) {
    final refs = {for (final g in guesses) ...g.refs};
    return {
      for (final bills in [seen, _shown])
        for (final b in bills.of(month))
          for (final u in unitsOf(b.contents)) if (refs.contains(u.ref)) u.ref: u.amount,
    };
  }

  static bool _isSame(Set<String> a, Set<String> b) => a.length == b.length && a.containsAll(b);

  /// [stage] で済みにするものを、済みにする
  void apply(ReplayStage stage) {
    for (final d in _decisions) {
      if (d.stage != stage || !s.handledDrawIds.contains(_held(d.id))) continue;
      final to = _settle(d);
      if (d.unsure.isNotEmpty) s.unsureDraws[_note(d.id)] = to;
    }
  }

  // [d] の支払いを済みにする（まだの請求の全部ならその請求に、一部なら別の 1 件に分けて、印を付ける）。戻り値: 印の ID
  String _settle(_Decision decision) {
    final bills = HouseholdCalc(s.view(), now).bills, card = decision.from ?? decision.card;
    List<CardBill> openOf(String card) => [for (final b in bills.ofCard(card, decision.month)) if (!bills.isPaid(b)) b];
    final open = openOf(card), others = [for (final o in changes.apartFrom(decision.card)) if (o != card) ...openOf(o)];
    final there = {for (final b in [...open, ...others]) for (final c in b.contents) c.ref};
    final _Decision d = (
      id: decision.id,
      card: decision.card,
      month: decision.month,
      stage: decision.stage,
      from: decision.from,
      refs: {for (final ref in decision.refs) if (!changes.isFromAccount(ref) || there.contains(ref)) ref},
      unsure: decision.unsure,
    );
    if (others.any((b) => b.contents.any((c) => d.refs.contains(c.ref)))) return _settleTogether(d, card, [...open, ...others]);
    final whole = [for (final b in open) if (b.hasContents && b.contents.every((c) => d.refs.contains(c.ref))) b];
    final held = _held(d.id), drawn = drawnFor(s, held), covered = {for (final b in whole) for (final c in b.contents) c.ref};
    // 全部変えたあとの、同じ月・同じ額のまだの請求。⚠️ 以前の版で見えていた中身とは違うことがある: 締め日を変えると、済んだ分割の回が次の月に
    // 見えて、その月の分として引いている（いまの版では、その月は次の回）。中身の足りない確定の月から移った利用も同じ
    if (d.stage == ReplayStage.after && d.unsure.isEmpty && drawn != null) {
      for (final b in open) {
        final refs = {for (final c in b.contents) c.ref};
        if (refs.isEmpty || b.rows.isNotEmpty || b.total != drawn && sumOf(unitsOf(b.charges)) != drawn || !refs.containsAll(d.refs)) continue;
        renameDrawId(s, held, b.id);
        return b.id;
      }
    }
    if (d.refs.isNotEmpty && covered.containsAll(d.refs)) {
      renameDrawId(s, held, whole.first.id);
      s.handledDrawIds.addAll([for (final b in whole.skip(1)) b.id]);
      return whole.first.id;
    }
    final first = cardDrawId(card, d.month);
    // 中身がもう無い印。まだの請求があれば、それとは別の番号に（⚠️ 同じ番号にすると、まだの請求が済んだことになる）
    if (d.refs.isEmpty) {
      // 見込みで引いたあとで、その請求の確定が届いた。⚠️ まとめたカードなら、額が近いときだけ（もう 1 枚の、まだの確定かもしれない）
      bool isSame(CardBill b) => !changes.isMerged(d.card) || drawn != null && (b.amount - drawn).abs() * 10 <= drawn.abs();
      final hasRows = open.any((b) => b.part == 1 && b.rows.isNotEmpty && d.unsure.isEmpty && isSame(b));
      final to = s.handledDrawIds.contains(first) || open.any((b) => b.part == 1) && !hasRows ? freeBillId(s, card, d.month) : first;
      renameDrawId(s, held, to);
      return to;
    }
    final to = freeBillId(s, card, d.month), part = parseCardBillId(to)!.part;
    renameDrawId(s, held, to);
    for (final ref in d.refs) {
      s.chargeLinks[ref] = billLinkText((card: card, month: d.month, part: part, date: null));
    }
    return to;
  }

  // 以前の版で 1 枚にまとめて、合わせて引いた請求が、いまの版では別のカードの [open] に分かれる。引いた印は 1 枚の方に付けて、もう 1 枚の
  // 請求は、その印で数えたと残す（引き落としを取り消したら、どちらも、まだに戻る）
  String _settleTogether(_Decision d, String card, List<CardBill> open) {
    final ids = <String>[], refsOf = <String, Set<String>>{};
    for (final b in open) {
      final refs = {for (final c in b.contents) if (d.refs.contains(c.ref)) c.ref};
      if (refs.isEmpty) continue;
      refs.length == b.contents.length ? ids.add(b.id) : (refsOf[b.card] ??= {}).addAll(refs);
    }
    refsOf.forEach((card, refs) {
      final id = freeBillId(s, card, d.month), part = parseCardBillId(id)!.part;
      ids.add(id);
      for (final ref in refs) {
        s.chargeLinks[ref] = billLinkText((card: card, month: d.month, part: part, date: null));
      }
    });
    final first = ids.where((id) => parseCardBillId(id)!.card == card).firstOrNull ?? ids.first;
    renameDrawId(s, _held(d.id), first);
    for (final id in ids) {
      if (id != first) markSettled(s, id, first);
    }
    return first;
  }

  /// 全部変えたあと: 残りの印を付けて、どちらとも言えない支払いの請求に、前に処理した記録があると知らせる。
  /// [others]: 控えのときに処理してあった請求・以前の版で届いた確定で払った請求（その印）に、入っていたのかもしれない支払い
  void finish([Map<String, Set<String>> others = const {}]) {
    if (_decisions.isEmpty && others.isEmpty) return;
    apply(ReplayStage.after);
    final bills = HouseholdCalc(s.view(), now).bills;
    void note(DateTime month, Set<String> refs, String mark) {
      for (var i = -2; i <= 2; i++) {
        for (final b in bills.of(DateTime(month.year, month.month + i))) {
          if (!bills.isPaid(b) && !b.covered && b.contents.any((c) => refs.contains(c.ref))) s.unsureDraws[b.id] = mark;
        }
      }
    }

    for (final d in _decisions) {
      if (s.unsureDraws.remove(_note(d.id)) case final mark?) note(d.month, d.unsure, mark);
    }
    others.forEach((id, refs) {
      final was = parseCardBillId(id)!;
      final paid = bills.ofCard(changes.nameNow(was.card), was.month).where(bills.isPaid).firstOrNull;
      if (paid == null) return;
      // 引いた確定なら、その確定の印
      final row = paid.rows.where((p) => s.handledDrawIds.contains(bankDrawId(p))).firstOrNull;
      note(was.month, refs, row == null ? paid.id : bankDrawId(row));
    });
  }
}
