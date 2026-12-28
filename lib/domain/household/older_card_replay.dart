// 💡 控えがあるとき: 以前の版（公開中＝形式 1）で変えたカードの名前・設定・中身の行き先を、変える前に戻してから、いまの版の手順
//   （card_rename.dart など）で変え直す（docs/bill-and-debit-design.md §10-4）。推測しない。
//   ⚠️ 以前は、つなぎ方をここで別に決めていて、名前を使い回した・請求が 2 件に分かれている・確定が来ているときに、まだの請求が消えた
//   （2026-12-26。独立レビュー F1〜F3）
//   ・以前の版が処理した印（どの支払いのものか、そのままでは分からない）は older_card_marks.dart
import 'dart:math';

import '../expense/card_bills.dart';
import '../models/models.dart';
import '../pending/draw_ids.dart';
import '../rules/bill_link.dart';
import '../rules/billing_rules.dart';
import '../rules/card_type.dart';
import '../rules/date_keys.dart';
import '../rules/installment_rules.dart';
import '../rules/row_records.dart';
import 'bill_links.dart';
import 'card_rename.dart';
import 'commitment_changes.dart';
import 'household_calc.dart';
import 'household_state.dart';
import 'keys.dart';
import 'kept_records.dart';
import 'older_card_bills.dart';
import 'older_card_marks.dart';
import 'row_changes.dart';
import 'settled_marks.dart';

/// 控え [kept] のあとで、以前の版が変えたカードの名前。⚠️ 明細を戻す前に作る（いまの明細から、名前を使い回したかを見る）
class RenamesSince implements CardChanges {
  RenamesSince(this.s, this.kept) {
    _keepApart();
  }

  final HouseholdState s;
  final KeptRecords kept;

  /// 控えのときにあったカード（銀行の表記だけの名前も）
  @override
  late final Set<String> cards = {
    for (final p in kept.rows) p.cardName,
    ...kept.cards.values.map((c) => c.trim()),
    ...kept.paymentDays.keys,
    for (final id in kept.handled) ?parseCardBillId(id)?.card,
  }..removeAll(const {'', kManualPayMethod});

  /// 控えのときの名前 → いまの名前（変わったものだけ）
  late final Map<String, String> renamed = () {
    // 控えのときの名前 → 中身の、いまのカード（と件数）。💡 1 件ずつ別のカードに移せる中身（定期・ローン・Amazon の明細）は、
    //   ほかに無いときだけ見る（⚠️ 1 件移しただけで、名前を変えていないように見える。2026-12-26。乱数のテスト）
    final rows = <String, Map<String, int>>{}, others = <String, Map<String, int>>{};
    final fixed = {for (final p in s.payments) if (!isAmazonSourceId(p.sourceId)) paymentRef(p)};
    for (final (ref, card) in _contents) {
      final was = kept.cardOf(ref)?.trim();
      if (card.isEmpty || card == kManualPayMethod) continue; // 本人が、口座から払うことにした（名前を変えたのではない）
      if (was != null) ((fixed.contains(ref) ? rows : others)[was] ??= {}).update(card, (n) => n + 1, ifAbsent: () => 1);
    }
    bool isVacated(String card) => (s.cardAliases[card] ?? card) != card && !kept.aliases.containsKey(card);
    String? newNameOf(String name) {
      final to = s.cardAliases[name], at = rows[name] ?? others[name];
      if (to == null || to == name) return null;
      // 💡 中身の行き先で見る。別名は、前の名前をほかのカードにもう一度使って、そのカードの名前も変えると、あとの方の行き先に変わる
      // 控えのあとで名前を変えたなら、ほかのカードにある・前の名前のままの定期などは、本人が 1 件ずつ移したもの（2026-12-27。乱数のテスト）。
      // ⚠️ そのカードも別の名前になっているなら、移したのではなく、空いたその名前に変えた（入れ替えてから、片方の名前をまた変えた）
      if (at != null && !rows.containsKey(name) && !kept.aliases.containsKey(name)) {
        at.removeWhere((card, _) => card == name || card != to && cards.contains(card) && !isVacated(card));
        // 空いた名前のカードに中身があるなら、そこに入ったのはこのカード（別名の行き先にある分は、本人がそのあとで移した）
        final into = [for (final card in at.keys) if (card != to && cards.contains(card)) card];
        if (into.length == 1 && at.containsKey(to) && at[into.single]! >= at[to]!) return into.single;
      }
      if (at != null && at.isNotEmpty) {
        final most = at.keys.reduce((best, c) => at[c]! > at[best]! ? c : best);
        return at.containsKey(name) ? null : (at.containsKey(to) ? to : most);
      }
      // 控えの前に変えた名前の別名は、前のカードの方の行き先のままのことがある
      return !kept.aliases.containsKey(name) || kept.paymentDays.containsKey(name) && !s.cardPaymentDays.containsKey(name) ? to : null;
    }

    return {for (final name in s.cardAliases.keys) if (cards.contains(name)) name: ?newNameOf(name)}; // 変えた順
  }();

  @override
  String nameNow(String name) => renamed[name] ?? name;

  // いまの（以前の版で変えたあとの）締め日・引落日・名前のまとめ。やり直す間は、変える前に戻すので、写しておく
  late final Map<String, int> _paymentDays = {...s.cardPaymentDays}, _closingDays = {...s.cardClosingDays};
  late final Map<String, String> _aliases = {...s.cardAliases};
  late final Map<String, String> _firsts = _firstsOf(_paymentDays, _closingDays);
  late final Map<String, String> _moved = _movedByUser();
  final Set<String> _fresh = {};
  final Set<String> _inConfirmation = {}; // 控えのあとで足した買い物のうち、届いた確定の中身だと分かったもの（_placeNewRows）

  /// 控えのあとで、以前の版で新しく作って、ほかのカードにまとめた（かもしれない）カードのまとめ先
  late final Set<String> _newInto = {
    for (final MapEntry(:key, :value) in _aliases.entries)
      if (!cards.contains(key) && !kept.aliases.containsKey(key) && key != value) value,
  };

