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

  final m = ('A', 3000, dec(10), 'bank'), u = ('A', 3000, nov(5), 'u');
  void both(bool banks, bool rows, {bool reverse = false}) {
    final all = [if (rows) u, if (banks) m];
    a.reconcilePayments(
      [
        for (final r in reverse ? all.reversed : all)
          (
            cardName: r.$1,
            amount: r.$2,
            date: r.$3,
            source: r.$4 == 'bank' ? PaymentSource.bank : PaymentSource.usage,
            sourceId: r.$4,
            note: '',
          ),
      ],
      since: nov(1),
      mailReceivedAt: {for (final r in all) r.$4: r.$3},
    );
  }

  int cal(int d) =>
      a.cardPaymentSummaryOnDay(dec(d)).fold<int>(0, (s, e) => s + e.amount);
  for (final rev in [true, false]) {
    test('P1 手入力と利用通知が同居、利用通知だけ消えて戻る $rev', () async {
      card('A');
      mail([u]);
      buy('A', 3000, nov(5));
      cash();
      if (rev) rename('A', 'C');
      mail([]);
      await reboot();
      if (!rev) rename('A', 'C');
      check('P1 a', 95000, 92000, [3000]);
      for (int j = 0; j < 2; j++) {
        mail([u]);
        await reboot();
        check('P1 b', 95000, 89000, [6000]);
        mail([]);
      }
    });
    test('P2 銀行と利用の順序、片方ずつ消失して戻る $rev', () async {
      card('A');
      both(true, true, reverse: rev);
      both(!rev, rev);
      await reboot();
      both(false, false);
      check('P2 a', 100000, 100000, []);
      rename('A', 'C');
      a.setCardPaymentDay('C', 15);
      both(rev, !rev);
      both(true, true, reverse: !rev);
      await reboot();
      check('P2 b', 100000, 97000, [3000]);
      expect(cal(10), 3000);
      expect(cal(15), 0);
      pay(3000);
      both(false, false);
      await reboot();
      undo(3000);
      check('P2 c', 100000, 97000, [3000]);
      both(true, true);
      check('P2 d', 100000, 97000, [3000]);
    });
    test('P3 本人が処理後に確定を消して取消と復元 $rev', () async {
      card('A');
      buy('A', 3000, nov(7));
      mail([m], bank: true);
      pay(3000);
      final id = a.payments.firstWhere((p) => p.sourceId == 'bank').id;
      a.removePayment(id);
      mail([m], bank: true);
      await reboot();
      check('P3 a', 97000, 97000, []);
      rename('A', 'C');
      if (rev) a.restorePayment(id);
      undo(3000);
      await reboot();
      check('P3 b', 100000, 97000, [3000]);
      if (!rev) a.restorePayment(id);
      mail([m], bank: true);
      await reboot();
      check('P3 c', 100000, 97000, [3000]);
      expect(cal(10), 3000);
    });
    test('P4 確定が消えている間に一部だけ反映 $rev', () async {
      card('A');
      card('B');
      a.addSubscription(
        title: '音楽',
        amount: 1000,
        payDay: 6,
        method: 'A',
        startMonth: nov(1),
      );
      buy('A', 2000, nov(3));
      mail([m], bank: true);
      mail([]);
      a.setSubscriptionMethod(a.subscriptions.single.id, 'B');
      final n = rev ? 1000 : 2000;
      pay(n);
      await reboot();
      mail([m], bank: true);
      await reboot();
      check('P4 a', 100000 - n, 97000, [3000 - n], next: 96000);
      pay(3000 - n);
      undo(n);
      await reboot();
      check('P4 b', 97000 + n, 97000, [n], next: 96000);
      undo(3000 - n);
      mail([]);
      await reboot();
      check('P4 c', 100000, 97000, [1000, 2000], next: 96000);
    });
    test('P5 同額の別請求を統合して再取得、片方消失中にもう片方も削除 $rev', () async {
      card('A');
      card('B');
      final y = ('B', 3000, dec(10), 'y');
      mail([m, y], bank: true);
      rename('A', 'B');
      mail([m], bank: true);
      await reboot();
      final id = a.payments.single.id;
      a.removePayment(id);
      await reboot();
      if (rev) a.restorePayment(id);
      mail([y, m], bank: true);
      await reboot();
      check('P5 a', 100000, rev ? 94000 : 97000, rev ? [3000, 3000] : [3000]);
      if (!rev) a.restorePayment(id);
      mail([m, y], bank: true);
      await reboot();
      check('P5 b', 100000, 94000, [3000, 3000]);
    });
    test('P6 日別確定、処理済み1件を含めて再取得 $rev', () async {
      card('A');
      final y = ('A', 4000, dec(21), 'y');
      mail([m, y], bank: true);
      a.setBankBillMonth(
        a.payments.firstWhere((e) => e.sourceId == 'y'),
        dec(1),
      );
      final n = rev ? 3000 : 4000;
      pay(n);
      cash();
      rename('A', 'C');
      mail([]);
      await reboot();
      check('P6 a', 95000 - n, 95000 - n, []);
      mail([y, m], bank: true);
      await reboot();
      check('P6 b', 95000 - n, 88000, [7000 - n]);
      expect([cal(10), cal(21)], [3000, 4000]);
      undo(n);
      mail([m, y], bank: true);
      check('P6 c', 95000, 88000, [3000, 4000]);
    });
    test('P7 残高未入力、1件スキップ、ATM、改名、再起動 $rev', () async {
      a = await clockApp(() => now);
      card('A');
      card('B');
      buy('A', 3000, nov(5));
      buy('B', 7000, nov(4));
      final n = rev ? 3000 : 7000;
      skip(n);
      cash();
      rename('A', 'C');
      await reboot();
      check('P7', -5000, -15000 + n, [10000 - n]);
    });
    test('P8 デビット本人入力の時刻前後、同額2件、再起動 $rev', () async {
      final d1 = (debit, 3000, dec(1, 8), 'old'),
          d2 = (debit, 3000, dec(1, 13), 'new');
      mail(rev ? [d1, d2] : [d2, d1]);
      buy(debit, 3000, dec(2));
      buy(debit, 3000, dec(2));
      cash();
      rename(debit, '生活');
      mail([]);
      await reboot();
      check('P8 a', 86000, 86000, [], next: 86000);
      mail([d2, d1]);
      await reboot();
      check('P8 b', 86000, 86000, [], next: 86000);
    });
    test('P9 定期のみのカードを外し改名と再登録 $rev', () async {
      card('A');
      a.addSubscription(
        title: '動画',
        amount: 3000,
        payDay: 5,
        method: 'A',
        startMonth: nov(1),
      );
      a.removeCard('A');
      await reboot();
      check('P9 a', 100000, 97000, [3000], next: 94000);
      card('A');
      if (rev) pay(3000);
      rename('A', 'C');
      if (!rev) pay(3000);
      await reboot();
      check('P9 b', 97000, 97000, [], next: 94000);
    });
    test('P10 統合先の締め日と翌月分 $rev', () async {
      card('A');
      card('B');
      a.setCardClosingDay('B', 15);
      buy('A', 3000, nov(25));
      buy('B', 7000, nov(3));
      buy('B', 6000, dec(2));
      if (rev) pay(7000);
      pay(3000);
      rename('A', 'B');
      if (rev) undo(7000);
      await reboot();
      check('P10', 97000, 90000, [7000], next: 84000);
    });
  }
}
