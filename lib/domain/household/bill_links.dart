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
import 'dart:math' show min;

import '../expense/card_bills.dart';
import '../models/models.dart';
import '../pending/draw_ids.dart';
import '../rules/bill_link.dart';
import '../rules/billing_rules.dart';
import '../rules/card_type.dart';
import '../rules/row_records.dart';
import '../rules/date_keys.dart';
import 'commitment_changes.dart';
import 'debit_ledger.dart';
import 'difference_notes.dart' show keepSettled;
import 'household_calc.dart';
import 'household_state.dart';
import 'row_changes.dart';
import 'settled_marks.dart';

/// [card] の設定を変える（[change] の中で変える）
void changeCardSettings(HouseholdState s, DateTime now, String card, void Function() change) =>
    withLostRows(s, now, () => keepSettled(s, now, () => _changeCardSettings(s, now, card, change)));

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
  ], newId: (id) => id).run(fits: fits);
}

// 💡 デビットに直しても、クレジットの頃に処理した請求（処理済みの印・行き先）は残る。締め日・名前を変えるときは、請求のあるカードとして
//   変えてから、支払い方を戻す。⚠️ デビットのまま変えると、請求が無いように見えて記録が崩れ、クレジットに戻したときに、
//   引いた利用がもう一度出る・まだの利用が引かれないまま消える（2026-12-24）
void _asBilled(HouseholdState s, DateTime now, Set<String> cards, void Function() change, {required (String card, CardType type) after}) {
  for (final c in cards) {
    s.cardTypes[c] = CardType.credit;
  }
  final counted = {for (final c in cards) ..._uncountInBills(s, c, keepsOthers: true)};
  // ⚠️ デビットで、使った時点で払うもの（請求で数えた印の無い利用・定期）は、クレジットの頃の請求の中身ではない。混ぜると、額がたまたま近い
  //   確定で「数えた」ことになり、デビットで払う家賃が見込みから消える（2026-12-27。独立レビュー）。
  //   💡 プリペイドの記録はクレジットのまま（_changeCardType）。別の 1 件に分けてあるものは、混ざらない。⚠️ どちらも、見えなくすると、行き先の記録が
  //   消えて、クレジットに戻したときに、確定・引いた請求との関係が分からなくなる
  final direct = after.$2 != CardType.debit ? const <String>[] : [
    for (final e in PaymentUses(s, now).byKey.entries)
      if (cards.contains(e.value.bill?.card) && e.value.bill!.part == 1 && !counted.contains(e.key) && !s.handledDrawIds.contains(e.key)) e.key,
  ];
  for (final key in direct) {
    markSettled(s, key, '');
  }
  change();
  for (final key in direct) {
    unmarkSettled(s, key);
  }
  final places = _placesInBills(s, now, after.$1)..removeWhere((ref, _) => !counted.contains(ref));
  cards.forEach(s.cardTypes.remove);
  putCardType(s, after.$1, after.$2);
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
// [keepsOthers]: ほかのカードの確定で数えた利用（Amazonマスターだった頃に、三井住友の確定に入っていた）は、そのまま。⚠️ 外すと、デビットの
//   間に締め日を直しただけで、もう払った 7,500 円を、残高からもう一度引く（2026-12-27。独立レビュー）
Set<String> _uncountInBills(HouseholdState s, String card, {bool keepsOthers = false}) {
  final rules = BillingRules(s.view()), out = <String>{};
  final others = !keepsOthers ? const <String, Payment>{} : _rowsOfOthers(s, card);
  for (final p in s.payments) {
    if (p.cardName != card || !rules.isCountedInBill(p)) continue;
    final ref = paymentRef(p), at = s.settledAt[ref]!;
    if (others.containsKey(at)) continue;
    out.add(ref);
    // まだ引いていない請求の印は、クレジットのときにも付ける（pinConfirmed）ので、そのまま。見込みで引いてある請求に来た確定で数えた印も同じ
    // （⚠️ 外すと、デビットに間違えて戻しただけで、確定に入っている 30,308 円を、確定とは別にもう一度聞く。2026-12-27。乱数のテスト）
    if (bankRowId(at) != null) {
      final drawn = parseRowPayments(s.rowPayments[at])?.keys.any((id) => parseCardBillId(id) != null && s.handledDrawIds.contains(id)) ?? false;
      if (!drawn) unmarkSettled(s, ref);
      continue;
    }
    if (s.handledDrawIds.contains(at) && at == rules.billIdOfUsage(p)) unmarkSettled(s, ref);
  }
  return out;
}

// [card] のほかのカードの確定（bankDrawId → 明細）
Map<String, Payment> _rowsOfOthers(HouseholdState s, String card) =>
    {for (final p in s.payments) if (p.source == PaymentSource.bank && p.cardName != card) bankDrawId(p): p};

/// [card] の支払い方を変える（呼ぶ側で、分割払い・ローンに使っているカードをデビットなどに変えないことを確かめる）
void changeCardType(HouseholdState s, DateTime now, String card, CardType type) =>
    withLostRows(s, now, () => keepSettled(s, now, () => _keepAmazonOpen(s, now, {card}, (_) => _changeCardType(s, now, card, type))));

// [cards] の設定・名前を変えて（[change]）三井住友カードになったものに、もう確定が来ていたら、まだの Amazonマスターの分もその確定に
// 入っていたことになる。確定の額が、そのカードの分だけで合っているなら、入っていないので、別に聞く（⚠️ 引かれないまま消える）。
// デビットのカードを直したときの、使った日に数えていた利用も同じ（残高に戻って、その請求に入っていたことになる）
// [change] に渡す関数: 変えたあとの請求の ID を知らせる
void _keepAmazonOpen(HouseholdState s, DateTime now, Set<String> cards, void Function(void Function(String Function(String id)) renamed) change) {
  final before = PaymentUses(s, now);
  // もう確定に充てたと記録してある分（rowPayments）は、この操作で新しく充てるのではない。⚠️ 新しく充てたことにしていて、支払い方を間違えて
  //   戻すたびに、本物の記録まで消し、引いた 4,000 円をもう一度聞いた・残りの 10,000 円が消えた（2026-12-27。独立レビュー）
  final charged = {for (final value in s.rowPayments.values) ...?parseRowPayments(value)?.keys};
  final drawn = [
    for (final id in s.handledDrawIds)
      if (parseCardBillId(id) case final at? when !charged.contains(id)) // デビットに直してある間は、請求が見えない
        if (!before.calc.bills.ofCard(at.card, at.month).any((b) => b.id == id && b.covered)) id,
  ];
  final amazon = {
    for (final e in before.byKey.entries)
      if (e.value.bill case final b? when before.rules.typeOf(b.card) == CardType.amazon) e.key: e.value,
  };
  final open = {for (final e in amazon.entries) if (e.value.open && !cards.contains(e.value.bill!.card)) e.key};
  final debits = {for (final p in s.payments) if (cards.contains(p.cardName) && before.debits.contains(paymentRef(p))) paymentRef(p)};
  var newId = (String id) => id;
  change((to) => newId = to);
  for (final p in s.payments) {
    // 残高に戻していないもの（以前のデータの行。_clearReturned）は、引いたまま
    if (debits.contains(paymentRef(p)) && !s.foldedDebitKeys.contains(debitKeyOf(p))) open.add(paymentRef(p));
  }
  // 入っていた確定のカードが、三井住友でなくなった。もう 1 枚の三井住友の確定には「入っていない」と書いたのは、こちらに入っていたから
  //   （⚠️ 残すと、支払い方を間違えて直して戻しただけで、確定に入っていることにしていた 13,707 円を、別に聞く。2026-12-27。「直して戻す」のテスト）
  final rules = BillingRules(s.view());
  final freed = {
    for (final use in amazon.values)
      if (use.bill! case CardBill(:final id, part: 1, :final coveredBy?))
        if (parseCardBillId(coveredBy)!.card case final card when cards.contains(card) && rules.typeOf(card) != CardType.smbc) id,
  };
  if (freed.isNotEmpty) dropApart(s, freed);
  // 三井住友と Amazonマスターの組でなくなった。また組に戻ったら、前と同じに入れる（enteredRef）
  if (amazon.values.any((use) => use.bill!.isConfirmed)) {
    final after = PaymentUses(s, now, keys: {...amazon.keys});
    amazon.forEach((key, use) {
      final b = after.byKey[key]?.bill; // 請求の無いカード（プリペイドなど）になったら null
      if (b == null || !b.isConfirmed && !after.calc.bills.isHandled(b)) noteConfirmedPlace(s, use);
    });
  }
  askSeparately(s, now, before, open);
  _noteDrawnAmazon(s, now, [for (final id in drawn) newId(id)]);
}

// 見込みで引いてあった請求 [drawn] が、三井住友の確定に入っている（その分だけ、確定から外す）ことになったら、書いておく（enteredRef。キーは
// 請求の ID）。その組でなくなったら、外していた分を元に戻す。⚠️ 書かないと、三井住友に間違えて直して戻しただけで、ほかのカードの確定の
// 一部が、引いたことになったまま消える（2026-12-27。「直して戻す」のテスト）。
// 額から、その確定に入っていないと言えるなら、入っていないと書く（apartRef。⚠️ 5,700 円の確定から、引いた 8,000 円を外して、5,700 円が
// 引かれないまま消えた。2026-12-27。独立レビュー）
void _noteDrawnAmazon(HouseholdState s, DateTime now, List<String> drawn) {
  final noted = [for (final key in s.chargeLinks.keys) if (parseCardBillId(refOfEntered(key) ?? '') != null) key];
  if (drawn.isEmpty && noted.isEmpty) return;
  final bills = HouseholdCalc(s.view(), now).bills;
  CardBill? of(String id) => switch (parseCardBillId(id)) {
        final at? => bills.ofCard(at.card, at.month).where((b) => b.id == id).firstOrNull,
        _ => null,
      };
  for (final key in noted) {
    final id = refOfEntered(key)!, at = of(s.chargeLinks[key]!);
    if (of(id)?.covered ?? false) continue;
    s.chargeLinks.remove(key);
    for (final row in at?.rows ?? const <Payment>[]) {
      removePayer(s, id, row: bankDrawId(row));
    }
  }
  final apart = <String, bool>{};
  for (final id in drawn) {
    final b = of(id), at = b == null || !b.covered ? null : bills.confirmationOf(b);
    if (at == null) continue;
    final amount = bills.drawnFor(id) ?? b!.estimate;
    if (bills.excludes(b!, amount, entering: {for (final c in b.contents) c.key})) {
      apart[id] = true;
      continue;
    }
    putEnteredPlace(s.chargeLinks, id, b.month, at.id);
    // 何円分を済ませたかを書いてある確定は、中身からは外れない（paymentsOf）ので、残りのうち、この分も書く。⚠️ 書かないと、確定の残りを引いた
    //   あとで、支払い方を間違えて直して戻しただけで、引いた 4,000 円をもう一度聞く（2026-12-27。独立レビュー）
    for (final row in at.rows) {
      addPayer(s, bankDrawId(row), id, min(amount, row.amount - bills.settledPartOf(row)));
    }
  }
  noteApart(s, bills, split: apart);
}

void _changeCardType(HouseholdState s, DateTime now, String card, CardType type) {
  void put() => putCardType(s, card, type);
  final before = BillingRules(s.view()).typeOf(card);
  if (before.settlesLike(type)) return changeCardSettings(s, now, card, put);
  // プリペイドは、請求はあるが口座からは引かないカードとして見る: 記録はクレジットのまま残し、デビットとの間はクレジットを通す。
  //   ⚠️ 通さないと、請求で引いた利用・確認待ちで処理した利用が分からなくなり、もう一度引く（2026-12-24）
  if (before == CardType.prepaid) {
    // プリペイドの間にこのカードへ直した、まだの定期・ローンは、いま請求に入ってくる（⚠️ 見ないと、額の合っている確定・引いた請求に紛れて、
    //   引かれないまま消える。2026-12-27。独立レビュー）
    final ids = _commitmentsOf(s, card), hidden = PaymentUses(s, now, ids: ids);
    s.cardTypes[card] = CardType.credit;
    askSeparately(s, now, hidden, {
      for (final e in PaymentUses(s, now, ids: ids).byKey.entries)
        if (e.value.bill?.card == card && !s.handledDrawIds.contains(e.key)) e.key,
    });
    return changeCardType(s, now, card, type);
  }
  if (before == CardType.debit && type == CardType.prepaid) {
    changeCardType(s, now, card, CardType.credit);
    return changeCardType(s, now, card, type);
  }

  // 定期・ローンの済んだ回も、支払い方が変わっても済んだまま（commitment_changes.dart）
  final commitments = _commitmentsOf(s, card);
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
    final others = _rowsOfOthers(s, card);
    final counted = {
      for (final p in s.payments)
        if (p.cardName == card && rules.isCountedInBill(p) && others.containsKey(s.settledAt[paymentRef(p)])) p: s.settledAt[paymentRef(p)]!,
    };
    changeCommitments(s, now, commitments, () {
      put();
      // ⚠️ 定期・ローンが確定に入っているかを見る前に戻す（請求で数えた利用が中身に見えないと、確定の全部が余りに見える）
      _uncountInBills(s, card);
      markUsageSettled(s, card, paid); // 確認待ちで処理した支払いの明細は、もう引いてある
    });
    _clearReturned(s, now, card);
    // ほかのカード（三井住友）の確定で数えた利用が、いまの設定ではその確定に入らないなら、数えたまま（⚠️ もう払った利用を、もう一度聞く）
    final bills = HouseholdCalc(s.view(), now).bills;
    counted.forEach((p, at) {
      final bill = bills.billOf(p), rows = bill == null ? null : bills.confirmationOf(bill)?.rows;
      if (rows == null || !rows.any((r) => bankDrawId(r) == at)) markSettled(s, paymentRef(p), at);
    });
  }
}

