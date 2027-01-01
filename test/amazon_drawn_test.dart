// 💡 三井住友と Amazonマスターの片方だけ（または両方）を引いてある月に、支払い方を間違えて直して戻す・支払いを動かす・取り消す・確定が届く。
//   残高 100,000 円から。値は 1 年先の月末の見込み ＝ 100,000 −（払うもの全部。1 回ずつ）。式はそれぞれの横に書いた（2026-12-27。独立レビュー 7 回目）

import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/domain/rules/card_type.dart';
import 'package:my_counter_app/domain/rules/difference_records.dart';

import 'support/bill_story.dart';

const oliveB = '三井B';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final s = BillStory();
  // 支払い方を間違えて、すぐ戻す（戻す先は、名前から決まる既定）
  void slip(String card, CardType wrong) {
    s.type(card, wrong);
    s.type(card, CardType.ofName(card));
  }

  // 三井 10,000・Amazonマスター 4,000。[drawn] を見込みで引いて、2 枚で 1 通の確定 14,000 が届く: 100,000 − 14,000 ＝ 86,000
  Future<void> both(List<int> drawn) async {
    await s.start(cards: [olive, amazon, 'C']);
    s.usage('a', olive, 10000, nov(4));
    s.usage('z', amazon, 4000, nov(4));
    drawn.forEach(s.pay);
    s.bank('k1', olive, 14000);
    await s.expectFar(86000, '確定が届いた');
  }

  final wrongs = [
    for (final card in [olive, amazon])
      for (final type in [CardType.credit, CardType.prepaid, CardType.debit]) (card, type),
  ];

  group('支払い方を間違えて、戻しても、引いた分をもう一度聞かない・まだの分が消えない', () {
    for (final drawn in [<int>[], [4000], [10000], [10000, 4000]]) {
      for (final (card, type) in wrongs) {
        final name = '${drawn.isEmpty ? 'まだ' : '$drawn を引いた'}・$card を ${type.name} に';
        test('$name・もう 1 回', () async {
          for (final (again, other) in wrongs) {
            await both(drawn);
            slip(card, type);
            await s.expectFar(86000, '1 回');
            slip(again, other);
            await s.expectFar(86000, '2 回目 $again ${other.name}');
          }
        });
        test('$name・そのあと、まとめる', () async {
          for (final (from, to) in [(amazon, olive), (olive, amazon), (amazon, 'C')]) {
            await both(drawn);
            slip(card, type);
            if (s.a.renameOrMergeCard(from, to) == null) await s.expectFar(86000, '$from を $to に');
          }
        });
        if (drawn.isEmpty) continue;
        test('$name・そのあと、引いたのを取り消す', () async {
          for (final amount in drawn) {
            await both(drawn);
            slip(card, type);
            s.undo(amount);
            await s.expectFar(86000, '$amount を取り消した');
          }
        });
      }
    }

    // 確定のあとで、残りも引いた
    test('4,000 を引いて、確定の残り 10,000 も引いた', () async {
      for (final (card, type) in wrongs) {
        for (final (again, other) in wrongs) {
          await both([4000]);
          s.pay(10000);
          slip(card, type);
          await s.expectFar(86000, '$card ${type.name}');
          slip(again, other);
          await s.expectFar(86000, '$card ${type.name} → $again ${other.name}');
        }
      }
    });
  });

  group('引いた請求から動かした支払いの分は、確定の余りではない', () {
    // 三井 10,000・Amazonマスター 4,000 ＋ 動画 3,000（引いた）・確定 17,000。動画を直してから、C を Amazonマスターに直す:
    //   100,000 − 17,000 − C
    for (final (to, other) in [('', 2000), ('D', 2000), ('', 5000), (olive, 2000)]) {
      for (final merges in [false, true]) {
        test('Amazonマスターを引いた・動画を「$to」に・C $other を${merges ? 'まとめる' : '直す'}', () async {
          await s.start(cards: [olive, amazon, 'C', 'D']);
          s.usage('a', olive, 10000, nov(4));
          s.usage('z', amazon, 4000, nov(4));
          s.sub('動画', 3000, amazon);
          s.usage('c', 'C', other, nov(4));
          s.pay(7000);
          s.bank('k1', olive, 17000);
          await s.expectFar(83000 - other, '確定が届いた');
          s.method('動画', to);
          await s.expectFar(83000 - other, '動画を直した');
          if (merges) {
            s.a.renameOrMergeCard('C', amazon); // 片方だけ引いてあるので、まとめられないこともある（何も変わらない）
          } else {
            s.type('C', CardType.amazon);
          }
          await s.expectFar(83000 - other, 'C を Amazonマスターに');
        });
      }
    }

    // Amazonマスターの動画 9,000 を引いた → 確定 9,000（全部 Amazonマスターの分）。C 4,000: 100,000 − 9,000 − 4,000 ＝ 87,000
    for (final to in ['', olive]) {
      for (final type in [CardType.credit, CardType.debit, CardType.prepaid]) {
        test('Amazonマスターの動画だけを引いた・「$to」に・C（${type.name}）を Amazonマスターに直す', () async {
          await s.start(cards: [olive, amazon, 'C']);
          s.type('C', type);
          s.sub('動画', 9000, amazon);
          s.usage('c', 'C', 4000, nov(4));
          s.pay(9000);
          s.bank('k1', olive, 9000);
          await s.expectFar(type == CardType.prepaid ? 91000 : 87000, '確定が届いた'); // プリペイドは口座から引かない
          s.method('動画', to);
          s.type('C', CardType.amazon);
          await s.expectFar(87000, 'C を Amazonマスターに');
        });
      }
    }

    // 三井の動画 10,000 を引いた → 確定 14,000（残り 4,000 は Amazonマスター）。5,000 を Amazonマスターに直す: 100,000 − 14,000 − 5,000 ＝ 81,000
    for (final to in ['', 'D']) {
      for (final how in ['C を直す', 'C をまとめる', '家賃を直す']) {
        test('三井の動画だけを引いた・「$to」に・$how', () async {
          await s.start(cards: [olive, amazon, 'C', 'D']);
          s.sub('動画', 10000, olive);
          s.usage('z', amazon, 4000, nov(4));
          how == '家賃を直す' ? s.sub('家賃', 5000, '') : s.usage('c', 'C', 5000, nov(4));
          s.pay(10000);
          s.bank('k1', olive, 14000);
          await s.expectFar(81000, '確定が届いた');
          s.method('動画', to);
          await s.expectFar(81000, '動画を直した');
          switch (how) {
            case 'C を直す':
              s.type('C', CardType.amazon);
            case 'C をまとめる':
              expect(s.a.renameOrMergeCard('C', amazon), isNull);
            default:
              s.method('家賃', amazon);
          }
          await s.expectFar(81000, how);
        });
      }
    }

    // 同じで、Amazonマスターの利用は無く、確定 10,000: 100,000 − 10,000 − 5,000 ＝ 85,000
    test('三井の動画だけを引いた・Amazonマスターの利用は無い', () async {
      await s.start(cards: [olive, amazon, 'C']);
      s.sub('動画', 10000, olive);
      s.usage('c', 'C', 5000, nov(4));
      s.pay(10000);
      s.bank('k1', olive, 10000);
      s.method('動画', '');
      await s.expectFar(85000, '動画を直した');
      s.type('C', CardType.amazon);
      await s.expectFar(85000, 'C を Amazonマスターに');
    });

    // 三井 3,000（引いた）・確定 18,000（動画 15,000 は Amazonマスター）。動画を三井に直し、3,000 を取り消し、まだの家賃 7,000 を三井に直す:
    //   100,000 − 18,000 − 7,000 ＝ 75,000
    test('取り消したあとで、額の合っている確定に、家賃を移す', () async {
      await s.start(cards: [olive, amazon]);
      s.usage('a', olive, 3000, nov(4));
      s.sub('動画', 15000, amazon);
      s.sub('家賃', 7000, '');
      s.pay(3000);
      s.bank('k1', olive, 18000);
      await s.expectFar(75000, '確定が届いた');
      s.method('動画', olive);
      await s.expectFar(75000, '動画を三井に');
      s.undo(3000);
      await s.expectFar(75000, '3,000 を取り消した');
      s.method('家賃', olive);
      await s.expectFar(75000, '家賃を三井に');
    });
  });

  group('片方だけ引いたあとで、組でなくなる', () {
    // 三井だけ・Amazonマスターだけを引いて、確定 14,000。支払い方を本当に直した（戻さない）・取り消した: 86,000
    for (final drawn in [[10000], [4000]]) {
      for (final (card, type) in [(olive, CardType.credit), (amazon, CardType.credit), (amazon, CardType.debit)]) {
        test('$drawn を引いた・$card を ${type.name} に直した', () async {
          await both(drawn);
          s.type(card, type);
          await s.expectFar(86000, '直した');
          s.undo(drawn.single);
          await s.expectFar(86000, '取り消した');
        });
      }
      test('$drawn を引いた・Amazonマスターを C にまとめる', () async {
        await both(drawn);
        if (s.a.renameOrMergeCard(amazon, 'C') != null) return;
        await s.expectFar(86000, 'まとめた');
        s.undo(drawn.single);
        await s.expectFar(86000, '取り消した');
      });
    }
  });

  group('三井住友が 2 枚', () {
    // 三井 10,000・Amazonマスター 4,000・C 7,000・家賃 6,000。C を Amazonマスターに間違えている間に、確定 10,000（三井）・4,000（三井B に
    //   Amazonマスターの分）が届き、家賃を Amazonマスターに直した。C を戻す: 100,000 − 14,000 − 7,000 − 6,000 ＝ 73,000
    test('間違えている間に、確定が 2 通届く', () async {
      await s.start(cards: [olive, oliveB, amazon, 'C']);
      s.usage('a', olive, 10000, nov(4));
      s.usage('z', amazon, 4000, nov(4));
      s.usage('c', 'C', 7000, nov(4));
      s.sub('家賃', 6000, '');
      s.type('C', CardType.amazon);
      s.bank('k1', olive, 10000);
      s.bank('k2', oliveB, 4000);
      s.method('家賃', amazon);
      s.type('C', CardType.credit);
      await s.expectFar(73000, 'C を戻した');
    });

    // 三井B の確定 9,000（5,000 と Amazonマスターの 4,000）。引いた C 7,000 を Amazonマスターに直してから取り消した。三井の確定 10,000 が届く:
    //   100,000 − 9,000 − 7,000 − 10,000 ＝ 74,000
    for (final merges in [false, true]) {
      test('別に引いた C を Amazonマスターに${merges ? 'まとめて' : '直して'}から取り消す・もう 1 通が届く', () async {
        await s.start(cards: [olive, oliveB, amazon, 'C']);
        s.usage('a', olive, 10000, nov(4));
        s.usage('b', oliveB, 5000, nov(4));
        s.usage('z', amazon, 4000, nov(4));
        s.usage('c', 'C', 7000, nov(4));
        s.bank('k2', oliveB, 9000);
        s.pay(7000);
        merges ? expect(s.a.renameOrMergeCard('C', amazon), isNull) : s.type('C', CardType.amazon);
        await s.expectFar(74000, 'Amazonマスターに');
        s.undo(7000);
        await s.expectFar(74000, '取り消した');
        s.bank('k1', olive, 10000);
        await s.expectFar(74000, 'もう 1 通');
      });
    }
  });

  // 三井 10,000・C 4,000。C は引いた。確定 14,000 は両方の分（C は Amazonマスターだった）。どこまで引いても・間違えて戻しても、
  //   100,000 − 14,000 ＝ 86,000
  group('引いた C は、Amazonマスターだった', () {
    for (final drawsOlive in [false, true]) {
      for (final merges in [false, true]) {
        test('${drawsOlive ? '三井も引いてから' : ''}C を${merges ? 'まとめて' : '直して'}、引いたのを取り消す', () async {
          await s.start(cards: [olive, if (merges) amazon, 'C']);
          s.usage('a', olive, 10000, nov(4));
          s.usage('c', 'C', 4000, nov(12));
          s.pay(4000);
          if (drawsOlive) s.pay(10000);
          s.bank('k1', olive, 14000);
          merges ? expect(s.a.renameOrMergeCard('C', amazon), isNull) : s.type('C', CardType.amazon);
          await s.expectFar(86000, 'Amazonマスターに');
          s.undo(4000);
          await s.expectFar(86000, '取り消した');
        });
      }
    }

    // 残りの 10,000 を確定で引いたあと
    for (final (card, wrong, right) in [(olive, CardType.credit, CardType.smbc), (olive, CardType.debit, CardType.smbc), ('C', CardType.credit, CardType.amazon)]) {
      test('残りも引いたあとで、$card を ${wrong.name} に間違えて戻す', () async {
        await s.start(cards: [olive, 'C']);
        s.usage('a', olive, 10000, nov(4));
        s.usage('c', 'C', 4000, nov(12));
        s.pay(4000);
        s.bank('k1', olive, 14000);
        s.type('C', CardType.amazon);
        s.pay(10000);
        await s.expectFar(86000, '全部引いた');
        for (final times in [1, 2]) {
          s.type(card, wrong);
          s.type(card, right);
          await s.expectFar(86000, '戻した（$times 回目）');
        }
        expect(s.a.pendingDraws, isEmpty);
      });
    }
  });

  // 三井の動画 3,000 を見込みで引いてから、口座振替に直した。そのあとで来た確定 4,000 は Amazonマスターの分だけ:
  //   100,000 − 3,000 − 4,000 ＝ 93,000（C 2,000 があれば 91,000）
  group('引いたあとで動かした。確定は Amazonマスターの分だけ', () {
    for (final (name, change) in <(String, void Function())>[
      ('動画を三井に戻す', () => s.method('動画', olive)),
      ('Amazonマスターの締め日を直す', () => s.a.setCardClosingDay(amazon, 20)),
      ('三井をクレジットに間違えて戻す', () {
        s.type(olive, CardType.credit);
        s.type(olive, CardType.smbc);
      }),
      ('C を Amazonマスターにまとめる', () => expect(s.a.renameOrMergeCard('C', amazon), isNull)),
      ('C を三井にまとめる', () => expect(s.a.renameOrMergeCard('C', olive), isNotNull)), // 引いた月とまだの月なので、先に処理してもらう
    ]) {
      test(name, () async {
        final hasC = name.startsWith('C');
        await s.start(cards: [olive, amazon, if (hasC) 'C']);
        s.sub('動画', 3000, olive);
        s.usage('z', amazon, 4000, nov(4));
        if (hasC) s.usage('c', 'C', 2000, nov(12));
        s.pay(3000);
        s.method('動画', '');
        s.bank('k1', olive, 4000);
        await s.expectFar(hasC ? 91000 : 93000, '確定が届いた');
        change();
        await s.expectFar(hasC ? 91000 : 93000, name);
      });
    }
  });

  // 三井 2,000・Amazonマスター 4,000・C 6,000（C も三井住友だった）・三井B 1,000。確定は 1 枚ずつ: 100,000 − 4,000 − 6,000 − 1,000 ＝ 89,000
  test('三井住友が 3 枚。確定が順に届いても、もう入っている Amazonマスターの分を、別に聞かない', () async {
    await s.start(cards: [olive, oliveB, amazon, 'C']);
    s.usage('b', oliveB, 1000, nov(4));
    s.usage('z', amazon, 4000, nov(4));
    s.usage('c', 'C', 6000, nov(4));
    s.bank('k1', olive, 4000);
    s.type('C', CardType.smbc);
    s.bank('k2', 'C', 6000);
    s.bank('k3', oliveB, 1000);
    await s.expectFar(89000, '3 通');
  });

  // 確定の来た C 5,000 を Amazonマスターにまとめた。三井の確定 14,000 は 10,000 と Amazonマスターの 4,000: 100,000 − 5,000 − 14,000 ＝ 81,000
  test('確定の来ているカードを Amazonマスターにまとめても、Amazonマスターの分は、三井住友の確定に入っている', () async {
    await s.start(cards: [olive, amazon, 'C']);
    s.usage('a', olive, 10000, nov(4));
    s.usage('z', amazon, 4000, nov(4));
    s.usage('c', 'C', 5000, nov(4));
    s.bank('k1', 'C', 5000);
    expect(s.a.renameOrMergeCard('C', amazon), isNull);
    s.bank('k2', olive, 14000);
    await s.expectFar(81000, '三井の確定');
  });

  // 三井 10,000 は見込みで、残りの 4,000（Amazonマスター）は確定で引いた。全部済み: 86,000
  for (final (card, type) in [(olive, CardType.credit), (amazon, CardType.credit), (amazon, CardType.debit)]) {
    test('見込みと確定で全部引いたあとで、$card を ${type.name} に直す', () async {
      await s.start(cards: [olive, amazon]);
      s.usage('a', olive, 10000, nov(4));
      s.usage('z', amazon, 4000, nov(4));
      s.pay(10000);
      s.bank('k1', olive, 14000);
      s.pay(4000);
      await s.expectFar(86000, '全部引いた');
      s.type(card, type);
      await s.expectFar(86000, '直した');
      expect(s.a.pendingDraws, isEmpty);
    });
  }

  // 両方を見込みで引いて、確定 14,000 が届いた。1 枚にまとめてから、片方だけ取り消す: 残高には、もう片方だけを引いてある
  for (final (undone, left) in [(4000, 90000), (10000, 96000)]) {
    test('2 枚とも引いて、まとめてから、$undone 円だけ取り消す', () async {
      await s.start(cards: [olive, amazon]);
      s.usage('a', olive, 10000, nov(4));
      s.usage('z', amazon, 4000, nov(4));
      s.pay(10000);
      s.pay(4000);
      s.bank('k1', olive, 14000);
      expect(s.a.renameOrMergeCard(amazon, olive), isNull);
      s.undo(undone);
      await s.expectView(left, 86000, [undone], '取り消した');
      s.undo(14000 - undone);
      await s.expectView(100000, 86000, [14000], '両方取り消した');
    });
  }

  // 三井の動画 3,000 を引いて、口座振替に直した。確定 10,000 は Amazonマスターの分だけ。引いたのを取り消したら、動画は口座から引く:
  //   100,000 − 3,000 − 10,000 ＝ 87,000（三井B の 1,000 があれば 86,000）
  for (final slipped in [true, false]) {
    test('Amazonマスターの分だけの確定が来た月に、${slipped ? '三井の支払い方を間違えて戻して' : 'もう 1 枚の引落日を直して'}から、引いたのを取り消す', () async {
      await s.start(cards: [olive, amazon, if (!slipped) oliveB]);
      s.sub('動画', 3000, olive);
      s.sub('家賃', 10000, amazon);
      if (!slipped) s.usage('b', oliveB, 1000, nov(4));
      s.pay(3000);
      s.method('動画', '');
      s.bank('k1', olive, 10000);
      slipped ? slip(olive, CardType.prepaid) : s.a.setCardPaymentDay(oliveB, 12);
      s.undo(3000);
      await s.expectView(100000, slipped ? 87000 : 86000, [3000, 10000, if (!slipped) 1000], '取り消した');
    });
  }

  // 三井 3,000 と Amazonマスター 6,000 の確定 9,000 を全部引いた。動画を三井B（1,000）に移してから、見込みで引いた 3,000 を取り消した:
  //   100,000 − 9,000 − 1,000 ＝ 90,000。動画は確定に入っているので、三井B の方では聞かない
  test('全部引いた確定から動画を移して、見込みで引いた分だけ取り消す', () async {
    await s.start(cards: [olive, oliveB, amazon]);
    s.sub('動画', 3000, olive);
    s.usage('b', oliveB, 1000, nov(4));
    s.usage('z', amazon, 6000, nov(4));
    s.pay(3000);
    s.bank('k1', olive, 9000);
    s.pay(6000);
    s.method('動画', oliveB);
    s.undo(3000);
    await s.expectView(94000, 90000, [3000, 1000], '取り消した');
  });

  // C 4,000（確定）・三井の動画 3,000（引いて、Amazonマスターに移した）・Amazonマスター 5,000（引いて、確定が届いた）: 88,000
  test('別のカードをまとめた三井に、Amazonマスターの分だけの確定が来てから、引いたのを取り消す', () async {
    await s.start(cards: [olive, amazon, 'C']);
    s.sub('動画', 3000, olive);
    s.usage('c', 'C', 4000, nov(4));
    s.usage('z', amazon, 5000, nov(4));
    s.bank('k1', 'C', 4000);
    s.pay(3000);
    s.method('動画', amazon);
    expect(s.a.renameOrMergeCard('C', olive), isNull);
    s.pay(5000);
    s.bank('k2', olive, 5000);
    await s.expectFar(88000, '三井の確定');
    s.undo(5000);
    await s.expectView(97000, 88000, [4000, 5000], '取り消した');
  });

  // 三井B 3,000 と Amazonマスター 4,000 を引いて、確定 7,000。Amazonマスターを三井にまとめてから、C 2,000 が Amazonマスターだったと直した。
  //   確定は全部引いてあるので、C はまだ: 100,000 − 7,000 − 2,000 ＝ 91,000（三井の動画 8,000 も引いてあれば 83,000）
  for (final withOlive in [false, true]) {
    test('全部引いた確定の Amazonマスターの分を三井にまとめても、別のカードは入らない${withOlive ? '（三井も引いてある）' : ''}', () async {
      final want = withOlive ? 83000 : 91000;
      await s.start(cards: [olive, oliveB, amazon, 'C']);
      if (withOlive) s.sub('動画', 8000, olive);
      s.usage('b', oliveB, 3000, nov(4));
      s.usage('z', amazon, 4000, nov(4));
      s.usage('c', 'C', 2000, nov(4));
      if (withOlive) s.pay(8000);
      s.pay(3000);
      s.pay(4000);
      s.bank('k1', oliveB, 7000);
      expect(s.a.renameOrMergeCard(amazon, olive), isNull);
      await s.expectFar(want, 'まとめた');
      s.type('C', CardType.amazon);
      await s.expectFar(want, 'C を直した');
    });
  }

  // 三井の動画 15,000 を引いて C に移した。確定 4,000 は Amazonマスターの家賃だけで、それも引いた。C 2,000 はまだ: 100,000 − 21,000 ＝ 79,000
  test('全部引いた確定に、あとからまとめた別のカードの分は入らない（引いた支払いを、そのカードに移してある）', () async {
    await s.start(cards: [olive, amazon, 'C']);
    s.sub('動画', 15000, olive);
    s.sub('家賃', 4000, amazon);
    s.usage('c', 'C', 2000, nov(4));
    s.pay(15000);
    s.method('動画', 'C');
    s.bank('k1', olive, 4000);
    s.pay(4000);
    await s.expectFar(79000, '引いた');
    expect(s.a.renameOrMergeCard('C', amazon), isNull);
    await s.expectView(81000, 79000, [2000], 'まとめた');
  });

  // 三井の動画 6,000・音楽 3,000 を引いた。音楽を移してから届いた確定は 6,000（動画だけ）。動画も移して、引いたのを取り消した:
  //   確定の 6,000 と、Amazonマスターに移した音楽の 3,000。100,000 − 9,000 ＝ 91,000
  test('引いた請求から 2 つ動かした。取り消したら、確定に入っていた方だけを、確定で数える', () async {
    await s.start(cards: [olive, amazon]);
    s.sub('動画', 6000, olive);
    s.sub('音楽', 3000, olive);
    s.pay(9000);
    s.method('音楽', amazon);
    s.bank('k1', olive, 6000);
    s.method('動画', amazon);
    await s.expectFar(91000, '移した');
    s.undo(9000);
    await s.expectView(100000, 91000, [6000, 3000], '取り消した');
  });

  // 三井の動画 7,000 は引いた。確定 17,000 の残り 10,000（Amazonマスター）はまだ: 100,000 − 17,000 ＝ 83,000
  for (final lost in [false, true]) {
    for (final wrong in [CardType.debit, CardType.credit, CardType.prepaid]) {
      test('片方だけ引いた確定の月に、三井にまとめてから、${lost ? '確定のメールがなくなって戻り、' : ''}${wrong.name} に間違えて戻す', () async {
        await s.start(cards: [olive, amazon]);
        s.sub('動画', 7000, olive);
        s.usage('z', amazon, 10000, nov(4));
        s.pay(7000);
        s.bank('k1', olive, 17000);
        expect(s.a.renameOrMergeCard(amazon, olive), isNull);
        if (lost) {
          s.lose('k1');
          s.bank('k1', olive, 17000);
        }
        slip(olive, wrong);
        await s.expectView(93000, 83000, [10000], '戻した');
      });
    }
  }

  // C 7,000 は、もう確定が来ている。家賃 10,000 は Amazonマスターの分で、三井の確定 10,000 に入っている: 100,000 − 17,000 ＝ 83,000
  for (final merged in [true, false]) {
    test('確定の来ている C を Amazonマスター${merged ? 'にまとめた' : 'の種類に直した'}。そのカードのもう 1 件は、三井の確定に入る', () async {
      await s.start(cards: [olive, amazon, 'C']);
      s.sub('家賃', 10000, merged ? olive : amazon);
      s.usage('c', 'C', 7000, nov(4));
      s.bank('k1', 'C', 7000);
      if (merged) {
        expect(s.a.renameOrMergeCard('C', amazon), isNull);
        s.method('家賃', amazon);
      } else {
        s.method('家賃', 'C');
        s.type('C', CardType.amazon);
      }
      await s.expectView(100000, 83000, [7000, 10000], '直した');
      s.bank('k2', olive, 10000);
      await s.expectView(100000, 83000, [7000, 10000], '三井の確定');
    });
  }

  // 三井 3,000 は引いて、確定も来た。家賃 6,000 と、Amazonマスターを通してまとめた C 2,000 は別の 1 件で、確定 8,000 が来た。家賃を口座振替に戻しても、
  //   8,000 はまだ: 100,000 − 3,000 − 8,000 ＝ 89,000（途中で「数えた」と書く確定を間違えて、8,000 が消えた）
  test('確定が 2 通ある月は、まだの 1 通で数えたと書く', () async {
    await s.start(cards: [olive, amazon, 'C']);
    s.usage('a', olive, 3000, nov(4));
    s.usage('c', 'C', 2000, nov(4));
    s.sub('家賃', 6000, '');
    s.pay(3000);
    s.bank('k1', olive, 3000);
    s.method('家賃', olive);
    expect(s.a.renameOrMergeCard('C', amazon), isNull);
    expect(s.a.renameOrMergeCard(amazon, olive), isNull);
    s.bank('k2', olive, 8000);
    await s.expectFar(89000, '2 通目');
    s.method('家賃', '');
    await s.expectView(97000, 89000, [8000], '家賃を戻した');
  });

  // 三井 20,000 は引いた。Amazonマスター 8,000 は、そのカードの確定 10,500 が来た。あとから Amazonマスターに直した動画 6,000 は、入りきらないので別に
  //   聞いている。三井の確定 28,700 が来ても、別に聞く（余りの 8,700 が何の分かは分からない。全部引いてある請求なので、差は聞かない）:
  //   100,000 − 20,000 − 10,500 − 6,000 ＝ 63,500
  test('確定の来ているカードの 2 件目は、三井の確定の余りには入れない', () async {
    await s.start(cards: [olive, amazon]);
    s.usage('a', olive, 20000, nov(4));
    s.usage('z', amazon, 8000, nov(4));
    s.sub('動画', 6000, '');
    s.pay(20000);
    s.bank('k1', amazon, 10500);
    s.method('動画', amazon);
    s.bank('k2', olive, 28700);
    await s.expectView(80000, 63500, [10500, 6000], '三井の確定');
  });

  // 三井の動画 12,000 を引いて C に移した。確定 2,000 は Amazonマスターの分だけ。音楽 5,000 の C をまとめた: 100,000 − 19,000 ＝ 81,000
  test('見込みで引いた分は入っていない確定が、なくなって戻っても、まだ引く', () async {
    await s.start(cards: [olive, amazon, 'C']);
    s.sub('動画', 12000, olive);
    s.sub('音楽', 5000, 'C');
    s.usage('z', amazon, 2000, nov(4));
    s.pay(12000);
    s.method('動画', 'C');
    s.bank('k1', olive, 2000);
    expect(s.a.renameOrMergeCard('C', amazon), isNull);
    await s.expectView(88000, 81000, [2000, 5000], 'まとめた');
    s.lose('k1');
    s.bank('k1', olive, 2000);
    await s.expectView(88000, 81000, [2000, 5000], '戻った');
  });

  // 家賃 10,000・動画 5,000 ＝ 確定 15,000。デビットの 2,000 は、使った日に残高から引いてある: 100,000 − 17,000 ＝ 83,000
  test('中身を動かして取り消したあとで、デビットのカードを Amazonマスターに直しても、使った分は消えない', () async {
    await s.start(cards: [olive, amazon, 'C']);
    s.type('C', CardType.debit);
    s.sub('家賃', 10000, amazon);
    s.sub('動画', 5000, amazon);
    s.usage('c', 'C', 2000, nov(20));
    s.pay(15000);
    s.bank('k1', olive, 15000);
    s.method('動画', 'C');
    s.undo(15000);
    await s.expectView(98000, 83000, [15000], '取り消した');
    s.type('C', CardType.amazon);
    await s.expectView(100000, 83000, [15000, 2000], '直した');
  });

  // 家賃 1,000 と音楽 20,000（C）を引いて、C を三井にまとめた。確定 26,000 には Amazonマスターの動画 5,000 も入っている。動画と本 2,000 を三井に
  //   直した。本は入っていない: 100,000 − 26,000 − 2,000 ＝ 72,000
  test('三井の 3 件のうち、確定に入っているものだけを、入っていることにする', () async {
    await s.start(cards: [olive, amazon, 'C']);
    s.sub('家賃', 1000, olive);
    s.sub('動画', 5000, amazon);
    s.sub('音楽', 20000, 'C');
    s.sub('本', 2000, '');
    s.pay(20000);
    s.pay(1000);
    expect(s.a.renameOrMergeCard('C', olive), isNull);
    s.bank('k1', olive, 26000);
    s.method('動画', olive);
    s.method('本', olive);
    await s.expectView(79000, 72000, [5000, 2000], '直した');
  });

  // C の確定 12,000 はまだ。三井 3,000 は引いた。本 1,500 を三井に直して、C をまとめた。確定 10,500 ＝ 3,000 ＋ 1,500 ＋ Amazonマスター 6,000:
  //   100,000 − 12,000 − 10,500 ＝ 77,500
  test('まとめたカードの確定には入っていないので別にしてあった Amazonマスターの分も、もう 1 通の確定に入る', () async {
    await s.start(cards: [olive, amazon, 'C']);
    s.usage('a', olive, 3000, nov(4));
    s.usage('z', amazon, 6000, nov(4));
    s.usage('c', 'C', 12000, nov(4));
    s.sub('本', 1500, '');
    s.bank('k1', 'C', 12000);
    s.pay(3000);
    s.method('本', olive);
    expect(s.a.renameOrMergeCard('C', olive), isNull);
    await s.expectView(97000, 77500, [12000, 1500, 6000], 'まとめた');
    s.bank('k2', olive, 10500);
    await s.expectView(97000, 77500, [12000, 7500], '2 通目');
  });

  // A の動画 10,000 と C 3,000 を引いてまとめた。確定 13,000 が届いてから動画を Amazonマスターに移して、3,000 を取り消した: 87,000
  test('2 枚とも引いてまとめて、確定が来てから、片方を移して、もう片方を取り消す', () async {
    await s.start(cards: ['A', amazon, 'C']);
    s.sub('動画', 10000, 'A');
    s.usage('c', 'C', 3000, nov(4));
    s.pay(10000);
    s.pay(3000);
    expect(s.a.renameOrMergeCard('C', 'A'), isNull);
    s.bank('k1', 'A', 13000);
    s.method('動画', amazon);
    s.undo(3000);
    await s.expectView(90000, 87000, [3000], '取り消した');
  });

  // 三井 12,505（まだ）と Amazonマスター 19,361（引いた）。確定 31,490 がなくなっている間に 31,885 も届き、31,490 が戻る
  // → 2 通で 63,375。引いたのは 19,361 だけ: 100,000 − 63,375 ＝ 36,625。⚠️ 19,361 を 2 通の両方に充てて、55,986 になっていた（2026-12-28）
  test('確定がなくなっている間に、Amazonマスターを引いて、もう 1 通も届く', () async {
    await s.start(cards: [olive, amazon]);
    s.usage('a', olive, 12505, nov(4));
    s.usage('z', amazon, 19361, nov(4));
    s.bank('k1', olive, 31490);
    s.lose('k1');
    s.pay(19361);
    s.bank('k2', olive, 31885);
    await s.expectView(80639, 68115, [12524], '2 通目'); // 31,885 − 19,361
    s.bank('k1', olive, 31490);
    await s.expectView(80639, 36625, [12524, 31490], '1 通目も戻った');
  });

  // 片方を引いた月に、確定 14,000 が届いてなくなり、その間にもう片方も引いて、確定が戻る: 全部引いてあるので、何も聞かない
  // ⚠️ Amazonマスター → 三井住友の順だと、三井住友の 10,000 をもう一度聞いていた（2026-12-28）
  for (final first in [10000, 4000]) {
    test('確定がなくなっている間に、もう片方を引く（先に $first）', () async {
      await s.start(cards: [olive, amazon]);
      s.usage('a', olive, 10000, nov(4));
      s.usage('z', amazon, 4000, nov(4));
      s.pay(first);
      s.bank('k1', olive, 14000);
      s.lose('k1');
      s.pay(14000 - first);
      s.bank('k1', olive, 14000);
      await s.expectView(86000, 86000, [], '確定が戻った');
      s.undo(14000 - first);
      await s.expectView(100000 - first, 86000, [14000 - first], 'あとから引いた方を取り消した');
    });
  }

  // C 10,000 は引いた。プリペイドのカードから C に直した 3,000 は、まだ: 100,000 − 10,000 − 3,000 ＝ 87,000
  for (final isSub in [true, false]) {
    test('プリペイドで払っていた${isSub ? '定期' : ' Amazon の注文'}を、引いたカードに直す', () async {
      await s.start(cards: [amazon, 'C']);
      s.type(amazon, CardType.prepaid);
      s.usage('c', 'C', 10000, nov(4));
      isSub ? s.sub('動画', 3000, amazon) : s.usage('amazon#1', amazon, 3000, nov(5));
      s.pay(10000);
      isSub ? s.method('動画', 'C') : expect(s.a.cardRepository.moveAmazonPaymentTo(s.row('amazon#1').id, 'C'), isTrue);
      await s.expectFar(87000, 'C に直した');
    });
  }

  // A の確定 10,000（ぴったり）。A をプリペイドに間違えている間に、口座振替の家賃 5,000 を A に直し、A を戻す: 100,000 − 10,000 − 5,000 ＝ 85,000
  for (final type in [CardType.prepaid, CardType.debit]) {
    test('カードを ${type.name} に間違えている間に、家賃をそのカードに直す', () async {
      await s.start();
      s.usage('a', 'A', 10000, nov(4));
      s.sub('家賃', 5000, '');
      s.bank('k1', 'A', 10000);
      s.type('A', type);
      s.method('家賃', 'A');
      s.type('A', CardType.credit);
      await s.expectFar(85000, 'A を戻した');
    });
  }

  // 三井 1,500 を引いた（98,500）。Amazonマスター 7,000 はまだ。確定 9,000 円（1,500 円は引いた分 → まだは 7,500）と、もう 1 通の確定 1,500 円が
  // 届く: 100,000 − 9,000 − 1,500 ＝ 89,500。確定のメールがなくなって戻っただけなら、何度でも同じ。
  // ⚠️ 2026-12 まで、9,000 円がなくなっている間は「1,500 円の確定は、引いた分」に見えるのを、戻る直前に書き留めていて、引いた 1,500 円が
  //   2 通の両方に入っていた（1,500 円が、見込みからも確認待ちからも消えた）
  group('片方だけ引いた月の確定が 2 通あって、メールがなくなって戻る', () {
    final since = differencesSince;
    tearDown(() => differencesSince = since);
    List<int> waiting() => [for (final d in s.a.pendingDraws) d.amount]..sort();
    for (final asks in [false, true]) {
      for (final gone in [['k1'], ['k2'], ['k1', 'k2']]) {
        test('$gone${asks ? '（差額を聞く確定）' : ''}', () async {
          differencesSince = asks ? DateTime(2000) : DateTime(2030);
          for (final amazonAmount in [7000, 7500]) {
            await s.start(cards: [olive, amazon]);
            s.usage('a', olive, 1500, nov(4));
            s.usage('z', amazon, amazonAmount, nov(4));
            s.pay(1500);
            s.bank('k1', olive, 9000);
            s.bank('k2', olive, 1500);
            // 💡 9,000 円がちょうど 1,500 ＋ 7,500 で、差額を聞かない確定なら、2 通目の 1,500 円は、引いた 1,500 円の確定とみなす（前からの決まり）
            final far = amazonAmount == 7500 && !asks ? 91000 : 89500;
            await s.expectFar(far, '2 通');
            final was = waiting();
            if (amazonAmount == 7000) expect(was, [1500, 7500]);
            void isSame(String why) {
              expect(s.far, far, reason: '$why $amazonAmount');
              expect(waiting().fold(0, (sum, v) => sum + v), was.fold(0, (sum, v) => sum + v), reason: '$why $amazonAmount');
            }

            for (final atOnce in [true, false, true]) {
              final mails = {for (final id in gone) id: s.mails.remove(id)!};
              s.fetch();
              expect(s.a.effectiveBalance, 98500);
              for (final e in mails.entries) {
                s.mails[e.key] = e.value;
                if (!atOnce) s.fetch();
              }
              s.fetch();
              isSame(atOnce ? 'いっしょに戻った' : '1 通ずつ戻った');
            }
            await s.expectFar(far, '書き出して読み直した');
          }
        });
      }
    }
  });
}
