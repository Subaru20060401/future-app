// 💡 確定との差額（見込みで引いたあとに届いた銀行の確定の額が違うとき。docs/bill-difference-proposal.md）。
//   期待値は、設計の表とコメントの計算から書いている（いまの出力の写しではない）。
//   どれも: 残高 100,000 を 11/1 に入力。12/10 引き落としの A を、12/29 に見込みで引いてから、確定が届く
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/domain/pending/pending.dart' show PendingQueue;
import 'package:my_counter_app/domain/repositories/balance_repository.dart' show UndoOutcome;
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

    test('履歴が 300 件を超えて、引いた行が消えても、よみがえらない', () async {
      await drawn();
      x.bank('b1', 'A', 14000);
      x.pay(4000);
      for (var i = 0; i < 300; i++) {
        x.a.subtractFromBalance(1);
      }
      expect(x.a.balanceHistory.any((e) => e.amount > 1), isFalse);
      await view(85700, 85700, [], '履歴が入れ替わった'); // 86,000 − 300
      x.bank('b1', 'A', 12000);
      x.bank('b1', 'A', 14000);
      await view(85700, 85700, [], '直って戻った');
      x.bank('b1', 'A', 14500);
      await view(85700, 85200, [500], '増えた分だけ聞く');
    });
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