  // 以前の版でゴミ箱から戻した明細（いまの版が覚えた、なくなる前の姿がまだある）
  late final Map<String, Payment> _back = {
    for (final p in s.payments)
      if (parseRowTrace(s.rowTraces[paymentRef(p)] ?? '')?.row case final row?) paymentRef(p): row,
  };

  // 控えのあとで、以前の版で分割払いにした買い物（分割 → 控えの明細）。💡 以前の版は、もとの明細を記録していない
  late final Map<Installment, Payment> _converted = () {
    final rows = {for (final p in s.payments) paymentRef(p)}, out = <Installment, Payment>{};
    final left = [for (final p in kept.rows) if (canConvertToInstallment(p, CardType.credit) && !rows.contains(paymentRef(p))) p];
    for (final i in s.installments) {
      if (kept.cardOf(installmentRef(i.id)) != null) continue;
      final same = [for (final p in left) if (p.amount == i.totalAmount && p.paymentDate == i.startDate) p];
      // 分割にしたあとで、別のカードに移したのかもしれない
      final p = same.where((p) => nameNow(p.cardName) == i.cardName.trim()).firstOrNull ?? same.firstOrNull;
      if (p != null && left.remove(p)) out[i] = p;
    }
    return out;
  }();
  late final Map<String, String> _convertedFrom = {for (final MapEntry(key: i, value: p) in _converted.entries) installmentRef(i.id): p.cardName};

  // [ref] の、控えのときのカード（控えのあとで分割にしたなら、もとの明細のカード）
  String? _cardBefore(String ref) => kept.cardOf(ref)?.trim() ?? _convertedFrom[ref];

  @override
  bool hasNewDays(String card) {
    final was = _firsts[card] ?? (renamed.containsKey(card) ? null : card);
    return was != null && (kept.paymentDays[was] != _paymentDays[card] || kept.closingDays[was] != _closingDays[card]);
  }

  @override
  String? newCardOf(String card) =>
      _fresh.contains(card) ? _temporary(card) : (cards.any((c) => nameNow(c) == card) ? null : card);

  @override
  bool isMerged(String card) =>
      _newInto.contains(card) || cards.where((c) => nameNow(c) == card).length > 1 || _fresh.contains(card) || isMaybeMerged(card);

  @override
  bool isMaybeMerged(String card) => !cards.contains(card) && !_newInto.contains(card) && cards.where((c) => nameNow(c) == card).length == 1;

  @override
  String? aliasOf(String name) {
    final now = _aliases[name], was = kept.aliases[name];
    return cards.contains(name) && was != null && now == nameNow(was) ? null : now; // 控えの前に変えた名前の、その後
  }

  // 前の名前を、以前の版でほかのカードに使った（そのカードは、いまは別の名前。⚠️ 入れ替えて戻すと、カードの名前だけを見ても分からない）
  bool _isReused(String card) => (aliasOf(card) ?? nameNow(card)) != nameNow(card);

  @override
  bool isMoved(String ref) => _moved.containsKey(ref) || _moved.containsKey(_wholeRef(ref));

  static bool _isAccount(String method) => method.isEmpty || method == kManualPayMethod;

  @override
  bool isFromAccount(String ref) => isMoved(ref) && _isAccount(_cardBefore(ref) ?? _cardBefore(_wholeRef(ref)) ?? '?');

  @override
  bool isNew(String ref) =>
      _cardBefore(ref) == null && _cardBefore(_wholeRef(ref)) == null && !_back.containsKey(ref) && !_unknown.contains(ref);

  // 控えの範囲（KeptRecords.rowsFrom）より古い明細。控えのときにもあったかは分からない（増えたとは言えない）
  late final Set<String> _unknown = {
    for (final p in s.payments) if (kept.rowsFrom case final from? when p.paymentDate.isBefore(from)) paymentRef(p),
  };

  // いまの版ではデビットなのに、以前の版では請求のあるカードに見えて（以前の版は、名前だけで決める）、そこで引き落としを処理したカード
  // → 以前の版での支払い方。⚠️ デビットのままやり直すと、その請求で引いた利用・定期を、使った日にもう一度引く（2026-12-27。乱数のテスト）
  late final Map<String, CardType> _billedThere = () {
    final rules = BillingRules(s.view()), old = BillingRules((s.copy()..cardTypes.clear()).view()); // 以前の版には、支払い方の設定が無い
    final debits = [for (final card in cards) if (rules.typeOf(card) == CardType.debit) card];
    final out = <String, CardType>{};
    for (final x in {for (final id in s.handledDrawIds) if (isLater(id)) parseCardBillId(id)!.card}) {
      final type = old.typeOf(x);
      if (!type.hasBill) continue;
      final names = {nameNow(x), if (!cards.contains(x)) ?aliasOf(x)};
      for (final card in debits) {
        // クレジットのカードにまとめて（ここでは別のカードのまま）、合わせた請求で引いたのも
        if (card == x || nameNow(card) == x || names.contains(nameNow(card)) || names.contains(_apart[card])) out[card] = type;
      }
    }
    return out;
  }();

  @override
  bool isLater(String id) => parseCardBillId(id) != null && !_isKept(id);

  // 控えのときからの処理済みの印か。⚠️ 以前の版で取り消して、もう一度引いたのは、あとからの印（前に引いたときの中身のままとみなすと、
  //   取り消したあとで移した・まとめた、まだの支払いが消えるか、もう一度引く。2026-12-27。乱数のテスト）
  bool _isKept(String id) => _redone.contains(id) || kept.handled.contains(id) && !_drawnAgain.contains(id);
  late final Set<String> _drawnAgain = () {
    final drawn = {
      for (final e in s.balanceHistory) if (e.kind == BalanceEntryKind.draw && !e.recordOnly) ?e.sourceKey: e.id,
    };
    final left = {for (final e in s.balanceHistory) e.id}; // 取り消すと、前に引いた行は履歴からなくなる
    return {for (final MapEntry(:key, :value) in kept.draws.entries) if (drawn.containsKey(key) && !left.contains(value)) key};
  }();

