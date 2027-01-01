import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'support/household_harness.dart';
import 'support/test_app.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late DateTime now;
  setUp(() => now = DateTime(2026, 12, 1, 9));
  Future<HouseholdHarness> start({bool balance = true}) async {
    final a = await clockApp(() => now);
    if (balance) a.updateBalance(100000);
    now = DateTime(2026, 12, 29, 10);
    return a;
  }

  Future<HouseholdHarness> restart(HouseholdHarness a) async {
    await a.store.drain();
    SharedPreferences.resetStatic();
    return reloadApp(now);
  }

  Future<HouseholdHarness> cards({bool balance = true}) async {
    final a = await start(balance: balance);
    for (final x in [('A', 30000), ('B', 10000)]) {
      a.setCardPaymentDay(x.$1, 10);
      a.addPayment(cardName: x.$1, amount: x.$2, date: DateTime(2026, 11, 12));
    }
    return a;
  }

  test('1件反映、ATM、改名、再起動', () async {
    final a = await cards();
    expect(a.thisMonthBalance, 60000);
    a.applyDraw(a.pendingDraws.firstWhere((d) => d.amount == 30000).id, 30000);
    a.addWithdrawal(date: now, amount: 5000);
    a.renameOrMergeCard('A', 'C');
    final b = await restart(a);
    expect(
      (b.currentBalance, b.thisMonthBalance, b.pendingDraws.single.amount),
      (65000, 55000, 10000),
    );
  });
  test('残高未入力で片方だけ反映', () async {
    final a = await cards(balance: false);
    expect(a.thisMonthBalance, -40000);
    a.applyDraw(a.pendingDraws.firstWhere((d) => d.amount == 30000).id, 30000);
    final b = await restart(a);
    expect(
      (b.currentBalance, b.thisMonthBalance, b.pendingDraws.single.amount),
      (-30000, -40000, 10000),
    );
  });
  test('2枚の反映後に統合、片方だけ履歴から取り消す', () async {
    final a = await cards();
    for (final d in [...a.pendingDraws]) {
      expect(a.applyDraw(d.id, d.amount), true);
    }
    expect(a.thisMonthBalance, 60000);
    if (a.renameOrMergeCard('A', 'B') != null) {
      final b = await restart(a);
      expect(
        (b.currentBalance, b.thisMonthBalance, b.pendingDraws.length),
        (60000, 60000, 0),
      );
      expect(b.payments.map((p) => p.cardName), unorderedEquals(['A', 'B']));
      return;
    }
    expect(a.thisMonthBalance, 60000);
    a.undoBalanceEntry(
      a.balanceHistory.firstWhere((e) => e.amount == 30000).id,
    );
    final b = await restart(a);
    expect(
      (
        b.currentBalance,
        b.thisMonthBalance,
        b.pendingDraws.map((d) => d.amount).join(','),
      ),
      (90000, 60000, '30000'),
    );
  });
  test('デビットの同額同時刻の別明細をATMで1件にまとめない', () async {
    final a = await start();
    for (var i = 0; i < 2; i++) {
      a.addPayment(
        cardName: '三菱UFJデビット',
        amount: 3000,
        date: DateTime(2026, 12, 10),
      );
    }
    expect(a.effectiveBalance, 94000);
    a.addWithdrawal(date: now, amount: 5000);
    final b = await restart(a);
    expect((b.currentBalance, b.thisMonthBalance), (89000, 89000));
  });
  test('デビット利用を残高に反映後、名前を変更しても再請求しない', () async {
    final a = await start();
    a.setCardPaymentDay('三菱UFJデビット', 10);
    a.addPayment(
      cardName: '三菱UFJデビット',
      amount: 3000,
      date: DateTime(2026, 12, 10),
    );
    a.addWithdrawal(date: now, amount: 5000);
    expect(a.nextMonthBalance, 92000);
    a.renameOrMergeCard('三菱UFJデビット', '生活用');
    final b = await restart(a);
    expect((b.currentBalance, b.nextMonthBalance), (92000, 92000));
  });
  test('定期だけのカードを設定から外したとき確認待ちが残る', () async {
    final a = await start();
    a.setCardPaymentDay('A', 10);
    a.addSubscription(
      title: '動画',
      amount: 2000,
      payDay: 4,
      method: 'A',
      startMonth: DateTime(2026, 11),
    );
    expect(a.pendingDraws.single.amount, 2000);
    a.removeCard('A');
    final b = await restart(a);
    expect(
      (b.thisMonthBalance, b.pendingDraws.map((d) => d.amount).join(',')),
      (98000, '2000'),
    );
  });
  test('ATM後に同じデビットのメールで手入力が置換されても再控除しない', () async {
    final a = await start();
    const card = '三菱UFJデビット';
    a.addPayment(cardName: card, amount: 3000, date: DateTime(2026, 12, 10));
    a.addWithdrawal(date: now, amount: 5000);
    expect(a.effectiveBalance, 92000);
    a.reconcilePayments([
      (
        cardName: card,
        amount: 3000,
        date: DateTime(2026, 12, 10, 14),
        source: PaymentSource.usage,
        sourceId: 'test1',
        note: '',
      ),
    ]);
    final b = await restart(a);
    expect(b.payments.length, 1);
    expect((b.effectiveBalance, b.thisMonthBalance), (92000, 92000));
  });
  test('入力前の同日デビットが後から届いても再控除しない', () async {
    final a = await start();
    a.reconcilePayments([
      (
        cardName: '三菱UFJデビット',
        amount: 3000,
        date: DateTime(2026, 12, 1, 8),
        source: PaymentSource.usage,
        sourceId: 'test2',
        note: '',
      ),
    ]);
    final b = await restart(a);
    expect(b.balanceEnteredAt, DateTime(2026, 12, 1, 9));
    expect(b.effectiveBalance, 100000);
  });
  test('同じ請求月に異なる日の確定2通。カレンダーもその日の金額だけ出す', () async {
    final a = await start();
    final d1 = DateTime(2026, 12, 10), d2 = DateTime(2026, 12, 15);
    a.setCardPaymentDay('A', 10);
    a.reconcilePayments([
      for (final e in [(d1, 3000, 'a'), (d2, 5000, 'b')])
        (
          cardName: 'A',
          amount: e.$2,
          date: e.$1,
          source: PaymentSource.bank,
          sourceId: e.$3,
          note: '',
        ),
    ]);
    a.setBankBillMonth(
      a.payments.singleWhere((p) => p.amount == 5000),
      DateTime(2026, 12),
    );
    final b = await restart(a);
    expect(b.thisMonthBalance, 92000);
    expect(b.pendingDraws.map((d) => d.amount), unorderedEquals([3000, 5000]));
    expect(
      [
        for (final date in [d1, d2])
          b.cardPaymentSummaryOnDay(date).single.amount,
      ],
      [3000, 5000],
    );
  });
  test('同じ請求月の確定2通の片方を処理、改名、再起動', () async {
    final a = await start();
    a.setCardPaymentDay('A', 10);
    a.reconcilePayments([
      for (final e in [(10, 3000, 'a'), (15, 5000, 'b')])
        (
          cardName: 'A',
          amount: e.$2,
          date: DateTime(2026, 12, e.$1),
          source: PaymentSource.bank,
          sourceId: e.$3,
          note: '',
        ),
    ]);
    a.setBankBillMonth(
      a.payments.singleWhere((p) => p.amount == 5000),
      DateTime(2026, 12),
    );
    a.applyDraw(a.pendingDraws.firstWhere((d) => d.amount == 3000).id, 3000);
    a.renameOrMergeCard('A', 'C');
    final b = await restart(a);
    expect(
      (b.currentBalance, b.thisMonthBalance, b.pendingDraws.single.amount),
      (97000, 92000, 5000),
    );
  });
  test('残高入力後で同日のデビットは後から届いても引く', () async {
    final a = await start();
    a.reconcilePayments([
      (
        cardName: '三菱UFJデビット',
        amount: 3000,
        date: DateTime(2026, 12, 1, 10),
        source: PaymentSource.usage,
        sourceId: 'test3',
        note: '',
      ),
    ]);
    final b = await restart(a);
    expect(b.effectiveBalance, 97000);
  });
  test('反映済みの利用が統合先の締め日で翌月に移っても二重請求しない', () async {
    final a = await start();
    a.setCardPaymentDay('A', 10);
    a.setCardPaymentDay('B', 10);
    a.setCardClosingDay('B', 15);
    a.addPayment(cardName: 'A', amount: 30000, date: DateTime(2026, 11, 20));
    expect(a.pendingDraws.single.amount, 30000);
    expect(a.applyDraw(a.pendingDraws.single.id, 30000), isTrue);
    expect((a.currentBalance, a.nextMonthBalance), (70000, 70000));
    a.renameOrMergeCard('A', 'B');
    final b = await restart(a);
    expect((b.currentBalance, b.nextMonthBalance), (70000, 70000));
  });
  test('異なる日の銀行確定が2通なら間の入金より先に1通目を引く', () async {
    final a = await clockApp(() => now);
    a.updateBalance(100000);
    now = DateTime(2026, 12, 2);
    a.setCardPaymentDay('A', 10);
    a.reconcilePayments([
      for (final e in [(10, 3000, 'a'), (15, 5000, 'b')])
        (
          cardName: 'A',
          amount: e.$2,
          date: DateTime(2026, 12, e.$1),
          source: PaymentSource.bank,
          sourceId: e.$3,
          note: '',
        ),
    ]);
    a.setBankBillMonth(
      a.payments.singleWhere((p) => p.amount == 5000),
      DateTime(2026, 12),
    );
    a.addPlannedIncome(
      title: '入金',
      amount: 10000,
      date: DateTime(2026, 12, 11),
    );
    final b = await restart(a);
    expect(
      (b.thisMonthBalance, b.freeToSpendAhead().low.balance),
      (102000, 97000),
    );
  });
}
