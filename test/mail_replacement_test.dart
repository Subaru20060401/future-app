// 💡 手で足した利用と、同じ買い物のメールの置き換えは 1 通につき 1 件（期待値は手計算。docs/bill-and-debit-design.md §3）。
//   ⚠️ 以前は、同じカード・日・額の手入力を、更新のたびに全部消していた（2026-12-24。GPT 最終レビューの F1 の類似の箇所）。
import 'package:flutter_test/flutter_test.dart';

import 'support/household_harness.dart';
import 'support/test_app.dart';

void main() {
  late DateTime now;
  late HouseholdHarness a;
  final day = DateTime(2026, 12, 10);

  setUp(() async {
    now = DateTime(2026, 12, 1, 9);
    a = await clockApp(() => now);
    a.updateBalance(100000);
    now = DateTime(2026, 12, 29, 10);
    a.store.debugBumpRevision();
  });

  void sync(List<({String card, int amount, DateTime date, String id})> list) => a.reconcilePayments([
        for (final m in list)
          (cardName: m.card, amount: m.amount, date: m.date, source: PaymentSource.usage, sourceId: m.id, note: ''),
      ]);

  ({String card, int amount, DateTime date, String id}) mail(String id, {String card = 'A', int amount = 3000, int hour = 14}) =>
      (card: card, amount: amount, date: DateTime(day.year, day.month, day.day, hour), id: id);

  int manual() => a.payments.where((p) => p.source == PaymentSource.manual).length;

  test('同じ日・同じ額の手入力が 2 件のとき、メール 1 通で消えるのは 1 件だけ', () {
    a.addPayment(cardName: 'A', amount: 3000, date: day);
    a.addPayment(cardName: 'A', amount: 3000, date: day);
    sync([mail('m1')]);
    expect((manual(), a.payments.length), (1, 2));
    sync([mail('m1')]);
    expect((manual(), a.payments.length), (1, 2), reason: 'もう一度取り込んでも同じ');
    sync([mail('m1'), mail('m2', hour: 18)]);
    expect((manual(), a.payments.length), (0, 2));
  });

  test('もう取り込んであるメールは、あとから足した手入力を消さない', () {
    sync([mail('m1')]);
    a.addPayment(cardName: 'A', amount: 3000, date: day);
    sync([mail('m1')]);
    expect((manual(), a.payments.length), (1, 2));
  });

  test('Amazon の注文メールとカード会社の通知は、同じ買い物 1 件として数える', () {
    a.addPayment(cardName: 'Amazonマスター', amount: 3000, date: day);
    a.addPayment(cardName: 'Amazonマスター', amount: 3000, date: day);
    sync([mail('amazon#order1', card: 'Amazonマスター', hour: 9), mail('card1', card: 'Amazonマスター', hour: 10)]);
    expect(manual(), 1);
    expect(a.payments.where((p) => !p.infoOnly).fold(0, (s, p) => s + p.amount), 6000, reason: '注文メールは記録のみ');
  });

  test('処理済みの請求に入っていた手入力がメールに替わっても、次の請求でもう一度引かない', () {
    a.setCardPaymentDay('A', 10);
    a.addPayment(cardName: 'A', amount: 3000, date: DateTime(2026, 11, 20));
    a.applyDraw(a.pendingDraws.single.id, 3000);
    a.setCardClosingDay('A', 15); // いまの設定なら 1 月の請求
    expect((a.effectiveBalance, a.nextMonthBalance), (97000, 97000));
    sync([(card: 'A', amount: 3000, date: DateTime(2026, 11, 20, 14), id: 'm1')]);
    expect(manual(), 0);
    expect((a.effectiveBalance, a.nextMonthBalance, a.pendingDraws.length), (97000, 97000, 0));
    a.undoBalanceEntry(a.balanceHistory.single.id);
    expect((a.effectiveBalance, a.nextMonthBalance, a.pendingDraws.single.amount), (100000, 97000, 3000));
  });

  test('ATM のあとで、同じ内容のデビット 2 件のうち 1 件だけメールに替わっても、残高は同じ', () {
    const card = '三菱UFJデビット';
    a.addPayment(cardName: card, amount: 3000, date: day);
    a.addPayment(cardName: card, amount: 3000, date: day);
    a.addWithdrawal(date: now, amount: 5000);
    expect(a.effectiveBalance, 89000);
    sync([mail('m1', card: card)]);
    expect((manual(), a.effectiveBalance, a.thisMonthBalance), (1, 89000, 89000));
    a.removePayment(a.payments.firstWhere((p) => p.source == PaymentSource.manual).id);
    expect(a.effectiveBalance, 92000, reason: '間違えて足した方を消せば、その分が戻る');
    a.restorePayment(a.trashedPayments.single.id);
    expect(a.effectiveBalance, 89000);
  });
}
