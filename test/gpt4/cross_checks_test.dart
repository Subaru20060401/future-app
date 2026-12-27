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
  const debit = '三菱UFJデビット';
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

  void pair() {
    card('A');
    card('B');
    buy('A', 30000, nov(12));
    buy('B', 10000, nov(13));
  }

  final m = ('A', 3000, dec(10), 'bank0');
  for (final rev in [true, false]) {
    test('X1 部分支払い後、残りを二段階で払い直す $rev', () async {
      pair();
      pay(30000);
      pay(10000);
      rename('A', 'B');
      final row = ('B', 40000, dec(10), 'bank1');
      mail([row], bank: true);
      final n = rev ? 10000 : 30000;
      undo(n);
      mail([row], bank: true);
      pay(n);
      await reboot();
      undo(40000 - n);
      pay(40000 - n);
      mail([]);
      await reboot();
      mail([row], bank: true);
      undo(n);
      check('X1 a', 60000 + n, 60000, [n]);
      undo(40000 - n);
      await reboot();
      check('X1 b', 100000, 60000, [40000]);
    });
    test('X2 まだの定期の移動中、消えた別請求と同額 $rev', () async {
      card('A');
      card('B');
      for (final c in ['A', 'B']) {
        a.addSubscription(
          title: c,
          amount: 3000,
          payDay: 4,
          method: c,
          startMonth: nov(1),
        );
      }
      final y = ('B', 3000, dec(10), 'bank1');
      mail([m, y], bank: true);
      mail(rev ? [m] : [y], bank: true);
      a.setSubscriptionMethod(
        a.subscriptions.firstWhere((s) => s.title == (rev ? 'B' : 'A')).id,
        rev ? 'A' : 'B',
      );
      await reboot();
      check('X2 a', 100000, 94000, [3000, 3000], next: 88000);
      mail([y, m], bank: true);
      await reboot();
      check('X2 b', 100000, 94000, [3000, 3000], next: 88000);
    });
    test('X3 確定を見込みで処理した後、片方のみ消失中に取消 $rev', () async {
      pair();
      pay(30000);
      pay(10000);
      final x = ('A', 30000, dec(10), 'bank0'),
          y = ('B', 10000, dec(10), 'bank1');
      mail([x, y], bank: true);
      mail(rev ? [x] : [y], bank: true);
      rename('A', 'B');
      await reboot();
      undo(rev ? 10000 : 30000);
      mail([y, x], bank: true);
      await reboot();
      check('X3 a', rev ? 70000 : 90000, 60000, [rev ? 10000 : 30000]);
      undo(rev ? 30000 : 10000);
      check('X3 b', 100000, 60000, [10000, 30000]);
    });
    test('X4 引落日と同額の別のAmazon注文。実際の引落と買い物 $rev', () async {
      const c = 'Amazonマスター';
      card(c);
      buy(c, 3000, nov(7));
      final rows = [
        (
          cardName: c,
          amount: 3000,
          date: dec(10),
          source: PaymentSource.bank,
          sourceId: 'notice#0',
          note: '',
        ),
        (
          cardName: c,
          amount: 3000,
          date: dec(10),
          source: PaymentSource.usage,
          sourceId: 'amazon#001',
          note: '',
        ),
      ];
      a.reconcilePayments(
        rev ? rows : rows.reversed.toList(),
        since: nov(1),
        mailReceivedAt: {'notice': dec(10), 'amazon#001': dec(10)},
      );
      await reboot();
      debugPrintSynchronously(
        'X4 ${a.payments.map((p) => [p.sourceId, p.infoOnly])}',
      );
      check('X4', 100000, 97000, [3000], next: 94000);
    });
    test('X5 通知２つのうち片方だけ先に受信、手入力は別取引 $rev', () async {
      final x = (debit, 3000, dec(10, 8), 'x'),
          y = (debit, 3000, dec(10, 17), 'y');
      mail([x]);
      buy(debit, 3000, dec(10));
      cash();
      if (rev) mail([]);
      mail([y, x]);
      await reboot();
      check('X5', 89000, 89000, []);
    });
    test('X6 同日に同額の確定と手入力、後日その利用メールも届く $rev', () async {
      card('A');
      buy('A', 3000, nov(3));
      buy('A', 3000, dec(10));
      if (rev) mail([m], bank: true);
      final rows = [
        (
          cardName: 'A',
          amount: 3000,
          date: dec(10),
          source: PaymentSource.bank,
          sourceId: 'bank0',
          note: '',
        ),
        (
          cardName: 'A',
          amount: 3000,
          date: dec(10, 16),
          source: PaymentSource.usage,
          sourceId: 'x',
          note: '',
        ),
      ];
      a.reconcilePayments(
        rows,
        since: nov(1),
        mailReceivedAt: {'bank0': dec(10), 'x': dec(10)},
      );
      await reboot();
      check('X6', 100000, 97000, [3000], next: 94000);
    });
    test('X7 同一の確定が支払前後に消失・IDを変えて再送 $rev', () async {
      card('A');
      buy('A', 3000, nov(7));
      mail([m], bank: true);
      if (rev) pay(3000);
      mail([]);
      if (!rev) pay(3000);
      final x = ('A', 3000, dec(10), 'again');
      mail([x], bank: true);
      await reboot();
      check('X7 a', 97000, 97000, []);
      mail([x, m], bank: true);
      undo(3000);
      mail([m, x], bank: true);
      await reboot();
      check('X7 b', 100000, 97000, [3000]);
    });
    test('X8 銀行確定をスキップ、改名、削除、同日の未処理分と再取得 $rev', () async {
      card('A');
      card('B');
      buy('A', 3000, nov(7));
      buy('B', 4000, nov(6));
      final x = ('B', 4000, dec(10), 'bb');
      mail([m, x], bank: true);
      skip(3000);
      mail([x], bank: true);
      if (rev) rename('A', 'B');
      await reboot();
      check('X8 a', 100000, 96000, [4000]);
      mail([x, m], bank: true);
      await reboot();
      check('X8 b', 100000, 96000, [4000]);
    });
  }
}