  // 引かれ方の違うカード（クレジットとデビットなど）を、以前の版で 1 枚にまとめた: いまの版ではまとめられないので、別のカードのままにする。
  // ⚠️ 名前だけを張り替えると、まだの請求がデビットの利用になって消えるか、デビットで引いた利用を請求でもう一度引く（2026-12-26。独立レビュー 5）
  void _keepApart() {
    final rules = BillingRules(s.view());
    // 💡 使っていないカードには、分けておくものが無い。別名の行き先は、名前を入れ替えた相手のその後（2026-12-27。乱数のテスト）
    final used = {for (final p in kept.rows) p.cardName, ...kept.cards.values.map((c) => c.trim()), for (final id in kept.handled) ?parseCardBillId(id)?.card};
    bool differs(String a, String b) => !rules.typeOf(a).settlesLike(rules.typeOf(b));
    for (final MapEntry(key: from, value: to) in renamed.entries.toList()) {
      if (!used.contains(from) && renamed.entries.any((e) => e.value == to && used.contains(e.key) && differs(e.key, from))) renamed.remove(from);
    }
    final firsts = _firstsOf(s.cardPaymentDays, s.cardClosingDays);
    for (final MapEntry(key: from, value: to) in renamed.entries.toList()) {
      final other = cards.contains(to) && !renamed.containsKey(to) ? to : firsts[to]!;
      if (other == from || !differs(from, other)) continue;
      renamed.remove(from);
      _apart[from] = to;
      String back(String ref, String card) => card == to && kept.cardOf(ref)?.trim() == from ? from : card;
      _setCards(back);
      for (final p in s.payments) {
        if (p.cardName == from && s.amazonCardOverrides[p.sourceId] == to) s.amazonCardOverrides[p.sourceId] = from;
      }
      s.cardAliases.removeWhere((name, now) => now == to && (name == from || kept.aliases[name] == from));
      s.cardAliases.addAll({for (final e in kept.aliases.entries) if (e.value == from) e.key: from});
      for (final (days, was) in [(s.cardPaymentDays, kept.paymentDays[from]), (s.cardClosingDays, kept.closingDays[from])]) {
        if (was != null) days[from] = was;
      }
    }
  }

  @override
  List<String> apartFrom(String card) => [for (final e in _apart.entries) if (e.value == card) e.key];
  final Map<String, String> _apart = {};

  /// 以前の版で 1 枚にまとめたが、引かれ方が違うので、別のままにしたカード（まとめた 2 枚の両方）
  Set<String> get apart => {..._apart.keys, ..._apart.values};

  /// [card] と、以前の版で 1 枚にまとめてあったカード（別のままにしたもの）
  List<String> togetherWith(String card) => [if (_apart[card] case final to?) to, ...apartFrom(card)];

  // 分割・ローン・定期の 1 回 → その全部の回
  static String _wholeRef(String ref) => ref.startsWith(RegExp('[ils]:')) ? ref.substring(0, max(1, ref.lastIndexOf(':'))) : ref;

  // 新しくできた名前 → その名前に最初に変えたカード（締め日・引落日は、このカードのもの。残りは、あとからまとめた）。
  // 💡 以前の版は、まとめても行き先の設定を変えないので、いまの設定と同じカードが最初
  Map<String, String> _firstsOf(Map<String, int> paymentDays, Map<String, int> closingDays) {
    final sources = <String, List<String>>{};
    for (final MapEntry(key: from, value: to) in renamed.entries) {
      if (!cards.contains(to) || renamed.containsKey(to)) (sources[to] ??= []).add(from);
    }
    int likeness(String from, String to) =>
        (kept.paymentDays[from] == paymentDays[to] ? 2 : 0) + (kept.closingDays[from] == closingDays[to] ? 1 : 0);
    return {
      for (final MapEntry(key: to, value: from) in sources.entries)
        to: from.reduce((best, c) => likeness(c, to) > likeness(best, to) ? c : best),
    };
  }

  // 請求の中身になるもの（見分け方と、いまのカード）
  Iterable<(String ref, String card)> get _contents sync* {
    for (final p in s.payments) {
      yield (paymentRef(p), p.cardName);
    }
    for (final i in s.installments) {
      yield (installmentRef(i.id), i.cardName.trim());
    }
    for (final l in s.loans) {
      yield (loanRef(l.id), l.method);
      yield (downPaymentRef(l.id), l.downPaymentMethod);
    }
    for (final c in s.subscriptions) {
      yield (subscriptionAllRef(c.id), c.method);
    }
  }

  // 以前の版で、本人が別のカード・支払い方に移した定期・ローン・分割・Amazon の明細（見分け方 → いまのカード）
  Map<String, String> _movedByUser() {
    final orders = {for (final p in s.payments) if (s.amazonCardOverrides[p.sourceId] == p.cardName) paymentRef(p)};
    final rows = {for (final p in s.payments) paymentRef(p)}.difference(orders);
    return {
      for (final (ref, card) in _contents)
        if (!rows.contains(ref))
          if (_cardBefore(ref) case final was? when nameNow(was) != card) ref: card,
    };
  }

  /// いまの名前 [card] の中身 [ref] の、変える前のカード。控えのあとで増えたものは、同じカードのものとみなす（決まらなければ、いまの名前）
  String _nameBefore(String ref, String card) {
    final was = kept.cardOf(ref)?.trim() ?? _back[ref]?.cardName;
    if (was != null && nameNow(was) == card) return was;
    if (cards.contains(card) && !renamed.containsKey(card)) return card;
    // ⚠️ 何枚かをまとめて新しい名前にしたなら、いまの締め日の元のカード（ほかのカードとみなすと、締め日が違って、引いた請求の月に入る）
    return _firsts[card] ?? (renamed.containsKey(card) ? _temporary(card) : card);
  }

