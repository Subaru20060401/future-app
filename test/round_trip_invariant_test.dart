// 💡 性質のテスト: 間違えて直して、すぐ戻したら、元どおり。1 年先の見込み・いまの残高・確認待ちが、1 件も変わらない。
//   確定の額が、分かっている中身と合わない家計（通知の来ない利用がある・手数料）で、締め日・引落日・支払い方・名前・定期やローンや分割の
//   カードを直して、戻す。⚠️ 合わない確定に、まだの支払いを「入っているかもしれない」と入れたことを覚えていないと、戻しても、済んだことに
//   なったまま、引かれないで消える（2026-12-27。独立レビュー）
@Timeout(Duration(minutes: 5))
library;

import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/domain/rules/billing_rules.dart';
import 'package:my_counter_app/domain/rules/card_type.dart';

import 'support/household_harness.dart';
import 'support/test_app.dart';

typedef _Mail = ({String cardName, int amount, DateTime date, PaymentSource source, String sourceId, String note});

class _Home {
  _Home(this.seed) : r = Random(seed);

  final int seed;
  final Random r;
  final List<String> log = [], cards = ['A', 'B', 'C'];
  final List<_Mail> mails = [];
  late final HouseholdHarness a;
  DateTime now = DateTime(2026, 10, 1, 9);

  T pick<T>(List<T> list) => list[r.nextInt(list.length)];
  BillingRules get rules => a.session.calc.billing;
  List<String> get billed => [for (final c in cards) if (rules.typeOf(c).hasBill) c];

  Future<void> start() async {
    a = await clockApp(() => now);
    a.updateBalance(1000000);
    for (final (card, day, closing) in [('A', 10, 31), ('B', 26, 15), ('C', 27, 31)]) {
      a.setCardPaymentDay(card, day);
      a.setCardClosingDay(card, closing);
    }
    // 半分は、三井住友と Amazonマスターの組がある（1 通の確定に、2 枚の分が入る）
    if (r.nextBool()) {
      a.cardRepository.setCardType('A', CardType.smbc);
      a.setCardPaymentDay('B', 10);
      a.setCardClosingDay('B', 31);
      a.cardRepository.setCardType('B', CardType.amazon);
    }
    String method() => pick(['', kManualPayMethod, ...cards]);
    a.addSubscription(title: '動画', amount: 3001, payDay: 15, method: method(), startMonth: DateTime(2026, 10), endMonth: DateTime(2026, 12));
    a.addSubscription(title: '音楽', amount: 4002, payDay: 28, method: method(), startMonth: DateTime(2026, 11), endMonth: DateTime(2027, 1));
    a.addLoan(name: 'ローン', principal: 20020, totalCount: 4, startMonth: DateTime(2026, 10), payDay: 20, monthlyOverride: 5005, method: r.nextBool() ? '' : pick(cards),
        downPayment: 30030, downPaymentDate: DateTime(2026, 11, 18), downPaymentMethod: r.nextBool() ? '' : pick(cards));
    a.addInstallment(name: '机', totalAmount: 60060, count: 3, startDate: DateTime(2026, 10, 22), cardName: pick(cards));
  }

  void step() {
    now = now.add(Duration(days: 1 + r.nextInt(9)));
    a.store.debugBumpRevision();
    final card = pick(cards), pending = a.pendingDraws.toList();
    void note(String text) => log.add('${now.month}/${now.day} $text');
    void receive(String card, int amount, DateTime date, PaymentSource source) {
      mails.add((cardName: card, amount: amount, date: date, source: source, sourceId: 'm${mails.length}', note: ''));
      a.reconcilePayments(mails);
    }

    switch (r.nextInt(14)) {
      case 0 || 1 when pending.isNotEmpty:
        final d = pick(pending);
        a.applyDraw(d.id, d.amount);
        note('引く ${d.label} ${d.amount}');
      case 2 when a.balanceHistory.isNotEmpty:
        final e = pick(a.balanceHistory.toList());
        a.undoBalanceEntry(e.id);
        note('取り消す ${e.label} ${e.amount}');
      case 3 || 4 || 5:
        final amount = 100 * (25 + r.nextInt(120)) + 7;
        receive(card, amount, DateTime(now.year, now.month, now.day, 8), PaymentSource.usage);
        note('$card の利用 $amount');
      case 6 || 7 || 8:
        final bills = [
          for (final k in [0, 1])
            for (final b in a.session.calc.bills.of(DateTime(now.year, now.month + k)))
              if (!b.isConfirmed && b.total > 0 && now.isAfter(rules.cardClosingPeriodOf(b.card, b.month).end) && cards.contains(b.card)) b,
        ];
        if (bills.isEmpty) return;
        final b = pick(bills), diff = r.nextBool() ? r.nextInt(601) - 300 : 1000 + r.nextInt(12000);
        if (b.total + diff <= 0) return;
        receive(b.card, b.total + diff, b.date, PaymentSource.bank);
        note('${b.card} の確定 ${b.total + diff}@${b.date.month}/${b.date.day}（中身 ${b.total}）');
      case 9:
        final s = pick(a.subscriptions.toList()), to = pick(['', ...cards]);
        a.setSubscriptionMethod(s.id, to);
        note('${s.title} → "$to"');
      case 10 when cards.length > 2:
        final to = pick(cards.where((c) => c != card).toList());
        if (!rules.canMerge(card, to) || a.renameOrMergeCard(card, to) != null) return;
        cards.remove(card);
        note('$card を $to にまとめる');
      case 11:
        final day = pick([5, 15, 20, 31]);
        a.setCardClosingDay(card, day);
        note('$card の締め日 $day');
      case 12:
        final day = pick([10, 26, 27]);
        a.setCardPaymentDay(card, day);
        note('$card の引落日 $day');
      case 13:
        final loan = a.loans.single, to = pick(['', ...billed]);
        a.updateLoan(loan.id, (l) => r.nextBool() ? l.copyWith(method: to) : l.copyWith(downPaymentMethod: to));
        note('ローンか頭金 → "$to"');
    }
  }

