// 💡 残高を一度も入力しないまま、引き落とし・ATM・入金を処理したとき（期待値は手計算。docs/bill-and-debit-design.md §6）。
//   ⚠️ 以前は、1 件処理すると「処理した日に残高を書いた」ことになり、残りの支払いが見込みから黙って消えた（2026-12-24。F4）。
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'support/household_harness.dart';
import 'support/old_app.dart';
import 'support/test_app.dart';

void main() {
  late DateTime now;
  late HouseholdHarness a;

  setUp(() async {
    now = DateTime(2026, 12, 29, 10);
    a = await clockApp(() => now);
    for (final (card, amount) in [('A', 30000), ('B', 10000)]) {
      a.setCardPaymentDay(card, 10);
      a.addPayment(cardName: card, amount: amount, date: DateTime(2026, 11, 12));
    }
  });

  // (いまの残高, 今月末, 確認待ち)
  (int, int, String) view() =>
      (a.effectiveBalance, a.thisMonthBalance, ([for (final d in a.pendingDraws) d.amount]..sort()).join(' '));

  test('引く・取り消す・ATM・入金のどれをしても、残りの支払いは見込みに残る', () {
    expect(view(), (0, -40000, '10000 30000'));
    a.applyDraw(a.pendingDraws.firstWhere((d) => d.amount == 30000).id, 30000);
    expect(view(), (-30000, -40000, '10000'));
    a.addWithdrawal(date: now, amount: 5000);
    expect(view(), (-35000, -45000, '10000'));
    a.addDeposit(50000);
    expect(view(), (15000, 5000, '10000'));
    a.undoBalanceEntry(a.balanceHistory.firstWhere((e) => e.amount == 30000).id);
    expect(view(), (45000, 5000, '10000 30000'));
    expect(a.balanceEnteredAt, isNull);
  });

  test('動かしただけでは「入力した日」を見せない。日が進んでも同じ', () {
    a.addDeposit(50000);
    expect(a.session.calc.balanceWrittenAt, isNull);
    expect(view(), (50000, 10000, '10000 30000'));
    for (final later in [DateTime(2027, 1, 5, 10), DateTime(2027, 2, 1, 10), DateTime(2027, 5, 1, 10)]) {
      now = later;
      a.store.debugBumpRevision();
      expect(view(), (50000, 10000, '10000 30000'), reason: '$later');
    }
  });

  test('残高を入力すると、その日までの支払いは入っていることになる', () {
    a.addDeposit(50000);
    a.updateBalance(80000);
    expect(a.store.state.balanceStartedAt, isNull);
    expect(view().$2, 80000);
    expect(a.pendingDraws, hasLength(2), reason: '入っているかは、確認待ちで確かめる');
  });

  test('デビットは、残高を動かし始めたあとの分だけ引く（前の利用で、動かしただけで減らない）', () {
    const card = '三菱UFJデビット';
    a.addPayment(cardName: card, amount: 700, date: DateTime(2026, 12, 20));
    expect(view().$1, 0);
    a.addDeposit(50000);
    expect(view().$1, 50000);
    a.reconcilePayments([
      (cardName: card, amount: 900, date: DateTime(2026, 12, 29, 9), source: PaymentSource.usage, sourceId: 'm1', note: ''),
      (cardName: card, amount: 400, date: DateTime(2026, 12, 29, 11), source: PaymentSource.usage, sourceId: 'm2', note: ''),
    ]);
    expect(view().$1, 49600);
  });

  test('別の端末・再起動でも同じ', () async {
    a.applyDraw(a.pendingDraws.firstWhere((d) => d.amount == 30000).id, 30000);
    final b = await fixedApp(now);
    await b.importJson(a.exportJson());
    expect((b.effectiveBalance, b.thisMonthBalance, b.pendingDraws.single.amount), (-30000, -40000, 10000));
    expect(b.session.calc.balanceWrittenAt, isNull);
  });

  test('入力した時刻の記録が無い以前のデータは、残高が最後に動いた日から数える（今までどおり）', () async {
    final old = toVersion1(jsonDecode(a.exportJson()) as Map<String, dynamic>)
      ..['balanceEnteredAt'] = null
      ..['currentBalance'] = 60000
      ..['balanceUpdatedAt'] = DateTime(2026, 12, 15).toIso8601String();
    final b = await fixedApp(now);
    await b.importJson(jsonEncode(old));
    expect(b.thisMonthBalance, 60000, reason: '12/10 の 2 件は、12/15 に書いた残高に入っている');
    b.addDeposit(1000);
    expect(b.thisMonthBalance, 61000);
    expect(b.store.state.balanceStartedAt, isNull);
  });
}
