// 💡 ひと月分の請求の通知（請求予定・引落確定）は、買い物ではない（PaymentSource.isPurchase。GPT 第 4 回レビュー B・C）。
//   ⚠️ 引き落とし日に、請求と同じ額の買い物をすると、同じ買い物とみなされて片方が黙って消えていた（公開中の版から）。
//   期待値は手計算。12/1 に残高 100,000。11/5 の 3,000（12/10 に落ちる）と、12/10 の別の 3,000（1/10 の請求。日曜なので 1/12 に落ちる）。
//   12 月末 = 100,000 − 3,000 = 97,000、1 月末 = 97,000 − 3,000 = 94,000
import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/domain/household/keys.dart' show isAmazonSourceId;

import 'support/household_harness.dart';
import 'support/test_app.dart';

void main() {
  late DateTime now;
  late HouseholdHarness a;
  const amazon = 'Amazonマスター';
  final nov5 = DateTime(2026, 11, 5), dec10 = DateTime(2026, 12, 10);

  setUp(() async {
    now = DateTime(2026, 12, 1, 9);
    a = await clockApp(() => now);
    a.updateBalance(100000);
    now = DateTime(2026, 12, 29, 10);
    a.store.debugBumpRevision();
    a.setCardPaymentDay('A', 10);
    a.setCardPaymentDay(amazon, 10);
  });

  void sync(List<(String card, PaymentSource source, String id)> mails) => a.reconcilePayments([
        for (final (card, source, id) in mails)
          (cardName: card, amount: 3000, date: dec10.add(Duration(hours: isAmazonSourceId(id) ? 9 : 0)), source: source, sourceId: id, note: ''),
      ], since: DateTime(2026, 11), mailReceivedAt: {for (final m in mails) m.$3: dec10});
  (int, int) ends() => (a.thisMonthBalance, a.nextMonthBalance);
  int countOf(PaymentSource source) => a.payments.where((p) => p.source == source && !p.infoOnly).length;

  for (final (name, source) in [('引落確定', PaymentSource.bank), ('請求予定', PaymentSource.billing)]) {
    test('B: 同じ日・同じ額の手入力の買い物は、$nameが届いても消えない（先でも後でも。何度取り込んでも）', () {
      for (final first in [true, false]) {
        a.addPayment(cardName: 'A', amount: 3000, date: nov5);
        if (first) sync([('A', source, 'k')]);
        a.addPayment(cardName: 'A', amount: 3000, date: dec10);
        for (var i = 0; i < 2; i++) {
          sync([('A', source, 'k')]);
          expect(countOf(PaymentSource.manual), 2, reason: '$first $i');
        }
        if (source == PaymentSource.bank) expect(ends(), (97000, 94000), reason: '$first');
        sync([]); // 通知がなくなっても、買い物は 2 件のまま（請求の代わりにもしない）
        expect((countOf(PaymentSource.manual), ends()), (2, (97000, 94000)), reason: '$first');
        for (final p in [...a.payments]) {
          a.removePayment(p.id);
        }
        a.emptyTrash();
      }
    });

    test('C: 同じ日・同じ額の Amazon の注文は、$nameが届いても数える。別のカードへの付け替えも断らない', () {
      a.addPayment(cardName: amazon, amount: 3000, date: nov5);
      for (final order in [false, true]) {
        final mails = [(amazon, source, 'k'), (amazon, PaymentSource.usage, 'amazon#1')];
        sync(order ? mails : mails.reversed.toList());
        expect(a.payments.where((p) => p.infoOnly), isEmpty, reason: '$order');
        if (source == PaymentSource.bank) expect(ends(), (97000, 94000), reason: '$order');
      }
      // A に、同じ日・同じ額の請求の通知があっても、付け替えられる
      sync([('A', source, 'ka'), (amazon, PaymentSource.usage, 'amazon#1')]);
      final id = a.payments.firstWhere((p) => p.sourceId == 'amazon#1').id;
      expect(a.moveAmazonPaymentTo(id, 'A'), isTrue);
      expect(a.payments.firstWhere((p) => p.id == id).infoOnly, isFalse);
      sync([('A', source, 'ka'), (amazon, PaymentSource.usage, 'amazon#1')]);
      final p = a.payments.firstWhere((p) => p.sourceId == 'amazon#1');
      expect((p.cardName, p.infoOnly), ('A', false), reason: 'もう一度取り込んでも');
    });

    test('分割: 同じ日・同じ額の手入力の分割があっても、$nameは消えない', () {
      a.addPayment(cardName: 'A', amount: 3000, date: nov5);
      a.addInstallment(name: '本', totalAmount: 3000, count: 3, cardName: 'A', startDate: dec10); // 手数料なし。1 月から 1,000 ずつ
      sync([('A', source, 'k')]);
      a.repairData();
      expect(a.payments.where((p) => p.source == source), hasLength(1));
      if (source == PaymentSource.bank) expect(ends(), (97000, 96000));
    });
  }

  test('カード会社の利用の通知なら、これまでどおり同じ買い物 1 件として数える', () {
    a.addPayment(cardName: 'A', amount: 3000, date: nov5);
    a.addPayment(cardName: 'A', amount: 3000, date: dec10);
    sync([('A', PaymentSource.usage, 'u')]);
    expect((countOf(PaymentSource.manual), countOf(PaymentSource.usage), ends()), (1, 1, (97000, 94000)));
    sync([('A', PaymentSource.usage, 'u'), (amazon, PaymentSource.usage, 'n'), (amazon, PaymentSource.usage, 'amazon#1')]);
    expect(a.payments.singleWhere((p) => p.infoOnly).sourceId, 'amazon#1');
  });
}
