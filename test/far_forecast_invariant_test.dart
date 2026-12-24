// 💡 終わりのある支払いだけの家計なら、1 年先の残高の見込みは「残高 − 使った額の合計」で決まる。処理・設定・支払い方の変更を何度しても、
//   変わらないこと（二重に数えても・数え忘れても、差が出る。どこで・いつ引くかには左右されない）。
//   2026-12-24 の独立レビューが使った見方。1 回ずつを追いかける commitment_change_invariant_test とは、別の向きから同じことを確かめる
@Timeout(Duration(minutes: 5))
library;

import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/domain/expense/card_bills.dart';
import 'package:my_counter_app/domain/rules/billing_rules.dart';
import 'package:my_counter_app/domain/rules/card_type.dart';

import 'support/household_harness.dart';
import 'support/test_app.dart';

typedef _Mail = ({String cardName, int amount, DateTime date, PaymentSource source, String sourceId, String note});

const _changes = ['定期', 'ローン', '頭金', '分割', '改名'];

/// 1 つの家計に、操作を続けて行う
class _Run {
  _Run(this.seed, this.ops) : r = Random(seed);

  final int seed;
  final List<String> ops;
  final Random r;
  final List<String> log = [], cards = ['A', 'B', 'C'];
  final List<_Mail> mails = [];
  late final HouseholdHarness a;
  DateTime now = DateTime(2026, 10, 1, 9);
  var _names = 0, _mailIds = 0;

  int get far => a.forecastMonths(count: 14).last.end;
  T pick<T>(List<T> list) => list[r.nextInt(list.length)];
  BillingRules get rules => a.session.calc.billing;

  void _receive(String card, int amount, DateTime date, PaymentSource source, {String? id}) {
    mails.add((cardName: card, amount: amount, date: date, source: source, sourceId: id ?? 'm${_mailIds++}', note: ''));
    a.reconcilePayments(mails);
  }

  // その月の締めを過ぎていて、まだ確定の来ていない請求
  bool _isClosed(CardBill b) => !b.isConfirmed && now.isAfter(rules.cardClosingPeriodOf(b.card, b.month).end.add(const Duration(days: 1)));

  /// 1 つ進める。見込みが変わるはずの額（使った額）を返す
  int step() {
    now = now.add(Duration(days: 1 + r.nextInt(9)));
    a.store.debugBumpRevision();
    final op = pick(ops), card = pick(cards), pending = a.pendingDraws;
    void note(String text) => log.add('${now.month}/${now.day} $text');
    switch (op) {
      case '引く' when pending.isNotEmpty:
        final d = pick(pending);
        a.applyDraw(d.id, d.amount);
        note('引く ${d.label} ${d.amount}');
      case '入っている' when pending.isNotEmpty:
        final d = pick(pending);
        a.skipDraw(d.id);
        note('入っている ${d.label} ${d.amount}');
        return -d.amount;
      case '取り消し' when a.balanceHistory.isNotEmpty:
        final e = pick(a.balanceHistory.toList()); // 前に引いたものも
        a.undoBalanceEntry(e.id);
        note('取り消す ${e.label} ${e.amount}');
      case 'メール':
        // 確定が来たあとに、その請求の月の利用が届くことは無い（締め日を間違えて直したときだけ起きる。確定の方が正しい）
        final month = rules.payMonthOf(card, now);
        if (a.session.calc.bills.isConfirmedAt(card, month, 1) || rules.typeOf(card) == CardType.amazon && a.session.calc.bills.isAccounted(card, month, 1)) return 0;
        final amount = 100 * (1 + r.nextInt(80)) + 7;
        _receive(card, amount, DateTime(now.year, now.month, now.day, 8), PaymentSource.usage);
        note('$card の利用 $amount');
        return amount;
      case '定期':
        final s = pick(a.subscriptions.toList()), to = pick(['', kManualPayMethod, ...cards]);
        a.setSubscriptionMethod(s.id, to);
        note('${s.title} → "$to"');
      case 'ローン' || '頭金':
        final to = r.nextInt(3) == 0 ? '' : card;
        if (to.isNotEmpty && !rules.typeOf(to).hasBill) return 0;
        a.updateLoan(a.loans.single.id, (l) => op == 'ローン' ? l.copyWith(method: to) : l.copyWith(downPaymentMethod: to));
        note('$op → "$to"');
      case '分割' when rules.typeOf(card).hasBill:
        a.commitmentRepository.editInstallment(a.installments.single.id, count: 3, cardName: card, interestFree: true);
        note('分割 → $card');
      case '改名':
        final to = '名${_names++}';
        if (a.renameOrMergeCard(card, to) == null) cards[cards.indexOf(card)] = to;
        note('$card の名前 → $to');
      case 'まとめる' when cards.length > 1:
        final to = pick(cards.where((c) => c != card).toList());
        if (!rules.canMerge(card, to) || a.renameOrMergeCard(card, to) != null) return 0;
        cards.remove(card);
        note('$card を $to にまとめる');
      case '締め日':
        final day = pick([5, 15, 20, 31]);
        // 三井住友と Amazonマスターは同じ請求なので、いっしょに変える
        final family = [for (final c in cards) if (const {CardType.smbc, CardType.amazon}.contains(rules.typeOf(c))) c];
        for (final c in family.contains(card) ? family : [card]) {
          a.setCardClosingDay(c, day);
        }
        note('$card の締め日 $day');
      case '引落日':
        final day = pick([4, 10, 26]);
        a.setCardPaymentDay(card, day);
        note('$card の引落日 $day');
      case '支払い方':
        final to = pick([CardType.credit, CardType.debit]);
        a.cardRepository.setCardType(card, to);
        note('$card → ${to.name}');
      case '確定':
        final bills = [
          for (final k in [0, 1])
            for (final b in a.session.calc.bills.of(DateTime(now.year, now.month + k)))
              if (_isClosed(b) && b.total > 0 && b.part == 1 && a.cardPaymentDays.containsKey(b.card)) b,
        ];
        if (bills.isEmpty) return 0;
        final b = pick(bills);
        if (mails.any((m) => m.cardName == b.card && m.source == PaymentSource.bank && m.date == b.date)) return 0;
        _receive(b.card, b.total, b.date, PaymentSource.bank);
        note('${b.card} の確定 ${b.total}@${b.date.month}/${b.date.day}');
      case '合わせた確定':
        // 三井住友のカードの 1 通に、Amazonマスターの分も入っている
        final smbc = cards.where((c) => rules.typeOf(c) == CardType.smbc).firstOrNull;
        if (smbc == null) return 0;
        for (final k in [0, 1]) {
          final month = DateTime(now.year, now.month + k), date = rules.cardDrawDateOf(smbc, month);
          final bills = [
            for (final b in a.session.calc.bills.of(month))
              if (const {CardType.smbc, CardType.amazon}.contains(rules.typeOf(b.card))) b,
          ];
          final total = bills.fold(0, (sum, b) => sum + b.total);
          if (total <= 0 || !bills.every(_isClosed)) continue;
          if (mails.any((m) => m.source == PaymentSource.bank && m.date == date)) continue;
          _receive(smbc, total, date, PaymentSource.bank);
          note('合わせた確定 $total@${date.month}/${date.day}');
          break;
        }
    }
    return 0;
  }