  String view() => '見込み ${a.forecastMonths(count: 14).last.end} 残高 ${a.effectiveBalance} '
      '待ち ${_byDay()}';

  // 確認待ちの合計（日ごと）。💡 1 件だったものを 2 件に分けて聞くことはある（移した先の確定に入らないと分けた支払い）。額と日は変わらない
  Map<String, int> _byDay() {
    final out = <String, int>{};
    for (final d in a.pendingDraws.toList()..sort((a, b) => a.date.compareTo(b.date))) {
      out.update('${d.date.month}/${d.date.day}', (v) => v + d.amount, ifAbsent: () => d.amount);
    }
    return out;
  }

  /// 直して戻す操作を、1 つずつ。元に戻らないものを返す
  List<String> trips() {
    final before = view(), bad = <String>[];
    void trip(String name, void Function() wrong, void Function() back) {
      if (bad.isNotEmpty) return;
      wrong();
      a.store.debugBumpRevision();
      final mid = view();
      back();
      a.store.debugBumpRevision();
      if (view() != before) bad.add('種 $seed: ${log.join(' → ')}\n  $name\n  前   $before\n  途中 $mid\n  後   ${view()}');
    }

    for (final card in cards) {
      final day = a.cardPaymentDays[card]!, closing = a.cardClosingDays[card] ?? 31, type = rules.typeOf(card);
      for (final other in [5, 15, 20, 31]) {
        if (other != closing) trip('$card の締め日 $closing → $other', () => a.setCardClosingDay(card, other), () => a.setCardClosingDay(card, closing));
      }
      for (final other in [10, 26]) {
        if (other != day) trip('$card の引落日 $day → $other', () => a.setCardPaymentDay(card, other), () => a.setCardPaymentDay(card, day));
      }
      for (final other in [CardType.credit, CardType.smbc, CardType.amazon, CardType.debit]) {
        if (other == type) continue;
        trip('$card の支払い方 ${type.name} → ${other.name}', () => a.cardRepository.setCardType(card, other), () => a.cardRepository.setCardType(card, type));
      }
      trip('$card の名前', () => a.renameOrMergeCard(card, 'X'), () => a.renameOrMergeCard('X', card));
    }
    for (final to in ['', ...cards]) {
      for (final s in a.subscriptions.toList()) {
        if (to != s.method) trip('${s.title} "${s.method}" → "$to"', () => a.setSubscriptionMethod(s.id, to), () => a.setSubscriptionMethod(s.id, s.method));
      }
      if (to.isNotEmpty && !billed.contains(to)) continue;
      final loan = a.loans.single, id = loan.id;
      if (to != loan.method) {
        trip('ローン "${loan.method}" → "$to"', () => a.updateLoan(id, (l) => l.copyWith(method: to)), () => a.updateLoan(id, (l) => l.copyWith(method: loan.method)));
      }
      if (to != loan.downPaymentMethod) {
        trip('頭金 "${loan.downPaymentMethod}" → "$to"', () => a.updateLoan(id, (l) => l.copyWith(downPaymentMethod: to)),
            () => a.updateLoan(id, (l) => l.copyWith(downPaymentMethod: loan.downPaymentMethod)));
      }
      final desk = a.installments.single;
      if (to.isEmpty || to == desk.cardName) continue;
      void put(String card) => a.commitmentRepository.editInstallment(desk.id, count: 3, cardName: card, interestFree: true);
      trip('分割 ${desk.cardName} → $to', () => put(to), () => put(desk.cardName));
    }
    return bad;
  }
}

// 直している間に、元に戻らなかった種（どれも直した。同じ形をまた壊したら気付けるように、いつも流す）
const _found = [
  31, 32, 34, 37, 59, 90, 96, 98, 117, 120, 121, 129, 130, 139, 143, 144, 152, 155, 157, 160, 165, 173, 174, 184, 190, 193, 203, 206, 247, 251, 265, //
  321, 496, 630, 640, 644, 738, 766, 838, 844, 852, 869, 937, 1058, 1067, 1102, 1104, 1162, 1214, 1321, 1341, 1355, 1368, 1453, 1479, 1500, 1551,
  1645, 1845, 2252, 2344, 2492, 2532, 3220,
];

void main() {
  final from = int.parse(Platform.environment['FROM'] ?? '0'), count = int.parse(Platform.environment['COUNT'] ?? '60');
  final groups = {
    for (var some = from; some < from + count; some += 20) '種 $some〜${some + 19}': [for (var i = 0; i < 20; i++) some + i],
    if (from == 0) '前に見つけた種': [for (final seed in _found) if (seed >= count) seed],
  };
  groups.forEach((name, seeds) {
    test('間違えて直して、戻したら、元どおり（$name）', () async {
      final bad = <String>[];
      for (final seed in seeds) {
        final home = _Home(seed);
        await home.start();
        for (var i = 0; i < 9; i++) {
          home.step();
        }
        home.a.store.debugBumpRevision();
        bad.addAll(home.trips());
      }
      expect(bad, isEmpty, reason: '${bad.length} 件\n${bad.take(8).join('\n')}');
    });
  });
}
