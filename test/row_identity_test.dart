// 💡 「どの取引か」「どこで済んだか」を、操作の順番を変えても取り違えないこと（GPT 再レビュー R1〜R8 と、その類似箇所。2026-12-26）。
//   期待値は、コメントの計算から書いている（いまの出力の写しではない）。毎回、書き出して読み込んでも変わらないことも見る
//   ・残高 … いまの残高（デビットの利用を引いたもの）　・月末 … 今月末の見込み　・待ち … 確認待ちの額
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/domain/pending/pending.dart';
import 'package:my_counter_app/domain/rules/card_type.dart';

import 'support/household_harness.dart';
import 'support/test_app.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  DateTime nov(int d) => DateTime(2026, 11, d);
  DateTime dec(int d) => DateTime(2026, 12, d);
  late DateTime now;
  late HouseholdHarness a;
  late Map<String, MailPayment> mails; // 受信箱にあるメール
  late Map<String, DateTime> received;

  // [on] に残高 100,000 を書いて、いまは 12/29
  Future<void> start([DateTime? on]) async {
    now = on ?? DateTime(2026, 12, 1, 9);
    a = await clockApp(() => now);
    a.updateBalance(100000);
    now = DateTime(2026, 12, 29, 10);
    mails = {};
    received = {};
    for (final c in ['A', 'B', 'C']) {
      a.setCardPaymentDay(c, 10);
    }
  }

  void fetch([List<String>? order]) => a.reconcilePayments(
        [for (final id in order ?? mails.keys.toList()) mails[id]!],
        since: DateTime(2026, 10),
        mailReceivedAt: {for (final id in mails.keys) id: received[id]!},
      );
  void put(String id, String card, int amount, DateTime day, PaymentSource source) {
    mails[id] = (cardName: card, amount: amount, date: day, source: source, sourceId: id, note: '');
    received[id] = day;
  }

  void bank(String id, String card, int amount, [DateTime? day]) {
    put(id, card, amount, day ?? dec(10), PaymentSource.bank);
    fetch();
  }

  void usage(String id, String card, int amount, DateTime day) {
    put(id, card, amount, day, PaymentSource.usage);
    fetch();
  }

  /// メール [id] を捨てて取得し直す。戻り値: もとに戻す操作
  void Function() lose(String id) {
    final mail = mails.remove(id)!;
    fetch();
    return () {
      mails[id] = mail;
      fetch();
    };
  }

  void buy(String card, int amount, DateTime day) => a.addPayment(cardName: card, amount: amount, date: day);
  void cash() => a.addWithdrawal(date: now, amount: 5000);
  void pay(int amount) {
    final d = a.pendingDraws.where((d) => d.amount == amount).first;
    expect(a.applyDraw(d.id, amount), isTrue);
  }

  void undo(int amount) => a.undoBalanceEntry(a.balanceHistory.firstWhere((e) => e.amount == amount).id);
  Payment row(String sourceId) => a.payments.singleWhere((p) => p.sourceId == sourceId);
  Payment trashed(String sourceId) => a.trashedPayments.singleWhere((p) => p.sourceId == sourceId);

  String view() => '残高 ${a.effectiveBalance} / 月末 ${a.thisMonthBalance} / 待ち ${a.pendingDraws.map((d) => d.amount).toList()..sort()}';
  Future<void> check(String at, int balance, int end, List<int> due) async {
    final want = '残高 $balance / 月末 $end / 待ち ${[...due]..sort()}';
    expect(view(), want, reason: at);
    await a.importJson(a.exportJson());
    expect(view(), want, reason: '$at（書き出して読み込んだあと）');
    fetch(mails.keys.toList().reversed.toList());
    expect(view(), want, reason: '$at（逆の順番で取得し直したあと）');
  }

  group('デビットの利用（R1・R6）', () {
    test('手入力が通知に置き換わったあと、通知がなくなる・消す・戻す・ATM を取り消す', () async {
      await start();
      a.cardRepository.setCardType('D', CardType.debit);
      buy('D', 3000, dec(5));
      await check('使った', 97000, 97000, []); // 100000 − 3000
      cash();
      await check('ATM で 5,000', 92000, 92000, []); // 97000 − 5000
      usage('d1', 'D', 3000, dec(5));
      await check('通知が届いて置き換わった', 92000, 92000, []);
      final back = lose('d1');
      await check('通知がなくなった', 92000, 92000, []); // 使ったお金は戻らない
      a.removePayment(row('d1').id);
      await check('本人が消した', 95000, 95000, []); // 使っていなかった: 92000 + 3000
      a.restorePayment(trashed('d1').id);
      await check('ゴミ箱から戻した', 92000, 92000, []);
      back();
      await check('通知が戻った', 92000, 92000, []);
      undo(5000);
      await check('ATM を取り消した', 97000, 97000, []); // 92000 + 5000
    });

    test('同じ日・同じ額の手入力が 2 件: 通知が何度なくなって戻っても、もう 1 件は残る', () async {
      await start();
      buy('A', 3000, nov(12));
      buy('A', 3000, nov(12));
      await check('2 件', 100000, 94000, [6000]);
      usage('u1', 'A', 3000, nov(12));
      await check('1 件が通知に置き換わった', 100000, 94000, [6000]);
      for (var i = 0; i < 3; i++) {
        lose('u1')();
        await check('なくなって戻った ${i + 1} 回目', 100000, 94000, [6000]);
      }
      usage('u2', 'A', 3000, nov(12).add(const Duration(hours: 3))); // もう 1 件の通知も届いた（時刻が違う）
      await check('2 件とも通知になった', 100000, 94000, [6000]);
      expect(a.payments.where((p) => p.source == PaymentSource.manual), isEmpty);
    });

    // 定期 3,000（デビット）を、その利用 3,000 の明細で払ったと数えている。クレジットに直すと、利用は 12/10 の請求に入る。
    // 定期の方は数えない（同じ 1 回）ので、どの順番でも、引かれるのは 3,000 だけ
    for (final isMail in [true, false]) {
      test('定期を払った利用（${isMail ? '通知' : '手入力'}）が、なくなって戻っても、定期と二重に数えない', () async {
        await start(DateTime(2026, 11, 1, 9));
        a.cardRepository.setCardType('D', CardType.debit);
        a.setCardPaymentDay('D', 10);
        a.addSubscription(title: '動画', amount: 3000, payDay: 15, method: 'D', startMonth: nov(1), endMonth: nov(1));
        isMail ? usage('d1', 'D', 3000, nov(15)) : buy('D', 3000, nov(15));
        await check('デビットで払った', 97000, 97000, []);
        a.cardRepository.setCardType('D', CardType.credit);
        await check('クレジットに直した', 100000, 97000, [3000]);
        if (isMail) {
          final back = lose('d1');
          await check('通知がなくなった', 100000, 97000, [3000]); // 定期の方が請求に入る
          back();
        } else {
          final id = a.payments.single.id;
          a.removePayment(id);
          await check('消した', 100000, 97000, [3000]);
          a.restorePayment(id);
        }
        await check('戻った', 100000, 97000, [3000]);
      });
    }
  });

  group('クレジットからデビットに直したカードの確定（R2）', () {
    // 💡 デビットのカードの利用は、使った日に口座から引かれている。確定（クレジットの頃の請求）があるときだけ、請求として聞く
    test('まだの確定がなくなって戻っても、引かれるのは 1 回だけ。引いたあとは聞かない', () async {
      await start(DateTime(2026, 11, 1, 9)); // 11/12 の利用は、残高を書いたあと
      buy('A', 3000, nov(12));
      bank('b1', 'A', 3000);
      a.cardRepository.setCardType('A', CardType.debit);
      await check('デビットに直した', 100000, 97000, [3000]);
      final back = lose('b1');
      await check('確定がなくなった', 97000, 97000, []); // デビットの利用として、残高から引く
      back();
      await check('確定が戻った', 100000, 97000, [3000]);
      pay(3000);
      await check('引いた', 97000, 97000, []);
      lose('b1')();
      await check('引いたあとでなくなって戻った', 97000, 97000, []);
      undo(3000);
      await check('取り消した', 100000, 97000, [3000]);
      a.cardRepository.setCardType('A', CardType.credit);
      await check('クレジットに戻した', 100000, 97000, [3000]);
    });
  });

  group('1 通の確定を、何回かに分けて済ませる（R3・R7）', () {
    // A 30,000・B 10,000・C 5,000 を見込みで引いてから、1 枚にまとめ、合計 45,000 の確定が届く。
    // どの順番で取り消しても、月末は 100000 − 45000 = 55000 のまま。待ちは、取り消した分の合計（1 通の残り）
    const amounts = [30000, 10000, 5000];
    for (final order in const [[0, 1, 2], [0, 2, 1], [1, 0, 2], [1, 2, 0], [2, 0, 1], [2, 1, 0]]) {
      test('3 枚分を引いてからまとめて、${[for (final i in order) amounts[i]].join('→')} の順に取り消す', () async {
        await start();
        for (final (i, card) in ['A', 'B', 'C'].indexed) {
          buy(card, amounts[i], nov(12 + i));
          pay(amounts[i]);
        }
        await check('引いた', 55000, 55000, []);
        for (final card in ['B', 'C']) {
          expect(a.renameOrMergeCard(card, 'A'), isNull);
        }
        bank('b1', 'A', 45000);
        await check('合計の確定が届いた', 55000, 55000, []);
        var back = 0;
        for (final i in order) {
          undo(amounts[i]);
          back += amounts[i];
          await check('${amounts[i]} を取り消した', 55000 + back, 55000, [back]);
        }
        lose('b1')();
        pay(45000);
        await check('確定の方で引いた', 55000, 55000, []);
        lose('b1');
        await check('その確定がなくなった', 55000, 55000, []);
      });
    }

    // A の請求: 買い物 3,000 ＋ 11 月の定期 980 ＝ 3,980。引いたあとで、定期を口座払いに直す（11/5・12/5 に落ちる）。
    // 12 月の定期 980 はまだなので、月末は、どちらの確定でも 100000 − 3980 − 980 = 95040
    for (final amount in [3000, 3980]) {
      test('見込みを引いて定期を動かしたあとに、$amount の確定が届いてから、取り消す', () async {
        await start(DateTime(2026, 11, 1, 9));
        buy('A', 3000, nov(20));
        a.addSubscription(title: '動画', amount: 980, payDay: 5, method: 'A', startMonth: nov(1), endMonth: dec(1));
        pay(3980);
        a.setSubscriptionMethod(a.subscriptions.single.id, '');
        await check('引いて、定期を動かした', 96020, 95040, [980]);
        bank('b1', 'A', amount);
        await check('確定が届いた', 96020, 95040, [980]);
        undo(3980);
        // 3,000 の確定には定期が入っていないので、11 月の定期もまだに戻る。3,980 なら、入っている
        await check('取り消した', 100000, 95040, amount == 3000 ? [3000, 980, 980] : [3980, 980]);
        lose('b1')();
        await check('確定がなくなって戻った', 100000, 95040, amount == 3000 ? [3000, 980, 980] : [3980, 980]);
      });

      test('同じ。$amount の確定がなくなっている間に取り消して、確定が戻る', () async {
        await start(DateTime(2026, 11, 1, 9));
        buy('A', 3000, nov(20));
        a.addSubscription(title: '動画', amount: 980, payDay: 5, method: 'A', startMonth: nov(1), endMonth: dec(1));
        pay(3980);
        a.setSubscriptionMethod(a.subscriptions.single.id, '');
        bank('b1', 'A', amount);
        final back = lose('b1');
        await check('確定がなくなった', 96020, 95040, [980]);
        undo(3980);
        await check('取り消した', 100000, 95040, [3000, 980, 980]); // 確定が無いので、見込みの 3,000 と、口座払いの 2 か月ぶん
        back();
        await check('確定が戻った', 100000, 95040, amount == 3000 ? [3000, 980, 980] : [3980, 980]);
      });
    }

    // 確定 2,480 ＝ 買い物 1,500 ＋ 11 月の定期 980。定期は口座払いに直してある（12 月の 980 はまだ）。
    // 月末は、いつも 100000 − 2480 − 980 = 96540
    test('確定がなくなっている間に、入っていた定期を引いた。確定が何度戻っても、その分は引かない', () async {
      await start(DateTime(2026, 11, 1, 9));
      buy('A', 1500, nov(20));
      a.addSubscription(title: '動画', amount: 980, payDay: 5, method: 'A', startMonth: nov(1), endMonth: dec(1));
      bank('b1', 'A', 2480);
      a.setSubscriptionMethod(a.subscriptions.single.id, '');
      await check('確定のあとで、定期を動かした', 100000, 96540, [2480, 980]);
      var back = lose('b1');
      await check('確定がなくなった', 100000, 96540, [1500, 980, 980]);
      final first = a.pendingDraws.firstWhere((d) => d.date.month == 11);
      expect(a.applyDraw(first.id, 980), isTrue);
      await check('11 月の定期を引いた', 99020, 96540, [1500, 980]);
      back();
      await check('確定が戻った', 99020, 96540, [1500, 980]); // 2480 − 980
      back = lose('b1');
      await check('またなくなった', 99020, 96540, [1500, 980]);
      back();
      await check('また戻った', 99020, 96540, [1500, 980]);
      undo(980);
      await check('定期を取り消した', 100000, 96540, [2480, 980]);
      pay(2480);
      await check('確定で引いた', 97520, 96540, [980]);
    });
  });

  group('確定がなくなっている間に引いて、確定が戻る', () {
    // 確定 2,480 ＝ 買い物 1,500 ＋ 11 月の定期 980。定期は B に直してある。どう引いても、合わせて 2,480（月末 97520）
    test('見込みの方で引いた分だけ、戻ってきた確定から外す', () async {
      await start();
      buy('A', 1500, nov(20));
      a.addSubscription(title: '動画', amount: 980, payDay: 5, method: 'A', startMonth: nov(1), endMonth: nov(1));
      bank('b1', 'A', 2480);
      a.setSubscriptionMethod(a.subscriptions.single.id, 'B');
      await check('定期を動かした', 100000, 97520, [2480]);
      for (final (first, other) in [(1500, 980), (980, 1500)]) {
        final back = lose('b1');
        await check('確定がなくなった', 100000, 97520, [1500, 980]);
        pay(first);
        await check('$first を引いた', 100000 - first, 97520, [other]);
        back();
        await check('確定が戻った', 100000 - first, 97520, [other]);
        undo(first);
        await check('$first を取り消した', 100000, 97520, [2480]);
      }
    });

    // 2 通 1,500・980 で 2,480。1 通だけ戻った間も、全部戻ったあとも、引いた 980 をもう一度引かない・2 通の両方から外さない
    test('1 つの請求に 2 通の確定: 1 通ずつ戻っても、引いた分を外すのは 1 回だけ', () async {
      for (final order in const [['b1', 'b2'], ['b2', 'b1']]) {
        await start(DateTime(2026, 11, 1, 9));
        buy('A', 1500, nov(20));
        a.addSubscription(title: '動画', amount: 980, payDay: 5, method: 'A', startMonth: nov(1), endMonth: nov(1));
        bank('b1', 'A', 1500);
        bank('b2', 'A', 980);
        a.setSubscriptionMethod(a.subscriptions.single.id, '');
        await check('$order 定期を口座払いに直した', 100000, 97520, [1500, 980]);
        final back = {'b1': lose('b1'), 'b2': lose('b2')};
        await check('$order 2 通ともなくなった', 100000, 97520, [1500, 980]);
        pay(980);
        await check('$order 定期を引いた', 99020, 97520, [1500]);
        for (final id in order) {
          back[id]!();
        }
        await check('$order 2 通とも戻った', 99020, 97520, [1500]);
        undo(980);
        await check('$order 取り消した', 100000, 97520, [1500, 980]);
      }
    });
  });

  group('引いた確定がなくなる・消す（R4）', () {
    test('本人が消した確定: 請求をもう一度聞かない。取り消せば聞く。戻せば元どおり', () async {
      await start();
      buy('A', 3000, nov(12));
      bank('b1', 'A', 3200); // 通知の来ない 200 円の利用があった
      pay(3200);
      await check('引いた', 96800, 96800, []);
      a.removePayment(row('b1').id);
      await check('消した', 96800, 96800, []);
      a.restorePayment(trashed('b1').id);
      await check('ゴミ箱から戻した', 96800, 96800, []);
      a.removePayment(row('b1').id);
      undo(3200);
      await check('消してから取り消した', 100000, 97000, [3000]); // 確定が無いので、見込みの 3,000
      a.restorePayment(trashed('b1').id);
      await check('そのあとで戻した', 100000, 96800, [3200]);
    });

    test('ローンの請求元の確定も同じ。同じ月のもう 1 通は、消しても残る', () async {
      await start();
      a.addLoan(name: 'バイク', principal: 24000, totalCount: 12, startMonth: nov(1), payDay: 26); // 最初の引き落としは 12/26
      a.updateLoan(a.loans.single.id, (l) => l.copyWith(bankBillingNames: ['ジャックス']));
      await check('見込み', 100000, 98000, [2000]); // 24,000 ÷ 12。12/26 は土曜なので、12/28 に落ちた
      bank('l1', 'ジャックス', 2300, dec(26));
      pay(2300);
      await check('確定で引いた', 97700, 97700, []);
      bank('l2', 'ジャックス', 800, dec(26));
      await check('もう 1 通届いた', 97700, 96900, [800]);
      a.removePayment(row('l1').id);
      await check('引いた方を消した', 97700, 96900, [800]);
      a.restorePayment(trashed('l1').id);
      await check('戻した', 97700, 96900, [800]);
      undo(2300);
      await check('取り消した', 100000, 96900, [2300, 800]);
    });
  });

  // 三井OLIVE（28 日払い）: 30,000。Amazonマスター: 10,000（三井の 1 通で引かれる）。確定 40,000 を引いた → 60,000
  group('三井住友と Amazonマスターを合わせた確定を引いて、本人が消したら', () {
    Future<void> smbc() async {
      await start();
      now = DateTime(2026, 12, 30, 10);
      buy('三井OLIVE', 30000, nov(12));
      buy('Amazonマスター', 10000, nov(13));
    }

    test('どちらの分も、もう一度聞かない', () async {
      await smbc();
      bank('b1', '三井OLIVE', 40000, dec(28));
      pay(40000);
      await check('引いた', 60000, 60000, []);
      a.removePayment(row('b1').id);
      await check('消した', 60000, 60000, []);
      undo(40000);
      await check('取り消したら、両方をまた聞く', 100000, 60000, [30000, 10000]);
    });

    // 三井の見込み 30,000 だけを引いてから（70,000）、確定 40,000 が届いた。残り 10,000 はまだ
    test('見込みで引いたのが三井の分だけなら、Amazon の分はまだ聞く', () async {
      await smbc();
      pay(30000);
      bank('b1', '三井OLIVE', 40000, dec(28));
      await check('確定が届いた', 70000, 60000, [10000]);
      a.removePayment(row('b1').id);
      await check('消した', 70000, 60000, [10000]);
    });
  });

  // A: 11/12 に 3,000。確定が 2 通（1,000 と 2,000）来て、1,000 の方だけ引いた → 99,000。引いた方を消しても、2,000 はまだ
  test('1 つの請求に来た 2 通の確定の、引いた方を消しても、もう 1 通はまだ聞く', () async {
    await start();
    buy('A', 3000, nov(12));
    bank('b1', 'A', 1000);
    bank('b2', 'A', 2000);
    pay(1000);
    await check('1 通を引いた', 99000, 97000, [2000]);
    a.removePayment(row('b1').id);
    await check('引いた方を消した', 99000, 97000, [2000]);
  });

  // A 10,000 と B 20,000 を見込みで引いてからまとめ、合計の確定 30,000 が来た（70,000）。A の分を取り消し、その 10,000 は確定の方で引く。
  // それから B の分を取り消す → 90,000 で、確定の残り 20,000 はまだ。確定を消すと、どの分が残っているのか分からないので、請求の見込みを聞く
  test('一部だけ引いてある確定を消しても、まだの分は消えない', () async {
    await start();
    buy('A', 10000, nov(12));
    buy('B', 20000, nov(12));
    pay(10000);
    pay(20000);
    expect(a.renameOrMergeCard('B', 'A'), isNull);
    bank('b1', 'A', 30000);
    await check('確定が届いた', 70000, 70000, []);
    undo(10000);
    pay(10000);
    undo(20000);
    await check('確定の 10,000 だけ引いてある', 90000, 70000, [20000]);
    a.removePayment(row('b1').id);
    expect(a.pendingDraws, isNotEmpty);
    expect(a.thisMonthBalance, lessThanOrEqualTo(70000)); // 月末を多く見せない
  });

  // A: 3,000。確定 b1 3,000 がなくなり、訂正の確定 b2 2,900 が来た。b2 を引いて（97,100）消しても、もう一度聞かない。
  // （なくなった b1 は「まだ」だが、b2 とは別々に来た 1 通ずつで、合わせて 1 つの請求だったのではない）
  test('訂正の確定を引いて消したら、訂正の前の確定が「まだ」でも、もう一度聞かない', () async {
    await start();
    buy('A', 3000, nov(12));
    bank('b1', 'A', 3000);
    lose('b1');
    bank('b2', 'A', 2900);
    pay(2900);
    await check('b2 を引いた', 97100, 97100, []);
    a.removePayment(row('b2').id);
    await check('b2 を消した', 97100, 97100, []);
  });

  // 口座払いのローン 10,000（頭金 5,000 も同じ日。26 日は土曜なので、どちらも 12/28）。請求元の確定は 15,000 の 1 通。引いて（85,000）消しても、月々も頭金も聞かない。
  // そのあと、同じ月に別の 1 通（手数料 500）が届いたら、それは聞く
  test('ローンの請求元の確定を引いて消しても、月々・頭金をもう一度聞かない。別の 1 通は聞く', () async {
    await start();
    a.addLoan(name: 'バイク', principal: 120000, totalCount: 12, startMonth: nov(1), payDay: 26, downPayment: 5000, downPaymentDate: dec(28));
    a.updateLoan(a.loans.single.id, (l) => l.copyWith(bankBillingNames: ['ジャックス']));
    expect([for (final d in a.pendingDraws) d.amount]..sort(), [5000, 10000]);
    bank('b1', 'ジャックス', 15000, dec(28));
    pay(15000);
    await check('引いた', 85000, 85000, []);
    a.removePayment(row('b1').id);
    await check('消した', 85000, 85000, []);
    bank('b2', 'ジャックス', 500, dec(28));
    await check('別の 1 通が届いた', 85000, 84500, [500]);
  });

  group('メールがなくなった明細を、残す・残さない', () {
    test('引いた請求の利用は残す: 引いたのを取り消したら、引いた額をまた聞く', () async {
      await start();
      usage('u1', 'A', 3000, nov(12));
      usage('u2', 'A', 5000, nov(13));
      pay(8000);
      final back = lose('u1');
      await check('引いた請求の利用のメールがなくなった', 92000, 92000, []);
      undo(8000);
      await check('取り消した', 100000, 92000, [8000]);
      back();
      await check('メールが戻った', 100000, 92000, [8000]);
    });

    test('引いた確定は残す: 取り消したあとも、確定の額で聞く', () async {
      await start();
      buy('A', 3000, nov(12));
      bank('b1', 'A', 3200);
      pay(3200);
      lose('b1');
      await check('引いた確定のメールがなくなった', 96800, 96800, []);
      undo(3200);
      await check('取り消した', 100000, 96800, [3200]);
    });

    test('見込みの方で一部を引いただけの確定は、残さない（残りは見込みに戻る）', () async {
      await start(DateTime(2026, 11, 1, 9));
      buy('A', 10000, nov(12));
      a.addSubscription(title: '家賃', amount: 20000, payDay: 5, method: '', startMonth: nov(1), endMonth: nov(1));
      pay(10000);
      a.setSubscriptionMethod(a.subscriptions.single.id, 'A');
      await check('A を引いて、口座払いの定期を A に直した（別の 1 件として聞く）', 90000, 70000, [20000]);
      bank('b1', 'A', 31000);
      await check('31,000 の確定が届いた', 90000, 69000, [21000]); // 31000 − 10000
      final back = lose('b1');
      await check('なくなった', 90000, 70000, [20000]);
      back();
      await check('戻った', 90000, 69000, [21000]);
    });

    // A の確定 8,000 ＝ 買い物 5,000 ＋ 定期 3,000。定期を B に直してから引く
    test('引いた確定を消しても、ほかのカードに直した定期は済んだまま。取り消したら、両方まだに戻る', () async {
      await start();
      buy('A', 5000, nov(12));
      a.addSubscription(title: '動画', amount: 3000, payDay: 5, method: 'A', startMonth: nov(1), endMonth: nov(1));
      bank('b1', 'A', 8000);
      a.setSubscriptionMethod(a.subscriptions.single.id, 'B');
      pay(8000);
      await check('引いた', 92000, 92000, []);
      a.removePayment(row('b1').id);
      await check('確定を消した', 92000, 92000, []);
      undo(8000);
      await check('取り消した', 100000, 92000, [5000, 3000]);
    });

    // A の確定 5,980 ＝ 通知のある買い物 5,000 ＋ 定期 980
    test('まだの確定の中身の通知がなくなってから、残りの定期をほかのカードに直しても、もう一度聞かない', () async {
      await start();
      usage('u1', 'A', 5000, nov(12));
      a.addSubscription(title: '動画', amount: 980, payDay: 5, method: 'A', startMonth: nov(1), endMonth: nov(1));
      bank('b1', 'A', 5980);
      final back = lose('u1');
      await check('買い物の通知がなくなった', 100000, 94020, [5980]);
      a.setSubscriptionMethod(a.subscriptions.single.id, 'B');
      await check('定期を B に直した', 100000, 94020, [5980]);
      back();
      await check('通知が戻った', 100000, 94020, [5980]);
    });
  });

  group('同じ内容の利用（R5・R6 の類似）', () {
    test('通知のあとで足した、同じ日・同じ額の手入力は、通知がなくなって戻っても残る', () async {
      await start();
      usage('u1', 'A', 3000, nov(12));
      buy('A', 3000, nov(12)); // 別の買い物
      await check('2 件', 100000, 94000, [6000]);
      for (var i = 0; i < 2; i++) {
        final back = lose('u1');
        await check('通知がなくなった', 100000, 97000, [3000]);
        back();
        await check('戻った', 100000, 94000, [6000]);
      }
    });

    // A と B の、同じ時刻・同じ額の利用。まとめたあとで片方を消す・分割にする。もう片方は、内容が同じでも別の買い物
    for (final what in ['消した', '分割にした']) {
      test('まとめた 2 枚の同じ内容の利用: 片方を$what。もう片方は、なくなって戻っても残る', () async {
        await start();
        usage('u1', 'A', 3000, nov(12));
        usage('u2', 'B', 3000, nov(12));
        expect(a.renameOrMergeCard('B', 'A'), isNull);
        put('u2', 'A', 3000, nov(12), PaymentSource.usage); // カード会社の表記も同じになった
        fetch();
        await check('まとめた', 100000, 94000, [6000]);
        what == '消した' ? a.removePayment(row('u1').id) : a.convertPaymentToInstallment(row('u1').id, 2);
        final rest = 3000 + (what == '消した' ? 0 : a.installments.single.monthlyAmount); // 分割の 1 回目も 12/10 に落ちる
        await check(what, 100000, 100000 - rest, [rest]);
        final back = lose('u2');
        await check('もう片方のメールがなくなった', 100000, 100000 - rest + 3000, [if (rest > 3000) rest - 3000]);
        back();
        await check('戻った', 100000, 100000 - rest, [rest]);
      });
    }
  });

  group('同じ内容の確定（R5）', () {
    test('3 枚の、同じ日・同じ額の確定を 1 枚にまとめても、3 通のまま', () async {
      await start();
      for (final (i, card) in ['A', 'B', 'C'].indexed) {
        buy(card, 3000, nov(12 + i));
        bank('b$i', card, 3000);
      }
      pay(3000);
      await check('1 通を引いた', 97000, 91000, [3000, 3000]); // 97000 − 6000
      for (final card in ['B', 'C']) {
        expect(a.renameOrMergeCard(card, 'A'), isNull);
        for (final id in mails.keys.toList()) {
          if (mails[id]!.cardName == card) put(id, 'A', 3000, dec(10), PaymentSource.bank); // 銀行の表記が同じになった
        }
        await check('$card をまとめた', 97000, 91000, [3000, 3000]);
      }
      for (final order in const [['b2', 'b1', 'b0'], ['b1', 'b0', 'b2'], ['b0', 'b2', 'b1']]) {
        fetch(order);
        await check('$order の順に取得し直した', 97000, 91000, [3000, 3000]);
      }
      for (final id in ['b0', 'b1', 'b2']) {
        lose(id)();
        await check('$id がなくなって戻った', 97000, 91000, [3000, 3000]);
      }
      pay(3000);
      pay(3000);
      await check('全部引いた', 91000, 91000, []);
    });
  });

  group('確定がなくなって、違う額で戻る（R8）', () {
    // A の確定 5,980 ＝ 買い物 5,000 ＋ 定期 980。定期を B に直したあとで、確定がなくなった。どれも、引かれるのは合わせて 5,980
    for (final amount in [5980, 5000]) {
      test('$amount で戻った', () async {
        await start();
        buy('A', 5000, nov(12));
        a.addSubscription(title: '動画', amount: 980, payDay: 5, method: 'A', startMonth: nov(1), endMonth: nov(1));
        bank('b1', 'A', 5980);
        a.setSubscriptionMethod(a.subscriptions.single.id, 'B');
        await check('定期を動かした', 100000, 94020, [5980]);
        lose('b1');
        await check('確定がなくなった', 100000, 94020, [5000, 980]);
        bank('b1', 'A', amount);
        await check('戻った', 100000, 94020, amount == 5980 ? [5980] : [5000, 980]);
      });
    }

    test('同じ月に確定が 2 通届いたら、額のちょうど合う請求に、1 通ずつ', () async {
      // B の買い物 3,000 を引いたあとで、口座払いの定期 1,980（11 月ぶん）を B に直した → 別の 1 件として聞く
      for (final order in const [[3000, 1980], [1980, 3000], [3500, 1980]]) {
        await start(DateTime(2026, 11, 1, 9));
        buy('B', 3000, nov(20));
        a.addSubscription(title: '動画', amount: 1980, payDay: 5, method: '', startMonth: nov(1), endMonth: nov(1));
        pay(3000);
        a.setSubscriptionMethod(a.subscriptions.single.id, 'B');
        await check('$order 定期を動かした', 97000, 95020, [1980]);
        for (final (i, amount) in order.indexed) {
          bank('b$i', 'B', amount);
        }
        await check('$order 2 通届いた', 97000, 95020, [1980]); // 3,000 の方は、もう引いてある
      }
    });
  });

  group('Amazon の注文', () {
    test('カードの通知がなくなったら、注文の方で数える。戻ったら、通知の方で', () async {
      await start();
      a.setCardPaymentDay('Amazonマスター', 10);
      usage('amazon#1', 'Amazonマスター', 4000, nov(12));
      await check('注文', 100000, 96000, [4000]);
      usage('c1', 'A', 4000, nov(12));
      a.moveAmazonPaymentTo(row('amazon#1').id, 'A');
      await check('A で払った注文だと直した（通知の方で数える）', 100000, 96000, [4000]);
      expect(row('amazon#1').infoOnly, isTrue);
      final back = lose('c1');
      await check('通知がなくなった', 100000, 96000, [4000]);
      back();
      await check('通知が戻った', 100000, 96000, [4000]);
      expect(a.payments.where((p) => !p.infoOnly), hasLength(1));
    });
  });

  // 同じ内容（カード・額・日時）で、ID だけが違うメール。どちらか 1 件だけを数える
  group('送り直しのメール', () {
    List<String> ids() => [for (final p in a.payments) p.sourceId]..sort();

    test('初めてなら、先に届いた方を残す（取得した順番によらない）', () async {
      await start();
      put('u2', 'A', 3000, nov(12), PaymentSource.usage);
      put('u1', 'A', 3000, nov(12), PaymentSource.usage);
      received['u1'] = nov(14); // u2 の方が先に届いた
      for (final order in [['u1', 'u2'], ['u2', 'u1']]) {
        await start();
        put('u2', 'A', 3000, nov(12), PaymentSource.usage);
        put('u1', 'A', 3000, nov(12), PaymentSource.usage);
        received['u1'] = nov(14);
        fetch(order);
        expect(ids(), ['u2'], reason: '$order');
        await check('$order', 100000, 97000, [3000]);
      }
    });

    test('前のメールがなくなって、送り直しだけになったら、メモと請求の行き先を引き継ぐ', () async {
      await start();
      usage('u1', 'A', 3000, nov(12));
      a.setPaymentNote(row('u1').id, 'スーパー');
      final id = row('u1').id;
      mails.remove('u1');
      usage('u2', 'A', 3000, nov(12));
      expect((row('u2').id, row('u2').note), (id, 'スーパー'));
      await check('u2 に替わった', 100000, 97000, [3000]);
    });

    test('なくなっていた前のメールと送り直しが、同時に見つかったら、記録のある前の方を残す', () async {
      await start();
      usage('u1', 'A', 3000, nov(12));
      a.setPaymentNote(row('u1').id, 'スーパー');
      lose('u1');
      expect(ids(), isEmpty);
      put('u1', 'A', 3000, nov(12), PaymentSource.usage);
      put('u2', 'A', 3000, nov(12), PaymentSource.usage);
      received['u2'] = nov(11); // 送り直しの方が、受信の時刻は前
      fetch(['u2', 'u1']);
      expect([for (final p in a.payments) (p.sourceId, p.note)], [('u1', 'スーパー')]);
      await check('u1 が戻った', 100000, 97000, [3000]);
    });

    test('時刻が読み直されて、送り直しと同じ内容になっても、いまある方を残す', () async {
      await start();
      usage('u1', 'A', 3000, nov(12));
      a.setPaymentNote(row('u1').id, 'スーパー');
      put('u1', 'A', 3000, nov(12).add(const Duration(hours: 5)), PaymentSource.usage);
      put('u2', 'A', 3000, nov(12).add(const Duration(hours: 5)), PaymentSource.usage);
      received['u2'] = nov(11);
      fetch(['u2', 'u1']);
      expect([for (final p in a.payments) (p.sourceId, p.note)], [('u1', 'スーパー')]);
      await check('u1 のまま', 100000, 97000, [3000]);
    });

    test('同じ 1 通が 2 回読まれても 1 件', () async {
      await start();
      usage('u1', 'A', 3000, nov(12));
      fetch(['u1', 'u1']);
      await check('1 件', 100000, 97000, [3000]);
    });

    test('メールの ID を記録していない以前の明細と、同じ内容のメールは、1 件に数える', () async {
      await start(DateTime(2026, 11, 1, 9));
      a.cardRepository.setCardType('D', CardType.debit);
      usage('u1', 'D', 3000, nov(12)); // デビットなので、メールがなくても残す明細
      final map = jsonDecode(a.exportJson()) as Map<String, dynamic>;
      ((map['payments'] as List).single as Map)
        ..['sourceId'] = ''
        ..remove('mailReceivedAt');
      await a.importJson(jsonEncode(map));
      fetch();
      expect(ids(), ['']);
      await check('1 件のまま', 97000, 97000, []);
    });
  });

  // A: 買い物 3,000（手入力）→ 通知 u1 に置き換わった。本人が入れた買い物なので、まだの明細でも、メールを捨てたあとも残す
  test('手入力から置き換わった利用は、クレジットのまだの分でも、メールがなくなったあとも残る', () async {
    await start();
    buy('A', 3000, nov(12));
    usage('u1', 'A', 3000, nov(12));
    expect(a.payments.single.sourceId, 'u1');
    final back = lose('u1');
    await check('メールを捨てた', 100000, 97000, [3000]);
    back();
    await check('戻った', 100000, 97000, [3000]);
  });

  group('以前の版で引いた確定がもう無いデータ（R4 の移行）', () {
    late Map<String, dynamic> removed;
    // A・B とも 3,000 の請求。A の確定 [bankAmount] を引いてから、確定の明細がなくなった（以前の版は、明細も消していた）
    Future<void> old({required int bankAmount, required String label, bool trash = false}) async {
      await start();
      buy('A', 3000, nov(12));
      buy('B', 3000, nov(13));
      bank('b1', 'A', bankAmount);
      pay(bankAmount);
      final json = jsonDecode(a.exportJson()) as Map<String, dynamic>;
      json['version'] = 4;
      for (final key in ['rowPayments', 'rowTraces', 'keptRows']) {
        expect(json.containsKey(key), isTrue);
        json.remove(key);
      }
      final gone = (json['payments'] as List).firstWhere((p) => p['sourceId'] == 'b1');
      (json['payments'] as List).remove(gone);
      if (trash) (json['trashedPayments'] as List).add(gone);
      (json['balanceHistory'] as List).single['label'] = label;
      mails.clear();
      await a.importJson(jsonEncode(json));
    }

    // いまの家計データを、以前の版が書いた形にして、確定 b1 の明細を抜く（以前の版は、メールがなくなると消していた）
    Map<String, dynamic> asOld() {
      final json = jsonDecode(a.exportJson()) as Map<String, dynamic>..['version'] = 4;
      for (final key in ['rowPayments', 'rowTraces', 'keptRows']) {
        json.remove(key);
      }
      final gone = (json['payments'] as List).firstWhere((p) => p['sourceId'] == 'b1') as Map<String, dynamic>;
      (json['payments'] as List).remove(gone);
      removed = gone;
      return json;
    }

    List<DrawReflection> hints() => [for (final d in a.pendingDraws) a.session.calc.pending.reflectionOf(d)];

    test('カードと額が合う請求が 1 つだけなら、済んだことにする', () async {
      await old(bankAmount: 3000, label: 'A');
      await check('A は済み・B はまだ', 97000, 94000, [3000]);
      expect(a.pendingDraws.single.label, contains('B'));
      expect(hints(), isNot(contains(DrawReflection.maybeDrawn)));
      undo(3000);
      await check('取り消したら、A もまだに戻る', 100000, 94000, [3000, 3000]);
    });

    test('ゴミ箱にある確定なら、額が違っても、その請求', () async {
      await old(bankAmount: 3200, label: '引き落とし', trash: true);
      await check('A は済み', 96800, 93800, [3000]);
      expect(a.pendingDraws.single.label, contains('B'));
    });

    test('どちらの請求か決められなければ、決めつけずに知らせる。まとめて引く方には入れない', () async {
      await old(bankAmount: 3000, label: '引き落とし');
      await check('どちらも聞く', 97000, 91000, [3000, 3000]);
      expect(hints(), [DrawReflection.maybeDrawn, DrawReflection.maybeDrawn]);
      expect(a.applyLikelyNotIncludedDraws().count, 0);
      a.skipDraw(a.pendingDraws.firstWhere((d) => d.label.contains('A')).id); // 本人が「A はもう引いた」と確かめた
      await check('A を確認した', 97000, 94000, [3000]);
    });

    test('済んだ印の無い記録では、済んだことにしない', () async {
      await start();
      buy('A', 3000, nov(12));
      bank('b1', 'A', 3000);
      pay(3000);
      final map = asOld()..['handledDrawIds'] = [];
      mails.clear();
      await a.importJson(jsonEncode(map));
      await check('聞く', 97000, 94000, [3000]);
    });

    // いまある確定 b2 3,000（まだ）の月に、3,000 を引いた記録（b1）がある。b2 は、b1 とは別の 1 通なので聞く
    test('いまある確定を、前に引いた記録で済んだことにしない', () async {
      await start();
      buy('A', 3000, nov(12));
      bank('b1', 'A', 3000);
      pay(3000);
      final map = asOld();
      mails.clear();
      final gone = Map<String, dynamic>.of(removed)..['id'] = 'p-b2'..['sourceId'] = 'b2';
      (map['payments'] as List).add(gone);
      put('b2', 'A', 3000, dec(10), PaymentSource.bank);
      await a.importJson(jsonEncode(map));
      await check('b2 は聞く', 97000, 94000, [3000]);
    });

    // A: 11/10 の 3,000 はまだ。12/10 の 5,000 には、確定が 2 通（3,000 と 2,000）来て、3,000 の方を引いた（97,000）。その明細を以前の版が消した。
    // 引いた日にいちばん近い請求は、2,000 の確定が来ている 12/10 の方なので、同じ額の 11/10 の分とは言えない
    test('引いた日にいちばん近い請求が別にあるなら、前の月の同じ額の請求を済んだことにしない', () async {
      await start(DateTime(2026, 11, 1, 9));
      buy('A', 3000, DateTime(2026, 10, 12));
      buy('A', 5000, nov(12));
      bank('b1', 'A', 3000);
      bank('b2', 'A', 2000);
      expect(a.applyDraw('bank:b1', 3000), isTrue);
      await check('引いた', 97000, 92000, [3000, 2000]);
      final map = asOld();
      mails.remove('b1');
      await a.importJson(jsonEncode(map));
      await check('11 月の分も聞く', 97000, 92000, [3000, 2000]);
    });

    test('ローンの請求元の確定も、額が合えば、その月の返済', () async {
      await start();
      a.addLoan(name: 'バイク', principal: 120000, totalCount: 12, startMonth: nov(1), payDay: 26);
      a.updateLoan(a.loans.single.id, (l) => l.copyWith(bankBillingNames: ['ジャックス']));
      bank('b1', 'ジャックス', 10000, dec(26));
      pay(10000);
      final map = asOld();
      mails.clear();
      await a.importJson(jsonEncode(map));
      await check('済んでいる', 90000, 90000, []);
    });

    test('ローンの確定がまだ来ている月は、前に引いた記録で済んだことにしない', () async {
      await start();
      a.addLoan(name: 'バイク', principal: 120000, totalCount: 12, startMonth: nov(1), payDay: 26);
      a.updateLoan(a.loans.single.id, (l) => l.copyWith(bankBillingNames: ['ジャックス']));
      bank('b1', 'ジャックス', 10000, dec(26));
      pay(10000);
      final map = asOld();
      mails.clear();
      (map['payments'] as List).add(Map<String, dynamic>.of(removed)..['id'] = 'p-b2'..['sourceId'] = 'b2');
      put('b2', 'ジャックス', 10000, dec(26), PaymentSource.bank);
      await a.importJson(jsonEncode(map));
      await check('b2 は聞く', 90000, 80000, [10000]);
    });

    test('額が違えば、同じカードでも決めつけない（知らせるのは、そのカードだけ）', () async {
      await old(bankAmount: 3200, label: 'A');
      await check('どちらも聞く', 96800, 90800, [3000, 3000]);
      expect({for (final d in a.pendingDraws) d.label.substring(0, 1): a.session.calc.pending.reflectionOf(d) == DrawReflection.maybeDrawn}, {'A': true, 'B': false});
    });
  });
}
