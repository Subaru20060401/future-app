// GPT 第 4 回レビュー（2026-12-26。対象 e826ef9）の独自テスト。入力は元のまま（読むファイルの場所だけ直した）。期待値を変えた所には理由を書いてある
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
  void cash() => a.addWithdrawal(date: now, amount: 5000);
  void card(String name, [int day = 10]) => a.setCardPaymentDay(name, day);
  void pay(int n) {
    final d = a.pendingDraws.singleWhere((d) => d.amount == n);
    expect(a.applyDraw(d.id, n), isTrue);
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

  const olive = '三井OLIVE', amazon = 'Amazonマスター';
  for (final rev in [true, false]) {
    for (final lost in [true, false]) {
      test('Y1 合算の残りを処理する前に定期を移す、先に処理した側=$rev 確定消失=$lost', () async {
        card(olive);
        card(amazon);
        card('X');
        final n = rev ? 10000 : 30000, o = 40000 - n;
        buy(rev ? amazon : olive, n, nov(3));
        a.addSubscription(
          title: '動画',
          amount: o,
          payDay: 6,
          method: rev ? olive : amazon,
          startMonth: nov(1),
        );
        final b = (olive, 40000, dec(10), 'b');
        pay(n);
        mail([b], bank: true);
        if (lost) mail([]);
        a.setSubscriptionMethod(a.subscriptions.single.id, 'X');
        cash();
        await reboot();
        mail([b], bank: true);
        await reboot();
        check('Y1 a', 95000 - n, 55000, [o], next: 55000 - o);
        pay(o);
        undo(n);
        await reboot();
        check('Y1 b', 95000 - o, 55000, [n], next: 55000 - o);
      });
    }
    test('Y2 同日のAmazon注文を別カードへ付け替え、銀行確定が先=$rev', () async {
      card('A');
      card(amazon, 20);
      buy('A', 3000, nov(2));
      final order = (
        cardName: amazon,
        amount: 3000,
        date: dec(10),
        source: PaymentSource.usage,
        sourceId: 'amazon#001',
        note: '',
      );
      final bank = (
        cardName: 'A',
        amount: 3000,
        date: dec(10),
        source: PaymentSource.bank,
        sourceId: 'bank#0',
        note: '',
      );
      void sync(bool b) => a.reconcilePayments(
        [order, if (b) bank],
        since: nov(1),
        mailReceivedAt: {'amazon#001': dec(10), if (b) 'bank': dec(10)},
      );
      sync(rev);
      final ok = a.moveAmazonPaymentTo(
        a.payments.firstWhere((p) => p.sourceId == order.sourceId).id,
        'A',
      );
      sync(true);
      await reboot();
      debugPrintSynchronously(
        'Y2 ok=$ok infoOnly=${a.payments.firstWhere((p) => p.sourceId == order.sourceId).infoOnly}',
      );
      check('Y2', 100000, 97000, [3000], next: 94000);
    });
    test('Y3 確定が来てから同日同額の手入力、改名と再取得 $rev', () async {
      card('A');
      buy('A', 3000, nov(3));
      final b = ('A', 3000, dec(10), 'b');
      if (rev) mail([b], bank: true);
      buy('A', 3000, dec(10));
      rename('A', 'C');
      mail([b], bank: true);
      pay(3000);
      await reboot();
      check('Y3', 97000, 97000, [], next: 94000);
    });
  }
}