  // 名前を変えたあとで、同じ名前のカードを新しく作った。やり直すあいだだけの名前（文字は同じなので、支払い方の既定も同じ）
  static String _temporary(String card) => '$card\u0000';

  /// 本人が別のカードに移した Amazon の明細（移す前の姿。デビットのカードから移したなら、台帳にその行がある）
  final List<Payment> movedOrders = [];

  /// 名前・締め日・引落日・支払い方を変える前に戻してから、いまの版の手順で変え直す。
  /// [mails]: あとで取り込み直すメールの明細（older_records.dart。いまの名前）。[shown]: 以前の版が書いた明細の全部
  void redo(DateTime now, List<Payment> mails, List<Payment> shown) {
    if (_convertedFrom.isEmpty && renamed.isEmpty && _moved.isEmpty && _apart.isEmpty && _newInto.isEmpty && _back.isEmpty && _billedThere.isEmpty &&
        !cards.any(hasNewDays) &&
        !cards.any(_isReused) &&
        !s.handledDrawIds.any((id) => isLater(id) && !cards.contains(parseCardBillId(id)!.card))) {
      return _removeAgain(now);
    }
    // 以前の版が、もう新しい名前にしてあるもの（いまの名前のまま、最後に戻す）
    final budgets = {...s.budgets}, rates = {...s.cardInterestRates}, icons = {...s.cardIcons};
    final overrides = {...s.amazonCardOverrides}, deleted = {...s.deletedDupKeys}, converted = {...s.convertedPaymentKeys};
    // デビットの台帳は、このあとで別に直す（older_records.dart）
    final ledger = {...s.foldedDebitKeys};

    final there = {for (final e in _billedThere.entries) nameNow(e.key): e.value}, balance = s.currentBalance;
    final seen = LaterMarks.shownInOldVersion(s.copy()..payments = [...shown]..cardTypes.addAll(there), now); // いまの名前・設定で
    final paymentDays = _paymentDays, closingDays = _closingDays, aliases = _aliases, firsts = {..._firsts}; // ⚠️ 変える前に戻す前に写す
    s.cardAliases
      ..clear()
      ..addAll(kept.aliases);
    final afterMove = _markedAfterMove; // 変える前に戻す前に見る
    moveDrawIds(s, (id) => afterMove.contains(id) ? 'moved:$id' : id);
    _undo(now);
    _removeAgain(now);
    _convertAgain(now);
    final unsure = {..._placeNewRows(now, mails, seen), ..._placeNewContents(now)};
    if (_billedThere.isNotEmpty) {
      // ⚠️ 以前の版で処理した請求の印は、よけておく（中身が、処理済みの請求にあとから入ってきたように見えて、もう一度聞く）
      const held = 'there:';
      moveDrawIds(s, (id) => isLater(id) ? '$held$id' : id);
      _billedThere.forEach((card, type) => changeCardType(s, now, card, type));
      moveDrawIds(s, (id) => id.startsWith(held) ? id.substring(held.length) : id);
    }
    final marks = LaterMarks(s, now, this, seen);
    for (final (from, to) in _steps(firsts)) {
      _rename(now, from, to);
    }
    marks.apply(ReplayStage.renamed);
    final later = _drawnAfterChanges(now, seen);
    moveDrawIds(s, (id) => later.contains(id) ? 'changed:$id' : id);
    for (final card in {...s.cardPaymentDays.keys, ...s.cardClosingDays.keys, ...paymentDays.keys, ...closingDays.keys}) {
      if (s.cardPaymentDays[card] == paymentDays[card] && s.cardClosingDays[card] == closingDays[card]) continue;
      changeCardSettings(s, now, card, () {
        for (final (days, day) in [(s.cardPaymentDays, paymentDays[card]), (s.cardClosingDays, closingDays[card])]) {
          day == null ? days.remove(card) : days[card] = day;
        }
      });
    }
    _moveAgain(now);
    for (final id in afterMove) {
      final at = s.settledAt[id]; // 移す前の請求で数えたと分かったなら、そのまま
      renameDrawId(s, 'moved:$id', id);
      if (at != null) markSettled(s, id, at);
    }
    moveDrawIds(s, (id) => id.startsWith('changed:') ? id.substring('changed:'.length) : id);
    for (final card in there.keys) {
      changeCardType(s, now, card, CardType.debit);
    }
    s.currentBalance = balance; // 支払い方を変えると、台帳の分だけ動く（台帳も、下で元に戻す）

    void put<T>(Map<String, T> map, Map<String, T> values) => map
      ..clear()
      ..addAll(values);
    void putAll(Set<String> set, Set<String> values) => set
      ..clear()
      ..addAll(values);
    put(s.budgets, budgets);
    put(s.cardInterestRates, rates);
    put(s.cardIcons, icons);
    put(s.cardAliases, aliases);
    put(s.amazonCardOverrides, overrides);
    putAll(s.deletedDupKeys, deleted);
    putAll(s.convertedPaymentKeys, converted);
    put(s.cardPaymentDays, paymentDays);
    put(s.cardClosingDays, closingDays);
    putAll(s.foldedDebitKeys, ledger);
    marks.finish(unsure);
  }

  // カードで払っていた定期・ローンを、以前の版で口座振替・手動に移して、そのあとで付けた印。
  // ⚠️ 移す前からあったとみなすと、もう来ている確定に入っていたことが分からなくなり、代わりに移してきた、まだの支払いが、その確定に
  //   紛れて消える（8,202 円の定期と 8,103 円のローン。2026-12-27。乱数のテスト）
  Set<String> get _markedAfterMove {
    bool isOut(String ref, String to) => _moved.containsKey(ref) && !_isAccount(_cardBefore(ref) ?? '') && _isAccount(to);
    final heads = {
      for (final c in s.subscriptions) if (isOut(subscriptionAllRef(c.id), c.method)) 'sub:${c.id}:',
      for (final l in s.loans) ...{
        if (isOut(loanRef(l.id), l.method)) 'loan:${l.id}:',
        if (isOut(downPaymentRef(l.id), l.downPaymentMethod)) downPaymentDrawId(l.id),
      },
    };
    return {for (final id in s.handledDrawIds) if (!kept.handled.contains(id) && heads.any(id.startsWith)) id};
  }

