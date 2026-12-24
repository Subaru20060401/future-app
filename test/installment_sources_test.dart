// 💡 分割払い 1 件は、買い物 1 つ（最終レビュー 1 番。2026-12-24）。
//   カード・金額・利用日が同じ明細を「分割へ移したものの残り」とみなして全部外していたので、同じ日に同じ額の買い物が
//   2 つあると、片方を分割にしただけで、もう片方まで開き直し・メールの取り込みで消えていた（30,000 円の支出が消える）。
//   一方で、分割へ移した買い物の明細・同じ買い物の Amazon のメールは、これまでどおり復活させない（二重に数える）。
import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/domain/gmail/reconcile.dart';

import 'support/household_harness.dart';
import 'support/test_app.dart';

final _now = DateTime(2026, 12, 24, 10);

MailPayment _mail(String sourceId, {int hour = 12, String card = 'A', int amount = 30000}) =>
    (cardName: card, amount: amount, date: DateTime(2026, 12, 15, hour), source: PaymentSource.usage, sourceId: sourceId, note: '');

/// 分割の件数・明細のメール
String _rows(HouseholdHarness a) => '分割 ${a.installments.length}・明細 ${[for (final p in a.payments) p.sourceId]}';

String _idOf(HouseholdHarness a, String sourceId) => a.payments.singleWhere((p) => p.sourceId == sourceId).id;

void main() {
  Future<HouseholdHarness> start(List<MailPayment> mails) async {
    final a = await fixedApp(_now);
    a.cardPaymentDays['A'] = 10;
    a.reconcilePayments(mails);
    return a;
  }

  // 12/15 の 12 時と 18 時に、同じカードで 30,000 円の買い物を 1 回ずつ
  final two = [_mail('m1#0'), _mail('m2#0', hour: 18)];

  test('同じ日・同じ額の 2 件を両方分割にすると、分割も 2 件', () async {
    final a = await start(two);
    a.convertPaymentToInstallment(_idOf(a, 'm1#0'), 3);
    a.convertPaymentToInstallment(_idOf(a, 'm2#0'), 3);
    expect(_rows(a), '分割 2・明細 []');
    a.reconcilePayments(two); // 同じメールをもう一度取り込んでも、復活しない
    expect(_rows(a), '分割 2・明細 []');
  });

  test('片方だけ分割にすると、もう片方は残る（開き直し・取り込み・バックアップの復元のあとも）', () async {
    final a = await start(two);
    a.convertPaymentToInstallment(_idOf(a, 'm1#0'), 3);
    expect(_rows(a), '分割 1・明細 [m2#0]');
    await a.store.drain();

    final b = await reloadApp(_now);
    expect(_rows(b), '分割 1・明細 [m2#0]');
    final before = b.store.revision;
    b.reconcilePayments(two.reversed.toList()); // 並びが変わっても同じ
    expect((_rows(b), b.store.revision), ('分割 1・明細 [m2#0]', before)); // 何も変わっていない（同期の対象にもならない）

    final c = await fixedApp(_now);
    await c.importJson(b.exportJson());
    expect(_rows(c), '分割 1・明細 [m2#0]');
  });

  test('以前の版で分割にしたもの（もとの明細の記録が無い）: 分割にした方だけが外れ、別の買い物は残る', () async {
    final a = await start(const []);
    a.installments.add(Installment(
        id: 'old', name: 'A (2026-12-15)', cardName: 'A', totalAmount: 30000,
        installmentCount: 3, remainingMonths: 3, monthlyAmount: 10000, startDate: DateTime(2026, 12, 15, 12)));
    a.convertedSourceIds.add('m1#0'); // 以前の版も、どのメールを移したかは覚えている
    a.reconcilePayments(two.reversed.toList());
    expect(_rows(a), '分割 1・明細 [m2#0]');
    a.reconcilePayments(two);
    expect(_rows(a), '分割 1・明細 [m2#0]');
  });

  test('手で足した分割: あとから届いた通知 1 件は同じ買い物とみなし、2 件目は別の買い物として残す', () async {
    final a = await start(const []);
    a.addInstallment(name: '冷蔵庫', totalAmount: 30000, count: 3, cardName: 'A', startDate: DateTime(2026, 12, 15));
    a.reconcilePayments([_mail('m1#0')]);
    expect(_rows(a), '分割 1・明細 []');
    a.reconcilePayments(two); // 次の確認で 2 件目が届いた
    expect(_rows(a), '分割 1・明細 [m2#0]');
    a.repairData();
    expect(_rows(a), '分割 1・明細 [m2#0]'); // 何度直しても同じ
  });

  test('同じ買い物の、カードの通知と Amazon の注文メールは 2 つで 1 つ（どちらを分割にしても、もう片方は残らない）', () async {
    final both = [_mail('m1#0', card: kAmazonDefaultCard), _mail('amazon#1', hour: 9, card: kAmazonDefaultCard)];
    for (final converted in ['m1#0', 'amazon#1']) {
      final a = await start([both.firstWhere((m) => m.sourceId == converted)]);
      a.convertPaymentToInstallment(_idOf(a, converted), 3);
      a.reconcilePayments(both);
      expect(_rows(a), '分割 1・明細 []', reason: converted);
    }
  });

  test('分割を消すと、手で足した分割のもとの明細は、次の取り込みで支出に戻る（分割へ変えた明細は戻らない）', () async {
    final a = await start([_mail('m1#0')]);
    a.addInstallment(name: '冷蔵庫', totalAmount: 30000, count: 3, cardName: 'A', startDate: DateTime(2026, 12, 15));
    a.repairData();
    expect(_rows(a), '分割 1・明細 []');
    a.removeInstallment(a.installments.single.id);
    a.reconcilePayments([_mail('m1#0')]);
    expect(_rows(a), '分割 0・明細 [m1#0]');

    a.convertPaymentToInstallment(_idOf(a, 'm1#0'), 3);
    a.removeInstallment(a.installments.single.id);
    a.reconcilePayments([_mail('m1#0')]);
    expect(_rows(a), '分割 0・明細 []');
  });
}