// [card] で払う定期・ローン・分割の ID
Set<String> _commitmentsOf(HouseholdState s, String card) => {
      for (final x in s.subscriptions) if (x.method == card) x.id,
      for (final l in s.loans) if (l.method == card || l.downPaymentMethod == card) l.id,
      for (final i in s.installments) if (i.cardName.trim() == card) i.id,
    };

// 💡 デビットでなくなったカードの台帳の行（請求で引くことにした利用）は、いまの残高には戻してある。残高（currentBalance）の方へ移して、
//   行を消す。いまの残高は変わらない。デビットに直すときにも呼ぶ（公開中の版で名前を変えたカードの行が残っている）。
//   ⚠️ 残したままだと、またデビットに直したときに「請求で引いた利用」の行と見分けられず、同じ利用を残高から 2 回引く。メールが
//     なくなったときに「引いたまま」の印が付いて、残高が減る（2026-12-24）
void _clearReturned(HouseholdState s, DateTime now, String card) {
  if (s.balanceEnteredAt == null && s.balanceStartedAt == null) return; // 以前のデータの行は、残高に戻していない（_debitsNotFolded）
  s.currentBalance += clearCardInDebitLedger(s.foldedDebitKeys, card, HouseholdCalc(s.view(), now).forecast.afterSnapshot);
}