  // 銀行の確定を引いた印のうち、締め日・引落日を変えた・中身を移したあとで引いたもの。変える前に引いたのなら、そのときの中身は、もう
  // 済んでいる。どちらだったかは残っていないので、額で決める: 変える前の中身との差が、変えたあと（[seen]）の半分より小さければ、変える前
  Set<String> _drawnAfterChanges(DateTime now, CardBills seen) {
    final before = HouseholdCalc(s.view(), now).bills;
    return {
      for (final p in s.payments)
        if (p.source == PaymentSource.bank)
          if (bankDrawId(p) case final id when s.handledDrawIds.contains(id) && !_isKept(id))
            if (_gapTo(before, p, p.cardName) * 2 >= _gapTo(seen, p, p.cardName)) id,
    };
  }

  // 1 枚の名前を変える・まとめる。まだの請求を、処理済みの請求のある月にまとめるなら、別の 1 件にする
  // （いまの版の画面では、先に処理してもらう＝UnsettledBill。以前の版は、そのまままとめる。確定の来ている請求は、確定の額が正しいので、そのまま）
  void _rename(DateTime now, String from, String to) {
    final before = PaymentUses(s, now);
    bool isBesideHandled(CardBill b) =>
        !b.isConfirmed &&
        [(from, to), (to, from)].any((e) => b.card == e.$1 && s.handledDrawIds.contains(cardBillId(e.$2, b.month, b.part)));
    final open = {
      for (final MapEntry(:key, value: use) in before.byKey.entries)
        if (use.open && use.bill != null && isBesideHandled(use.bill!)) key,
    };
    // ⚠️ 引かれ方が違うままだと、まとめられずに例外になり、データが開けなくなる。ここまで来たら（_keepApart で分けきれなかったら）、行き先の
    //   支払い方にそろえる（どの支払いも 1 回だけ数えるのは changeCardType。2026-12-27。乱数のテスト）
    final rules = BillingRules(s.view());
    if (!rules.canMerge(from, to)) changeCardType(s, now, from, rules.typeOf(to));
    renameCard(s, now, from, to);
    askSeparately(s, now, before, open);
  }

  // 控えのあとで増えた中身は、どのカードのものだったか分からない（以前の版は、まとめると、もとのカードを残さない）。
  // もう処理したカードの請求に入るなら、同じ名前にまとめた、まだのカードのものとみなす（⚠️ 処理した方とみなすと、引かれないまま消える）。
  // 戻り値: 名前を変えただけかもしれないので、知らせて聞くもの（処理した請求の印 → 見分け方）
  Map<String, Set<String>> _placeNewContents(DateTime now) {
    final unsure = <String, Set<String>>{};
    if (renamed.isEmpty && _newInto.isEmpty) return unsure;
    final contents = {for (final (ref, card) in _contents) if (isNew(ref) && cards.contains(card) && !_inConfirmation.contains(ref)) ref: card};
    contents.removeWhere((_, card) => !isMerged(nameNow(card)));
    if (contents.isEmpty) return unsure;
    final bills = HouseholdCalc(s.view(), now).bills, shown = LaterMarks.shownInOldVersion(s, now), to = <String, String>{};
    bool isDone(String card, DateTime month) =>
        bills.ofCard(card, month).any((b) => b.isConfirmed) || _isKept(cardDrawId(card, month));
    for (var i = -13; i <= 3; i++) {
      final month = DateTime(now.year, now.month + i);
      for (final b in shown.of(month)) {
        for (final c in b.contents) {
          final ref = contents.containsKey(c.ref) ? c.ref : _wholeRef(c.ref), card = contents[ref];
          if (card == null || to.containsKey(ref) || !isDone(card, month)) continue;
          // 💡 何月の請求に入るかは、そのカードの締め日で見る（20 日締めの引いたカードに足した 11/28 の買い物は、次の請求。2026-12-27。乱数のテスト）
          final use = s.payments.where((p) => paymentRef(p) == ref).firstOrNull;
          DateTime monthOn(String o) => use == null ? month : bills.billing.billMonthOfUsage(use.copyWith(cardName: o));
          final other = cards.where((o) => o != card && nameNow(o) == nameNow(card) && !isDone(o, monthOn(o))).firstOrNull;
          final isUnsure = other == null && isMaybeMerged(nameNow(card));
          if (other != null || isUnsure || _newInto.contains(nameNow(card))) to[ref] = other ?? _temporary(nameNow(card));
          if (isUnsure) (unsure[cardDrawId(card, month)] ??= {}).add(c.ref);
        }
      }
    }
    if (to.isEmpty) return unsure;
    for (final card in {...to.values}) {
      if (!card.endsWith('\u0000')) continue;
      final name = card.substring(0, card.length - 1);
      _fresh.add(name);
      // ⚠️ 支払い方は、その名前になるカードのもの（s.cardTypes は、変える前の名前で持っている。2026-12-27）
      _copySettings(name, bills.billing.typeOf(cards.contains(name) && !renamed.containsKey(name) ? name : _firsts[name] ?? name));
    }
    _setCards((ref, card) => to[ref] ?? card);
    return unsure;
  }

  // 以前の版で分割払いにした買い物を、いまの版の手順で変え直す（⚠️ 通さないと、もう引いた請求に入っていた買い物の初回・確定で数えた請求が
  // まだに見えて、もう一度引く。2026-12-27。乱数のテスト）
  void _convertAgain(DateTime now) {
    _converted.forEach((i, p) {
      s.installments.removeWhere((o) => o.id == i.id);
      s.payments.add(p);
      convertRow(s, now, p, i.copyWith(cardName: p.cardName));
    });
  }

