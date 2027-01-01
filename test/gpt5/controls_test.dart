// GPT 第 5 回レビュー（2026-12-28。対象 4310bd6）の独自テスト。入力・期待値は元のまま（読むファイルの場所だけ直した）
import 'package:my_counter_app/domain/rules/card_type.dart';
import 'package:flutter/foundation.dart' show debugPrintSynchronously;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../support/household_harness.dart';
import '../support/test_app.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late DateTime now;
  late HouseholdHarness a;
  DateTime nov(int d) => DateTime(2026, 11, d);
  DateTime dec(int d, [int h = 0]) => DateTime(2026, 12, d, h);
  setUp(() async {
    now = dec(1, 9);
    a = await clockApp(() => now);
    a.updateBalance(100000);
    now = dec(29, 10);
  });
  Future<void> reboot() async {
    await a.store.drain();
    SharedPreferences.resetStatic();
    a = await reloadApp(now);
  }

  void buy(String card, int amount, DateTime day) =>
      a.addPayment(cardName: card, amount: amount, date: day);
  void card(String name, [int day = 10]) => a.setCardPaymentDay(name, day);
  void pay(int n) {
    final d = a.pendingDraws.singleWhere((d) => d.amount == n);
    expect(a.applyDraw(d.id, n), isTrue);
  }

  void skip(int n) {
    a.skipDraw(a.pendingDraws.singleWhere((d) => d.amount == n).id);
  }

  void rename(String x, String y) {
    a.renameOrMergeCard(x, y);
  }

  void mail(List<(String, int, DateTime, String)> rows, {bool bank = false}) {
    a.reconcilePayments(
      [
        for (final (card, n, date, id) in rows)
          (
            cardName: card,
            amount: n,
            date: date,
            source: bank ? PaymentSource.bank : PaymentSource.usage,
            sourceId: id,
            note: '',
          ),
      ],
      since: nov(1),
      mailReceivedAt: {for (final x in rows) x.$4: x.$3},
    );
  }

  void check(String whereAt, int balance, int end, List<int> due, {int? next}) {
    final p = a.pendingDraws.map((x) => x.amount).toList()..sort();
    final result = [
      a.effectiveBalance,
      a.thisMonthBalance,
      if (next != null) a.nextMonthBalance,
      ...p,
    ];
    debugPrintSynchronously('$whereAt result=$result');
    expect(result, [balance, end, ?next, ...(due..sort())], reason: whereAt);
  }

  for (final from in ['A', 'B']) {
    final other = from == 'A' ? 'B' : 'A';
    for (final sub in [true, false]) {
      test('現行版のみ $from 定期=$sub', () async {
        card('A');
        card('B');
        buy(from, 30000, nov(5));
        if (sub) {
          a.addSubscription(
            title: '動画',
            amount: 7000,
            payDay: 5,
            method: other,
            startMonth: nov(1),
          );
          pay(30000);
        } else {
          buy(other, 10000, nov(5));
          skip(30000);
          a.removePayment(a.payments.singleWhere((x) => x.amount == 30000).id);
        }
        rename('A', 'B');
        await reboot();
        if (sub) {
          check('定期', 70000, 63000, [7000]);
        } else {
          check('削除', 100000, 90000, [10000]);
        }
      });
    }
  }
  for (final first in [true, false]) {
    for (final separate in [true, false]) {
      test('S 確定先行=$first 別払い=$separate', () async {
        const az = 'Amazonマスター', m = '三井OLIVE';
        card(az);
        card(m);
        if (separate) {
          expect(a.cardRepository.setCardType(az, CardType.credit), isTrue);
        }
        buy(m, 30000, nov(4));
        final t = (m, 30000, dec(10), 'bank');
        if (first) mail([t], bank: true);
        buy(az, 10000, nov(7));
        mail([t], bank: true);
        await reboot();
        check('支払前', 100000, separate ? 60000 : 70000, [
          30000,
          if (separate) 10000,
        ]);
        final n = first && separate ? 10000 : 30000;
        pay(n);
        mail([t], bank: true);
        await reboot();
        check('支払後', 100000 - n, separate ? 60000 : 70000, [
          if (separate) 40000 - n,
        ]);
      });
    }
  }
}
