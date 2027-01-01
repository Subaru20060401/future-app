// 💡 「実際に引いた額」と「済んだと確かめた範囲」を混ぜない（GPT 第 7 回レビュー G1・G2・G2b・G3・G4。docs/bill-difference-proposal.md）。
//   期待値は、どれもコメントの計算から書いている（いまの出力の写しではない）。
//   残高 100,000 を 11/1 に入力。12/10 引き落としの A（10,000）を、12/29 に見込みで引いた（残高 90,000）ところから始める
import 'dart:convert';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/domain/household/history_rows.dart';
import 'package:my_counter_app/domain/pending/pending.dart' show PendingQueue;
import 'package:my_counter_app/domain/repositories/balance_repository.dart' show UndoOutcome;
import 'package:my_counter_app/domain/rules/card_type.dart';
import 'package:my_counter_app/domain/rules/difference_records.dart';

import 'support/bill_story.dart';
import 'support/old_app.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final x = BillStory();
  final since = differencesSince;
  setUp(() => differencesSince = dec(1));
  tearDown(() => differencesSince = since);

  Future<void> drawn({List<String> cards = const []}) async {
    await x.start(cards: cards);
    x.buy('A', 10000, nov(12));
    x.pay(10000);
  }

  PendingQueue pending() => x.a.session.calc.pending;

  Future<void> view(int balance, int end, List<int> due, String at, {List<int> over = const []}) async {
    await x.expectView(balance, end, due, at);
    expect([for (final d in pending().overpaidDraws) d.amount], over, reason: '$at: 多く引いた額');
  }

  /// 確認待ちの [amount] 円を、[actual] 円と打って引く
  void type(int amount, int actual) => expect(x.a.applyDraw(x.a.pendingDraws.singleWhere((d) => d.amount == amount).id, actual), isTrue);
  void giveBack() => expect(x.a.balanceRepository.returnOverpaid(pending().overpaidDraws.single), isTrue);
  void undoEntry(int amount) =>
      expect(x.a.balanceRepository.undoBalanceEntry(x.a.balanceHistory.firstWhere((e) => e.amount == amount).id), UndoOutcome.done);

  /// 履歴を [count] 行増やす（1 円ずつ引く）
  void fill(int count) {
    for (var i = 0; i < count; i++) {
      x.a.subtractFromBalance(1);
    }
  }

  /// 公開中の版で開いて保存し直し、いまの版に戻る。[change]: 公開中の版での操作（書き出しの表を書き換える）
  Future<void> throughPublished([void Function(Map<String, dynamic> m)? change]) async {
    final m = toVersion1(jsonDecode(x.a.exportJson()) as Map<String, dynamic>);
    change?.call(m);
    await x.a.importJson(jsonEncode(m));
  }

  group('G1: 履歴が増えても、引いた額・戻した額を失わない', () {
    // 確定 6,000 ＋ 8,000 ＝ 14,000。10,000 はもう引いてあるので、残りは 4,000 だけ
    for (final (how, change) in <(String, void Function())>[
      ('2 通ともなくなって戻る', () {
        x.mails.clear();
        x.fetch();
        x.bank('b1', 'A', 6000);
        x.bank('b2', 'A', 8000);
      }),
      ('逆の順に戻る', () {
        x.mails.clear();
        x.fetch();
        x.bank('b2', 'A', 8000);
        x.bank('b1', 'A', 6000);
      }),
      ('1 通ずつなくなって戻る', () {
        x.lose('b1');
        x.bank('b1', 'A', 6000);
        x.lose('b2');
        x.bank('b2', 'A', 8000);
      }),
      ('名前を変えてから、なくなって戻る', () {
        x.a.mergeCardName('A', '新しいA');
        x.mails.clear();
        x.fetch();
        x.bank('b1', 'A', 6000);
        x.bank('b2', 'A', 8000);
      }),
      ('2 通の代わりに 1 通が届く', () {
        for (final id in ['b1', 'b2']) {
          if (x.a.payments.any((p) => p.sourceId == id)) x.delete(id);
        }
        x.mails.clear();
        x.bank('b3', 'A', 14000);
      }),
    ]) {
      test('見込みで引いた 1 回が 2 通にまたがる: $how', () async {
        await drawn();
        x.bank('b1', 'A', 6000);
        x.bank('b2', 'A', 8000);
        await view(90000, 86000, [4000], '2 通が届いた');
        fill(305);
        await view(89695, 85695, [4000], '履歴が増えた'); // 90,000 − 305
        change();
        await view(89695, 85695, [4000], how);
        x.pay(4000);
        await view(85695, 85695, [], '残りを引いた');
        fill(305);
        change();
        await view(85390, 85390, [], 'もう一度: $how'); // 85,695 − 305
      });
    }

    test('残すのは、済んだ支払いの額の行と、残高に戻した行だけ。ほかは、新しい方から 300 件', () async {
      await drawn();
      x.bank('b1', 'A', 8000);
      giveBack(); // 92,000
      x.a.addDeposit(5);
      fill(310);
      expect(x.a.balanceHistory.length, kRecentHistoryRows + 2);
      expect([for (final e in x.a.balanceHistory.skip(300)) e.amount], [2000, 10000]);
      undoEntry(2000); // 戻したのも、まだ取り消せる
      await view(89695, 89695, [], '戻したのを取り消した', over: [2000]); // 100,000 − 10,000 + 5 − 310
      undoEntry(10000);
      await view(99695, 91695, [8000], '見込みを取り消した');
      fill(1);
      expect(x.a.balanceHistory.length, kRecentHistoryRows, reason: '取り消した行は残らない');
    });

    test('公開中の版が 300 件より古い行を消しても、控えから戻す。本人が取り消した行は戻さない', () async {
      await drawn();
      x.bank('b1', 'A', 6000);
      x.bank('b2', 'A', 8000);
      fill(305);
      // 公開中の版で 1 円引いた（300 件より古い行は消える）
      await throughPublished((m) {
        final rows = m['balanceHistory'] as List;
        rows.insert(0, {...rows.first as Map, 'id': 'z', 'at': x.now.add(const Duration(minutes: 1)).toIso8601String()});
        rows.removeRange(300, rows.length);
        m['currentBalance'] = (m['currentBalance'] as int) - 1;
      });
      expect([for (final e in x.a.balanceHistory.skip(300)) e.amount], [10000]);
      x.mails.clear();
      x.fetch();
      x.bank('b1', 'A', 6000);
      x.bank('b2', 'A', 8000);
      await view(89694, 85694, [4000], '取り直した'); // 90,000 − 306
      // 公開中の版で、見込みの 10,000 円を取り消してから、1 円を引いた
      await throughPublished((m) {
        final rows = m['balanceHistory'] as List..removeWhere((e) => (e as Map)['amount'] == 10000);
        (m['handledDrawIds'] as List).removeWhere((id) => (id as String).startsWith('card:'));
        rows.insert(0, {...rows.first as Map, 'id': 'y', 'at': x.now.add(const Duration(minutes: 2)).toIso8601String()});
        rows.removeRange(300, rows.length);
        m['currentBalance'] = (m['currentBalance'] as int) + 10000 - 1;
      });
      expect(x.a.balanceHistory.any((e) => e.amount == 10000), isFalse);
      await view(99693, 85693, [6000, 8000], '見込みを取り消した'); // 100,000 − 307
    });

    test('残高に戻した行が公開中の版で消えても、戻したまま。本人が取り消したのなら、多く引いたに戻る', () async {
      await drawn();
      x.bank('b1', 'A', 8000);
      giveBack(); // 92,000
      fill(305);
      await throughPublished((m) => (m['balanceHistory'] as List).length = 300);
      x.fetch();
      await view(91695, 91695, [], '消えた'); // 92,000 − 305
      x.now = x.now.add(const Duration(days: 1));
      x.bank('b1', 'A', 7000);
      giveBack();
      await view(92695, 92695, [], '7,000 に直って、1,000 円を戻した');
      await throughPublished((m) {
        (m['balanceHistory'] as List).removeWhere((e) => (e as Map)['amount'] == 1000);
        m['currentBalance'] = (m['currentBalance'] as int) - 1000;
      });
      x.fetch();
      await view(91695, 91695, [], '公開中の版で、戻したのを取り消した', over: [1000]);
    });
  });

  group('公開中の版で保存し直しても、いまの版で届いた確定は、差額を聞く', () {
    test('メールがなくなっていた確定が、別の確定のあとで戻る', () async {
      await x.start();
      x.buy('A', 10000, nov(12));
      x.bank('b1', 'A', 12000);
      x.lose('b1');
      x.pay(10000);
      await throughPublished();
      x.bank('b2', 'A', 11000);
      await view(90000, 89000, [1000], 'b2 が届いた');
      x.bank('b1', 'A', 12000);
      await view(90000, 77000, [1000, 12000], 'b1 が戻った'); // 100,000 − 23,000
    });

    test('ゴミ箱にあった確定を戻す', () async {
      await x.start();
      x.buy('A', 10000, nov(12));
      x.bank('b1', 'A', 12000);
      x.delete('b1');
      x.pay(10000);
      await throughPublished();
      await view(90000, 90000, [], '保存し直した');
      x.a.restorePayment(x.a.trashedPayments.single.id);
      await view(90000, 88000, [2000], '戻した'); // 100,000 − 12,000
    });
  });

  group('G2: 違う額を打って引いたら、確定が変わったときに、引いた額で数え直す', () {
    // 確定 14,000 − 見込み 10,000 ＝ 4,000 の差額を、[n] 円と打って引く
    for (final n in [1000, 3000, 5000, 9000]) {
      // そのあと確定が C 円に直ったら、C −（10,000 + n）が残り（マイナスなら、多く引いた額）
      Future<void> expectActual(int confirmed, String at, {int others = 0}) async {
        final left = confirmed - 10000 - n + others, balance = 90000 - n;
        await view(balance, left > 0 ? balance - left : balance, [if (left > 0) left], at, over: [if (left < 0) -left]);
      }

      Future<void> settled(String at) => view(90000 - n, 90000 - n, [], at);

      test('$n 円: 引いた直後は済み。直ったら数え直し、元に戻れば、また済み', () async {
        await drawn();
        x.bank('b1', 'A', 14000);
        type(4000, n);
        await settled('引いた直後');
        for (final to in [15500, 12000, 9000, 30000]) {
          x.bank('b1', 'A', to);
          await expectActual(to, '$to に直った');
          x.bank('b1', 'A', 14000);
          await settled('$to から元に戻った');
        }
      });

      test('$n 円: もう 1 通が届いた・なくなった・戻った', () async {
        await drawn();
        x.bank('b1', 'A', 14000);
        type(4000, n);
        x.bank('b2', 'A', 7000);
        final left = 21000 - 10000 - n; // 合計 21,000
        expect(x.a.pendingDraws.fold(0, (s, d) => s + d.amount), left, reason: 'もう 1 通が届いた');
        expect(x.a.thisMonthBalance, 79000); // 100,000 − 21,000
        x.lose('b2');
        await settled('なくなった');
        x.bank('b2', 'A', 7000);
        expect((x.a.thisMonthBalance, x.a.pendingDraws.fold(0, (s, d) => s + d.amount)), (79000, left), reason: '戻った');
      });

      test('$n 円: 名前・締め日・統合では、数え直さない', () async {
        await drawn(cards: ['C']);
        x.bank('b1', 'A', 14000);
        x.buy('B', 2000, nov(13));
        x.bank('b9', 'B', 2000);
        type(4000, n);
        Future<void> both(String at) => view(90000 - n, 88000 - n, [2000], at);
        await both('引いた');
        x.a.mergeCardName('A', 'N');
        await both('名前を変えた');
        x.a.setCardClosingDay('N', 25);
        x.a.setCardPaymentDay('N', 12);
        await both('締め日・引落日を変えた');
        x.a.mergeCardName('N', 'B');
        await both('B にまとめた');
        x.a.mergeCardName('B', 'C');
        await both('C にまとめた');
        x.mails.clear();
        x.bank('b1', 'A', 15500);
        x.bank('b9', 'B', 2000);
        // 15,500 のうち、まだの分と、もとの B の 2,000。多く引いていても、2,000 とは相殺しない
        final left = max(0, 5500 - n) + 2000;
        expect((x.a.thisMonthBalance, x.a.pendingDraws.fold(0, (s, d) => s + d.amount)), (90000 - n - left, left), reason: '直った');
        expect([for (final d in pending().overpaidDraws) d.amount], [if (n > 5500) n - 5500], reason: '直った');
      });

      test('$n 円: 公開中の版で開いている間に、確定が直った', () async {
        await drawn();
        x.bank('b1', 'A', 14000);
        type(4000, n);
        await throughPublished();
        x.fetch();
        await settled('保存し直しただけ');
        await throughPublished((m) {
          final row = (m['payments'] as List).singleWhere((p) => (p as Map)['sourceId'] == 'b1') as Map;
          row['amount'] = 15500;
        });
        x.bank('b1', 'A', 15500);
        await expectActual(15500, '直った');
        x.bank('b1', 'A', 14000);
        await settled('元に戻った');
      });

      test('$n 円: 見込みの方を取り消すと、済んだと確かめた 4,000 円のほかを聞く。取り消さずに確定が直ったら、引いた額で', () async {
        await drawn();
        x.bank('b1', 'A', 14000);
        type(4000, n);
        undoEntry(10000);
        await view(100000 - n, 90000 - n, [10000], '見込みを取り消した');
        x.bank('b1', 'A', 15500);
        await view(100000 - n, 84500, [15500 - n], '直った'); // 引いたのは n 円だけ
        x.bank('b1', 'A', 14000);
        x.pay(10000);
        await settled('引き直した');
      });
    }

    test('数え直した残りを引いたあとで元に戻ったら、引いた額の合計と比べる。取り消せば、確かめたところに戻る', () async {
      await drawn();
      x.bank('b1', 'A', 14000);
      type(4000, 3000); // 87,000
      x.bank('b1', 'A', 15500);
      x.pay(2500); // 15,500 を全部引いた → 84,500
      await view(84500, 84500, [], '残りを引いた');
      x.bank('b1', 'A', 14000);
      await view(84500, 84500, [], '元に戻った', over: [1500]); // 15,500 − 14,000
      undoEntry(2500);
      await view(87000, 87000, [], '残りを引いたのを取り消した'); // 14,000 は済んだと確かめてある
    });

    test('多く打ったあとで数え直した残りを引き、元に戻っても、前に確かめた額では数えない', () async {
      await drawn();
      x.bank('b1', 'A', 14000);
      type(4000, 5000); // 85,000
      x.bank('b1', 'A', 16500);
      x.pay(1500); // 引いたのは 16,500 → 83,500
      x.bank('b1', 'A', 14000);
      await view(83500, 83500, [], '元に戻った', over: [2500]); // 16,500 − 14,000
      undoEntry(1500);
      await view(85000, 85000, [], '残りを引いたのを取り消した');
    });

    // 💡 2 通の確定が 1 つの請求に入る組み合わせ（ふだんは、まとめても請求は別のまま）。乱数で見つけた
    test('まとめて、ほかの確定と同じ請求になっても、もう 1 通が届いたとはみなさない', () async {
      await x.start(cards: [olive, amazon]);
      x.buy(olive, 6000, nov(12));
      x.buy(amazon, 7000, nov(12));
      x.buy('A', 1000, nov(12));
      x.pay(1000);
      x.pay(6000); // 93,000
      x.bank('k0', olive, 19000); // Amazonマスターの 7,000 も入っている。残りは 13,000
      x.bank('k1', 'A', 5000);
      type(4000, 3000); // 90,000
      await view(90000, 77000, [13000], '引いた');
      x.a.mergeCardName(olive, 'A');
      x.a.mergeCardName('A', amazon);
      expect([for (final b in x.a.session.calc.bills.of(dec(1))) b.rows.length], [2]);
      await view(90000, 77000, [13000], 'まとめた');
      x.bank('k1', 'A', 6000);
      await view(90000, 75000, [2000, 13000], '直った'); // 6,000 − 4,000
    });

    test('多く打った分を残高に戻したら、もう「済んだ」とはみなさない', () async {
      await drawn();
      x.bank('b1', 'A', 14000);
      type(4000, 5000); // 85,000
      x.bank('b1', 'A', 12000);
      giveBack(); // 15,000 − 12,000 ＝ 3,000 → 88,000
      await view(88000, 88000, [], '戻した');
      x.bank('b1', 'A', 14000);
      await view(88000, 86000, [2000], '14,000 に戻った'); // 引いたのは 12,000
      undoEntry(3000);
      await view(85000, 85000, [], '戻したのを取り消した'); // また 15,000 を引いてあり、14,000 は済んだと確かめてある
    });

    test('消した確定で打って引いた分は、代わりに届いた確定に、引いた額で充てる', () async {
      await drawn();
      x.bank('b1', 'A', 14000);
      type(4000, 3000);
      x.mails.clear();
      x.delete('b1');
      x.bank('b2', 'A', 15500);
      await view(87000, 84500, [2500], '別の確定が届いた');
      x.a.restorePayment(x.a.trashedPayments.single.id);
      x.delete('b2');
      x.mails.clear();
      await view(87000, 87000, [], '消したのをやめた');
    });

    test('三井住友の確定に入っている Amazonマスターも見込みで引いてあるとき', () async {
      await x.start(cards: [olive, amazon]);
      x.buy(olive, 6000, nov(12));
      x.buy(amazon, 4000, nov(13));
      x.pay(6000);
      x.pay(4000); // 90,000
      x.bank('b1', olive, 14000);
      type(4000, 3000);
      await view(87000, 87000, [], '引いた');
      x.bank('b1', olive, 15500);
      await view(87000, 84500, [2500], '直った');
      x.a.cardRepository.setCardType(amazon, CardType.credit);
      expect(x.a.thisMonthBalance, 84500, reason: '支払い方を変えた');
      x.a.cardRepository.setCardType(amazon, CardType.amazon);
      await view(87000, 84500, [2500], '戻した');
      x.bank('b1', olive, 14000);
      await view(87000, 87000, [], '元に戻った');
    });
  });

  // 「実際は 0 円だった」も、引いた額の記録（「残高に入っている」と確かめたのとは違う）。⚠️ 前は同じ記録で、確定 14,000 が届いても、見込みの
  //   10,000 は残高に入っているとみなして、4,000 しか聞かなかった
  group('0 円と打って引いたら、あとで届いた確定は、引いていない分を全部聞く', () {
    test('見込みを 0 円で済ませて、確定 14,000 が届く', () async {
      await x.start();
      x.buy('A', 10000, nov(12));
      type(10000, 0);
      await view(100000, 100000, [], '0 円だった');
      x.bank('b1', 'A', 14000);
      await view(100000, 86000, [14000], '届いた');
      fill(300); // 1 円 × 300
      x.lose('b1');
      x.bank('b1', 'A', 14000);
      await view(99700, 85700, [14000], '履歴が増えて、取り直した');
      x.pay(14000);
      await view(85700, 85700, [], '引いた');
    });

    test('「残高に入っている」と確かめたのなら、これまでどおり、差額だけを、見込みに入れずに聞く', () async {
      await x.start();
      x.buy('A', 10000, nov(12));
      expect(x.a.skipDraw(x.a.pendingDraws.single.id), isTrue);
      x.bank('b1', 'A', 14000);
      await view(100000, 100000, [4000], '届いた');
    });

    test('0 円を取り消せば、まだに戻る', () async {
      await x.start();
      x.buy('A', 10000, nov(12));
      type(10000, 0);
      undoEntry(0);
      await view(100000, 90000, [10000], '取り消した');
    });

    // 10,000 は引いてある。差額 4,000 は 0 円だった → 確定が 15,500 に直ったら、残りは 15,500 − 10,000 − 0 ＝ 5,500
    test('差額を 0 円で済ませて、確定が直る', () async {
      await drawn();
      x.bank('b1', 'A', 14000);
      type(4000, 0);
      await view(90000, 90000, [], '0 円だった');
      x.bank('b1', 'A', 15500);
      await view(90000, 84500, [5500], '直った');
      await throughPublished();
      await view(90000, 84500, [5500], '公開中の版で保存し直した');
      x.bank('b1', 'A', 14000);
      await view(90000, 90000, [], '元に戻った');
      x.bank('b1', 'A', 9000);
      await view(90000, 90000, [], '9,000 に直った', over: [1000]);
    });

    test('0 円で済ませた確定を消して、額の違う確定が届く', () async {
      await x.start();
      x.buy('A', 10000, nov(12));
      x.bank('b1', 'A', 14000);
      type(14000, 0);
      x.mails.clear();
      x.delete('b1');
      x.bank('b2', 'A', 14500);
      await view(100000, 85500, [14500], '別の確定');
    });

    // Amazonマスターの 6,000 を引いて（94,000）、三井住友の確定 25,700 の残り 19,700 は 0 円だった。確定が 25,600 に替わったら、残りは 19,600。
    // Amazonマスターを取り消すと、25,600 の全部がまだ
    test('三井住友の分を 0 円で済ませて、別の確定に替わってから、Amazonマスターの方を取り消す', () async {
      await x.start(cards: [olive, amazon]);
      x.buy(olive, 19000, nov(12));
      x.buy(amazon, 6000, nov(12));
      x.pay(6000);
      final entry = x.a.balanceHistory.first.id;
      x.bank('b1', olive, 25700);
      type(19700, 0);
      x.mails.clear();
      x.delete('b1');
      x.bank('b2', olive, 25600);
      await view(94000, 74400, [19600], '替わった');
      x.a.balanceRepository.undoBalanceEntry(entry);
      await view(100000, 74400, [25600], '取り消した');
    });

    // 見込みは 0 円、確定 6,500 を引いた（93,500）。その確定を消して 9,600 が届いた（足りないのは 3,100）。引いたのを取り消すと、9,600 の全部がまだ
    test('0 円で済ませた見込みの確定を引いて、別の確定に替わってから、引いたのを取り消す', () async {
      await x.start();
      x.buy('A', 10000, nov(12));
      type(10000, 0);
      x.bank('b1', 'A', 6500);
      x.pay(6500);
      final entry = x.a.balanceHistory.first.id;
      x.mails.clear();
      x.delete('b1');
      x.bank('b2', 'A', 9600);
      await view(93500, 90400, [3100], '替わった');
      x.a.balanceRepository.undoBalanceEntry(entry);
      await view(100000, 90400, [9600], '取り消した');
    });
  });

  group('G2b・G4: 見せた額と、いまの額が違えば、打った額でも引かない・まとめては引かない', () {
    test('差額が増えた・減った・なくなったあとで、開いたままの画面から打って引く', () async {
      await drawn();
      x.bank('b1', 'A', 14000);
      final seen = x.a.pendingDraws.single, reflection = pending().reflectionOf(seen);
      for (final to in [17000, 12000, 10000, 8000]) {
        x.bank('b1', 'A', to);
        expect(x.a.balanceRepository.applyDraw(seen, reflection: reflection, actual: 3500), isFalse, reason: '$to');
        expect(x.a.effectiveBalance, 90000);
      }
      x.bank('b1', 'A', 14000);
      expect(x.a.balanceRepository.applyDraw(seen, reflection: reflection, actual: 3500), isTrue, reason: '見せた額に戻った');
      await view(86500, 86500, [], '引いた');
    });

    test('残高に入っているか分からない差額は、まとめて引く・まとめて確認するのどちらでも、断る', () async {
      await drawn();
      x.bank('b1', 'A', 14000);
      x.buy('B', 2000, nov(13));
      x.now = x.now.add(const Duration(minutes: 1));
      x.a.updateBalance(50000); // 引いたあとで入力し直した → 差額が入っているか分からない
      x.now = x.now.add(const Duration(minutes: 1));
      final all = x.a.pendingDraws, unsure = all.singleWhere((d) => d.amount == 4000);
      expect(pending().isUnsureDifference(unsure), isTrue);
      for (final reflection in {for (final d in all) pending().reflectionOf(d)}) {
        x.a.balanceRepository.applyDraws(all, reflection: reflection);
      }
      x.a.balanceRepository.skipDraws(x.a.pendingDraws);
      expect([for (final d in x.a.pendingDraws) d.amount], [4000]);
      expect(x.a.applyDraw(unsure.id, 4000), isTrue, reason: '1 件ずつなら、引ける');
    });
  });

  group('G3: 消した明細と、別のメールの明細は、額が同じになっても別', () {
    Future<void> twoBanks() async {
      await drawn();
      x.bank('b1', 'A', 12000);
      x.bank('b2', 'A', 6000); // 合計 18,000 → 残り 8,000
      await view(90000, 82000, x.a.pendingDraws.map((d) => d.amount).toList(), '2 通が届いた');
      x.delete('b1');
      await view(90000, 90000, [], 'b1 を消した', over: [4000]); // 引いた 10,000 − 6,000
    }

    test('残した確定の額が、消した確定と同じ額に直る（消した方のメールもまだある）', () async {
      await twoBanks();
      x.bank('b2', 'A', 12000);
      expect([for (final p in x.a.payments) if (p.source == PaymentSource.bank) p.sourceId], ['b2']);
      await view(90000, 88000, [2000], 'b2 が直った');
      x.bank('b3', 'A', 3200);
      await view(90000, 84800, [2000, 3200], 'もう 1 通');
      x.bank('b2', 'A', 6000);
      await view(90000, 90000, [], 'b2 が戻った', over: [800]); // 10,000 − 9,200
    });

    test('なくなっていた確定が、消した確定と同じ額に直って戻る', () async {
      await twoBanks();
      x.mails.remove('b1');
      x.lose('b2');
      x.bank('b2', 'A', 12000);
      await view(90000, 88000, [2000], '戻った');
    });

    test('消した確定の送り直し（初めて見るメール）は、これまでどおり取り込まない', () async {
      await twoBanks();
      x.bank('b4', 'A', 12000);
      expect(x.a.payments.any((p) => p.sourceId == 'b4'), isFalse);
      await view(90000, 90000, [], '送り直し', over: [4000]);
    });

    test('分割にした明細と、別のメールの明細が同じ額に直っても、消えない', () async {
      await x.start();
      x.usage('u1', 'A', 5000, nov(12));
      x.usage('u2', 'A', 3000, nov(12));
      x.a.convertPaymentToInstallment(x.row('u1').id, 3);
      final installments = x.a.thisMonthBalance + 3000; // 分割の 1 回目だけを引いた月末
      for (var i = 0; i < 2; i++) {
        x.usage('u2', 'A', 5000, nov(12));
        expect([for (final p in x.a.payments) (p.sourceId, p.amount)], [('u2', 5000)]);
        expect(x.a.thisMonthBalance, installments - 5000);
      }
      x.lose('u2');
      x.usage('u2', 'A', 5000, nov(12));
      expect(x.a.thisMonthBalance, installments - 5000, reason: 'なくなって戻った');
    });

    test('消した利用の明細と、別のメールの明細が同じ額に直っても、消えない', () async {
      await x.start();
      x.usage('u1', 'A', 5000, nov(12));
      x.usage('u2', 'A', 3000, nov(12));
      x.delete('u1');
      x.usage('u2', 'A', 5000, nov(12));
      await view(100000, 95000, [5000], 'u2 が直った');
      x.a.restorePayment(x.a.trashedPayments.single.id);
      x.fetch();
      await view(100000, 90000, [10000], 'u1 を戻した'); // 別々の 2 件
    });
  });
}