  // 控えのあとで届いたメールの明細（[mails] の中の）を、名前・締め日・中身を変える前のカードに置く（あとでもう一度、いまの規則で取り込む）。
  // ⚠️ やり直しに入れないと、変えたあとで届いたことになる: 引いた請求のあるカードにまとめた、まだの買い物が消える・確定で引いた請求の中身を、
  //   締め日を変えたあとでもう一度引く（2026-12-27。独立レビュー 3 回目の 3）
  // 戻り値: 確定に入っていたのかもしれないので、知らせて聞くもの（その確定の請求の印 → 見分け方）
  Map<String, Set<String>> _placeNewRows(DateTime now, List<Payment> mails, CardBills seen) {
    final unsure = <String, Set<String>>{};
    final known = {for (final p in s.payments) paymentRef(p)};
    final rows = [for (final p in mails) if (!p.infoOnly && !known.contains(paymentRef(p)) && isNew(paymentRef(p))) p];
    // 同じ買い物かもしれない明細があれば、どちらを残すかは、あとの取り込みで決める
    bool isSamePurchase(Payment o, Payment p) =>
        o.source != PaymentSource.bank && o.amount == p.amount && dayKey(o.paymentDate) == dayKey(p.paymentDate) &&
        (nameNow(o.cardName) == p.cardName || isAmazonSourceId(o.sourceId) || isAmazonSourceId(p.sourceId));
    // 確定が届いたなら、以前の版で手入力した買い物も、その中身かもしれない（⚠️ 見ていなくて、6,606 円と 7,607 円を足したあとで届いた 24,814 円の
    // 確定が、どのカードのものか分からず、同じ 24,814 円をもう一度聞いていた。2026-12-27。乱数のテスト）
    final order = {for (final (i, p) in s.payments.indexed) paymentRef(p): i};
    final typed = {
      if (rows.any((p) => p.source == PaymentSource.bank))
        for (final p in s.payments) if (p.source == PaymentSource.manual && !p.infoOnly && isNew(paymentRef(p))) paymentRef(p): p,
    };
    String nameOf(Payment p) => typed.containsKey(paymentRef(p)) ? nameNow(p.cardName.replaceAll('\u0000', '')) : p.cardName;
    final uses = [
      for (final p in rows) if (p.source != PaymentSource.bank && !s.payments.any((o) => isSamePurchase(o, p))) p,
      ...typed.values,
    ];
    s.payments = [for (final p in s.payments) if (!typed.containsKey(paymentRef(p))) p];
    final before = <Payment>[], taken = <String>{}; // その確定に入っていた利用・もう 1 通を当てはめた請求
    final confirmations = [
      for (final p in rows)
        if (p.source == PaymentSource.bank)
          if (_receiverOf(p, uses, taken, now, seen, nameOf) case final at?) () {
            taken.add(at.bill);
            if (at.unsure.isNotEmpty) unsure[at.bill] = at.unsure;
            before.addAll([for (final o in at.uses) o.copyWith(cardName: at.card)]);
            uses.removeWhere(at.uses.contains);
            return p.copyWith(cardName: at.card);
          }(),
    ];
    _inConfirmation.addAll(before.map(paymentRef));
    if (before.isNotEmpty) changeContents(s, now, () => s.payments.addAll(before));
    for (final p in confirmations) {
      changeRows(s, now, () => s.payments.add(p));
    }
    if (uses.isNotEmpty) {
      changeContents(
          s, now, () => s.payments.addAll([for (final p in uses) typed[paymentRef(p)] ?? p.copyWith(cardName: _nameBefore(paymentRef(p), p.cardName))]));
    }
    if (typed.isNotEmpty) {
      int at(Payment p) => order[paymentRef(p)] ?? order.length;
      final list = [...s.payments.indexed]..sort((a, b) => at(a.$2) != at(b.$2) ? at(a.$2) - at(b.$2) : a.$1 - b.$1);
      s.payments = [for (final (_, p) in list) p];
    }
    return unsure;
  }

  // 銀行の確定 [p] が、どのカードに・変える前と後のどちらで届いたかは残っていないので、同じ月の見込みと額を見比べる: 変える前の 1 枚
  // （[uses]: 以前の版で届いた利用。入っていたかもしれない）の方が近ければ、そのカードに届いた。変えたあと（[seen]）の方が近ければ null
  // （あとで取り込む）。
  // ⚠️ まとめたあとで届いたことにすると、もう 1 枚のまだの請求まで、確定に入っていたことになって、引かれないまま消える。変える前に届いた
  //   ことにすると、まとめる前の Amazonマスターの分まで、三井住友の確定に入っていたことになって消える（2026-12-27。乱数のテスト）
  // 確定の額より大きい中身のカードしか無ければ、その中身は入っていない（ほかの、中身の無いカードに届いた。中身は、知らせて聞く）
  ({String card, String bill, List<Payment> uses, Set<String> unsure})? _receiverOf(
      Payment p, List<Payment> uses, Set<String> taken, DateTime now, CardBills seen, String Function(Payment p) nameOf) {
    final shown = LaterMarks.shownInOldVersion(s, now), rules = shown.billing;
    ({String card, String bill, List<Payment> uses, Set<String> unsure})? best, empty;
    var near = p.amount.abs(), fits = false; // 何も無い請求との差
    final over = <String>{};
    for (final card in cards) {
      if (nameNow(card) != p.cardName) continue;
      final month = rules.billMonthOf(p.copyWith(cardName: card)).month;
      final bill = cardDrawId(card, month);
      if (taken.contains(bill)) continue;
      final here = [
        for (final o in uses)
          if (nameOf(o) == p.cardName && rules.billMonthOfUsage(o.copyWith(cardName: card)) == month) o,
      ];
      final own = [for (final b in shown.ofCard(card, month)) ...b.contents], due = own.fold(0, (sum, c) => sum + c.amount);
      if (own.isEmpty && here.isEmpty) empty ??= (card: card, bill: bill, uses: const [], unsure: over);
      over.addAll([for (final c in own) c.ref]);
      if (own.isNotEmpty && due - p.amount <= max(100, p.amount ~/ 10) || here.isNotEmpty) fits = true;
      for (final some in [<Payment>[], if (here.isNotEmpty) here]) {
        final gap = _gapTo(shown, p, card, some.fold(0, (sum, o) => sum + o.amount));
        if (gap < near) (near, best) = (gap, (card: card, bill: bill, uses: some, unsure: const {}));
      }
    }
    if (empty != null && over.isNotEmpty && !fits) return empty;
    // どちらでも額が同じなら、引落日の合う方（10 日払いのカードを 27 日払いのカードにまとめると、10 日の確定は、別の月の請求に見える）
    bool isOnDay(BillingRules at, String card) =>
        at.cardDrawDateOf(card, at.billMonthOf(p.copyWith(cardName: card)).month) == DateTime(p.paymentDate.year, p.paymentDate.month, p.paymentDate.day);
    final after = _gapTo(seen, p, p.cardName);
    if (best != null && after == near && isOnDay(rules, best.card) && !isOnDay(seen.billing, p.cardName)) return best;
    return after <= near ? null : best;
  }

