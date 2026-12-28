// GPT 第 5 回レビュー（2026-12-28。対象 4310bd6）の独自テスト。入力・期待値は元のまま（読むファイルの場所だけ直した）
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

  void undo(int n) =>
      a.undoBalanceEntry(a.balanceHistory.firstWhere((e) => e.amount == n).id);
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

  const a1 = '三井OLIVE', a2 = '三井B', az = 'Amazonマスター';
  final x = (a1, 14000, dec(10), 'x'), y = (a2, 8000, dec(15), 'y');
  int calendar(int day) =>
      a.cardPaymentSummaryOnDay(dec(day)).fold<int>(0, (s, r) => s + r.amount);
  for (final rev in [true, false]) {
    for (final paid in [4000, 10000, 8000, 0]) {
      for (final late in [true, false]) {
        test('H1 二枚の三井、先に処理=$paid、逆順=$rev、分けて取得=$late', () async {
          card(a1);
          card(a2, 15);
          card(az);
          buy(a1, 10000, nov(5));
          buy(a2, 8000, nov(6));
          buy(az, 4000, nov(8));
          buy(a2, 2300, dec(5));
          if (paid > 0) pay(paid);
          if (late) {
            mail([rev ? y : x], bank: true);
            await reboot();
          }
          mail(rev ? [y, x] : [x, y], bank: true);
          await reboot();
          final due = [
            if (paid != 8000) 8000,
            14000 - (paid == 8000 ? 0 : paid),
          ];
          check('H1a', 100000 - paid, 78000, due, next: 75700);
          expect([calendar(10), calendar(15)], [14000, 8000]);
          for (final n in due) {
            pay(n);
          }
          await reboot();
          check('H1b', 78000, 78000, [], next: 75700);
          if (paid > 0) {
            undo(paid);
            mail(rev ? [x, y] : [y, x], bank: true);
            await reboot();
            check('H1c', 78000 + paid, 78000, [paid], next: 75700);
          }
        });
      }
    }
    for (final n in [0, 4000, 10000]) {
      test('H2 Amazonに別の処理済み請求を統合、処理=$n 逆順=$rev', () async {
        card(a1);
        card(a2, 15);
        card(az);
        card('C');
        buy(a1, 10000, nov(5));
        buy(a2, 8000, nov(6));
        buy(az, 4000, nov(8));
        buy('C', 6200, nov(9));
        if (n > 0) pay(n);
        pay(6200);
        if (rev) mail([x, y], bank: true);
        rename('C', az);
        mail([y, x], bank: true);
        await reboot();
        check('H2a', 93800 - n, 71800, [8000, 14000 - n]);
        undo(6200);
        await reboot();
        check('H2b', 100000 - n, 71800, [8000, 14000 - n, 6200]);
        a.setCardClosingDay(az, 12);
        a.setCardClosingDay(az, 31);
        mail([x, y], bank: true);
        await reboot();
        check('H2c', 100000 - n, 71800, [8000, 14000 - n, 6200]);
      });
    }
    for (final n in [0, 4000, 10000]) {
      test('H3 片方の確定に手数料37円、片側反映=$n 改名先行=$rev', () async {
        card(a1);
        card(a2, 15);
        card(az);
        buy(a1, 10000, nov(5));
        buy(a2, 8000, nov(6));
        buy(az, 4000, nov(8));
        if (n > 0) pay(n);
        if (rev) rename(a1, '三井A');
        final fee = (a1, 14037, dec(10), 'x');
        mail([fee, y], bank: true);
        if (!rev) rename(a1, '三井A');
        mail([y, fee], bank: true);
        await reboot();
        check('H3', 100000 - n, 77963, [14037 - n, 8000]);
      });
    }
    test('H4 手入力、引落確定と同額、後から本当の利用通知 $rev', () async {
      card('A');
      buy('A', 2700, nov(3));
      buy('A', 2700, dec(10));
      final b = (
        cardName: 'A',
        amount: 2700,
        date: dec(10),
        source: PaymentSource.bank,
        sourceId: 'bank#0',
        note: '',
      );
      final u = (
        cardName: 'A',
        amount: 2700,
        date: dec(10, 13),
        source: PaymentSource.usage,
        sourceId: 'u',
        note: '',
      );
      if (rev) {
        a.reconcilePayments(
          [b],
          since: nov(1),
          mailReceivedAt: {'bank': dec(10)},
        );
        await reboot();
      }
      a.reconcilePayments(
        rev ? [u, b] : [b, u],
        since: nov(1),
        mailReceivedAt: {'bank': dec(10), 'u': dec(10)},
      );
      await reboot();
      expect(a.payments.length, 3);
      check('H4', 100000, 97300, [2700], next: 94600);
    });
    test('H5 引いた見込みより大きい確定 $rev', () async {
      card('A');
      buy('A', 10000, nov(4));
      if (rev) {
        pay(10000);
      } else {
        skip(10000);
      }
      mail([('A', 14000, dec(10), 'bank')], bank: true);
      await reboot();
      debugPrintSynchronously('H5 calendar=${calendar(10)}');
      check('H5 現行仕様', rev ? 90000 : 100000, rev ? 90000 : 100000, []);
    });
  }
}