/// 以前の版がデビットの利用とみなして残高から引いた、請求のあるカード [card] の利用（台帳の行）を、残高に戻して、請求で引く（いまの残高・
/// 月末の見込みで、2 回数えない）。💡 入力した時刻の無い以前のデータは、台帳の行が残高に入っているかが分からないので、もう引いたとみなす
void returnFoldedToBills(HouseholdState s, DateTime now, String card) {
  if (!BillingRules(s.view()).typeOf(card).hasBill) return;
  _clearReturned(s, now, card);
  for (final p in s.payments) {
    if (p.cardName == card && p.source != PaymentSource.bank && s.foldedDebitKeys.contains(debitKeyOf(p))) markSettled(s, paymentRef(p), '');
  }
}

/// カードの支払い方の設定を書く。名前から決まる既定と同じなら書かない（⚠️ 記録をそろえないので、支払い方を変えるのは [changeCardType]）
void putCardType(HouseholdState s, String card, CardType type) =>
    type == CardType.ofName(card) ? s.cardTypes.remove(card) : s.cardTypes[card] = type;

/// [from] を [to] にまとめる（[to] がまだ無ければ名前の変更）。[rename] の中で名前を張り替える。
///   [rename] に渡す関数: 確認待ちの ID（処理済みの印・履歴）の、まとめたあとの ID
void mergeCardBills(HouseholdState s, DateTime now, String from, String to, void Function(String Function(String id) newId) rename) =>
    withLostRows(
        s,
        now,
        () => keepSettled(
            s,
            now,
            () => _keepAmazonOpen(s, now, {from, to}, (renamed) => _mergeCardBills(s, now, from, to, (newId) {
                  renamed(newId);
                  rename(newId);
                }))));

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
  putCardType(s, to, _mergedType(s, rules, from, to, toIsCard: toIsCard));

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
  // 名前だけの変更: どの請求の中身も変わらないので、記録の名前を張り替えるだけ。
  // ⚠️ 計算し直すと、まとめたときに確定とは別の 1 件に分けておいた、まだの 7,890 円が、名前を変えただけでその確定に入って、引かれないまま
  //   消えた（2026-12-27。乱数のテスト）
  final isNewName = !toIsCard && y.bills.isEmpty && y.handled.isEmpty && !placedLinks(s.chargeLinks).any((text) => parseBillLink(text)?.card == to);
  if (isNewName && BillingRules(s.view()).typeOf(to) == rules.typeOf(from)) {
    rename((id) => renameCardInDrawId(id, from, to));
    s.cardTypes.remove(from);
    s.chargeLinks.updateAll((ref, text) => switch (parseBillLink(text)) {
          final link? when link.card == from && !isPlaceNote(ref) =>
            billLinkText((card: to, month: link.month, part: link.part, date: link.date)),
          _ => text,
        });
    _renameEntered(s, (id) => renameCardInDrawId(id, from, to));
    return;
  }
  // ⚠️ 「どの請求に入れてあったか」（enteredRef）の、もう無い 2 件目の番号も使わない。別の確定がその番号になると、戻した家賃 30,000 円が、
  //   2,200 円の確定に入って消える（2026-12-27。独立レビュー）
  final entered = {for (final e in s.chargeLinks.entries) if (refOfEntered(e.key) != null) ...e.value.split('\n')};
  final used = <String>{for (final b in y.bills) b.id, ...y.handled, for (final id in entered) if (parseCardBillId(id)?.card == to) id};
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

  // まだの、分けておいた 2 件目も
  for (final b in x.bills) {
    if (b.part > 1 && !newIds.containsKey(b.id)) newIds[b.id] = cardBillId(to, b.month, freePart(b.month, b.part));
  }
  for (final id in entered) {
    if (parseCardBillId(id) case final at? when at.card == from && !newIds.containsKey(id)) {
      newIds[id] = cardBillId(to, at.month, freePart(at.month, at.part));
    }
  }

  String newId(String id) => newIds[id] ?? renameCardInDrawId(id, from, to);
  rename(newId);
  s.cardTypes.remove(from);
  _renameEntered(s, newId);
  _dropLinks(s, {from, to});
  x.pinRowMonths(s, to, {...x.handled, ...y.handled}, asBilled: asBilled);
  _Keeper(s, now, to, [x, y], kept, merging: {if (fromIsCard) from, if (toIsCard) to}, newId: newId)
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
  moveEnteredRef(s, ref, installmentPartRef(id, 1));
  final link = parseBillLink(s.chargeLinks.remove(ref) ?? '');
  if (link == null) return;
  s.chargeLinks[installmentRef(id)] = billLinkText((card: link.card, month: link.month, part: 1, date: null));
  if (link.part > 1 || link.date != null) s.chargeLinks[installmentPartRef(id, 1)] = billLinkText(link);
}