  // 銀行の確定 [p] の額と、[card] の同じ月の請求（＋[more]）との差。三井住友の 1 通には、Amazonマスターの分も入っている（ことがある）
  static int _gapTo(CardBills bills, Payment p, String card, [int more = 0]) {
    final rules = bills.billing, month = bills.of(rules.billMonthOf(p.copyWith(cardName: card)).month);
    int dueOf(bool Function(String card) wants) => month.fold(more, (sum, b) => wants(b.card) ? sum + b.estimate : sum);
    final own = dueOf((c) => c == card), isSmbc = rules.typeOf(card) == CardType.smbc;
    final all = isSmbc ? dueOf((c) => c == card || rules.typeOf(c) == CardType.amazon) : own;
    return min((p.amount - own).abs(), (p.amount - all).abs());
  }

  // やり直すあいだの名前のカードに、[card] の設定を
  void _copySettings(String card, CardType type) {
    for (final (days, day) in [(s.cardPaymentDays, _paymentDays[card]), (s.cardClosingDays, _closingDays[card])]) {
      if (day != null) days[_temporary(card)] = day;
    }
    putCardType(s, _temporary(card), type);
  }

  void _setCards(String Function(String ref, String card) cardOf) {
    s.payments = [for (final p in s.payments) p.copyWith(cardName: cardOf(paymentRef(p), p.cardName))];
    s.installments = [for (final i in s.installments) i.copyWith(cardName: cardOf(installmentRef(i.id), i.cardName.trim()))];
    s.loans = [
      for (final l in s.loans)
        l.copyWith(method: cardOf(loanRef(l.id), l.method), downPaymentMethod: cardOf(downPaymentRef(l.id), l.downPaymentMethod)),
    ];
    s.subscriptions = [for (final c in s.subscriptions) c.copyWith(method: cardOf(subscriptionAllRef(c.id), c.method))];
  }

  // 中身・設定を、変える前に戻す
  void _undo(DateTime now) {
    _setCards((ref, card) {
      if (isMoved(ref)) return _cardBefore(ref)!;
      if (card.isEmpty || card == kManualPayMethod && kept.cardOf(ref) == null) return card;
      final name = _nameBefore(ref, card);
      if (name == _temporary(card)) _fresh.add(card);
      return name;
    });
    for (final (days, was) in [(s.cardPaymentDays, kept.paymentDays), (s.cardClosingDays, kept.closingDays)]) {
      final now = {...days};
      days
        ..clear()
        ..addAll(was);
      // 控えのあとで作ったカード。💡 前の名前を使い回したカードは、名前を戻す間だけの名前（_temporary）で置いておく
      now.forEach((card, day) {
        if (cards.contains(card) && !renamed.containsKey(card) || renamed.containsValue(card)) return;
        days[renamed.containsKey(card) ? _temporary(card) : card] = day;
      });
    }
    // ゴミ箱から戻した明細は、いまの版の手順で戻す（⚠️ なくなる前の姿を覚えたままだと、次の操作で、なくなった明細とみなして消す。
    //   2026-12-26。独立レビュー 2）
    if (_back.isEmpty) return;
    final rows = s.payments;
    s.payments = [for (final p in rows) if (!_back.containsKey(paymentRef(p))) p];
    changeRows(s, now, () => s.payments = rows);
  }

  // 控えにあった支払い・銀行の確定のうち、以前の版で消したものを、いまの版の手順で消す。
  // ⚠️ 初めから無かったことにすると、確定の額と、残りの中身が合わなくなる: 801 円と 9,000 円で 9,801 円の確定から 801 円を消すと、あとで
  //   まとめたカードのまだの 1,104 円が、その確定に入っていたことになって、引かれないまま消える（2026-12-27。独立レビュー）。引いた確定を
  //   消したときも、カードをまとめる前に、その請求を済みにする（まとめたあとだと、まだの請求が済んだことになる。2026-12-28）
  void _removeAgain(DateTime now) {
    final gone = {for (final p in _removedRows) paymentRef(p): p};
    if (gone.isEmpty && !hasRemoved) return;
    final handled = {...s.handledDrawIds};
    // ⚠️ 控えのあとで足したものは、そのあいだ外しておく。入れたままだと、まとめたカードの新しい 7,105 円が混ざって、引いた確定の額と、
    //   残りの中身を数えたことが残らない（7,105 円が、その確定に紛れて消えた。2026-12-27。乱数のテスト）
    final rows = s.payments, installments = s.installments, loans = s.loans, subscriptions = s.subscriptions;
    bool isAdded(Payment p) => p.source != PaymentSource.bank && isNew(paymentRef(p));
    s
      ..payments = [for (final p in rows) if (!isAdded(p)) p, ...gone.values]
      ..installments = [for (final i in installments) if (!isNew(installmentRef(i.id))) i, ..._removedInstallments]
      ..loans = [for (final l in loans) if (!isNew(loanRef(l.id))) l, ..._removedLoans]
      ..subscriptions = [for (final c in subscriptions) if (!isNew(subscriptionAllRef(c.id))) c, ..._removedSubscriptions];
    final ids = {for (final i in _removedInstallments) i.id, for (final l in _removedLoans) l.id, for (final c in _removedSubscriptions) c.id};
    if (ids.isNotEmpty) {
      changeCommitments(s, now, ids, () {
        s
          ..installments = [for (final i in s.installments) if (!ids.contains(i.id)) i]
          ..loans = [for (final l in s.loans) if (!ids.contains(l.id)) l]
          ..subscriptions = [for (final c in s.subscriptions) if (!ids.contains(c.id)) c];
      });
    }
    if (gone.isNotEmpty) {
      final before = HouseholdCalc(s.view(), now);
      changeRows(s, now, () {
        for (final p in gone.values) {
          handOverDeleted(s, before, p);
        }
        s.payments.removeWhere((p) => gone.containsKey(paymentRef(p)));
      });
    }
    s
      ..payments = rows
      ..installments = installments
      ..loans = loans
      ..subscriptions = subscriptions;
    _redone.addAll(s.handledDrawIds.difference(handled));
  }

