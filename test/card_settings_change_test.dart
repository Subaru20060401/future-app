// 💡 カードの設定（締め日・引落日・支払い方・一覧から外す）と名前を変えても、もう処理した請求は動かないこと（期待値は手計算）。
//   ⚠️ 以前は、請求の中身を毎回いまの設定から決め直していたので、処理した利用が次の請求に入ってもう一度引かれ、2 枚をまとめると
//     処理済みの印が 1 つになって片方だけ取り消せなかった（2026-12-24。GPT 最終レビューの F2・F3・F6・F8）。
//   仕組みは docs/bill-and-debit-design.md §4（lib/domain/household/bill_links.dart）。乱数の版は card_settings_invariant_test.dart
import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/domain/rules/card_type.dart';

import 'support/household_harness.dart';
import 'support/test_app.dart';

void main() {
  late DateTime now;
  late HouseholdHarness a;

  // 2026-12-01 9:00 に残高 10 万円を入力。いまは 12/29
  setUp(() async {
    now = DateTime(2026, 12, 1, 9);
    a = await clockApp(() => now);
    a.updateBalance(100000);
    now = DateTime(2026, 12, 29, 10);
    a.store.debugBumpRevision();
  });

  void use(String card, int amount, DateTime date) => a.addPayment(cardName: card, amount: amount, date: date);

  void mails(List<(String card, int amount, DateTime date, PaymentSource source)> list) => a.reconcilePayments([
        for (final (i, (card, amount, date, source)) in list.indexed)
          (cardName: card, amount: amount, date: date, source: source, sourceId: 'mail-$i', note: ''),
      ]);

  // (いまの残高, 今月末, 来月末, 確認待ち)
  (int, int, int, String) view() => (
        a.effectiveBalance,
        a.thisMonthBalance,
        a.nextMonthBalance,
        [for (final d in [...a.pendingDraws]..sort((x, y) => y.amount - x.amount)) '${d.amount}@${d.date.month}/${d.date.day}'].join(' '),
      );

  void apply(int amount) => expect(a.applyDraw(a.pendingDraws.firstWhere((d) => d.amount == amount).id, amount), isTrue);
  void undo(int amount) => a.undoBalanceEntry(a.balanceHistory.firstWhere((e) => e.amount == amount && !e.recordOnly).id);

  Future<void> restart() async {
    final json = a.exportJson(), was = view();
    a = await fixedApp(now);
    await a.importJson(json);
    expect(view(), was, reason: '別の端末でも同じ');
  }

  group('締め日を変える', () {
    test('処理した請求は動かない。取り消せば同じ額で戻り、もう一度引ける', () async {
      a.setCardPaymentDay('A', 10);
      use('A', 30000, DateTime(2026, 11, 20)); // 12/10 の請求
      use('A', 4000, DateTime(2026, 12, 5)); // 1 月の請求（1/10 日・1/11 成人の日 → 1/12）
      apply(30000);
      expect(view(), (70000, 70000, 66000, ''));

      a.setCardClosingDay('A', 15); // 15 日締めなら、11/20 の利用も 1 月の請求
      expect(view(), (70000, 70000, 66000, ''));
      expect(a.cardPaymentSummaryOnDay(DateTime(2026, 12, 10)).single.amount, 30000);
      expect(a.cardPaymentSummaryOnDay(DateTime(2027, 1, 12)).single.amount, 4000);

      undo(30000);
      expect(view(), (100000, 70000, 66000, '30000@12/10'));
      apply(30000);
      expect(view(), (70000, 70000, 66000, ''));
      await restart();
    });

    test('まだの請求は、新しい設定で計算し直す', () {
      a.setCardPaymentDay('A', 10);
      use('A', 30000, DateTime(2026, 11, 20));
      expect(view(), (100000, 70000, 70000, '30000@12/10'));
      a.setCardClosingDay('A', 15);
      expect(view(), (100000, 100000, 70000, ''));
      a.setCardClosingDay('A', 31);
      expect(view(), (100000, 70000, 70000, '30000@12/10'), reason: '戻せば元どおり');
    });

    test('まだの利用が、処理済みの請求の月に移っても、引かれないまま消えない', () {
      a.setCardPaymentDay('A', 10);
      a.setCardClosingDay('A', 15);
      use('A', 30000, DateTime(2026, 11, 10)); // 12/10
      use('A', 5000, DateTime(2026, 11, 20)); // 1/12
      apply(30000);
      expect(view(), (70000, 70000, 65000, ''));
      a.setCardClosingDay('A', 31); // 11 月の利用は、どちらも 12 月の請求の決まり
      expect(view(), (70000, 70000, 65000, ''));
    });

    test('締め日の間違いを直したときは、引いた額に合う中身にする', () {
      a.setCardPaymentDay('A', 10);
      use('A', 30000, DateTime(2026, 11, 10));
      use('A', 5000, DateTime(2026, 11, 20));
      final due = a.pendingDraws.single;
      expect(due.amount, 35000);
      a.applyDraw(due.id, 30000); // 実際に引かれたのは 30,000（15 日締めだった）
      expect(view(), (70000, 70000, 70000, ''));
      a.setCardClosingDay('A', 15);
      expect(view(), (70000, 70000, 65000, ''), reason: '11/20 の 5,000 は 1 月に引かれる');
    });

    test('分割は、引いた回を動かさず、残りの回を 1 回ずつ続ける', () async {
      a.setCardPaymentDay('A', 10);
      a.addInstallment(name: '椅子', totalAmount: 30000, count: 3, cardName: 'A', startDate: DateTime(2026, 11, 20));
      expect(view(), (100000, 90000, 80000, '10000@12/10'));
      apply(10000);
      a.setCardClosingDay('A', 15);
      expect(view(), (90000, 90000, 80000, ''));
      expect(a.monthAfterNextBalance, 70000);
      expect(a.forecastMonths(count: 5).last.end, 70000, reason: '4 回目は無い');
      await restart();
    });
  });

  group('引落日を変える', () {
    test('処理した請求は動かない。まだの請求は新しい日になる', () {
      a.setCardPaymentDay('A', 10);
      use('A', 30000, DateTime(2026, 11, 12));
      use('A', 4000, DateTime(2026, 12, 5));
      apply(30000);
      a.setCardPaymentDay('A', 27);
      expect(view(), (70000, 70000, 66000, ''));
      expect(a.cardPaymentSummaryOnDay(DateTime(2027, 1, 27)).single.amount, 4000);
      undo(30000);
      expect(view(), (100000, 70000, 66000, '30000@12/10'), reason: '引かれた日のまま');
    });

    test('処理した銀行の確定は、もう一度聞かない', () {
      a.setCardPaymentDay('A', 10);
      mails([('A', 3000, DateTime(2026, 12, 10), PaymentSource.bank)]);
      use('A', 2900, DateTime(2026, 11, 12));
      apply(3000);
      a.setCardPaymentDay('A', 27);
      expect(view(), (97000, 97000, 97000, ''));
      expect(a.unresolvedBankBills, isEmpty);
    });
  });

  test('一覧から外しても、処理した請求は動かず、まだの請求は残る', () async {
    a.setCardPaymentDay('A', 10);
    use('A', 30000, DateTime(2026, 11, 12));
    use('A', 4000, DateTime(2026, 12, 5));
    apply(30000);
    a.removeCard('A');
    expect(view(), (70000, 70000, 66000, ''));
    undo(30000);
    expect(view().$1, 100000);
    expect(a.pendingDraws.single.amount, 30000);
    await restart();
  });

  group('2 枚をまとめる', () {
    void two() {
      a.setCardPaymentDay('A', 10);
      a.setCardPaymentDay('B', 10);
      use('A', 30000, DateTime(2026, 11, 12));
      use('B', 10000, DateTime(2026, 11, 13));
      use('A', 2000, DateTime(2026, 12, 3));
      use('B', 1000, DateTime(2026, 12, 4));
    }

    for (final (from, to) in [('A', 'B'), ('B', 'A')]) {
      test('$from を $to に: 処理の状態は 1 件ずつのまま。どちらから取り消しても、その 1 件だけ戻る', () async {
        two();
        apply(30000);
        apply(10000);
        expect(view(), (60000, 60000, 57000, ''));
        expect(a.renameOrMergeCard(from, to), isNull);
        expect(view(), (60000, 60000, 57000, ''));

        undo(30000);
        expect(view(), (90000, 60000, 57000, '30000@12/10'));
        await restart();
        undo(10000);
        expect(view(), (100000, 60000, 57000, '30000@12/10 10000@12/10'));
        apply(10000);
        expect(view(), (90000, 60000, 57000, '30000@12/10'));
        apply(30000);
        expect(view(), (60000, 60000, 57000, ''));

        // まだの月は、ふつうの 1 件
        expect(a.cardPaymentSummaryOnDay(DateTime(2027, 1, 12)).single, (cardName: to, amount: 3000, isConfirmed: false));
      });
    }

    test('「残高に入っている」と確かめただけの方は、もう一方を取り消しても戻らない', () {
      two();
      apply(30000);
      expect(a.skipDraw(a.pendingDraws.single.id), isTrue); // B の 10,000
      expect(view(), (70000, 70000, 67000, ''));
      a.renameOrMergeCard('B', 'A');
      expect(view(), (70000, 70000, 67000, ''));
      undo(30000);
      expect(view(), (100000, 70000, 67000, '30000@12/10'));
    });

    test('まとめたあとで、2 枚分の確定（30,000 と 10,000・合計 40,000）が届いても、もう一度聞かない', () {
      for (final bank in [
        [30000, 10000],
        [40000],
      ]) {
        a.store.debugMutableState.payments = [];
        a.store.debugMutableState.handledDrawIds.clear();
        a.store.debugMutableState.chargeLinks.clear();
        a.store.debugMutableState.balanceHistory = [];
        a.store.debugBumpRevision();
        now = DateTime(2026, 12, 1, 9);
        a.updateBalance(100000);
        now = DateTime(2026, 12, 29, 10);
        a.store.debugBumpRevision();
        two();
        apply(30000);
        apply(10000);
        a.renameOrMergeCard('A', 'B');
        mails([for (final amount in bank) ('B', amount, DateTime(2026, 12, 10), PaymentSource.bank)]);
        expect(view(), (60000, 60000, 57000, ''), reason: '$bank');
        undo(30000);
        expect((a.effectiveBalance, a.thisMonthBalance, a.pendingDraws.fold(0, (s, d) => s + d.amount)), (90000, 60000, 30000),
            reason: '$bank');
      }
    });

    test('利用のメールをもう一度取り込んでも、行き先は変わらない', () async {
      a.setCardPaymentDay('A', 10);
      a.setCardPaymentDay('B', 10);
      final list = [
        ('A', 30000, DateTime(2026, 11, 12, 14), PaymentSource.usage),
        ('B', 10000, DateTime(2026, 11, 13, 9), PaymentSource.usage),
      ];
      mails(list);
      apply(30000);
      apply(10000);
      a.renameOrMergeCard('A', 'B');
      mails(list);
      expect(view(), (60000, 60000, 60000, ''));
      undo(10000);
      mails(list);
      expect(view(), (70000, 60000, 60000, '10000@12/10'));
      await restart();
    });

    test('片方だけ処理済みの月があれば、先に処理してもらう（どちらの向きでも、何も変えない）', () {
      two();
      apply(30000);
      final was = a.exportJson();
      expect(a.renameOrMergeCard('B', 'A')?.amount, 10000);
      expect(a.renameOrMergeCard('A', 'B')?.amount, 10000);
      expect(a.exportJson().contains('"card:B'), was.contains('"card:B'));
      expect(view(), (70000, 60000, 57000, '10000@12/10'));
    });
  });

  group('三井住友カードと Amazonマスター', () {
    void cards(int confirmed) {
      a.setCardPaymentDay('三井住友カード', 26);
      a.setCardPaymentDay('Amazonマスター', 26);
      use('三井住友カード', 20000, DateTime(2026, 11, 5));
      use('Amazonマスター', 5000, DateTime(2026, 11, 6));
      mails([('三井住友カード', confirmed, DateTime(2026, 12, 28), PaymentSource.bank)]);
      expect(a.pendingDraws.single.amount, confirmed);
      apply(confirmed);
    }

    test('確定の額に入っていた Amazonマスターの分は、支払い方を変えても、もう一度は引かない', () {
      cards(25000);
      a.cardRepository.setCardType('三井住友カード', CardType.credit);
      expect(view(), (75000, 75000, 75000, ''));
      a.cardRepository.setCardType('三井住友カード', CardType.smbc);
      a.cardRepository.setCardType('Amazonマスター', CardType.credit);
      expect(view(), (75000, 75000, 75000, ''));
    });

    test('確定の額に入っていなければ、別の請求として聞く', () {
      cards(20000);
      expect(view(), (80000, 80000, 80000, ''));
      a.cardRepository.setCardType('三井住友カード', CardType.credit);
      expect(view(), (80000, 75000, 75000, '5000@12/28'));
    });

    test('三井住友カードにまとめても、確定に入っていた分は引かない', () {
      cards(25000);
      a.renameOrMergeCard('Amazonマスター', '三井住友カード');
      expect(view(), (75000, 75000, 75000, ''));
      undo(25000);
      expect(view(), (100000, 75000, 75000, '25000@12/28'));
    });
  });

  group('支払い方を変える', () {
    test('引いた請求の利用は、デビットにしても、戻しても、もう一度は引かない', () async {
      a.setCardPaymentDay('生活用', 10);
      use('生活用', 4000, DateTime(2026, 12, 5)); // 1/12 の請求
      use('生活用', 700, DateTime(2027, 1, 13)); // 2/10 の請求
      now = DateTime(2027, 1, 20, 10);
      a.store.debugBumpRevision();
      apply(4000);
      expect(view(), (96000, 96000, 95300, ''));

      expect(a.cardRepository.setCardType('生活用', CardType.debit), isTrue);
      expect(view(), (95300, 95300, 95300, ''), reason: 'まだだった 700 は、使った日に引かれたことになる');
      a.addWithdrawal(date: now, amount: 1000);
      expect(view(), (94300, 94300, 94300, ''));
      await restart();

      expect(a.cardRepository.setCardType('生活用', CardType.credit), isTrue);
      expect(view(), (95000, 95000, 94300, ''), reason: '700 は 2/10 の請求に戻る');
    });

    test('デビットの名前を変えても、デビットのまま（デビットと書いていない名前でも）', () {
      a.setCardPaymentDay('三菱UFJデビット', 10);
      use('三菱UFJデビット', 3000, DateTime(2026, 12, 10));
      expect(view(), (97000, 97000, 97000, ''));
      expect(a.renameOrMergeCard('三菱UFJデビット', '生活用'), isNull);
      expect(a.session.calc.billing.typeOf('生活用'), CardType.debit);
      expect(view(), (97000, 97000, 97000, ''));
      use('生活用', 500, DateTime(2026, 12, 20));
      expect(view(), (96500, 96500, 96500, ''));
    });

    test('クレジットの名前にデビットと入れても、クレジットのまま', () {
      a.setCardPaymentDay('A', 10);
      use('A', 3000, DateTime(2026, 12, 10));
      a.renameOrMergeCard('A', 'デビットではないカード');
      expect(a.session.calc.billing.typeOf('デビットではないカード'), CardType.credit);
      expect(view(), (100000, 100000, 97000, ''));
    });

    test('引かれ方の違う 2 枚はまとめない（何も変えない）', () {
      a.setCardPaymentDay('A', 10);
      use('A', 3000, DateTime(2026, 12, 10));
      use('Bデビット', 1000, DateTime(2026, 12, 11));
      final was = a.payments.map((p) => p.cardName).toList();
      expect(() => a.renameOrMergeCard('Bデビット', 'A'), throwsArgumentError);
      expect(() => a.renameOrMergeCard('A', 'Bデビット'), throwsArgumentError);
      expect(a.payments.map((p) => p.cardName), was);
      expect(a.cardAliases, isEmpty);
      expect(view(), (99000, 99000, 96000, ''));
    });

    test('分割払い・ローンに使っているカードは、デビット・プリペイドにできない', () {
      a.setCardPaymentDay('A', 10);
      a.addInstallment(name: '椅子', totalAmount: 30000, count: 3, cardName: 'A', startDate: DateTime(2026, 12, 20));
      for (final type in [CardType.debit, CardType.prepaid]) {
        expect(a.cardRepository.setCardType('A', type), isFalse);
      }
      expect(a.cardRepository.setCardType('A', CardType.amazon), isTrue);
      expect(a.session.calc.billing.typeOf('A'), CardType.amazon);
    });

    test('プリペイドの利用は、口座の見込みに入らない', () {
      use('コード決済', 3000, DateTime(2026, 12, 10));
      expect(view().$3, 97000);
      a.cardRepository.setCardType('コード決済', CardType.prepaid);
      expect(view(), (100000, 100000, 100000, ''));
    });
  });
}
