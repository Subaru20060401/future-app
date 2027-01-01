// 💡 確定との差額（見込みで引いたあとに届いた銀行の確定の額が違うとき。docs/bill-difference-proposal.md）。
//   期待値は、設計の表とコメントの計算から書いている（いまの出力の写しではない）。
//   どれも: 残高 100,000 を 11/1 に入力。12/10 引き落としの A を、12/29 に見込みで引いてから、確定が届く
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/domain/pending/pending.dart' show PendingQueue;
import 'package:my_counter_app/domain/repositories/balance_repository.dart' show UndoOutcome;
import 'package:my_counter_app/domain/rules/card_type.dart';
import 'package:my_counter_app/domain/rules/difference_records.dart';

import 'support/bill_story.dart';
import 'support/old_app.dart';
import 'support/test_app.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final x = BillStory();
  final since = differencesSince;
  setUp(() => differencesSince = dec(1));
  tearDown(() => differencesSince = since);

  // 見込み 10,000 を引いた → 残高 90,000
  Future<void> drawn({int estimate = 10000, List<String> cards = const []}) async {
    await x.start(cards: cards);
    x.buy('A', estimate, nov(12));
    x.pay(estimate);
  }

  PendingQueue pending() => x.a.session.calc.pending;

  Future<void> view(int balance, int end, List<int> due, String at, {List<int> over = const []}) async {
    await x.expectView(balance, end, due, at);
    expect([for (final d in pending().overpaidDraws) d.amount], over, reason: '$at: 多く引いた額');
  }

  void skip(int amount) => expect(x.a.balanceRepository.skipDraw(x.a.pendingDraws.singleWhere((d) => d.amount == amount)), isTrue);
  void giveBack() => expect(x.a.balanceRepository.returnOverpaid(pending().overpaidDraws.single), isTrue);
  void keep() => expect(x.a.balanceRepository.keepOverpaid(pending().overpaidDraws.single), isTrue);
  UndoOutcome undoEntry(int amount) => x.a.balanceRepository.undoBalanceEntry(x.a.balanceHistory.firstWhere((e) => e.amount == amount).id);

  group('設計の表', () {
    test('確定の方が多い: 差額だけを聞き、見込みに 1 回だけ入れる', () async {
      await drawn();
      await view(90000, 90000, [], '引いた');
      x.bank('b1', 'A', 14000);
      await view(90000, 86000, [4000], '確定 14,000'); // 100,000 − 14,000
      expect(x.a.pendingDraws.single.label, 'A（確定との差額）');
      x.pay(4000);
      await view(86000, 86000, [], '差額を引いた');
      expect(undoEntry(4000), UndoOutcome.done);
      await view(90000, 86000, [4000], '差額を引いたのを取り消した');
    });

    test('「すでに残高に含む」: 残高は変えず、見込みは差額の分だけ増える', () async {
      await drawn();
      x.bank('b1', 'A', 14000);
      skip(4000);
      await view(90000, 90000, [], '残高に含む');
    });

    test('見込みの方を取り消したら、確定の全部を聞く（差額は出さない）', () async {
      await drawn();
      x.bank('b1', 'A', 14000);
      expect(undoEntry(10000), UndoOutcome.done);
      await view(100000, 86000, [14000], '見込みを取り消した');
      expect(x.a.pendingDraws.single.label, 'A');
    });

    test('確定の方が少ない: 見込みには入れずに、多く引いたと聞く', () async {
      await drawn();
      x.bank('b1', 'A', 8000);
      await view(90000, 90000, [], '確定 8,000', over: [2000]);
      giveBack();
      await view(92000, 92000, [], '残高に戻した'); // 100,000 − 8,000
      expect(undoEntry(2000), UndoOutcome.done);
      await view(90000, 90000, [], '戻したのを取り消した', over: [2000]);
      keep();
      await view(90000, 90000, [], 'そのまま');
    });

    test('実際の額を打って引いた: 打った額と比べる', () async {
      await x.start();
      x.buy('A', 12000, nov(12));
      expect(x.a.applyDraw(x.a.pendingDraws.single.id, 12340), isTrue);
      x.bank('b1', 'A', 12340);
      await view(87660, 87660, [], '打った額と同じ確定'); // 100,000 − 12,340
      x.bank('b1', 'A', 12500);
      await view(87660, 87500, [160], '確定が 12,500 に直った');
    });

    test('同じ額なら、何も聞かない。同じメールを取り直しても、開き直しても増えない', () async {
      await drawn();
      x.bank('b1', 'A', 10000);
      await view(90000, 90000, [], '同じ額');
      x.bank('b1', 'A', 14000);
      for (var i = 0; i < 3; i++) {
        x.fetch();
        await view(90000, 86000, [4000], '取り直し $i');
      }
    });
  });

  // 条件 1: 10,000 ＋ 4,000 を引いて残高 86,000。最初の 10,000 だけを取り消す → 96,000。確定 14,000 のうち 10,000 が残る
  test('条件 1: 両方引いたあとで、最初の分だけを取り消す', () async {
    await drawn();
    x.bank('b1', 'A', 14000);
    x.pay(4000);
    expect(undoEntry(10000), UndoOutcome.done);
    await view(96000, 86000, [10000], '最初の分だけ取り消した');
    x.pay(10000);
    await view(86000, 86000, [], 'もう一度引いた');
    undoEntry(4000);
    undoEntry(10000);
    await view(100000, 86000, [14000], '両方取り消した');
  });

  group('条件 2: 確定が 14,000 → 12,000 → 14,000 と直されても、差額を二重に引かない', () {
    test('差額を引いたあと', () async {
      await drawn();
      x.bank('b1', 'A', 14000);
      x.pay(4000);
      x.bank('b1', 'A', 12000);
      await view(86000, 86000, [], '12,000 に直った', over: [2000]);
      x.bank('b1', 'A', 14000);
      await view(86000, 86000, [], '14,000 に戻った');
    });

    test('多く引いた 2,000 を戻してから、14,000 に戻る', () async {
      await drawn();
      x.bank('b1', 'A', 14000);
      x.pay(4000);
      x.bank('b1', 'A', 12000);
      giveBack();
      await view(88000, 88000, [], '戻した'); // 100,000 − 12,000
      x.bank('b1', 'A', 14000);
      await view(88000, 86000, [2000], '14,000 に戻った');
      x.pay(2000);
      await view(86000, 86000, [], '引いた');
    });

    test('「そのまま」と答えてから、14,000 に戻る・もっと減る', () async {
      await drawn();
      x.bank('b1', 'A', 14000);
      x.pay(4000);
      x.bank('b1', 'A', 12000);
      keep();
      x.bank('b1', 'A', 14000);
      await view(86000, 86000, [], '14,000 に戻った');
      x.bank('b1', 'A', 11000);
      await view(86000, 86000, [], '11,000 に減った', over: [1000]); // 14,000 − 11,000 − 答えた 2,000
    });

    test('「残高に含む」と答えたあと', () async {
      await drawn();
      x.bank('b1', 'A', 14000);
      skip(4000);
      x.bank('b1', 'A', 12000);
      await view(90000, 90000, [], '12,000 に直った。引いたのは 10,000 なので、多くは引いていない');
      x.bank('b1', 'A', 14000);
      await view(90000, 90000, [], '14,000 に戻った');
      x.bank('b1', 'A', 15000);
      await view(90000, 89000, [1000], '15,000 に増えた分だけ聞く');
    });

    // [lost]: 履歴の古い行を消していた版（2026-12 まで）が書いたデータ。いまの版は、引いた額の行を消さない（history_rows.dart）
    for (final lost in [false, true]) {
      test('履歴が 300 件を超えて${lost ? '、引いた行が消えてい' : ''}ても、よみがえらない', () async {
        await drawn();
        x.bank('b1', 'A', 14000);
        x.pay(4000);
        for (var i = 0; i < 300; i++) {
          x.a.subtractFromBalance(1);
        }
        expect([for (final e in x.a.balanceHistory) if (e.amount > 1) e.amount], [4000, 10000]);
        if (lost) {
          final m = jsonDecode(x.a.exportJson()) as Map<String, dynamic>;
          (m['balanceHistory'] as List).removeRange(300, 302);
          await x.a.importJson(jsonEncode(m));
        }
        await view(85700, 85700, [], '履歴が入れ替わった'); // 86,000 − 300
        x.bank('b1', 'A', 12000);
        x.bank('b1', 'A', 14000);
        await view(85700, 85700, [], '直って戻った');
        x.bank('b1', 'A', 14500);
        await view(85700, 85200, [500], '増えた分だけ聞く');
      });
    }
  });

  group('条件 3: 引いた分と確定の対応は、名前・統合・メールの消失・2 通でも、ずれない', () {
    test('カードの名前を変える', () async {
      await drawn();
      x.bank('b1', 'A', 14000);
      x.a.mergeCardName('A', '新しいA');
      await view(90000, 86000, [4000], '名前を変えた');
      undoEntry(10000);
      await view(100000, 86000, [14000], '見込みを取り消した');
    });

    // A 確定 14,000（引いた 10,000）。B の利用 3,000（まだ・確定も無い）を A にまとめる → 差額 4,000 と 3,000 の両方を聞く
    test('まだの請求のあるカードをまとめる', () async {
      await drawn();
      x.buy('B', 3000, nov(20));
      x.bank('b1', 'A', 14000);
      await view(90000, 83000, [3000, 4000], 'まとめる前');
      x.a.mergeCardName('B', 'A');
      await view(90000, 83000, [3000, 4000], 'まとめた');
      x.pay(4000);
      x.pay(3000);
      await view(83000, 83000, [], '両方引いた');
    });

    // A 10,000・B 5,000 を引いてからまとめ、合わせた確定 16,000 が届く → 差は 1,000
    test('両方引いてからまとめて、1 通の確定が届く', () async {
      await drawn();
      x.buy('B', 5000, nov(20));
      x.pay(5000);
      x.a.mergeCardName('B', 'A');
      x.bank('b1', 'A', 16000);
      await view(85000, 84000, [1000], '確定 16,000');
      undoEntry(5000); // 片方だけ取り消す: 残りは 1,000 ＋ 5,000
      await view(90000, 84000, [6000], '片方だけ取り消した');
    });

    // A は引いた・B は「残高に入っている」。まとめると、引いた額がどこまでの分か分からない → 見込みに入れずに聞く
    test('引いた請求と、残高に入っている請求をまとめる', () async {
      await drawn();
      x.buy('B', 5000, nov(20));
      skip(5000);
      x.a.mergeCardName('B', 'A');
      x.bank('b1', 'A', 15000);
      await view(90000, 90000, [], '合計と同じ確定');
      x.bank('b1', 'A', 16000);
      await view(90000, 90000, [1000], '差があれば、見込みに入れずに聞く');
      expect(pending().reflectionOf(x.a.pendingDraws.single), DrawReflection.unknown);
    });

    test('引いた請求と、残高に入っている請求をまとめて、確定のあとで引いた方を取り消す: 戻した分は、必ず見込みに入れる', () async {
      // A 10,000 は残高に入っている・B 30,000 は引いた → 70,000。取り消すと 100,000 で、B はこれから落ちる
      for (final (confirmed, due) in [(40000, <int>[]), (42000, [2000])]) {
        await x.start();
        x.buy('A', 10000, nov(12));
        x.buy('B', 30000, nov(12));
        skip(10000);
        x.pay(30000);
        x.a.renameOrMergeCard('A', 'B');
        x.bank('b1', 'B', confirmed);
        await view(70000, 70000, due, '$confirmed が届いた');
        x.undo(30000);
        await view(100000, 100000 - (confirmed - 10000), [confirmed - 10000], '$confirmed: 取り消した');
      }
    });

    test('確定のメールがなくなって、戻る', () async {
      await drawn();
      x.bank('b1', 'A', 14000);
      x.lose('b1');
      await view(90000, 90000, [], 'なくなった');
      x.bank('b1', 'A', 14000);
      await view(90000, 86000, [4000], '戻った');
      x.pay(4000);
      x.lose('b1');
      x.bank('b1', 'A', 14000);
      await view(86000, 86000, [], '引いてから、なくなって戻った');
    });

    // 見込み 10,000。確定が 6,000 と 5,000 の 2 通 → 合計 11,000 なので、差は 1,000
    test('確定が 2 通に分かれて届く', () async {
      await drawn();
      x.bank('b1', 'A', 6000);
      await view(90000, 90000, [], '1 通目', over: [4000]);
      x.bank('b2', 'A', 5000);
      await view(90000, 89000, [1000], '2 通目'); // 100,000 − 11,000
      undoEntry(10000);
      await view(100000, 89000, [5000, 6000], '見込みを取り消した');
    });

    test('1 通目で 4,000 を戻してから、2 通目が届く', () async {
      await drawn();
      x.bank('b1', 'A', 6000);
      giveBack();
      await view(94000, 94000, [], '戻した');
      x.bank('b2', 'A', 5000);
      await view(94000, 89000, [5000], '2 通目'); // 100,000 − 11,000
    });

    test('「そのまま」と答えてから、2 通目が届く', () async {
      await drawn();
      x.bank('b1', 'A', 6000);
      keep();
      x.bank('b2', 'A', 5000);
      await view(90000, 89000, [1000], '2 通目');
    });

    // 三井 10,000・Amazon 3,000 を別々に引いた。1 通の確定 14,000 → 差は 1,000
    test('三井住友と Amazonマスターを引いてから、1 通の確定が届く', () async {
      await x.start(cards: [olive, amazon]);
      x.buy(olive, 10000, nov(12));
      x.buy(amazon, 3000, nov(13));
      x.pay(10000);
      x.pay(3000);
      x.bank('b1', olive, 14000);
      await view(87000, 86000, [1000], '確定 14,000');
      undoEntry(3000);
      await view(90000, 86000, [4000], 'Amazon の分を取り消した');
    });

    // 三井 10,000 だけ引いた。確定 14,000 ＝ 差額と、まだの Amazon 3,000 → どちらの分とも決めずに、残り 4,000 を聞く
    test('三井住友だけ引いてから、1 通の確定が届く', () async {
      await x.start(cards: [olive, amazon]);
      x.buy(olive, 10000, nov(12));
      x.buy(amazon, 3000, nov(13));
      x.pay(10000);
      x.bank('b1', olive, 14000);
      await view(90000, 86000, [4000], '確定 14,000');
      expect(x.a.pendingDraws.single.label, olive, reason: '差額ではなく、確定の残り');
    });
  });

  group('条件 4: 残高に入っているか分からない差額は、見込みに入れずに聞く', () {
    bool isUnknown() => pending().reflectionOf(x.a.pendingDraws.single) == DrawReflection.unknown;

    test('「残高はそのまま」で済ませた請求', () async {
      await x.start();
      x.buy('A', 10000, nov(12));
      skip(10000);
      x.bank('b1', 'A', 14000);
      await view(100000, 100000, [4000], '確定 14,000');
      expect(isUnknown(), isTrue);
      x.pay(4000);
      await view(96000, 96000, [], '引いた');
    });

    test('「残高はそのまま」で済ませた請求の、確定の方が少ない: 引いていないので、聞かない', () async {
      await x.start();
      x.buy('A', 10000, nov(12));
      skip(10000);
      x.bank('b1', 'A', 8000);
      await view(100000, 100000, [], '確定 8,000');
    });

    test('引いたあとで残高を入力し直した（確定が届く前・届いたあと）', () async {
      for (final before in [true, false]) {
        await drawn();
        if (!before) x.bank('b1', 'A', 14000);
        x.now = x.now.add(const Duration(hours: 1));
        x.a.updateBalance(85000);
        if (before) x.bank('b1', 'A', 14000);
        await view(85000, 85000, [4000], '入力し直した（届く前: $before）');
        skip(4000);
        await view(85000, 85000, [], '残高に含む');
      }
    });

    test('まとめて引く操作は、分からない差額を引かない', () async {
      await x.start();
      x.buy('A', 10000, nov(12));
      skip(10000);
      x.bank('b1', 'A', 14000);
      expect(x.a.balanceRepository.applyDraws(x.a.pendingDraws, reflection: DrawReflection.likelyNotIncluded), (count: 0, amount: 0));
    });
  });

  group('戻した額があるときの取り消し', () {
    test('先に、戻した行を取り消してもらう', () async {
      await drawn();
      x.bank('b1', 'A', 8000);
      giveBack();
      expect(undoEntry(10000), UndoOutcome.returnedFirst);
      await view(92000, 92000, [], '断った');
      expect(undoEntry(2000), UndoOutcome.done);
      expect(undoEntry(10000), UndoOutcome.done);
      await view(100000, 92000, [8000], '両方取り消した');
    });

    test('同じ操作は 1 回だけ。見ていた額と変わっていたら、何もしない', () async {
      await drawn();
      x.bank('b1', 'A', 8000);
      final seen = pending().overpaidDraws.single;
      x.bank('b1', 'A', 9000);
      expect(x.a.balanceRepository.returnOverpaid(seen), isFalse);
      expect(x.a.balanceRepository.keepOverpaid(seen), isFalse);
      await view(90000, 90000, [], '何もしない', over: [1000]);
      final now = pending().overpaidDraws.single;
      expect([x.a.balanceRepository.returnOverpaid(now), x.a.balanceRepository.returnOverpaid(now)], [true, false]);
      await view(91000, 91000, [], '1 回だけ');
    });
  });

  group('払い戻し', () {
    // 見込み 10,000 を引いた。確定 12,000 と、同じ月の払い戻し −2,000 → 合わせて 10,000
    test('確定と払い戻しを合わせて同じ額', () async {
      await drawn();
      x.bank('b1', 'A', 12000);
      await view(90000, 88000, [2000], '確定 12,000');
      x.bank('b2', 'A', -2000);
      await view(90000, 90000, [], '払い戻し 2,000');
    });

    test('差額を引いたあとで、払い戻しが届く', () async {
      await drawn();
      x.bank('b1', 'A', 12000);
      x.pay(2000);
      x.bank('b2', 'A', -2000);
      await view(88000, 88000, [], '払い戻し', over: [2000]);
      giveBack();
      await view(90000, 90000, [], '戻した');
    });

    test('払い戻しが先に届く・聞かない確定のあとで届く', () async {
      await drawn();
      x.bank('b2', 'A', -2000);
      await view(90000, 90000, [], '払い戻しだけでは、聞かない');
      x.bank('b1', 'A', 12000);
      await view(90000, 90000, [], '確定 12,000');
      differencesSince = dec(11);
      await drawn();
      x.bank('b1', 'A', 12000);
      x.mails['b2'] = (cardName: 'A', amount: -2000, date: dec(28), source: PaymentSource.bank, sourceId: 'b2', note: '');
      x.fetch();
      await view(90000, 90000, [], '前からの確定 12,000 と、払い戻し');
    });
  });

  // 💡 充てる額は、いつも「いまある確定・引いた履歴・戻した額」から決め直す（difference_notes.dart の matchEstimates）。2026-12-28 の
  //   独立レビューで、変わった分だけを継ぎ足していたときに、差が消えた・二重に聞いた手順
  group('確定がなくなる・替わる・戻る間に、処理する', () {
    test('なくなっている間に、見込みを処理する', () async {
      await x.start();
      x.buy('A', 20000, nov(12));
      x.bank('b1', 'A', 20900);
      x.lose('b1');
      skip(20000);
      x.bank('b1', 'A', 20900);
      await view(100000, 100000, [900], '「残高はそのまま」なので、分からない 900 は見込みに入れない');

      await x.start();
      x.buy('A', 10000, nov(12));
      x.bank('b1', 'A', 10000);
      x.lose('b1');
      x.usage('u1', 'A', 2000, nov(20));
      x.pay(12000);
      x.bank('b1', 'A', 10000);
      await view(88000, 88000, [], '12,000 を引いて、確定は 10,000', over: [2000]);

      await x.start();
      x.buy('A', 20000, nov(12));
      x.bank('b1', 'A', 19100);
      x.delete('b1');
      x.pay(20000);
      x.a.restorePayment(x.a.trashedPayments.first.id);
      await view(80000, 80000, [], 'ゴミ箱から戻した 19,100', over: [900]);
    });

    // 見込み 10,000 と差額 4,000 を引いた（86,000）。確定を消して、別の確定 15,000 が届く → 残りは 1,000
    test('差額まで引いた確定を消して、別の確定が届く', () async {
      await drawn();
      x.bank('b1', 'A', 14000);
      x.pay(4000);
      x.mails.remove('b1');
      x.delete('b1');
      x.bank('b2', 'A', 15000);
      await view(86000, 85000, [1000], '別の確定 15,000');
      undoEntry(4000);
      await view(90000, 85000, [5000], '前の差額を取り消した');
      x.pay(5000);
      await view(85000, 85000, [], '残りを引いた');
      x.a.restorePayment(x.a.trashedPayments.first.id); // 2 通なら 29,000。引いたのは 15,000（10,000 は、前と同じ b1 の分）
      await view(85000, 71000, [4000, 10000], '前の確定も戻す');
    });

    // 三井 10,000 を引き、確定 14,000 の残り 4,000（Amazon の分も入っている）も引いた。確定を消して 15,000 が届く → 残りは 1,000
    test('三井住友の確定の残りまで引いてから、別の確定が届く', () async {
      await x.start(cards: [olive, amazon]);
      x.buy(olive, 10000, nov(12));
      x.buy(amazon, 3000, nov(13));
      x.pay(10000);
      x.bank('b1', olive, 14000);
      x.pay(4000);
      x.mails.remove('b1');
      x.delete('b1');
      await view(86000, 86000, [], '確定を消した');
      x.bank('b2', olive, 15000);
      await view(86000, 85000, [1000], '別の確定 15,000');
    });

    // 三井 10,000・Amazon 3,000 の確定 13,500 を、そのまま引いた（86,500）。消して 15,000 が届く → 残りは 1,500
    // ⚠️ 1 回引いた 13,500 を、2 枚の請求の両方で数えない（27,000 引いたことになり、「多く引いた 12,000」と出ていた）
    test('三井住友の確定をそのまま引いてから、別の確定が届く', () async {
      await x.start(cards: [olive, amazon]);
      x.buy(olive, 10000, nov(12));
      x.buy(amazon, 3000, nov(13));
      x.bank('b1', olive, 13500);
      x.pay(13500);
      x.mails.remove('b1');
      x.delete('b1');
      await view(86500, 86500, [], '確定を消した');
      x.bank('b2', olive, 15000);
      await view(86500, 85000, [1500], '別の確定 15,000');
    });

    // Amazon 16,128 を引き、確定 28,034 の残り 11,906 も引いた。確定が 2 回替わる間に、Amazon の方を取り消すと、引いてあるのは 11,906
    test('残りを引いた確定が替わり、見込みの方を取り消してから、もう一度替わる', () async {
      await x.start(cards: [olive, amazon]);
      x.buy(olive, 12072, nov(12));
      x.buy(amazon, 16128, nov(13));
      x.pay(16128);
      x.bank('b1', olive, 28034);
      x.pay(11906);
      x.mails.remove('b1');
      x.delete('b1');
      x.bank('b2', olive, 27709);
      await view(71966, 71966, [], '別の確定 27,709', over: [325]); // 28,034 − 27,709
      undoEntry(16128);
      await view(88094, 72291, [15803], 'Amazon の方を取り消した'); // 27,709 − 11,906
      x.mails.remove('b2');
      x.delete('b2');
      x.bank('b3', olive, 27963);
      await view(88094, 72037, [16057], '別の確定 27,963'); // 27,963 − 11,906
    });

    // 三井 16,222 を引き、確定 24,192 がなくなっている間に、Amazon 8,068 も引いた → 24,290 引いてあるので、98 多い
    test('確定がなくなっている間に、Amazonマスターの方も引く', () async {
      await x.start(cards: [olive, amazon]);
      x.buy(olive, 16222, nov(12));
      x.buy(amazon, 8068, nov(13));
      x.pay(16222);
      x.bank('b1', olive, 24192);
      x.lose('b1');
      x.pay(8068);
      x.bank('b1', olive, 24192);
      await view(75710, 75710, [], '確定が戻った', over: [98]);
    });

    // Amazon 6,879 は残高に入っていると確かめ、三井を 7,156 で引いた。確定 13,952 なら、三井の分は 7,073
    test('「残高に入っている」分がある確定は、引いた方を取り消しても、なくなって戻っても同じ', () async {
      await x.start(cards: [olive, amazon]);
      x.buy(olive, 7339, nov(12));
      x.buy(amazon, 6879, nov(13));
      skip(6879);
      expect(x.a.applyDraw(x.a.pendingDraws.single.id, 7156), isTrue);
      x.bank('b1', olive, 13952);
      undoEntry(7156);
      await view(100000, 92927, [7073], '三井の方を取り消した');
      x.lose('b1');
      x.bank('b1', olive, 13952);
      await view(100000, 92927, [7073], 'なくなって戻った');
    });

    // 見込み 10,000・差額 4,000 を引いてから、見込みの方だけ取り消した（96,000）。確定を消して 15,000 が届く → 残りは 11,000
    // ⚠️ 全部を聞くと、「まとめて引く」で 4,000 を二重に引く
    test('差額だけが引いてある確定を消して、別の確定が届く・消したのを戻す', () async {
      await drawn();
      x.bank('b1', 'A', 14000);
      x.pay(4000);
      undoEntry(10000);
      await view(96000, 86000, [10000], '見込みの方を取り消した');
      x.mails.remove('b1');
      x.delete('b1');
      x.bank('b2', 'A', 15000);
      await view(96000, 85000, [11000], '別の確定 15,000');
      expect(x.a.pendingDraws.single.label, 'A', reason: '差額ではなく、確定の残り');
      x.a.restorePayment(x.a.trashedPayments.first.id);
      await view(96000, 71000, [10000, 15000], '消したのを戻す'); // 100,000 − 29,000
    });

    // 三井 15,787 と残り 10,489 を引いた確定が、25,818（458 を戻した）・25,734 と替わる。10,489 の一部を戻してあるので、先に戻した方を取り消す
    test('消した確定で引いた分の一部を戻してあれば、引いた方だけの取り消しは断る', () async {
      await x.start(cards: [olive, amazon]);
      x.buy(olive, 15787, nov(12));
      x.buy(amazon, 10000, nov(13));
      x.pay(15787);
      x.bank('b1', olive, 26276);
      x.pay(10489);
      x.mails.remove('b1');
      x.delete('b1');
      x.bank('b2', olive, 25818);
      giveBack();
      await view(74182, 74182, [], '458 を戻した');
      expect(undoEntry(10489), UndoOutcome.returnedFirst);
      expect(undoEntry(458), UndoOutcome.done);
      expect(undoEntry(10489), UndoOutcome.done);
      await view(84213, 74182, [10031], '10,489 を取り消した'); // 25,818 − 15,787
    });

    // 見込み 10,000・差額 1,000（確定 11,000）・もう 2,000（確定 13,000 に直った）を引いた。確定が替わる間に、見込みの方だけ取り消す
    // → 引いてあるのは 1,000 ＋ 2,000
    test('差額を 2 回に分けて引いてから、確定が 2 回替わる', () async {
      await drawn();
      x.bank('b1', 'A', 11000);
      x.pay(1000);
      x.mails.remove('b1');
      x.bank('b1', 'A', 13000);
      x.pay(2000);
      x.mails.remove('b1');
      x.delete('b1');
      x.bank('b2', 'A', 13500);
      await view(87000, 86500, [500], '別の確定 13,500');
      undoEntry(10000);
      x.mails.remove('b2');
      x.delete('b2');
      x.bank('b3', 'A', 12500);
      await view(97000, 87500, [9500], '別の確定 12,500'); // 12,500 − 3,000
    });

    // 10,000 を引き、確定 8,000 で 2,000 を戻した確定を消す。9,000 が届いてから、戻したのを取り消す → 10,000 引いてあるので、1,000 多い
    test('戻したあとで消した確定がゴミ箱にあるまま、戻した行を取り消す', () async {
      await drawn();
      x.bank('b1', 'A', 8000);
      giveBack();
      x.mails.remove('b1');
      x.delete('b1');
      x.bank('b2', 'A', 9000);
      await view(92000, 91000, [1000], '別の確定 9,000');
      expect(undoEntry(2000), UndoOutcome.done);
      await view(90000, 90000, [], '戻したのを取り消した', over: [1000]);
    });

    // 差額 4,000 だけが引いてある確定が 15,000 に替わり、残り 11,000 も引いた。もう一度 16,000 に替わる → 引いてあるのは 4,000 ＋ 11,000
    test('一部ずつ引きながら、確定が 2 回替わる', () async {
      await drawn();
      x.bank('b1', 'A', 14000);
      x.pay(4000);
      undoEntry(10000);
      x.mails.remove('b1');
      x.delete('b1');
      x.bank('b2', 'A', 15000);
      x.pay(11000);
      x.mails.remove('b2');
      x.delete('b2');
      await view(85000, 85000, [], '2 通目も消した');
      x.bank('b3', 'A', 16000);
      await view(85000, 84000, [1000], '別の確定 16,000');
    });

    // 三井 15,363・Amazon 21,261 を引き、確定 37,575 の残り 951 も引いた。三井の方を取り消し、確定を消して 36,370 が届く
    // → 引いてあるのは 21,261 ＋ 951
    test('両方と残りを引いてから片方を取り消し、確定が替わる', () async {
      await x.start(cards: [olive, amazon]);
      x.buy(olive, 15363, nov(12));
      x.buy(amazon, 21261, nov(13));
      x.pay(15363);
      x.pay(21261);
      x.bank('b1', olive, 37575);
      x.pay(951);
      undoEntry(15363);
      x.mails.remove('b1');
      x.delete('b1');
      x.bank('b2', olive, 36370);
      await view(77788, 63630, [14158], '別の確定 36,370'); // 36,370 − 22,212
    });

    // 三井 12,505（まだ）と Amazon 19,361（引いた）。確定 31,490 がなくなっている間に 31,885 も届き、31,490 が戻る → 2 通で 63,375
    test('確定がなくなっている間に、もう 1 通も届いて、両方になる', () async {
      await x.start(cards: [olive, amazon]);
      x.buy(olive, 12505, nov(12));
      x.buy(amazon, 19361, nov(13));
      x.bank('b1', olive, 31490);
      x.lose('b1');
      x.pay(19361);
      x.bank('b2', olive, 31885);
      await view(80639, 68115, [12524], '2 通目'); // 31,885 − 19,361
      x.bank('b1', olive, 31490);
      await view(80639, 36625, [12524, 31490], '1 通目も戻った'); // 100,000 − 63,375
    });

    // 三井 5,436・Amazon 9,315 を引いた（85,249）。確定 14,534 → 217 を戻した。三井の方を取り消すと、引いてあるのは 9,098
    test('残高に戻してから片方を取り消し、別の確定が届く', () async {
      await x.start(cards: [olive, amazon]);
      x.buy(olive, 5436, nov(12));
      x.buy(amazon, 9315, nov(13));
      x.pay(5436);
      x.pay(9315);
      x.bank('b1', olive, 14534);
      giveBack();
      undoEntry(5436);
      await view(90902, 85466, [5436], '三井の方を取り消した'); // 100,000 − 14,534
      x.mails.remove('b1');
      x.delete('b1');
      x.bank('b2', olive, 14493);
      await view(90902, 85507, [5395], '別の確定 14,493'); // 14,493 − 9,098
      expect(x.a.pendingDraws.single.label, olive, reason: '差額ではなく、確定の残り');
    });

    test('残高に戻したあとで確定が替わる・もう 1 通が届いて、戻した行を取り消す', () async {
      await drawn();
      x.bank('b1', 'A', 8000);
      giveBack();
      x.bank('b2', 'A', 10000, without: 'b1');
      await view(92000, 90000, [2000], '替わった');
      undoEntry(2000);
      await view(90000, 90000, [], '10,000 を引いて、確定も 10,000');

      await drawn();
      x.bank('b1', 'A', 6000);
      giveBack();
      x.bank('b2', 'A', 4000);
      await view(94000, 90000, [4000], '2 通目');
      undoEntry(4000);
      await view(90000, 90000, [], '合わせて 10,000');
    });

    test('もう 1 通の分に回した額は、その 1 通がなくなったら、また多く引いた額になる', () async {
      await drawn();
      x.bank('b1', 'A', 8000);
      x.bank('b2', 'A', 2000);
      await view(90000, 90000, [], '合わせて 10,000');
      x.lose('b2');
      await view(90000, 90000, [], '2 通目がなくなった', over: [2000]);
    });

    test('「残高はそのまま」のあとで確定が替わり、前の確定も戻る', () async {
      await x.start();
      x.buy('A', 10000, nov(12));
      skip(10000);
      x.bank('b1', 'A', 14000);
      x.bank('b2', 'A', 10000, without: 'b1');
      x.bank('b1', 'A', 14000);
      await view(100000, 100000, [4000, 10000], '24,000 のうち、済んだのは 10,000（前と同じ b1 の分）');
    });

    // 差額 4,000 を 3,000 と打って引いた → 引いたのは 13,000。確定が 12,000 に直れば、多いのは 1,000
    test('差額を違う額で引いたあとで、確定が直る', () async {
      await drawn();
      x.bank('b1', 'A', 14000);
      expect(x.a.applyDraw(x.a.pendingDraws.single.id, 3000), isTrue);
      await view(87000, 87000, [], '3,000 を引いた');
      x.bank('b1', 'A', 12000);
      await view(87000, 87000, [], '12,000 に直った', over: [1000]);
      giveBack();
      await view(88000, 88000, [], '戻した');
    });
  });

  // A 7,000 と動画 3,000 を 10,000 で引いてから、動画を B に直す。A の確定 7,000・B の確定 3,000 なら、もう全部引いてある
  // B の利用 1,000 の確定 1,000 が届いてから、定期 980 を B の支払いに直した → 確定には入っていない、別の請求（2 件目）。
  // 確定のメールがなくなっている間にどう処理しても、戻ってきたら「なくなっていない間に処理した」のと同じ。
  // ⚠️ 2026-12 まで、戻ってきた確定を、初めて届いた確定と同じように見ていて、2 件目で引いた 980 円を、額の近い確定 1,000 円に充てていた。
  //   取り消すと、定期 980 円が、見込みからも確認待ちからも消えた
  group('届いていた確定がなくなっている間に、別の請求を処理する', () {
    Future<void> known() async {
      await x.start();
      x.usage('u1', 'B', 1000, nov(12));
      x.bank('b1', 'B', 1000);
      x.sub('動画', 980, 'A');
      x.method('動画', 'B');
      await view(100000, 98020, [980, 1000], '確定と、入っていない定期');
    }

    // 100,000 − 980（引いた）− 1,000（確定。まだ）＝ 98,020
    test('確定が戻る', () async {
      for (final gone in [() => x.lose('b1'), () => x.delete('b1')]) {
        await known();
        gone();
        x.pay(980);
        x.mails.containsKey('b1') ? x.a.restorePayment(x.a.trashedPayments.first.id) : x.bank('b1', 'B', 1000);
        await view(99020, 98020, [1000], '戻った');
        undoEntry(980);
        await view(100000, 98020, [980, 1000], '取り消した');
      }
    });

    // 確定 1,000 を引いてから取り消しても、定期は引いたまま
    test('戻った確定も引く', () async {
      await known();
      x.lose('b1');
      x.pay(980);
      x.bank('b1', 'B', 1000);
      x.pay(1000);
      await view(98020, 98020, [], '両方引いた');
      undoEntry(980);
      await view(99000, 98020, [980], '定期を取り消した');
    });

    // 確定 3,000（引いた）と 5,000（まだ）。引いた方を本人が消した: 97,000・まだ 5,000 → 92,000。まだの方がなくなって戻っても同じ
    test('本人が消した確定で引いてあっても、戻ってきた別の確定には充てない', () async {
      await x.start();
      x.bank('b1', 'B', 3000);
      x.bank('b2', 'B', 5000);
      x.pay(3000);
      x.mails.remove('b1');
      x.delete('b1');
      await view(97000, 92000, [5000], '引いた方を消した');
      for (var i = 0; i < 2; i++) {
        x.lose('b2');
        x.bank('b2', 'B', 5000);
        await view(97000, 92000, [5000], '戻った');
      }
    });

    // 1,980 を引いて（98,020）、確定は 980 だった（多く引いた 1,000）。確定を消して、戻すまでの間に、支払い方を変えても同じ
    test('確定を消している間に、カードをデビットに変える', () async {
      await x.start();
      x.sub('動画', 980, 'B');
      x.buy('B', 1000, nov(20));
      x.pay(1980);
      x.bank('b1', 'B', 980);
      await view(98020, 98020, [], '届いた', over: [1000]);
      x.delete('b1');
      x.type('B', CardType.debit);
      x.a.restorePayment(x.a.trashedPayments.single.id);
      await view(98020, 98020, [], '戻した', over: [1000]);
    });

    // 確定が 2 通（6,000 と 4,000。見込みの 10,980 で引いたので、多く引いた 980）でも同じ
    test('2 通を消している間に、カードをデビットに変える', () async {
      await x.start();
      x.sub('動画', 980, 'B');
      x.buy('B', 10000, nov(20));
      x.pay(10980);
      x.bank('b1', 'B', 6000);
      x.bank('b2', 'B', 4000);
      await view(89020, 89020, [], '届いた', over: [980]);
      x.delete('b1');
      x.delete('b2');
      x.type('B', CardType.debit);
      while (x.a.trashedPayments.isNotEmpty) {
        x.a.restorePayment(x.a.trashedPayments.first.id);
      }
      await view(89020, 89020, [], '戻した', over: [980]);
    });

    test('2 通のメールがいっしょになくなっている間に、カードをデビットに変える', () async {
      await x.start();
      x.sub('動画', 980, 'B');
      x.buy('B', 10000, nov(20));
      x.pay(10980);
      x.bank('b1', 'B', 6000);
      x.bank('b2', 'B', 4000);
      final mails = {...x.mails};
      x.mails.clear();
      x.fetch();
      x.type('B', CardType.debit);
      x.mails.addAll(mails);
      x.fetch();
      await view(89020, 89020, [], '戻った', over: [980]);
    });

    // 見込み 5,000 を引いて（95,000）、確定は 5,000 と 3,000 の 2 通。3,000 も引いた（92,000）。3,000 の方を消して、4,000 が届いた（足りないのは 1,000）。
    // 3,000 を引いたのを取り消すと、4,000 の全部がまだ
    test('2 通の片方を引いて、その確定が別の 1 通に替わってから、引いたのを取り消す', () async {
      await x.start();
      x.buy('B', 5000, nov(20));
      x.pay(5000);
      x.bank('b1', 'B', 5000);
      x.bank('b2', 'B', 3000);
      x.pay(3000);
      final entry = x.a.balanceHistory.first.id;
      x.mails.remove('b2');
      x.delete('b2');
      x.bank('b3', 'B', 4000);
      await view(92000, 91000, [1000], '替わった');
      x.a.balanceRepository.undoBalanceEntry(entry);
      await view(95000, 91000, [4000], '取り消した');
    });

    // B の定期 980 を「残高に入っている」と確かめて（または引いて）から確定 980 が届いた。定期を別のカードに直しても、もう済んだ分
    test('済ませた請求の中身を、別のカードに直す', () async {
      for (final isSkipped in [true, false]) {
        for (final isGone in [true, false]) {
          for (final to in ['A', 'C']) {
            await x.start(cards: ['C']);
            x.sub('動画', 980, 'B');
            isSkipped ? skip(980) : x.pay(980);
            x.bank('b1', 'B', 980);
            if (to == 'A') x.bank('a1', 'A', 5000);
            if (isGone) x.lose('b1');
            x.method('動画', to);
            if (isGone) x.bank('b1', 'B', 980);
            final left = isSkipped ? 100000 : 99020;
            await view(left, to == 'A' ? left - 5000 : left, [if (to == 'A') 5000], '$to に直した（確かめた: $isSkipped・なくなっている間: $isGone）');
          }
        }
      }
    });

    // なくなっている間に、その確定の中身（利用 1,000）の見込みを引いたのなら、戻った確定に充てる（もう一度聞かない）
    test('確定の中身の方を見込みで引いたなら、確定に充てる', () async {
      await known();
      x.lose('b1');
      x.pay(1000);
      x.bank('b1', 'B', 1000);
      await view(99000, 98020, [980], '戻った');
    });
  });

  group('引いたあとで、支払いを別のカードに直す', () {
    Future<void> moved() async {
      await x.start();
      x.buy('A', 7000, nov(12));
      x.sub('動画', 3000, 'A');
      x.pay(10000);
      x.method('動画', 'B');
    }

    test('両方のカードの確定が届く（どちらが先でも）', () async {
      for (final aFirst in [true, false]) {
        await moved();
        if (aFirst) x.bank('b1', 'A', 7000);
        x.bank('b2', 'B', 3000);
        if (!aFirst) x.bank('b1', 'A', 7000);
        await view(90000, 90000, [], '両方の確定');
        undoEntry(10000);
        await view(100000, 90000, [3000, 7000], '見込みを取り消した');
      }
    });

    // B のほかの利用 5,000（まだ）。B の確定 8,000 には動画も入っている → 残り 5,000。確定 5,000 なら入っていない → 5,000 の全部
    test('直した先に、まだの利用もある', () async {
      for (final confirmed in [8000, 5000]) {
        await moved();
        x.buy('B', 5000, nov(13));
        x.bank('b2', 'B', confirmed);
        await view(90000, 85000, [5000], 'B の確定 $confirmed');
        expect(x.a.pendingDraws.single.label, 'B', reason: '差額ではなく、確定の残り');
      }
    });

    // A の確定 10,000 に動画も入っていた → B の確定 3,000 は、別の分
    test('前のカードの確定に入っていたら、直した先の確定は全部聞く', () async {
      await moved();
      x.bank('b1', 'A', 10000);
      x.bank('b2', 'B', 3000);
      await view(90000, 87000, [3000], '両方の確定');
    });
  });

  // A 9,234（9,070 を引いた）と C 13,653（引いた）をまとめて、1 通の確定 21,873 が届く。引いたのは 22,723 なので、850 多い。
  // 9,070 を取り消したら、残りは 21,873 − 13,653 ＝ 8,220（全額をもう一度聞かない）
  test('2 枚を引いてまとめたあとの確定が、2 枚の見込みの合計より 1,000 円を超えて少ない', () async {
    await x.start(cards: ['C']);
    x.buy('C', 13653, nov(12));
    x.buy('A', 9234, nov(12));
    x.pay(13653);
    expect(x.a.applyDraw(x.a.pendingDraws.single.id, 9070), isTrue);
    x.a.renameOrMergeCard('C', 'A');
    x.bank('b1', 'A', 21873);
    await view(77277, 77277, [], '確定', over: [850]);
    undoEntry(9070);
    await view(86347, 78127, [8220], '9,070 を取り消した');
  });

  group('導入の前からある確定では、聞かない', () {
    test('前に受け取ったメールを、あとから取り直した', () async {
      differencesSince = dec(11);
      await drawn();
      x.bank('b1', 'A', 14000); // 12/10 に受け取ったメール
      await view(90000, 90000, [], '前のまま');
    });

    test('この機能の無い版（形式 6 まで）で、もう届いていた', () async {
      differencesSince = dec(11);
      await drawn();
      x.bank('b1', 'A', 14000);
      differencesSince = dec(1);
      final old = jsonDecode(x.a.exportJson()) as Map<String, dynamic>
        ..['version'] = 6
        ..remove('billDifferences');
      await x.a.importJson(jsonEncode(old));
      x.fetch();
      await view(90000, 90000, [], '開き直した');
    });

    test('この機能の無い版で、ゴミ箱に入れてあった確定を戻す', () async {
      differencesSince = dec(11);
      await drawn();
      x.bank('b1', 'A', 14000);
      x.delete('b1');
      differencesSince = dec(1);
      // 💡 控えにも、差額の記録は無い（形式 6 の版は書かない）
      await x.a.importJson(jsonEncode(asOnlyVersion(6, jsonDecode(x.a.exportJson()) as Map<String, dynamic>)));
      x.a.restorePayment(x.a.trashedPayments.first.id);
      await view(90000, 90000, [], '戻した');
    });
  });

  // 💡 公開中の版は、差額の記録（billDifferences・rowPayments）を知らないので捨てる。控えから戻り、もう一度聞いたり、消えたりしない
  group('公開中の版で開いて、保存し直した', () {
    Future<void> throughPublished({String? rename}) async {
      final m = toVersion1(jsonDecode(x.a.exportJson()) as Map<String, dynamic>);
      if (rename != null) renameInVersion1(m, 'A', rename);
      await x.a.importJson(jsonEncode(m));
      x.fetch();
    }

    for (final rename in [null, 'N', 'B']) {
      final how = switch (rename) { null => '', 'N' => '（名前も変えた）', _ => '（B とまとめた）' };
      test('差額を聞いている途中・引いたあと$how', () async {
        await drawn();
        x.bank('b1', 'A', 14000);
        await throughPublished(rename: rename);
        await view(90000, 86000, [4000], '聞いている途中');
        x.pay(4000);
        await throughPublished();
        await view(86000, 86000, [], '引いたあと');
      });

      test('多く引いた・戻した・そのまま$how', () async {
        await drawn();
        x.bank('b1', 'A', 8000);
        await throughPublished(rename: rename);
        await view(90000, 90000, [], '多く引いた', over: [2000]);
        giveBack();
        await throughPublished();
        await view(92000, 92000, [], '戻した');
        x.bank('b1', rename ?? 'A', 7000);
        await view(92000, 92000, [], '7,000 に直った', over: [1000]);
        keep();
        await throughPublished();
        await view(92000, 92000, [], 'そのまま');
      });

      test('「残高はそのまま」で済ませた請求の差額は、分からないまま$how', () async {
        await x.start();
        x.buy('A', 10000, nov(12));
        skip(10000);
        x.bank('b1', 'A', 14000);
        await throughPublished(rename: rename);
        await view(100000, 100000, [4000], '分からない');
      });
    }

    // 公開中の版は、戻した記録を知らないので、履歴のどちらの行も取り消せる
    test('残高に戻したあとで、公開中の版で取り消す', () async {
      Future<void> undoInPublished(int amount, int sign) async {
        await drawn();
        x.bank('b1', 'A', 8000);
        giveBack();
        final m = toVersion1(jsonDecode(x.a.exportJson()) as Map<String, dynamic>);
        (m['balanceHistory'] as List).removeWhere((e) => (e as Map)['amount'] == amount);
        m['currentBalance'] = (m['currentBalance'] as int) + sign * amount;
        if (sign > 0) (m['handledDrawIds'] as List).removeWhere((id) => (id as String).startsWith('card:'));
        await x.a.importJson(jsonEncode(m));
        x.fetch();
      }

      await undoInPublished(2000, -1);
      await view(90000, 90000, [], '戻した行を取り消した', over: [2000]);
      expect(undoEntry(10000), UndoOutcome.done);
      await view(100000, 92000, [8000], 'そのあと見込みも取り消した');

      // 引いた 10,000 だけを取り消すと、戻した 2,000 の分だけ残高が多い（102,000）→ 確定 8,000 と合わせて 10,000 を引く
      await undoInPublished(10000, 1);
      await view(102000, 92000, [10000], '見込みの方を取り消した');
      expect(x.a.pendingDraws.single.label, contains('戻した分を含む'));
      x.pay(10000);
      await view(92000, 92000, [], '引いた');
      undoEntry(10000);
      undoEntry(2000);
      await view(100000, 92000, [8000], '全部を取り消した');
    });

    test('公開中の版で届いた確定は、聞かない', () async {
      await drawn();
      final m = toVersion1(jsonDecode(x.a.exportJson()) as Map<String, dynamic>);
      (m['payments'] as List).add({...(m['payments'] as List).first as Map, 'id': 'z1', 'amount': 14000, 'paymentDate': dec(10).toIso8601String(), 'source': PaymentSource.bank.index, 'sourceId': 'b1'});
      await x.a.importJson(jsonEncode(m));
      await view(90000, 90000, [], '開き直した');
      x.bank('b1', 'A', 14000);
      await view(90000, 90000, [], '取り直した');
    });
  });

  // support/difference_household.dart の家計で、B の 2,000 を残高に戻し、C の 120 を「残高はそのまま」にしたもの（形式 7 の記録を一通り持つ）。
  // 200,000 − 10,000 − 10,000 − 3,000 − 5,000 = 172,000。月末は、さらに A 4,000・D 60・F 2,000 を引いた 165,940。E の 1,200 は分からないので入れない
  test('形式 7 の版が書いた見本は、取り込んでも金額が変わらない。戻した行を取り消すと、また「多く引いた」に戻る', () async {
    differencesSince = since;
    final a = await fixedApp(DateTime(2027, 1, 15, 10));
    await a.importJson(File('test/fixtures/backups/2026-12-28_format7.json').readAsStringSync());
    void expectView(int balance, int end, List<int> due, List<int> over) {
      expect((a.currentBalance, a.thisMonthBalance), (balance, end));
      expect([for (final d in a.pendingDraws) d.amount]..sort(), due);
      expect([for (final d in a.session.calc.pending.overpaidDraws) d.amount], over);
    }

    expectView(172000, 165940, [60, 1200, 2000, 4000], []);
    expect(a.balanceRepository.undoBalanceEntry(a.balanceHistory.singleWhere((e) => e.label.contains('多く引いた分')).id), UndoOutcome.done);
    expectView(170000, 163940, [60, 1200, 2000, 4000], [2000]);
  });
}
