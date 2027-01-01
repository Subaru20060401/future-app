// 💡 もう済んだ支払いは、設定・支払い方・紐づけをあとから変えても、もう一度引かれず、まだの支払いは消えないこと（期待値は手計算）。
//   2026-12-24、GPT 最終レビュー（F1〜F9）の修正のあとの独立レビューで見つかった 8 件と、同じ原因の類似の箇所。
//   共通の原因: 「済んだ」を、済ませたときの記録ではなく、いまの設定から毎回推定し直していた。
import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/domain/household/keys.dart';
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

    test('同じ額の定期が 2 つ・明細も 2 件なら、1 件ずつ対応させる', () {
      video();
      a.addSubscription(title: '音楽', amount: 980, payDay: 16, method: debit, startMonth: DateTime(2026, 12));
      mails([(debit, 980, DateTime(2026, 12, 15, 14), PaymentSource.usage), (debit, 980, DateTime(2026, 12, 20, 9), PaymentSource.usage)]);
      expect(view(), '98040 [98040, 96080, 94120] ');
    });

    test('「記録のみ」の明細は、定期の支払いとはみなさない', () {
      video();
      debitMail(980, DateTime(2026, 12, 15, 14));
      a.store.transact('テスト', (tx) => tx.data.payments = [for (final p in tx.data.payments) p.copyWith(infoOnly: true)]);
      expect(view(), '100000 [99020, 98040, 97060] 動画980@12/15');
    });

    test('違う額（1,080）で引いたら、1,080 の明細と対応させる。取り消せば、明細の分だけ引く', () {
      video();
      draw('動画', 1080);
      debitMail(1080, DateTime(2026, 12, 15, 14));
      expect(view(), '98920 [98920, 97940, 96960] '); // 100,000 − 1,080
      a.undoBalanceEntry(a.balanceHistory.first.id);
      expect(a.store.state.settledAt, isEmpty);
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

    test('確定だけが来ている口座のローンを、カード払いにする', () {
      a.setCardPaymentDay('A', 25);
      a.addLoan(name: '自転車', principal: 60000, totalCount: 12, startMonth: DateTime(2026, 11), monthlyOverride: 5000, payDay: 25);
      mails([('自転車', 5000, DateTime(2026, 12, 25), PaymentSource.bank)]);
      expect(view(), '100000 [95000, 90000, 85000] 自転車5000@12/25');
      a.updateLoan(a.loans.single.id, (l) => l.copyWith(method: 'A'));
      expect(view(), '100000 [95000, 90000, 85000] 自転車5000@12/25'); // 12/25 の A の請求に、もう一度入れない
    });

    // A の確定 5,200（記録は 4,000）は、ローンの 5,000 とは別。引いたローンの額に近くても、済みにしない
    test('引いたローンをカード払いにしても、そのカードの確定は消えない', () {
      a.setCardPaymentDay('A', 25);
      a.addPayment(cardName: 'A', amount: 4000, date: DateTime(2026, 11, 5));
      a.addLoan(name: '自転車', principal: 60000, totalCount: 12, startMonth: DateTime(2026, 11), monthlyOverride: 5000, payDay: 25);
      draw('自転車');
      mails([('A', 5200, DateTime(2026, 12, 25), PaymentSource.bank)]);
      expect(view(), '95000 [89800, 84800, 79800] A5200@12/25');
      a.updateLoan(a.loans.single.id, (l) => l.copyWith(method: 'A'));
      expect(view(), '95000 [89800, 84800, 79800] A5200@12/25');
    });

    test('口座振替で引いた定期をデビットに直し、明細が届いてから消す', () {
      video(method: '');
      draw('動画');
      a.setSubscriptionMethod(a.subscriptions.single.id, debit);
      debitMail(980, DateTime(2026, 12, 15, 14));
      expect(view(), '99020 [99020, 98040, 97060] ');
      a.removeSubscription(a.subscriptions.single.id);
      expect(view(), '99020 [99020, 99020, 99020] ');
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

    test('同じ内容の利用が 2 件ある請求を引いてから、デビットに直す', () {
      a.setCardPaymentDay('A', 10);
      for (var i = 0; i < 2; i++) {
        a.addPayment(cardName: 'A', amount: 500, date: DateTime(2026, 11, 5));
      }
      a.addPayment(cardName: 'A', amount: 700, date: DateTime(2026, 12, 5)); // まだの利用は、使った日に引く
      draw('A');
      expect(view(), '99000 [99000, 98300, 98300] ');
      a.updateBalance(99000);
      at(DateTime(2027, 1, 12, 9));
      for (var i = 0; i < 2; i++) {
        a.addPayment(cardName: 'A', amount: 300, date: DateTime(2026, 12, 30));
      }
      draw('A'); // 1/12（10 日・11 日は休み）に 700 と 300 × 2
      expect(view(), '97700 [97700, 97700, 97700] ');
      expect(a.cardRepository.setCardType('A', CardType.debit), isTrue);
      expect(view(), '97700 [97700, 97700, 97700] ');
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

    test('戻ってきた明細を消して、残高を動かしてから復元したら、改めて引く', () {
      mails([other]);
      mails([(debit, 3000, used, PaymentSource.usage), other]);
      a.removePayment(a.payments.firstWhere((p) => p.amount == 3000).id);
      a.addDeposit(100);
      expect(a.effectiveBalance, 97400); // 94,300 + 3,000 + 100
      a.restorePayment(a.trashedPayments.single.id);
      expect(a.effectiveBalance, 94400);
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

  // A（月末締め）の 12 月の請求は、確定 30,000・記録 20,000 で、分からない分が 10,000。B（15 日締め）の 11/20 は 1 月の請求。
  //   A にまとめると、11/20 は 12 月の請求の日付に入る。分からない分の半分にもならない 4,000 は、入っていたとは言えないので 1 月に残す
  test('まとめたカードの、まだの利用を、額の合わない確定に入っていたことにしない', () {
    at(DateTime(2026, 12, 5, 9));
    a.setCardPaymentDay('A', 10);
    a.setCardPaymentDay('B', 10);
    a.setCardClosingDay('B', 15);
    a.addPayment(cardName: 'A', amount: 20000, date: DateTime(2026, 11, 5));
    a.addPayment(cardName: 'B', amount: 4000, date: DateTime(2026, 11, 20));
    mails([('A', 30000, DateTime(2026, 12, 10), PaymentSource.bank)]);
    expect(view(), '100000 [70000, 66000, 66000] ');
    expect(a.renameOrMergeCard('B', 'A'), isNull);
    expect(view(), '100000 [70000, 66000, 66000] ');
  });

  test('三井OLIVE を別の名前のカードにまとめても、Amazonマスターの分は、確定に入っているまま', () {
    for (final c in ['三井OLIVE', 'Amazonマスター', 'メイン']) {
      a.setCardPaymentDay(c, 26);
    }
    a.addPayment(cardName: '三井OLIVE', amount: 30000, date: DateTime(2026, 11, 20));
    a.addPayment(cardName: 'メイン', amount: 1000, date: DateTime(2026, 11, 20));
    a.addPayment(cardName: 'Amazonマスター', amount: 10000, date: DateTime(2026, 11, 21));
    expect(a.renameOrMergeCard('三井OLIVE', 'メイン'), isNull);
    mails([('三井OLIVE', 41000, DateTime(2026, 12, 28), PaymentSource.bank)]);
    expect(view(), '100000 [59000, 59000, 59000] メイン41000@12/28');
  });

  test('三井OLIVE をデビットに直しても、引いた確定に入っていた Amazonマスターの分は、もう一度聞かない', () {
    a.setCardPaymentDay('三井OLIVE', 26);
    a.setCardPaymentDay('Amazonマスター', 26);
    a.addPayment(cardName: '三井OLIVE', amount: 30000, date: DateTime(2026, 11, 20));
    a.addPayment(cardName: 'Amazonマスター', amount: 10000, date: DateTime(2026, 11, 21));
    mails([('三井OLIVE', 40000, DateTime(2026, 12, 28), PaymentSource.bank)]);
    draw('三井OLIVE');
    expect(view(), '60000 [60000, 60000, 60000] ');
    expect(a.cardRepository.setCardType('三井OLIVE', CardType.debit), isTrue);
    expect(view(), '60000 [60000, 60000, 60000] ');
  });

  group('まとめる前に 2 枚とも引いたあとで、確定が届く', () {
    void merged(int amountB) {
      a.setCardPaymentDay('A', 10);
      a.setCardPaymentDay('B', 10);
      a.addPayment(cardName: 'A', amount: 30000, date: DateTime(2026, 11, 5));
      a.addPayment(cardName: 'B', amount: amountB, date: DateTime(2026, 11, 5));
      draw('A');
      draw('B');
      expect(a.renameOrMergeCard('B', 'A'), isNull);
    }

    test('2 枚分を合わせた確定なら聞かない。そのあとで締め日を変えても同じ', () {
      merged(10000);
      mails([('A', 40000, DateTime(2026, 12, 10), PaymentSource.bank)]);
      expect(view(), '60000 [60000, 60000, 60000] ');
      a.setCardClosingDay('A', 15);
      expect(view(), '60000 [60000, 60000, 60000] ');
    });

    test('片方を取り消してから 2 枚分の確定が届いたら、残りだけ聞く。そのあとで締め日を変えても同じ', () {
      merged(10000);
      a.undoBalanceEntry(a.balanceHistory[1].id); // A の 30,000
      expect(view(), '90000 [60000, 60000, 60000] A（予定）30000@12/10');
      mails([('A', 40000, DateTime(2026, 12, 10), PaymentSource.bank)]);
      expect(view(), '90000 [60000, 60000, 60000] A30000@12/10');
      a.setCardClosingDay('A', 15);
      expect(view(), '90000 [60000, 60000, 60000] A30000@12/10');
    });

    test('2 枚分の確定に入っていた定期は、支払い方法を変えても、もう一度聞かない', () {
      a.addSubscription(title: '動画', amount: 980, payDay: 15, method: 'A', startMonth: DateTime(2026, 11), endMonth: DateTime(2026, 11));
      merged(10000);
      a.undoBalanceEntry(a.balanceHistory[1].id); // A の 30,980
      mails([('A', 40980, DateTime(2026, 12, 10), PaymentSource.bank)]);
      expect(view(), '90000 [59020, 59020, 59020] A30980@12/10');
      a.setSubscriptionMethod(a.subscriptions.single.id, '');
      expect(view(), '90000 [59020, 59020, 59020] A30980@12/10');
    });

    // 19,000 は、A の 30,000 より、取り消した B の 10,000 に少し近いだけ。B の確定とは決めつけない
    test('少し近いだけの額なら、もう一方の確定とはみなさない', () {
      merged(10000);
      a.undoBalanceEntry(a.balanceHistory.first.id);
      mails([('A', 19000, DateTime(2026, 12, 10), PaymentSource.bank)]);
      expect(view(), '70000 [60000, 60000, 60000] A（予定）10000@12/10');
    });

    // B（1,000）を取り消して、まだに戻す。32,000 は 30,000 だけでも 31,000（2 枚分）でも合わないので、B も入っていたとは決めつけない
    test('2 枚分とは言えない額なら、まだの方は別に聞く', () {
      merged(1000);
      a.undoBalanceEntry(a.balanceHistory.first.id);
      expect(view(), '70000 [69000, 69000, 69000] A（予定）1000@12/10');
      mails([('A', 32000, DateTime(2026, 12, 10), PaymentSource.bank)]);
      expect(view(), '70000 [69000, 69000, 69000] A（予定）1000@12/10');
    });
  });

  group('三井OLIVE の確定に入っている Amazonマスターの請求', () {
    // 確定 40,000 ＝ 30,000 ＋ 10,000
    setUp(() {
      a.setCardPaymentDay('三井OLIVE', 26);
      a.setCardPaymentDay('Amazonマスター', 26);
      a.addPayment(cardName: '三井OLIVE', amount: 30000, date: DateTime(2026, 11, 20));
      a.addPayment(cardName: 'Amazonマスター', amount: 10000, date: DateTime(2026, 11, 21));
      mails([('三井OLIVE', 40000, DateTime(2026, 12, 28), PaymentSource.bank)]);
      expect(view(), '100000 [60000, 60000, 60000] 三井OLIVE40000@12/28');
    });

    test('締め日を変えても、確定に入っていた利用は動かない', () {
      a.setCardClosingDay('三井OLIVE', 15); // 11/20 は、15 日締めなら 1 月の請求
      expect(view(), '100000 [60000, 60000, 60000] 三井OLIVE40000@12/28');
    });

    test('別のカードにまとめても、もう一度は聞かない', () {
      a.setCardPaymentDay('楽天カード', 26);
      a.addPayment(cardName: '楽天カード', amount: 500, date: DateTime(2026, 12, 5)); // 1/26 の請求
      expect(a.renameOrMergeCard('Amazonマスター', '楽天カード'), isNull);
      expect(view(), '100000 [60000, 59500, 59500] 三井OLIVE40000@12/28');
    });

    test('まとめたカードの、まだの利用が、その請求に入って消えない', () {
      a.setCardPaymentDay('B', 26);
      a.setCardClosingDay('B', 15);
      a.addPayment(cardName: 'B', amount: 4000, date: DateTime(2026, 11, 20)); // 15 日締めなので 1/26 の請求
      expect(view(), '100000 [60000, 56000, 56000] 三井OLIVE40000@12/28');
      expect(a.renameOrMergeCard('B', 'Amazonマスター'), isNull);
      expect(view(), '100000 [60000, 56000, 56000] 三井OLIVE40000@12/28');
    });
  });

  test('カードを決めていない分割払いは、その月の確定が来たら出さない（確定に入っているかもしれない）', () {
    a.addInstallment(name: '机', totalAmount: 30000, count: 3, startDate: DateTime(2026, 11, 5));
    expect(view(), '100000 [90000, 80000, 80000] 分割払い（カード未設定）（予定）10000@12/28');
    a.setCardPaymentDay('A', 25);
    mails([('A', 50000, DateTime(2026, 12, 25), PaymentSource.bank)]);
    expect(view(), '100000 [50000, 40000, 40000] A50000@12/25');
  });

  // A の 12/25 の 4,000 を引き、口座払いのローン 5,000（12/25）も引いてから、ローンを A 払いにする。4,000 を取り消したら、戻るのは 4,000 だけ
  test('別に引いたローンを、もう引いた請求のカードに移しても、その請求と混ざらない', () {
    a.setCardPaymentDay('A', 25);
    a.addPayment(cardName: 'A', amount: 4000, date: DateTime(2026, 11, 20));
    a.addLoan(name: '自転車', principal: 60000, totalCount: 12, startMonth: DateTime(2026, 11), monthlyOverride: 5000, payDay: 25);
    draw('A');
    draw('自転車');
    expect(view(), '91000 [91000, 86000, 81000] ');
    a.updateLoan(a.loans.single.id, (l) => l.copyWith(method: 'A'));
    expect(view(), '91000 [91000, 86000, 81000] ');
    a.undoBalanceEntry(a.balanceHistory.firstWhere((e) => e.amount.abs() == 4000).id);
    expect(view(), '95000 [91000, 86000, 81000] A（予定）4000@12/25');
  });

  // 12/25 の A の請求を引いたあとで、まだのローン 5,000（12/25）を A 払いに直す。4,000 だけ引いたなら 5,000 はまだ、9,000 と直して
  // 引いたなら、もう入っている
  for (final (paid, expected) in [
    (4000, '96000 [91000, 86000, 81000] A（予定）5000@12/25'),
    (9000, '91000 [91000, 86000, 81000] '),
    (null, '100000 [95000, 90000, 85000] A（予定）5000@12/25'),
  ]) {
    test('まだのローンを、もう処理した請求（${paid ?? '入っている'}）のカードに直す', () {
      a.setCardPaymentDay('A', 25);
      a.addPayment(cardName: 'A', amount: 4000, date: DateTime(2026, 11, 20));
      a.addLoan(name: '自転車', principal: 60000, totalCount: 12, startMonth: DateTime(2026, 11), monthlyOverride: 5000, payDay: 25);
      paid == null ? a.skipDraw(a.pendingDraws.singleWhere((d) => d.label.startsWith('A')).id) : draw('A', paid);
      a.updateLoan(a.loans.single.id, (l) => l.copyWith(method: 'A'));
      expect(view(), expected);
    });
  }

  // Amazon の 3,000（11/20）を、12/25 の請求を処理したあとの A に付け替える。4,000 だけ引いたなら 3,000 はまだ、7,000 と直して引いたなら入っている
  for (final (paid, expected) in [
    (4000, '96000 [93000, 93000, 93000] A（予定）3000@12/25'),
    (7000, '93000 [93000, 93000, 93000] '),
  ]) {
    test('Amazon の明細を、もう引いた請求（$paid）のカードに付け替える', () {
      a.setCardPaymentDay('A', 25);
      a.addPayment(cardName: 'A', amount: 4000, date: DateTime(2026, 11, 20));
      draw('A', paid);
      a.reconcilePayments([
        (cardName: 'Amazonマスター', amount: 3000, date: DateTime(2026, 11, 20), source: PaymentSource.usage, sourceId: '${amazonSourcePrefix}1', note: ''),
      ]);
      expect(a.moveAmazonPaymentTo(a.payments.singleWhere((p) => p.amount == 3000).id, 'A'), isTrue);
      expect(view(), expected);
      a.reconcilePayments([
        (cardName: 'Amazonマスター', amount: 3000, date: DateTime(2026, 11, 20), source: PaymentSource.usage, sourceId: '${amazonSourcePrefix}1', note: ''),
      ]);
      expect(view(), expected, reason: '次の取り込みのあと');
    });
  }

  // 11/28 の頭金 3,000 は残高に入っている。12/25 の A の請求 4,000 を引き、同じ日の返済 5,000 はまだ。両方を A 払いに直す。
  // どちらも A の 12 月の請求に入るが、頭金は済み・返済はまだ。そのあと、引いた動画 980（11 月分）も A に移す
  test('済んだ頭金とまだの返済を、いっしょに引いた請求のカードに直す', () {
    at(DateTime(2026, 11, 29, 9));
    a.updateBalance(100000);
    a.setCardPaymentDay('A', 25);
    a.addPayment(cardName: 'A', amount: 4000, date: DateTime(2026, 11, 20));
    a.addLoan(
        name: '自転車', principal: 60000, totalCount: 12, startMonth: DateTime(2026, 11), monthlyOverride: 5000, payDay: 25,
        downPayment: 3000, downPaymentDate: DateTime(2026, 11, 28));
    a.addSubscription(title: '動画', amount: 980, payDay: 15, method: '', startMonth: DateTime(2026, 11), endMonth: DateTime(2026, 11));
    for (final d in [...a.pendingDraws]) {
      expect(a.skipDraw(d.id), isTrue);
    }
    at(DateTime(2026, 12, 29, 10));
    draw('A');
    const expected = '96000 [91000, 86000, 81000] A（予定）5000@12/25';
    a.updateLoan(a.loans.single.id, (l) => l.copyWith(method: 'A', downPaymentMethod: 'A'));
    expect(view(), expected);
    a.setSubscriptionMethod(a.subscriptions.single.id, 'A');
    expect(view(), expected);
  });

  // 引いた動画 980（11 月分）を、引いた A の請求に移してから、まだの返済 5,000 も A 払いに直す
  test('済んだ定期を移したあとで、まだの返済も移す', () {
    at(DateTime(2026, 11, 29, 9));
    a.updateBalance(100000);
    a.setCardPaymentDay('A', 25);
    a.addPayment(cardName: 'A', amount: 4000, date: DateTime(2026, 11, 20));
    a.addLoan(name: '自転車', principal: 60000, totalCount: 12, startMonth: DateTime(2026, 11), monthlyOverride: 5000, payDay: 25);
    a.addSubscription(title: '動画', amount: 980, payDay: 15, method: '', startMonth: DateTime(2026, 11), endMonth: DateTime(2026, 11));
    expect(a.skipDraw(a.pendingDraws.single.id), isTrue);
    at(DateTime(2026, 12, 29, 10));
    draw('A');
    a.setSubscriptionMethod(a.subscriptions.single.id, 'A');
    a.updateLoan(a.loans.single.id, (l) => l.copyWith(method: 'A'));
    expect(view(), '96000 [91000, 86000, 81000] A（予定）5000@12/25');
  });

  // 口座振替で引いた 980 を B（確定が来ている 12 月の請求）に移し、さらに A に移す
  test('確定が来ているカードを経由して移しても、引いた定期はもう一度出ない', () {
    a.setCardPaymentDay('A', 25);
    a.setCardPaymentDay('B', 25);
    a.addSubscription(title: '動画', amount: 980, payDay: 15, method: '', startMonth: DateTime(2026, 11), endMonth: DateTime(2026, 11));
    at(DateTime(2026, 11, 20, 9));
    a.updateBalance(100000);
    a.skipDraw(a.pendingDraws.single.id); // 11/15 の 980 は、残高に入っている
    at(DateTime(2026, 12, 29, 10));
    mails([('B', 3000, DateTime(2026, 12, 25), PaymentSource.bank)]);
    const end = '100000 [97000, 97000, 97000] B3000@12/25';
    expect(view(), end);
    a.setSubscriptionMethod(a.subscriptions.single.id, 'B');
    expect(view(), end);
    a.setSubscriptionMethod(a.subscriptions.single.id, 'A');
    expect(view(), end);
  });

  // A の 12/25 の請求（11 月分の動画 980）を引き、確定が来ている B に移し、さらに C に移す
  test('カードの請求で引いた定期も、確定が来ているカードを経由してもう一度出ない', () {
    for (final card in ['A', 'B', 'C']) {
      a.setCardPaymentDay(card, 25);
    }
    a.addSubscription(title: '動画', amount: 980, payDay: 15, method: 'A', startMonth: DateTime(2026, 11), endMonth: DateTime(2026, 11));
    draw('A');
    mails([('B', 3000, DateTime(2026, 12, 25), PaymentSource.bank)]);
    for (final card in ['B', 'C', 'A']) {
      a.setSubscriptionMethod(a.subscriptions.single.id, card);
      expect(view(), '99020 [96020, 96020, 96020] B3000@12/25', reason: card);
    }
  });

  // 12/25 の A の請求 4,000 を引いたあとで、動画（A 払い）の開始月を 11 月に直す。11 月分は、引いた請求に入っていたとみなす（聞かない）
  test('開始月を前に直しても、引いた請求の月の分は聞かない', () {
    a.setCardPaymentDay('A', 25);
    a.addPayment(cardName: 'A', amount: 4000, date: DateTime(2026, 11, 20));
    video(method: 'A');
    draw('A');
    expect(view(), '96000 [96000, 95020, 94040] ');
    a.setSubscriptionStartMonth(a.subscriptions.single.id, DateTime(2026, 11));
    expect(view(), '96000 [96000, 95020, 94040] ');
  });

  group('クレジットの頃に処理した請求は、デビットにしている間に変えても崩れない', () {
    // 口座振替で引いた 12 月分の動画 980 を A に移すと、1 月の請求の別の 1 件（処理済み）になる。12/20 の 3,000 は、まだの 1 件
    setUp(() {
      a.setCardPaymentDay('A', 10);
      video(method: '');
      draw('動画');
      a.setSubscriptionMethod(a.subscriptions.single.id, 'A');
      a.addPayment(cardName: 'A', amount: 3000, date: DateTime(2026, 12, 20));
    });
    const credit = '99020 [99020, 96020, 95040] ';

    test('名前を変える', () {
      expect(view(), credit);
      expect(a.cardRepository.setCardType('A', CardType.debit), isTrue);
      expect(view(), '96020 [96020, 95040, 94060] ');
      expect(a.renameOrMergeCard('A', 'B'), isNull);
      expect(view(), '96020 [96020, 95040, 94060] ');
      expect(a.cardRepository.setCardType('B', CardType.credit), isTrue);
      expect(view(), credit); // 3,000 は 1 月に引く
    });

    test('クレジットのまま名前を変えても、そのあとの利用は 1 月に引く', () {
      a.removePayment(a.payments.single.id);
      expect(a.renameOrMergeCard('A', 'B'), isNull);
      expect(view(), '99020 [99020, 99020, 98040] ');
      a.addPayment(cardName: 'B', amount: 3000, date: DateTime(2026, 12, 20));
      expect(view(), credit);
    });

    test('使っていない名前にまとめる・戻す', () {
      expect(a.cardRepository.setCardType('A', CardType.debit), isTrue);
      expect(a.renameOrMergeCard('A', 'B'), isNull);
      expect(a.renameOrMergeCard('B', 'C'), isNull);
      expect(a.cardRepository.setCardType('C', CardType.credit), isTrue);
      expect(view(), credit);
    });

    test('締め日を直して残した行き先は、デビットの間に名前を変えても残る', () {
      a.addPayment(cardName: 'A', amount: 700, date: DateTime(2026, 11, 28));
      draw('A'); // 12/10 の 700
      a.setCardClosingDay('A', 25); // 11/28 は 1 月の請求の期間になるが、もう引いた
      const paid = '98320 [98320, 95320, 94340] ';
      expect(view(), paid);
      expect(a.cardRepository.setCardType('A', CardType.debit), isTrue);
      expect(a.renameOrMergeCard('A', 'B'), isNull);
      expect(a.cardRepository.setCardType('B', CardType.credit), isTrue);
      expect(view(), paid);
    });

    test('支払い方と締め日を、いっしょに直す', () {
      a.addPayment(cardName: 'A', amount: 700, date: DateTime(2026, 11, 28));
      draw('A'); // 12/10 の 700
      const paid = '98320 [98320, 95320, 94340] ';
      expect(view(), paid);
      a.cardRepository.saveCard('A', closingDay: 31, paymentDay: 10, type: CardType.debit);
      expect(view(), '95320 [95320, 94340, 93360] ');
      a.cardRepository.saveCard('A', closingDay: 25, paymentDay: 10, type: CardType.credit);
      expect(view(), paid); // 11/28 の 700 は、もう引いた
    });
  });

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
    expect(a.forecastMonths(count: 5).last.end, 70000 - monthly * 2); // 3 月以降は無い
  });
}