  @override
  String toString() => '種 $seed: ${log.join(' → ')}';
}

Future<void> _check(int seed, List<String> ops, {bool smbc = false}) async {
  final x = _Run(seed, ops), r = x.r;
  final a = x.a = await clockApp(() => x.now);
  a.updateBalance(1000000);
  a.setCardPaymentDay('A', smbc ? 26 : 10);
  a.setCardPaymentDay('B', 26);
  a.setCardPaymentDay('C', 27);
  if (smbc) {
    a.cardRepository.setCardType('A', CardType.smbc);
    a.cardRepository.setCardType('B', CardType.amazon);
  } else {
    a.setCardClosingDay('B', 15);
  }
  String method() => x.pick(['', kManualPayMethod, ...x.cards]);
  a.addSubscription(title: '動画', amount: 1001, payDay: 15, method: method(), startMonth: DateTime(2026, 10), endMonth: DateTime(2026, 12));
  a.addSubscription(title: '音楽', amount: 2002, payDay: 28, method: method(), startMonth: DateTime(2026, 11), endMonth: DateTime(2027, 1));
  a.addLoan(
      name: 'ローン',
      principal: 20020,
      totalCount: 4,
      startMonth: DateTime(2026, 10),
      payDay: 20,
      monthlyOverride: 5005,
      method: r.nextBool() ? '' : x.pick(x.cards),
      downPayment: 30030,
      downPaymentDate: DateTime(2026, 11, 18),
      downPaymentMethod: r.nextBool() ? '' : x.pick(x.cards));
  a.addInstallment(name: '机', totalAmount: 60060, count: 3, startDate: DateTime(2026, 10, 22), cardName: x.pick(x.cards));
  // 1,000,000 − 動画 3 回 − 音楽 3 回 − ローン 4 回 − 頭金 − 分割
  var expected = 1000000 - 3003 - 6006 - 20020 - 30030 - 60060;
  expect(x.far, expected, reason: '$x');
  for (var i = 0; i < 14; i++) {
    expected -= x.step();
    a.store.debugBumpRevision();
    expect(x.far, expected, reason: '$x');
  }
}

void main() {
  void check(String title, List<String> ops, {bool smbc = false}) {
    for (var from = 0; from < 60; from += 20) {
      test('$title（種 $from〜${from + 19}）', () async {
        for (var seed = from; seed < from + 20; seed++) {
          await _check(seed, ops, smbc: smbc);
        }
      });
    }
  }

  check('確定が届いても、カードを変えても・まとめても、1 年先の見込みは変わらない',
      ['引く', '入っている', '取り消し', 'メール', '確定', 'まとめる', '締め日', '引落日', ..._changes]);
  check('三井住友と Amazonマスターを合わせた確定でも同じ', ['引く', '取り消し', 'メール', '合わせた確定', 'まとめる', '締め日', '支払い方', ..._changes], smbc: true);
  check('クレジットとデビットを行き来しても・取り消しても同じ', ['引く', '入っている', '取り消し', 'メール', '引落日', '支払い方', ..._changes]);
}