  final Set<String> _redone = {}; // _removeAgain で、いまの版の手順が付けた印（以前の版の印ではないので、どの支払いのものか分かっている）

  @override
  bool wasVacated(String name) => _aliases.containsKey(name) && !kept.aliases.containsKey(name);

  @override
  Map<String, Payment> get convertedRows => {for (final MapEntry(key: i, value: p) in _converted.entries) i.id: p};

  @override
  bool get hasRemoved =>
      _removed.isNotEmpty || _removedInstallments.isNotEmpty || _removedLoans.isNotEmpty || _removedSubscriptions.isNotEmpty;

  @override
  void addRemoved(HouseholdState s) => s
    ..payments = [...s.payments, ..._removed]
    ..installments = [...s.installments, ..._removedInstallments]
    ..loans = [...s.loans, ..._removedLoans]
    ..subscriptions = [...s.subscriptions, ..._removedSubscriptions];

  // 控えのあとで、以前の版で消したもの（控えのときの姿）
  late final List<Payment> _removedRows = () {
    final left = {for (final p in s.payments) paymentRef(p)}, rules = BillingRules(s.view());
    return [
      for (final p in kept.rows)
        if (!p.infoOnly && !left.contains(paymentRef(p)) && rules.typeOf(p.cardName).hasBill && !_isConverted(p)) p,
    ];
  }();
  late final List<Payment> _removed = [for (final p in _removedRows) if (p.source.isPurchase) p];
  late final List<Installment> _removedInstallments = _gone(kept.installments, s.installments, (i) => i.id);
  late final List<Loan> _removedLoans = _gone(kept.loans, s.loans, (l) => l.id);
  late final List<Subscription> _removedSubscriptions = _gone(kept.subscriptions, s.subscriptions, (c) => c.id);

  static List<T> _gone<T>(List<T> was, List<T> now, String Function(T) idOf) {
    final left = {for (final e in now) idOf(e)};
    return [for (final e in was) if (!left.contains(idOf(e))) e];
  }

  bool _isConverted(Payment p) =>
      s.convertedSourceIds.contains(p.sourceId) ||
      s.convertedPaymentKeys.contains(paymentDupKey(nameNow(p.cardName), p.amount, p.paymentDate, p.source)) ||
      s.convertedPaymentKeys.contains(paymentDupKey(p.cardName, p.amount, p.paymentDate, p.source));

  // 本人が移した定期・ローン・分割・Amazon の明細を、いまの版の手順で移す
  void _moveAgain(DateTime now) {
    if (_moved.isEmpty) return;
    String to(String ref, String card) => _moved[ref] ?? card;
    final ids = {
      for (final i in s.installments) if (_moved.containsKey(installmentRef(i.id))) i.id,
      for (final l in s.loans) if (_moved.containsKey(loanRef(l.id)) || _moved.containsKey(downPaymentRef(l.id))) l.id,
      for (final c in s.subscriptions) if (_moved.containsKey(subscriptionAllRef(c.id))) c.id,
    };
    if (ids.isNotEmpty) {
      changeCommitments(s, now, ids, () {
        final rows = s.payments; // 明細は、下で 1 件ずつ
        _setCards(to);
        s.payments = rows;
      });
    }
    for (final p in [...s.payments]) {
      final ref = paymentRef(p), card = _moved[ref];
      if (card == null) continue;
      movedOrders.add(p);
      changeUsageCard(s, now, p, () {
        s.payments = [for (final o in s.payments) paymentRef(o) == ref ? o.copyWith(cardName: card) : o];
      });
    }
  }

  // 変える順番。行き先の名前を、まだほかのカードが使っているなら、そちらを先に。入れ替えなら、いったん別の名前にする。
  // ⚠️ 何枚かを 1 つの新しい名前にしたときは、[firsts] のカードから（締め日が違うと、請求の中身が変わる。2026-12-26。乱数のテスト）
  List<(String from, String to)> _steps(Map<String, String> firsts) {
    final left = [for (final e in renamed.entries) (e.key, e.value), for (final card in _fresh) (_temporary(card), card)];
    final out = <(String, String)>[];
    while (left.isNotEmpty) {
      final i = left.indexWhere((e) =>
          !left.any((o) => o.$1 == e.$2) && (firsts[e.$2] == null || firsts[e.$2] == e.$1 || !left.any((o) => o.$1 == firsts[e.$2])));
      if (i >= 0) {
        out.add(left.removeAt(i));
        continue;
      }
      final (from, to) = left.removeAt(0);
      final free = '${_temporary(from)}\u0000';
      out.add((from, free));
      left.add((free, to));
      if (firsts[to] == from) firsts[to] = free;
    }
    return out;
  }
}