/// 分割を消したときに、行き先の記録を消す（カードを直したときは要らない。別のカードの行き先は使わない＝BillingRules.linkOf）
void forgetInstallmentLinks(HouseholdState s, String id) =>
    s.chargeLinks.removeWhere((ref, _) => isRefOfInstallment(refOfEntered(ref) ?? ref, id));

/// ローンの日付を直した・消したとき
void forgetLoanLinks(HouseholdState s, String id) => s.chargeLinks.removeWhere((ref, _) => isRefOfLoan(refOfEntered(ref) ?? ref, id));

typedef _Kept = ({CardBill bill, int part, bool handled});

// 中身 [ref] が、カード [card] の設定からは、何月の請求に入るか（分割は、初回の月）。設定によらないもの（定期・ローンの月々・確定）は null
DateTime? _settingMonthOf(HouseholdState s, BillingRules billing, String card, String ref) {
  final date = switch (ref.split(':').first) {
    'i' => s.installments.where((i) => isRefOfInstallment(ref, i.id)).firstOrNull?.startDate,
    'd' => s.loans.where((l) => ref == downPaymentRef(l.id)).firstOrNull?.downPaymentDate,
    'm' || 'p' => s.payments.where((p) => p.source != PaymentSource.bank && paymentRef(p) == ref).firstOrNull?.paymentDate,
    _ => null,
  };
  return date == null ? null : billing.payMonthOf(card, date);
}

