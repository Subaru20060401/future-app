// 💡 カード名を変える・まとめると、処理済みの印も一緒に移る（最終レビュー 3 番。2026-12-24）。
//   印は「カード名 × 請求の月」で覚えている。張り替えていなかったので、引いた請求が新しい名前でもう一度確認待ちに出て、
//   押すと二重に引いていた。「確認した」（残高に入っている）ものは、予想でももう一度引いていた。
import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/domain/pending/draw_ids.dart';
import 'package:my_counter_app/ui/core/unsettled_bill_text.dart';

import 'support/household_harness.dart';
import 'support/test_app.dart';

String _pending(HouseholdHarness a) =>
    a.pendingDraws.map((d) => '${d.label} ${d.amount} ${d.date.month}/${d.date.day}').join('、');
(int, int, String) _now(HouseholdHarness a) => (a.currentBalance, a.thisMonthBalance, _pending(a));

void main() {
  late DateTime now;
  setUp(() => now = DateTime(2026, 12, 9, 10));

  // A（毎月 10 日）の 11/15 の利用 30,000。残高 100,000 は 12/9 に入力 → 12/10 に 70,000
  Future<HouseholdHarness> start() async {
    final a = await clockApp(() => now);
    a.cardPaymentDays['A'] = 10;
    a.payments.add(usage('A', 30000, DateTime(2026, 11, 15), id: 'a1'));
    a.balanceRepository.updateBalance(100000);
    now = DateTime(2026, 12, 24, 10);
    a.store.debugBumpRevision();
    expect(_now(a), (100000, 70000, 'A（予定） 30000 12/10'));
    return a;
  }

  test('引いたあとに名前を変えても、もう一度出ない。取り消すと、新しい名前で確認待ちに戻る', () async {
    final a = await start();
    a.applyDraw(a.pendingDraws.single.id, 30000);
    expect(a.renameOrMergeCard('A', 'B'), isNull);
    expect(_now(a), (70000, 70000, ''));

    a.undoBalanceEntry(a.balanceHistory.first.id);
    expect((a.currentBalance, _pending(a)), (100000, 'B（予定） 30000 12/10'));
    a.applyDraw(a.pendingDraws.single.id, 30000);
    expect(_now(a), (70000, 70000, ''));
  });

  test('「確認した」（残高に入っている）あとに名前を変えても、もう一度引かない', () async {
    final a = await start();
    a.skipDraw(a.pendingDraws.single.id);
    expect(_now(a), (100000, 100000, ''));
    a.renameOrMergeCard('A', 'B');
    expect(_now(a), (100000, 100000, ''));
  });

  group('2 枚を 1 枚にまとめる', () {
    // B（毎月 [day] 日）の 11/20 の利用 10,000
    Future<HouseholdHarness> two({int day = 10}) async {
      final a = await start();
      a.cardPaymentDays['B'] = day;
      a.payments.add(usage('B', 10000, DateTime(2026, 11, 20), id: 'b1'));
      a.store.debugBumpRevision();
      return a;
    }

    void applyOf(HouseholdHarness a, String card) =>
        a.applyDraw(a.pendingDraws.singleWhere((d) => d.label.startsWith(card)).id, card == 'A' ? 30000 : 10000);

    test('どちらも処理していない: 1 つの請求になる', () async {
      final a = await two();
      expect(a.renameOrMergeCard('A', 'B'), isNull);
      expect(_now(a), (100000, 60000, 'B（予定） 40000 12/10'));
    });

    test('どちらも処理した: もう出ない', () async {
      final a = await two();
      applyOf(a, 'A');
      applyOf(a, 'B');
      expect(a.renameOrMergeCard('A', 'B'), isNull);
      expect(_now(a), (60000, 60000, ''));
    });

    // ⚠️ 印は 1 つしか持てない。まとめると、処理していない 10,000 円（30,000 円）まで処理済みになって消えるか、
    //   引いた分がもう一度出る。何も変えずに、先に処理してもらう
    for (final (done, left, amount) in [('A', 'B', 10000), ('B', 'A', 30000)]) {
      test('$done だけ処理した: まとめずに理由を返す。$left を処理すればまとめられる', () async {
        final a = await two();
        applyOf(a, done);
        final before = _now(a);
        final revision = a.store.revision;
        final bill = a.renameOrMergeCard('A', 'B');
        expect(bill, (card: left, handled: done, date: DateTime(2026, 12, 10), amount: amount, waiting: true));
        expect(unsettledBillText(bill!), contains('「$left」の 12/10 の引き落とし（¥${amount ~/ 1000},000）'));
        expect((_now(a), a.store.revision), (before, revision));
        expect(a.cardAliases, isEmpty);
        applyOf(a, left);
        expect(a.renameOrMergeCard('A', 'B'), isNull);
        expect(_now(a), (60000, 60000, ''));
      });
    }

    test('まとめ先の同じ月の請求が、まだ引き落とし日前: 予想から消さないよう、まとめない', () async {
      final a = await two(day: 28); // B は 12/28（月）
      applyOf(a, 'A');
      expect(_now(a), (70000, 60000, ''));
      expect(a.renameOrMergeCard('A', 'B'), (card: 'B', handled: 'A', date: DateTime(2026, 12, 28), amount: 10000, waiting: false));
      expect(_now(a), (70000, 60000, ''));
    });

    test('銀行の表記でもう来ている確定は、見込みの方で処理済みなら、まとめたあとは出ない（確定が正本）', () async {
      final a = await start();
      a.applyDraw(a.pendingDraws.single.id, 30000);
      a.payments.add(bank('エーカード', 30000, DateTime(2026, 12, 10)));
      a.store.debugBumpRevision();
      expect(_pending(a), 'エーカード 30000 12/10');
      expect(a.renameOrMergeCard('エーカード', 'A'), isNull);
      expect(_now(a), (70000, 70000, ''));
    });
  });

  test('メールの ID が無い古い銀行確定: 選んだ請求の月・処理済みの印も移る', () async {
    final a = await fixedApp(DateTime(2026, 12, 24, 10));
    a.cardPaymentDays['A'] = 10;
    a.balanceRepository.updateBalance(100000);
    a.payments.add(Payment(id: 'x', cardName: 'A', amount: 5000, paymentDate: DateTime(2026, 12, 21), source: PaymentSource.bank)); // 引落日の 10 日とずれていて、何月の請求か決められない
    a.store.debugBumpRevision();
    a.setBankBillMonth(a.payments.single, DateTime(2027));
    a.applyDraw(a.pendingDraws.single.id, 5000);
    expect((a.currentBalance, _pending(a)), (95000, ''));
    a.renameOrMergeCard('A', 'B');
    expect((a.currentBalance, _pending(a)), (95000, ''));
    expect(a.billMonthOf(a.payments.single).month, DateTime(2027));
  });

  test('デビット: 残高に入っている利用は、名前を変えても、もう一度引かない', () async {
    final a = await clockApp(() => now);
    a.balanceRepository.updateBalance(100000);
    now = DateTime(2026, 12, 20, 10);
    a.payments.add(usage('Aデビット', 3000, DateTime(2026, 12, 20, 9)));
    a.store.debugBumpRevision();
    a.addDeposit(1); // 反映の前に、それまでのデビット 3,000 を残高から引く
    expect((a.currentBalance, a.effectiveBalance), (97001, 97001));
    a.renameOrMergeCard('Aデビット', 'Bデビット');
    now = DateTime(2026, 12, 20, 8); // 残高の時刻より後の利用として見ても
    a.balanceUpdatedAt = DateTime(2026, 12, 20, 8);
    expect(a.effectiveBalance, 97001);
  });

  test('ゴミ箱の明細も新しい名前になる: 名前を変えたあとに戻しても、次の取り込みで消えない', () async {
    final a = await fixedApp(DateTime(2026, 12, 24, 10));
    a.cardPaymentDays['A'] = 10;
    final mail = [
      (cardName: 'A', amount: 3000, date: DateTime(2026, 12, 3, 12), source: PaymentSource.usage, sourceId: 'm1#0', note: ''),
    ];
    a.reconcilePayments(mail);
    a.removePayment(a.payments.single.id);
    a.renameOrMergeCard('A', 'B');
    a.restorePayment(a.trashedPayments.single.id);
    expect(a.payments.single.cardName, 'B');
    a.reconcilePayments(mail);
    expect([for (final p in a.payments) (p.cardName, p.amount)], [('B', 3000)]);
  });

  test('請求の ID の付け替え: そのカードの請求だけ', () {
    expect(renameCardInDrawId('card:A:2026-12', 'A', 'B'), 'card:B:2026-12');
    expect(renameCardInDrawId('bank:A|3000|2026-12-10|bank', 'A', 'B'), 'bank:B|3000|2026-12-10|bank');
    for (final other in ['card:AB:2026-12', 'card:A:B:2026-12', 'bank:A', 'sub:A:2026-12', 'card:A:2026-13']) {
      expect(renameCardInDrawId(other, 'A', 'B'), other);
    }
    expect(renameCardInDrawId('card:A:B:2026-12', 'A:B', 'C'), 'card:C:2026-12'); // 名前に : が入っていても
  });
}
