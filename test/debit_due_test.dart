// 💡 決まった支払い（定期・ローン・頭金）をデビットで払うとき、支払日に口座から出るものとして見込み・確認待ちに出し、
//   利用の明細（メール）が届いたら、同じ支払いを 2 回数えないこと（期待値は手計算）。
//   ⚠️ 以前は、デビットの定期を翌月のカードの引き落としとして予想に入れたまま、確認待ちでは聞かず（消す方法も無かった）、
//     明細が届くと残高からも引いていた（2026-12-24。GPT 最終レビューの F6・F8 と同じ原因の、類似の箇所）。
import 'package:flutter_test/flutter_test.dart';

import 'support/household_harness.dart';
import 'support/test_app.dart';

void main() {
  const card = '三菱UFJデビット';
  late DateTime now;
  late HouseholdHarness a;

  setUp(() async {
    now = DateTime(2026, 12, 1, 9);
    a = await clockApp(() => now);
    a.updateBalance(100000);
    now = DateTime(2026, 12, 29, 10);
    a.store.debugBumpRevision();
  });

  void mail(List<(int amount, DateTime date)> list) => a.reconcilePayments([
        for (final (i, (amount, date)) in list.indexed)
          (cardName: card, amount: amount, date: date, source: PaymentSource.usage, sourceId: 'mail-$i', note: ''),
      ]);

  // (いまの残高, 今月末, 来月末, 確認待ち)
  (int, int, int, String) view() => (
        a.effectiveBalance,
        a.thisMonthBalance,
        a.nextMonthBalance,
        [for (final d in a.pendingDraws) '${d.amount}@${d.date.month}/${d.date.day}'].join(' '),
      );

  void subscription({String title = '動画', int amount = 980, int payDay = 15}) =>
      a.addSubscription(title: title, amount: amount, payDay: payDay, method: card, startMonth: DateTime(2026, 12));

  group('定期', () {
    test('支払日の月に口座から出る（翌月のカードの引き落としにしない）。処理したあとで明細が届いても、もう一度は引かない', () {
      subscription();
      expect(view(), (100000, 99020, 98040, '980@12/15'));
      a.applyDraw(a.pendingDraws.single.id, 980);
      expect(view(), (99020, 99020, 98040, ''));
      mail([(980, DateTime(2026, 12, 15, 14))]);
      expect(view(), (99020, 99020, 98040, ''));
      a.addWithdrawal(date: now, amount: 1000);
      expect(view(), (98020, 98020, 97040, ''), reason: '残高を動かしても同じ');

      a.undoBalanceEntry(a.balanceHistory.firstWhere((e) => e.amount == 980).id);
      expect(view(), (98020, 98020, 97040, ''), reason: '取り消しても、明細の方で引かれている');
    });

    test('「残高に入っている」と確かめたあとで明細が届いても、引かない', () {
      subscription();
      a.skipDraw(a.pendingDraws.single.id);
      mail([(980, DateTime(2026, 12, 15, 14))]);
      expect(view(), (100000, 100000, 99020, ''));
    });

    test('先に明細が届いていれば、確認待ちで聞かない', () {
      mail([(980, DateTime(2026, 12, 16, 14))]);
      expect(view(), (99020, 99020, 99020, ''));
      subscription();
      expect(view(), (99020, 99020, 98040, ''));
    });

    test('同じ額の定期が 2 つなら、明細 1 件につき 1 つだけ済みにする', () {
      subscription();
      subscription(title: '音楽', payDay: 16);
      expect(view(), (100000, 98040, 96080, '980@12/15 980@12/16'));
      mail([(980, DateTime(2026, 12, 15, 14))]);
      expect(view(), (99020, 98040, 96080, '980@12/16'));
      mail([(980, DateTime(2026, 12, 15, 14)), (980, DateTime(2026, 12, 16, 9))]);
      expect(view(), (98040, 98040, 96080, ''));
    });

    test('額・日が違う明細は、別の買い物として数える', () {
      subscription();
      mail([(981, DateTime(2026, 12, 15, 14)), (980, DateTime(2026, 12, 25, 14))]);
      expect(view(), (98039, 97059, 96079, '980@12/15'));
      a.skipDraw(a.pendingDraws.single.id); // 981 がその支払いだった
      expect(view(), (98039, 98039, 97059, ''));
    });
  });

  test('ローンの返済と頭金も、支払日に口座から出て、明細が届いても 1 回だけ', () {
    a.addLoan(
      name: '自転車', principal: 60000, totalCount: 12, startMonth: DateTime(2026, 11), monthlyOverride: 5000, payDay: 25,
      method: card, downPayment: 8000, downPaymentDate: DateTime(2026, 12, 5), downPaymentMethod: card,
    );
    expect(view(), (100000, 87000, 82000, '8000@12/5 5000@12/25'));
    for (final d in [...a.pendingDraws]) {
      a.applyDraw(d.id, d.amount);
    }
    expect(view(), (87000, 87000, 82000, ''));
    mail([(8000, DateTime(2026, 12, 5, 11)), (5000, DateTime(2026, 12, 25, 3))]);
    expect(view(), (87000, 87000, 82000, ''));
  });
}