/// 変える前の、カード 1 枚の請求
class _CardBefore {
  _CardBefore(HouseholdState s, this.now, this.card) {
    calc = HouseholdCalc(s.view(), now);
    billing = calc.billing;
    places = {
      for (final MapEntry(key: ref, :value) in s.chargeLinks.entries)
        if (parseBillLink(value) case final link? when link.card == card && !isPlaceNote(ref)) ref: link,
    };
    settingMonths = {for (final ref in places.keys) ref: _settingMonthOf(s, billing, card, ref)};
    handled = {
      for (final id in s.handledDrawIds)
        if (parseCardBillId(id)?.card == card) id,
    };
    months = {
      for (final id in handled) parseCardBillId(id)!.month,
      for (var i = -13; i <= 3; i++) DateTime(now.year, now.month + i),
    };
    bills = [for (final m in months) ...calc.bills.ofCard(card, m)];
    entered = {for (final b in bills) for (final c in b.contents) if (calc.bills.isEntered(b, c)) c.ref};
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
  late final Map<String, BillLink> places; // 中身の行き先の記録（設定から決まる請求と違うもの）
  late final Map<String, DateTime?> settingMonths; // そのうち、設定から決まる請求の月（設定によらないものは null）
  late final Set<String> entered; // まだのまま、来ている確定に入れたもの（enteredRef）
  late final Set<String> accounted; // 確定の額が、何の分か分かっている請求（ほかの支払いは入っていない）
  late final Map<String, int> paid; // 引いた額（請求の ID ごと。「入っている」と確かめただけなら無い）
  late final Map<String, DateTime> firstMonths; // 分割の初回の請求の月
  late final List<({Payment payment, ({DateTime month, BillMonthStatus status}) bill, bool handled})> rows;

  /// 行き先を書いてある中身 [c] が、設定からは何月の請求に入るか（書いていない・設定によらないものは null）
  DateTime? settingMonthOf(BillCharge c) {
    final whole = wholeInstallmentRef(c.ref);
    if (whole == null || settingMonths.containsKey(c.ref) && !settingMonths.containsKey(whole)) {
      final month = settingMonths[c.ref];
      return month == null || whole == null ? month : _shift(month, c.ref);
    }
    final first = settingMonths[whole];
    return first == null ? null : _shift(first, c.ref);
  }

  // 分割の初回の月から、[ref] の回の月
  static DateTime? _shift(DateTime first, String ref) => switch (int.tryParse(ref.substring(ref.lastIndexOf(':') + 1))) {
        final n? => DateTime(first.year, first.month + n - 1),
        _ => null,
      };

  bool isHandled(CardBill b) => handled.contains(b.id);
  late final List<CardBill> settled = [for (final b in bills) if (isHandled(b) || b.isConfirmed) b];

  /// 中身がもう引かれたと分かっている請求（設定を変えても動かさない）: 処理済みのもの・確定の額が何の分か分かっているもの・
  /// 同じ月に 2 件以上あるうちの 1 件・2 件目に分けてあったもの（1 件目がほかの月へ出ていっても、中身は分けたときに決めてある）。
  /// ⚠️ 確定が来ているだけで額が合わない請求は、中身がどこまで入っているか分からないので、設定どおりに数える。残すと、締め日を
  ///   間違えて変えて戻しただけで、間違えていた間に入った利用がその請求に残り、引かれないまま消える（2026-12-24）
  late final List<CardBill> known = [
    for (final b in settled)
      if (isHandled(b) || calc.bills.isPaid(b) || accounted.contains(b.id) || calc.bills.countsAll(b) ||
          b.part > 1 || bills.any((o) => o.month == b.month && o.part != b.part)) b,
  ];

  // 💡 銀行の確定が何月の請求かも、設定の引落日から決めている。設定を変えて決められなくなった・処理したあとで月が変わる・
  //   処理済みの月（[handledIds]）に移ってしまうものは、前の月のまま残す。
  //   前の月の中身と合っていて、移る先の月とは合わないものも（⚠️ 移すと、前の月の分をもう一度聞く。2026-12-26）。
  //   いまはデビットのカード（[asBilled]）なら、これからの支払いは請求に入らないので、移る先の月と合うとは言えない
  void pinRowMonths(HouseholdState s, String newCard, Set<String> handledIds, {required bool asBilled}) {
    final done = {for (final id in handledIds) ?parseCardBillId(id)?.month};
    final rules = BillingRules(s.view());
    late final bills = HouseholdCalc(s.view(), now).bills;
    bool isKnown(CardBills of, String card, DateTime month, Payment p) =>
        of.ofCard(card, month).any((b) => b.rows.any((x) => x.id == p.id) && of.countsAll(b));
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
  // その請求で数えて、もうほかの所に動かした支払い・その確定に入っている Amazonマスターの分は、どちらの設定でも入っている
  //   （入っているとした方が、額に近いとき）
  var moved = before.calc.bills.movedOutOf(b);
  final amazon = b.rows.isEmpty ? 0 : [for (final x in before.calc.bills.of(b.month)) if (x.coveredBy == b.id) x.estimate].fold(0, (s, v) => s + v);
  final rest = settled - b.estimate - moved;
  if ((rest - amazon).abs() < rest.abs()) moved += amazon;
  final next = after.bills.ofCard(b.card, b.month), fresh = next.fold(moved, (s, n) => s + n.estimate);
  final done = {for (final o in before.known) for (final c in [...o.charges, ...o.subscriptions]) c.ref};
  final entering = next.any((n) => [...n.charges, ...n.subscriptions].any((c) => !done.contains(c.ref)));
  final gap = (settled - fresh).abs(), was = (settled - b.estimate - moved).abs();
  return entering ? gap == 0 && was > 0 : gap * 2 < was;
}

// 💡 まとめる 2 枚の、同じ月の請求が、同じ 1 件か（銀行の表記の名前で来た確定と、その利用など）
bool _isSameBill(CardBill x, _CardBefore from, _CardBefore to, {required bool fromIsCard, required bool toIsCard}) {
  final whole = from.calc.bills.wholeOf(x); // 三井住友の確定なら、Amazonマスターの分も
  final y = to.bills.where((b) => b.month == x.month && b.part == 1).firstOrNull;
  if (y == null) return false;
  final xHandled = from.isHandled(x), yHandled = to.isHandled(y);
  // Amazonマスターを三井住友カードにまとめた: 三井住友の確定に入っているので、同じ 1 件。
  // ⚠️ 見込みで先に引いた Amazonマスターの分が、その確定に入っていなければ、別の請求（同じ 1 件にすると、まだの確定が、引いた請求に紛れて
  //   引かれないまま消える。2026-12-27。総当たりのテスト）
  bool isIn(CardBill amazon, _CardBefore at, CardBill smbc, _CardBefore of) =>
      amazon.covered && smbc.rows.isNotEmpty &&
      (!at.isHandled(amazon) || smbc.rows.any((p) => of.calc.bills.paymentsOf(p).containsKey(amazon.id)));
  if (isIn(x, from, y, to) || isIn(y, to, x, from)) return true;
  // 確定だけ（中身なし）の請求と、処理済み・まだの請求。銀行の表記の名前なら、その請求の確定。
  // ⚠️ 使っているカードどうしなら、額が同じときだけ同じ請求とみなす（別の請求なら、処理済み・確定に紛れて引かれないまま消える）
  bool isRowOf(CardBill row, bool handled, bool isCard, CardBill bill, _CardBefore of) =>
      row.rows.isNotEmpty && !handled && !row.hasContents && (!isCard || row.amount == (of.paid[bill.id] ?? bill.total));
  // ⚠️ 前は、中身の無い確定のカードを、まだの請求のあるカードにまとめると、額が違っても確定に入れていた（逆向きなら別の 1 件。42,760 円の
  //   確定に、まだの 98,330 円が紛れて消えた。2026-12-27。乱数のテスト）
  if (!yHandled && !y.isConfirmed) return !xHandled && (x.hasContents ? (fromIsCard && toIsCard ? whole.isNearly(y.estimate) : whole.mayInclude(y.estimate)) : isRowOf(x, xHandled, fromIsCard, y, to));
  // 確定は 1 通ずつ別に数える。⚠️ 混ぜると、その確定だけがなくなったときに、その確定で数えていた支払いが分からなくなる。2 通の余り（中身の
  //   分からない額）が足されて、どちらにも入りきらない、まだの 13,607 円が入ったことになって消える（2026-12-27。乱数のテスト）
  if (x.rows.isNotEmpty && y.rows.isNotEmpty) return false;
  return isRowOf(x, xHandled, fromIsCard, y, to) || isRowOf(y, yHandled, toIsCard, x, from);
}

// 「どの請求に入れてあったか」（enteredRef）・「どの確定に入っていないか」（apartRef）の請求の ID を [newId] に変える
void _renameEntered(HouseholdState s, String Function(String id) newId) {
  for (final MapEntry(:key, :value) in s.chargeLinks.entries.toList()) {
    if (rowOfApart(key) != null) s.chargeLinks[key] = {for (final id in value.split('\n')) newId(id)}.join('\n');
    if (refOfEntered(key) == null) continue;
    s.chargeLinks.remove(key);
    final ref = refOfEntered(key)!;
    for (final id in value.split('\n').reversed) {
      putEnteredPlace(s.chargeLinks, parseCardBillId(ref) == null ? ref : newId(ref), monthOfEntered(key), newId(id));
    }
  }
}

void _dropLinks(HouseholdState s, Set<String> cards) =>
    s.chargeLinks.removeWhere((ref, link) => !isPlaceNote(ref) && cards.contains(parseBillLink(link)?.card));

class _Keeper {
  _Keeper(this.s, this.now, this.card, this.before, this.kept, {this.merging = const {}, required this.newId});

  final HouseholdState s;
  final DateTime now;
  final String card;
  final List<_CardBefore> before;
  final List<_Kept> kept;
  final Set<String> merging; // まとめる 2 枚のうち、使っているカード（銀行の表記の名前ではない）
  final String Function(String id) newId; // 変える前の請求の ID → 変えたあとの ID

  late final Set<DateTime> _months = {for (final b in before) ...b.months};
  late final Set<String> _entered = {for (final b in before) ...b.entered}; // まだのまま、確定に入れた支払い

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
        if (!_leaves(c, bill, defaults)) _put(c, bill.month, part, date, fresh.billing, defaults);
      }
      if (part > 1) _linkRows(bill, part);
    }
    // 中身の分からない確定に入れておいた支払いも、この変更で行き先が変わらないなら、そのまま
    for (final b in before) {
      for (final bill in b.bills) {
        if (!bill.isConfirmed || b.isHandled(bill) || b.known.contains(bill)) continue;
        final to = parseCardBillId(newId(bill.id))!;
        for (final c in bill.contents) {
          if (_isUnmoved(c)) _put(c, to.month, to.part, bill.isConfirmed ? null : bill.date, fresh.billing, defaults);
        }
      }
    }
    // 前のカードの請求などで済んだ回のある分割も、残りの回の月を動かさない
    for (final i in s.installments) {
      if (i.cardName.trim() == card && s.handledDrawIds.any((key) => isRefOfInstallment(key, i.id))) _keepFirstMonth(i.id, fresh.billing);
    }
    _keepRows();
    final apart = _keepOthersOut(fits, fresh.billing, defaults);
    _keepRows();
    _keepEntered();
    noteApart(s, HouseholdCalc(s.view(), now).bills, split: apart);
  }

  // 💡 確定・処理済みの請求に入らないように分けておいた・前の月に残しておいた支払いは、この変更で行き先が変わらないなら、そのままにする。
  // ⚠️ 毎回決め直していたので、確定に入っていないと分けておいた 4,000 円が、引落日を直しただけでその確定に入って、引かれないまま消えた
  //   （2026-12-27。独立レビュー）
  late final Map<String, BillLink> _places = _placesToKeep(HouseholdCalc(s.view(), now).billing);

  Map<String, BillLink> _placesToKeep(BillingRules billing) => {
        for (final b in before)
          for (final MapEntry(key: ref, value: at) in b.places.entries)
            if (b.settingMonths[ref] == _settingMonthOf(s, billing, card, ref))
              ref: switch (parseCardBillId(newId(cardBillId(b.card, at.month, at.part)))!) {
                final to => (card: card, month: to.month, part: to.part, date: at.date),
              },
      };

  // まだのまま確定に入れた支払いは、新しい設定で別の月に入るなら、そちらへ出す
  bool _leaves(BillCharge c, CardBill bill, Map<String, DateTime> defaults) =>
      _entered.contains(c.ref) && defaults[c.ref] != bill.month && !_isUnmoved(c);

  // 行き先を書いてあった支払いで、この変更では、設定から決まる月が変わらないものか
  bool _isUnmoved(BillCharge c) => _places.containsKey(c.ref) || _places.containsKey(wholeInstallmentRef(c.ref));

  // まだのまま確定に入れた支払いと、中身の分からない確定・分けてあった 1 件から、ほかの月へ出ていった支払いを書いておく（enteredRef）
  void _keepEntered() {
    final was = {
      for (final b in before)
        for (final bill in b.bills)
          if (!b.isHandled(bill))
            for (final c in bill.contents)
              if (bill.isConfirmed ? !b.known.contains(bill) || b.entered.contains(c.ref) : b.places.containsKey(c.ref))
                c.ref: (id: newId(bill.id), month: b.settingMonthOf(c) ?? bill.month),
    };
    if (_entered.isEmpty && was.isEmpty) return;
    final calc = HouseholdCalc(s.view(), now);
    for (final m in _months) {
      for (final b in calc.bills.ofCard(card, m)) {
        final isOpenIn = b.isConfirmed && !calc.bills.isHandled(b);
        for (final c in b.contents) {
          if (isOpenIn && _entered.contains(c.ref)) {
            putEnteredPlace(s.chargeLinks, c.ref, m, b.id);
          }
          if (was[c.ref] case final from? when from.month != m || from.id != b.id && !(isOpenIn && _entered.contains(c.ref))) {
            putEnteredPlace(s.chargeLinks, c.ref, from.month, from.id);
          }
        }
      }
    }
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
      for (final text in placedLinks(s.chargeLinks))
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

  // 分割の初回 [c] を [month] に戻したら、残りの回も、そこから 1 か月ずつ
  void _putFirstMonth(BillCharge c, DateTime month, BillingRules billing) {
    final whole = wholeInstallmentRef(c.ref)!, start = s.installments.where((i) => installmentRef(i.id) == whole).firstOrNull?.startDate;
    if (start == null || c.ref != installmentPartRef(whole.substring(installmentRef('').length), 1)) return;
    billing.payMonthOf(card, start) == month
        ? s.chargeLinks.remove(whole)
        : s.chargeLinks[whole] = billLinkText((card: card, month: month, part: 1, date: null));
  }

  // 💡 まだの利用が、新しい設定で処理済みの請求に入ると、引かれないまま消える。前に入っていた月に残す（その月も処理済みなら、別の 1 件にする）。
  //   確定が来ているだけの請求は、確定の額に入っていそうなら、そのまま入れる
  //   戻り値: 別に分けた請求の ID → 来ている確定に入っていないと決めたか（noteApart の split）
  Map<String, bool> _keepOthersOut(Set<String> fits, BillingRules billing, Map<String, DateTime> defaults) {
    final apart = <String, bool>{};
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
    final homeId = {for (final b in before) for (final bill in b.bills) for (final c in bill.contents) c.ref: newId(bill.id)};
    final covered = {for (final b in before) for (final bill in b.bills) if (bill.covered) newId(bill.id)};
    bool isAccounted(String id) => own[id]?.any((k) => before.any((b) => b.accounted.contains(k.bill.id))) ?? false;
    bool takes(String id, int extra) {
      final here = own[id];
      if (here == null || s.handledDrawIds.contains(id) || isAccounted(id)) return false;
      final rows = [for (final k in here) ...k.bill.rows];
      // もう 1 枚の、中身の無い確定には、額が同じときだけ（_isSameBill の逆向きと同じ。向きで変わると、まだの利用が消える。2026-12-27）
      if (here.every((k) => !k.bill.hasContents) && here.any((k) => merging.contains(k.bill.card))) return sumOf(rows) == extra;
      final whole = CardBill(card: card, month: here.first.bill.month, date: now, rows: rows, charges: [
        for (final k in here) ...before.firstWhere((b) => b.card == k.bill.card).calc.bills.wholeOf(k.bill).contents,
      ]);
      if (merging.length > 1) return whole.isNearly(extra);
      return whole
          .mayInclude(extra, paid: here.any((k) => before.any((b) => b.card == k.bill.card && b.calc.bills.isPaid(k.bill)))); // 三井住友の確定に入っている Amazonマスター（rows が無い）は false。この利用も入っていたとは言えない
    }

    final places = _places;
    final stays = <String>{}; // 前と同じ、中身の分からない確定に残したもの
    // 請求 [b] に入るはずの [c] を、別の所に入れてあった（いま・前にこの月の請求に入るはずだったとき）なら、そこ
    BillLink? placeOf(BillCharge c, CardBill b) {
      final at = places[c.ref] ?? enteredPlaceOf(s.chargeLinks, c.ref, b.month, card);
      return at == null || at.card != card || cardBillId(card, at.month, at.part) == b.id ? null : at;
    }

    // 分割を前の月に戻すと残りの回も動くので、落ち着くまで（ふつうは 1 回）
    for (var round = 0; round < 5; round++) {
      final calc = HouseholdCalc(s.view(), now);
      var moved = false;
      for (final m in _months) {
        for (final b in calc.bills.ofCard(card, m)) {
          // 前に請求の無かった月の Amazonマスターも、三井住友の確定が来ていれば、入っている（引かれた）ことになる
          if (b.covered && b.part == 1) settled.add(b.id);
          if (fits.contains(b.id)) continue;
          final refs = {
            ...stays,
            if (settled.contains(b.id))
              for (final k in own[b.id] ?? const <_Kept>[]) for (final c in k.bill.contents) if (!_leaves(c, k.bill, defaults)) c.ref,
            // 中身の分からない確定は、設定どおりに数え直す。前からこの請求に入っていたものは、そのまま
            if (!settled.contains(b.id) || own[b.id] == null && covered.contains(b.id))
              for (final c in b.contents) if (homeId[c.ref] == b.id) c.ref,
          };
          final isClosed = settled.contains(b.id) || b.isConfirmed, others = <BillCharge>[];
          for (final c in b.contents) {
            if (refs.contains(c.ref)) continue;
            final at = placeOf(c, b), atId = at == null ? '' : cardBillId(card, at.month, at.part);
            final isUnsure = at != null &&
                (covered.contains(atId) || !isAccounted(atId)) && !s.handledDrawIds.contains(atId) &&
                (calc.bills.ofCard(card, at.month).any((o) => o.id == atId && o.isConfirmed) || (own[atId]?.any((k) => k.bill.isConfirmed) ?? false));
            if (at == null || !isClosed && !isUnsure) {
              others.add(c);
              continue;
            }
            var part = at.part;
            if (isUnsure) {
              stays.add(c.ref);
              if (!places.containsKey(c.ref)) _entered.add(c.ref);
            } else {
              while (settled.contains(cardBillId(card, at.month, part)) || at.month == m && part == b.part) {
                part++;
              }
            }
            s.chargeLinks[c.ref] = billLinkText((card: card, month: at.month, part: part, date: at.date));
            if (c.kind == ChargeKind.installment) _putFirstMonth(c, at.month, billing);
            if (at.month == m) _linkRows(b, b.part); // 分けた 1 件の確定とみなさない
            moved = true;
          }
          if (!isClosed) continue;
          // 前にもこの確定に入れてあった支払いは、そのまま入れる
          final again = [
            for (final c in others)
              if (enteredPlaceOf(s.chargeLinks, c.ref, m, card) case final at? when at.month == m && at.part == b.part) c,
          ];
          if (again.isNotEmpty && (b.covered || !isAccounted(b.id) || calc.bills.fitsIn(b, again))) {
            _entered.addAll([for (final c in again) c.ref]);
            others.removeWhere(again.contains);
          }
          if (others.isEmpty) continue;
          final extra = others.fold(0, (sum, c) => sum + c.amount);
          if (settled.contains(b.id) ? takes(b.id, extra) : !calc.bills.excludesOver(b, extra, {for (final c in others) c.key})) {
            _entered.addAll([for (final c in others) c.ref]);
            continue;
          }
          for (final c in others) {
            final month = home[c.ref] ?? m;
            var part = 1;
            while (settled.contains(cardBillId(card, month, part)) || month == m && part == b.part) {
              part++;
            }
            _put(c, month, part, null, billing, defaults);
            if (month == m) _linkRows(b, b.part);
            // 引いた請求・新しく三井住友の確定に入ったことになった請求とは、別にしただけ（その確定に入っているかは、額で決める）
            final isJudged = !s.handledDrawIds.contains(b.id) && (own[b.id] != null || !settled.contains(b.id));
            if (month == m && part > 1) apart[cardBillId(card, month, part)] = isJudged;
          }
          moved = true;
        }
      }
      if (!moved) break;
    }
    return apart;
  }

  // 三井住友の確定に入っていた Amazonマスターの請求は、まとめて別のカードになっても、もう一度は引かない
  void keepCovered() {
    final calc = HouseholdCalc(s.view(), now);
    for (final k in kept) {
      if (!k.bill.covered) continue;
      final b = calc.bills.ofCard(card, k.bill.month).where((b) => b.part == k.part).firstOrNull;
      if (b == null || b.isConfirmed) continue;
      s.handledDrawIds.add(b.id);
      // 三井住友の確定の一部を引いたわけではない（⚠️ 書かないと、また Amazonマスターに直したときに、その分を確定から外す。2026-12-27）
      final bills = before.firstWhere((b) => b.card == k.bill.card).calc.bills;
      for (final row in bills.confirmationOf(k.bill)?.rows ?? const <Payment>[]) {
        final id = newId(bankDrawId(row));
        final paid = parseRowPayments(s.rowPayments[id]) ?? {for (final e in bills.paymentsOf(row).entries) newId(e.key): e.value};
        putNoPayment(s, id, b.id, paid);
      }
    }
  }
}
