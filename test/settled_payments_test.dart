// 💡 もう済んだ支払いは、設定・支払い方・紐づけをあとから変えても、もう一度引かれず、まだの支払いは消えないこと（期待値は手計算）。
//   2026-12-24、GPT 最終レビュー（F1〜F9）の修正のあとの独立レビューで見つかった 8 件と、同じ原因の類似の箇所。
//   共通の原因: 「済んだ」を、済ませたときの記録ではなく、いまの設定から毎回推定し直していた。
import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/domain/rules/card_type.dart';

import 'support/household_harness.dart';
import 'support/test_app.dart';

typedef _Mail = (String card, int amount, DateTime date, PaymentSource source);

void main() {
  const debit = '三菱UFJデビット';
  late DateTime now;
  late HouseholdHarness a;

  void at(DateTime d) {
    now = d;
    a.store.debugBumpRevision();
  }

  // 12/1 に 100,000 を入力して、12/29 に開く
  setUp(() async {
    now = DateTime(2026, 12, 1, 9);
    a = await clockApp(() => now);
    a.updateBalance(100000);
    at(DateTime(2026, 12, 29, 10));
  });

  void mails(List<_Mail> list) => a.reconcilePayments([
        for (final (card, amount, date, source) in list)
          (cardName: card, amount: amount, date: date, source: source, sourceId: '$card$amount${date.month}${date.day}${source.name}', note: ''),
      ]);
  void debitMail(int amount, DateTime date) => mails([(debit, amount, date, PaymentSource.usage)]);
  void draw(String label, [int? actual]) {
    final d = a.pendingDraws.singleWhere((d) => d.label.startsWith(label));
    expect(a.applyDraw(d.id, actual ?? d.amount), isTrue);
  }

  // いまの残高・今月末・来月末・再来月末・確認待ち
  String view() => '${a.effectiveBalance} ${[for (final m in a.forecastMonths(count: 3)) m.end]} '
      '${[for (final d in a.pendingDraws) '${d.label}${d.amount}@${d.date.month}/${d.date.day}'].join(' ')}';

  void video({String method = debit}) =>
      a.addSubscription(title: '動画', amount: 980, payDay: 15, method: method, startMonth: DateTime(2026, 12));

  group('デビットで払う支払いを処理したあと、口座から出たのは 1 回だけ', () {
    // 12/15 の 980 を引く → 100,000 − 980 = 99,020。来月から毎月 980
    const once = '99020 [99020, 98040, 97060] ', cancelled = '99020 [99020, 99020, 99020] ';

    for (final mailFirst in [true, false]) {
      final when = mailFirst ? '明細が届いてから' : '明細が届く前に';
      void change(void Function() op, String expected) {
        video();
        draw('動画');
        if (mailFirst) debitMail(980, DateTime(2026, 12, 15, 14));
        expect(view(), once);
        op();
        expect(view(), expected);
        debitMail(980, DateTime(2026, 12, 15, 14));
        expect(view(), expected, reason: '明細を取り込んだあと');
      }

      test('$when、定期を消す', () => change(() => a.removeSubscription(a.subscriptions.single.id), cancelled));
      test('$when、支払い方法を口座振替にする', () => change(() => a.setSubscriptionMethod(a.subscriptions.single.id, ''), once));
      test('$when、12 月で終わらせる', () {
        change(
            () => a.commitmentRepository.editSubscription(a.subscriptions.single.id,
                method: debit, startMonth: DateTime(2026, 12), endMonth: DateTime(2026, 12)),
            cancelled);
      });
      // 請求のあるカード（10 日払い）にすると、1 月分からは翌月に落ちる: 12 月分は済み → 1 月は無し・2 月に 1 月分
      test('$when、カード払いにする', () {
        a.setCardPaymentDay('A', 10);
        change(() => a.setSubscriptionMethod(a.subscriptions.single.id, 'A'), '99020 [99020, 99020, 98040] ');
      });
    }

    test('「残高に入っている」と確かめてから消しても、引かない', () {
      video();
      a.skipDraw(a.pendingDraws.single.id);
      a.removeSubscription(a.subscriptions.single.id);
      debitMail(980, DateTime(2026, 12, 15, 14));
      expect(view(), '100000 [100000, 100000, 100000] ');
    });

    test('違う額（1,080）で引いたら、1,080 の明細と対応させる。取り消せば、明細の分だけ引く', () {
      video();
      draw('動画', 1080);
      debitMail(1080, DateTime(2026, 12, 15, 14));
      expect(view(), '98920 [98920, 97940, 96960] '); // 100,000 − 1,080
      a.undoBalanceEntry(a.balanceHistory.first.id);
      // 1,080 の明細は、980 の定期とは別の利用: 残高から 1,080、確認待ちに 980
      expect(view(), '98920 [97940, 96960, 95980] 動画980@12/15');
    });

    test('ローンの返済日を変えても・消しても', () {
      a.addLoan(name: '自転車', principal: 60000, totalCount: 12, startMonth: DateTime(2026, 11), monthlyOverride: 5000, payDay: 25, method: debit);
      draw('自転車');
      debitMail(5000, DateTime(2026, 12, 25, 3));
      expect(view(), '95000 [95000, 90000, 85000] ');
      a.updateLoan(a.loans.single.id, (l) => l.copyWith(payDay: 10));
      expect(view(), '95000 [95000, 90000, 85000] ');
      a.removeLoan(a.loans.single.id);
      expect(view(), '95000 [95000, 95000, 95000] ');
    });

    test('処理する前に明細が届いていた返済は、返済日を変えても聞かない', () {
      a.addLoan(name: '自転車', principal: 60000, totalCount: 12, startMonth: DateTime(2026, 11), monthlyOverride: 5000, payDay: 25, method: debit);
      debitMail(5000, DateTime(2026, 12, 25, 3));
      expect(view(), '95000 [95000, 90000, 85000] ');
      a.updateLoan(a.loans.single.id, (l) => l.copyWith(payDay: 10));
      expect(view(), '95000 [95000, 90000, 85000] ');
    });

    test('カードの名前を変えても・別の端末で開いても、あとから届いた明細を引かない', () async {
      video();
      draw('動画');
      a.renameOrMergeCard(debit, '生活用');
      a.removeSubscription(a.subscriptions.single.id);
      final b = await fixedApp(now);
      await b.importJson(a.exportJson());
      a = b;
      debitMail(980, DateTime(2026, 12, 15, 14)); // 前の名前で届く
      expect(view(), cancelled);
    });
  });

  test('支払日が 1 日の定期の明細が、前の月の末日の日付で届いても、1 回だけ', () {
    at(DateTime(2027, 1, 31, 23));
    a.addSubscription(title: '音楽', amount: 980, payDay: 1, method: debit, startMonth: DateTime(2027, 2));
    debitMail(980, DateTime(2027, 1, 31, 22));
    // 2 月分はもう引かれた → 1 月末・2 月末とも 99,020、3 月に 980
    expect(view(), '99020 [99020, 99020, 98040] ');
  });

  group('支払い方を変えても、済んだ回はもう一度出ない', () {
    test('口座振替で引いた定期を、カード払いにする。戻しても同じ', () {
      a.setCardPaymentDay('A', 10);
      video(method: '');
      draw('動画');
      expect(view(), '99020 [99020, 98040, 97060] ');
      a.setSubscriptionMethod(a.subscriptions.single.id, 'A');
      expect(view(), '99020 [99020, 99020, 98040] '); // 12 月分は済み。1 月分は 2/10
      a.setSubscriptionMethod(a.subscriptions.single.id, '');
      expect(view(), '99020 [99020, 98040, 97060] ');
    });

    test('口座から引いたローンを、カード払いにする', () {
      a.setCardPaymentDay('A', 25);
      a.addLoan(name: '自転車', principal: 60000, totalCount: 12, startMonth: DateTime(2026, 11), monthlyOverride: 5000, payDay: 25);
      draw('自転車');
      a.updateLoan(a.loans.single.id, (l) => l.copyWith(method: 'A'));
      expect(view(), '95000 [95000, 90000, 85000] '); // 12/25 の請求に、12 月分をもう一度入れない
    });

    test('カードを決めずに引いた分割払いに、カードを付ける', () {
      a.setCardPaymentDay('A', 25);
      a.addInstallment(name: '机', totalAmount: 30000, count: 3, startDate: DateTime(2026, 11, 5));
      draw('分割払い（カード未設定）');
      expect(view(), '90000 [90000, 80000, 80000] '); // カード未設定は 27 日。2/27（土）は 3/1 にずれる
      a.commitmentRepository.editInstallment(a.installments.single.id, count: 3, cardName: 'A', interestFree: true);
      expect(view(), '90000 [90000, 80000, 70000] ');
    });

    // 11/10 に 10 月分、12/10 に 11 月分を引いて、100,000 − 980 × 2 = 98,040
    void billed() {
      at(DateTime(2026, 10, 20, 9));
      a.updateBalance(100000);
      a.setCardPaymentDay('A', 10);
      a.addSubscription(title: '動画', amount: 980, payDay: 25, method: 'A', startMonth: DateTime(2026, 10));
      at(DateTime(2026, 12, 20, 10));
      while (a.pendingDraws.isNotEmpty) {
        a.applyDraw(a.pendingDraws.first.id, 980);
      }
      expect(view(), '98040 [98040, 97060, 96080] ');
    }

    test('カードの請求で引いた定期は、カードをデビットに直しても・戻しても', () {
      billed();
      expect(a.cardRepository.setCardType('A', CardType.debit), isTrue);
      expect(view(), '98040 [97060, 96080, 95100] '); // デビットなら 12 月分は 12/25
      expect(a.cardRepository.setCardType('A', CardType.credit), isTrue);
      expect(view(), '98040 [98040, 97060, 96080] ');
    });

    test('カードの請求で引いた定期を、口座振替にする', () {
      billed();
      a.setSubscriptionMethod(a.subscriptions.single.id, '');
      expect(view(), '98040 [97060, 96080, 95100] ');
    });

    for (final withMail in [true, false]) {
      test('デビットで引いた定期は、カードをクレジットに直しても・戻しても（明細${withMail ? 'あり' : 'なし'}）', () {
        a.setCardPaymentDay(debit, 10);
        video();
        draw('動画');
        if (withMail) debitMail(980, DateTime(2026, 12, 15, 14));
        expect(a.cardRepository.setCardType(debit, CardType.credit), isTrue);
        // 12 月分は済み（明細も、1/10 の請求で引かない）。1 月分は 2/10
        expect(view(), '99020 [99020, 99020, 98040] ');
        expect(a.cardRepository.setCardType(debit, CardType.debit), isTrue);
        expect(view(), '99020 [99020, 98040, 97060] ');
      });
    }

    // ローンは確定（25,000 ちょうど）に入っている。カード払いをやめても、12 月分は済み
    test('確定の額と中身がぴったり合う請求に入っていた回も、済みのまま', () {
      a.setCardPaymentDay('A', 25);
      a.addPayment(cardName: 'A', amount: 20000, date: DateTime(2026, 11, 5));
      a.addLoan(name: '自転車', principal: 60000, totalCount: 12, startMonth: DateTime(2026, 11), monthlyOverride: 5000, payDay: 25, method: 'A');
      mails([('A', 25000, DateTime(2026, 12, 25), PaymentSource.bank)]);
      expect(view(), '100000 [75000, 70000, 65000] A25000@12/25');
      a.updateLoan(a.loans.single.id, (l) => l.copyWith(method: ''));
      expect(view(), '100000 [75000, 70000, 65000] A25000@12/25');
    });
  });

  group('設定を間違えて変えて、戻したら、元どおり', () {
    // A（15 日締め・翌月 10 日払い）。12 月の請求（10/16〜11/15）は記録が 20,000、確定は 30,000（通知の来ない利用が 10,000）。
    //   1 月の請求に 11/20 の 8,000 → 今月末 70,000、来月末 62,000
    for (final (name, change) in <(String, void Function())>[
      ('締め日を月末にして戻す', () {
        a.setCardClosingDay('A', 31);
        a.setCardClosingDay('A', 15);
      }),
      ('一覧から外して足し直す', () {
        a.removeCard('A');
        a.setCardClosingDay('A', 15);
        a.setCardPaymentDay('A', 10);
      }),
    ]) {
      test('$name: 間違えていた間に確定した請求に入った利用が、消えない', () {
        at(DateTime(2026, 12, 5, 9));
        a.setCardPaymentDay('A', 10);
        a.setCardClosingDay('A', 15);
        a.addPayment(cardName: 'A', amount: 20000, date: DateTime(2026, 11, 5));
        a.addPayment(cardName: 'A', amount: 8000, date: DateTime(2026, 11, 20));
        mails([('A', 30000, DateTime(2026, 12, 10), PaymentSource.bank)]);
        expect(view(), '100000 [70000, 62000, 62000] ');
        change();
        expect(view(), '100000 [70000, 62000, 62000] ');
      });
    }

    test('確定の額と中身がぴったり合う請求は、締め日を変えても動かない', () {
      at(DateTime(2026, 12, 5, 9));
      a.setCardPaymentDay('A', 10);
      a.addPayment(cardName: 'A', amount: 30000, date: DateTime(2026, 11, 20));
      a.addPayment(cardName: 'A', amount: 8000, date: DateTime(2026, 12, 3));
      mails([('A', 30000, DateTime(2026, 12, 10), PaymentSource.bank)]);
      expect(view(), '100000 [70000, 62000, 62000] ');
      a.setCardClosingDay('A', 15); // 11/20 は、15 日締めなら 1 月の請求。もう確定に入っているので移さない
      expect(view(), '100000 [70000, 62000, 62000] ');
    });

    // 引いた額 28,500・中身 20,000（通知の来ない利用が 8,500）。1 月の請求に 11/20 の 8,000
    test('引いた請求に、額が近いだけの、まだの利用を入れない', () {
      at(DateTime(2026, 12, 11, 9));
      a.setCardPaymentDay('A', 10);
      a.setCardClosingDay('A', 15);
      a.addPayment(cardName: 'A', amount: 20000, date: DateTime(2026, 11, 5));
      a.addPayment(cardName: 'A', amount: 8000, date: DateTime(2026, 11, 20));
      draw('A', 28500);
      expect(view(), '71500 [71500, 63500, 63500] ');
      a.setCardClosingDay('A', 31);
      expect(view(), '71500 [71500, 63500, 63500] ');
      a.setCardClosingDay('A', 15);
      expect(view(), '71500 [71500, 63500, 63500] ');
    });

    // 中身 30,000 の請求を 24,000 で引いた（返品など）。10 日締めなら中身は 20,000: 差は 6,000 → 4,000 で、合うとは言えない
    test('引いた額が、新しい設定に少し近くなるだけなら、中身を動かさない', () {
      at(DateTime(2026, 12, 11, 9));
      a.setCardPaymentDay('A', 10);
      a.addPayment(cardName: 'A', amount: 20000, date: DateTime(2026, 11, 5));
      a.addPayment(cardName: 'A', amount: 10000, date: DateTime(2026, 11, 12));
      draw('A', 24000);
      a.setCardClosingDay('A', 10); // 11/12 の 10,000 は、1 月の請求としてもう一度引かない
      expect(view(), '76000 [76000, 76000, 76000] ');
    });

    // 設定を変えたときに残した行き先は、取り消したあとの変更では使わない
    test('引いた請求を取り消してからもう一度変えると、新しい設定で数える', () {
      at(DateTime(2026, 12, 11, 9));
      a.setCardPaymentDay('A', 10);
      a.addPayment(cardName: 'A', amount: 5000, date: DateTime(2026, 11, 20));
      draw('A');
      a.setCardClosingDay('A', 15); // 11/20 は 12 月の請求に残る
      expect(view(), '95000 [95000, 95000, 95000] ');
      a.undoBalanceEntry(a.balanceHistory.first.id);
      expect(view(), '100000 [95000, 95000, 95000] A（予定）5000@12/10');
      a.setCardClosingDay('A', 14); // まだの利用なので、14 日締めの 1 月の請求へ
      expect(view(), '100000 [100000, 95000, 95000] ');
    });

    // 三井住友側の確定 40,000（記録は 15,000）と、イオン・Amazon の請求 22,000（まだ）→ 38,000
    for (final (confirmed, other, wrong, type) in [
      ('三井OLIVE', 'イオンカード', 'イオンカード', CardType.amazon),
      ('楽天カード', 'Amazonマスター', '楽天カード', CardType.smbc),
    ]) {
      test('$wrong の支払い方を ${type.name} にして戻す: まだ引いていない請求が、処理済みにならない', () {
        for (final c in [confirmed, other]) {
          a.setCardPaymentDay(c, 26);
        }
        a.addPayment(cardName: confirmed, amount: 15000, date: DateTime(2026, 11, 5));
        a.addPayment(cardName: other, amount: 22000, date: DateTime(2026, 11, 6));
        mails([(confirmed, 40000, DateTime(2026, 12, 28), PaymentSource.bank)]);
        final was = view();
        expect(was, startsWith('100000 [38000, 38000, 38000] '));
        a.cardRepository.setCardType(wrong, type);
        a.cardRepository.setCardType(wrong, CardType.credit);
        expect(view(), was);
      });
    }
  });

  group('三井OLIVE 30,000 と Amazonマスター 10,000 の片方だけ処理したあとで、合わせた確定 40,000 が届く', () {
    for (final (first, rest) in [('三井OLIVE', 10000), ('Amazonマスター', 30000)]) {
      test('$first を先に処理: 残りの $rest だけを聞く。全部で 40,000', () {
        a.setCardPaymentDay('三井OLIVE', 26);
        a.setCardPaymentDay('Amazonマスター', 26);
        a.addPayment(cardName: '三井OLIVE', amount: 30000, date: DateTime(2026, 11, 20));
        a.addPayment(cardName: 'Amazonマスター', amount: 10000, date: DateTime(2026, 11, 21));
        draw(first);
        mails([('三井OLIVE', 40000, DateTime(2026, 12, 28), PaymentSource.bank)]);
        expect(view(), '${60000 + rest} [60000, 60000, 60000] 三井OLIVE$rest@12/28');
        draw('三井OLIVE');
        expect(view(), '60000 [60000, 60000, 60000] ');
      });
    }

    test('「アマゾン」と付く名前も、三井住友の確定に入るカードとみなす', () {
      a.setCardPaymentDay('三井OLIVE', 26);
      a.setCardPaymentDay('アマゾンのカード', 26);
      a.addPayment(cardName: '三井OLIVE', amount: 30000, date: DateTime(2026, 11, 20));
      a.addPayment(cardName: 'アマゾンのカード', amount: 10000, date: DateTime(2026, 11, 21));
      mails([('三井OLIVE', 40000, DateTime(2026, 12, 28), PaymentSource.bank)]);
      expect(view(), '100000 [60000, 60000, 60000] 三井OLIVE40000@12/28');
    });

    test('三井OLIVE の利用の通知が来ていなくても、Amazonマスターの処理した分だけ外す', () {
      a.setCardPaymentDay('三井OLIVE', 26);
      a.setCardPaymentDay('Amazonマスター', 26);
      a.addPayment(cardName: 'Amazonマスター', amount: 10000, date: DateTime(2026, 11, 21));
      draw('Amazonマスター');
      mails([('三井OLIVE', 40000, DateTime(2026, 12, 28), PaymentSource.bank)]);
      expect(view(), '90000 [60000, 60000, 60000] 三井OLIVE30000@12/28');
    });
  });

  group('残高から引いたデビットの利用のメールが、なくなったとき', () {
    final used = DateTime(2026, 12, 10, 12), other = (debit, 700, DateTime(2026, 12, 11, 12), PaymentSource.usage);
    setUp(() {
      mails([(debit, 3000, used, PaymentSource.usage), other]);
      a.addWithdrawal(date: now, amount: 2000); // ここで残高から引く
      expect(a.effectiveBalance, 94300); // 100,000 − 3,000 − 700 − 2,000
    });

    test('使ったお金は戻らない。また出てきても、もう一度は引かない', () {
      for (var i = 0; i < 2; i++) {
        mails([other]);
        expect(a.effectiveBalance, 94300);
        a.addDeposit(100);
        a.addWithdrawal(date: now, amount: 100);
        expect(a.effectiveBalance, 94300);
        mails([(debit, 3000, used, PaymentSource.usage), other]);
        expect(a.effectiveBalance, 94300);
      }
    });

    test('なくなってからカードの名前を変えても、また出てきたら同じ利用と分かる', () {
      mails([other]);
      a.renameOrMergeCard(debit, '生活用');
      mails([(debit, 3000, used, PaymentSource.usage), other]);
      expect((a.effectiveBalance, a.payments.length), (94300, 2));
    });

    test('自分で消した明細は、残高に戻す（間違いを直したとみなす）', () {
      a.removePayment(a.payments.firstWhere((p) => p.amount == 3000).id);
      expect(a.effectiveBalance, 97300);
      mails([other]);
      expect(a.effectiveBalance, 97300);
    });
  });

  // B（26 日払い）の確定 30,000 は 12/28（26 日は土曜）。A は 10 日払いなので、A の設定だけでは何月の請求か決まらない
  for (final handled in [true, false]) {
    test('引落日の違うカードにまとめても、確定が何月の請求かは変わらない（${handled ? '処理済み' : 'まだ'}）', () {
      a.setCardPaymentDay('A', 10);
      a.setCardPaymentDay('B', 26);
      a.addPayment(cardName: 'B', amount: 30000, date: DateTime(2026, 11, 20));
      mails([('B', 30000, DateTime(2026, 12, 28), PaymentSource.bank)]);
      if (handled) draw('B');
      final was = handled ? '70000 [70000, 70000, 70000] ' : '100000 [70000, 70000, 70000] ';
      expect(view(), startsWith(was));
      expect(a.renameOrMergeCard('B', 'A'), isNull);
      expect(a.payments.any((p) => p.cardName == 'B'), isFalse);
      expect(view(), handled ? was : '${was}A30000@12/28');
      expect(a.session.calc.billing.unresolvedBankBills, isEmpty); // 「何月の請求か」を、もう一度聞かない
      expect(a.session.calc.bills.of(DateTime(2026, 12)).where((b) => b.card == 'A').fold(0, (n, b) => n + b.amount), 30000);
    });
  }

  // 行き先を記録してある利用（12 月の請求に残した 11/20 の 30,000）を 3 回払いにする: 初回は 12 月の請求のまま、残りは 1・2 月
  test('処理済みの請求に残した利用を分割にしても、初回の月は変わらない', () {
    at(DateTime(2026, 12, 11, 9));
    a.setCardPaymentDay('A', 10);
    a.addPayment(cardName: 'A', amount: 30000, date: DateTime(2026, 11, 20));
    draw('A');
    a.setCardClosingDay('A', 15);
    expect(view(), '70000 [70000, 70000, 70000] ');
    a.convertPaymentToInstallment(a.payments.single.id, 3);
    final monthly = a.installments.single.monthlyAmount;
    expect(view(), '70000 [70000, ${70000 - monthly}, ${70000 - monthly * 2}] ');
  });
}
