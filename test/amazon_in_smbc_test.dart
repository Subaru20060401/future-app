// 💡 三井住友の確定には、Amazonマスターの分も入っている。どの Amazonマスターの請求が、どの確定に入っているかは、額で決めるしかない。
//   一度「入っていない（別に引く）」と決めたものを、ほかの操作のたびに額で決め直すと、まだの支払いが確定に紛れて、引かれないまま消える
//   （第 6 回の独立レビューで見つけた形。三井住友が 2 枚・Amazonマスターの請求が 2 件）。手計算。
//   残高 100,000 を 11/1 に書いた人の、12/29 の画面。カードは月末締め・翌月 10 日払い。期待値は 1 年先の月末 ＝ 100,000 − 払う全部
import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/domain/rules/card_type.dart';

import 'support/bill_story.dart';

const smbcB = '三井B'; // 三井住友の、もう 1 枚

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late BillStory s;
  Future<void> start(List<String> cards) => (s = BillStory()).start(cards: cards);

  group('別に引くと決めた Amazonマスターの支払いは、ほかの操作で、確定に入らない', () {
    // 三井OLIVE 14,000（10,000 ＋ Amazon 4,000）・三井B 8,500（中身 5,000）。C の 2,100 はどちらにも入れていない:
    // 100,000 − 14,000 − 8,500 − 2,100 ＝ 75,400
    final changes = <String, void Function()>{
      'Amazonマスターの締め日を変えて戻す': () {
        s.a.setCardClosingDay(amazon, 15);
        s.a.setCardClosingDay(amazon, 31);
      },
      '三井OLIVE の引落日を変えて戻す': () {
        s.a.setCardPaymentDay(olive, 11);
        s.a.setCardPaymentDay(olive, 10);
      },
      '三井B の名前を変える': () => s.a.renameOrMergeCard(smbcB, '三井C'),
      'C の名前を変える': () => s.a.renameOrMergeCard('C', 'Amazon2'),
      'Amazonマスターの利用のメールがなくなって戻る': () {
        final m = s.mails['z']!;
        s.lose('z');
        s.mails['z'] = m;
        s.fetch();
      },
      '三井OLIVE の確定のメールがなくなって戻る': () {
        final m = s.mails['k1']!;
        s.lose('k1');
        s.mails['k1'] = m;
        s.fetch();
      },
      '確定を引いてから、締め日を変えて戻す': () {
        s.pay(14000);
        s.pay(8500);
        s.a.setCardClosingDay(amazon, 15);
        s.a.setCardClosingDay(amazon, 31);
      },
    };
    for (final cards in [[smbcB, olive], [olive, smbcB]]) {
      changes.forEach((name, change) {
        test('三井住友 2 枚（先に ${cards.first}）・$name', () async {
          await start([...cards, amazon, 'C']);
          s.usage('a', olive, 10000, nov(4));
          s.usage('b', smbcB, 5000, nov(4));
          s.usage('z', amazon, 4000, nov(4));
          s.bank('k1', olive, 14000);
          s.bank('k2', smbcB, 8500);
          s.usage('c', 'C', 2100, nov(4));
          s.type('C', CardType.amazon);
          await s.expectFar(75400, 'C を Amazonマスターに');
          change();
          await s.expectFar(75400, name);
        });
      });

      test('三井住友 2 枚（先に ${cards.first}）・Amazonマスターに定期を足して、口座振替に直す', () async {
        await start([...cards, amazon, 'C']);
        s.usage('a', olive, 10000, nov(4));
        s.usage('b', smbcB, 5000, nov(4));
        s.usage('z', amazon, 4000, nov(4));
        s.bank('k1', olive, 14000);
        s.bank('k2', smbcB, 8500);
        s.usage('c', 'C', 2100, nov(4));
        s.type('C', CardType.amazon);
        s.sub('家賃', 30000, amazon);
        s.method('家賃', '');
        await s.expectFar(45400, '家賃 30,000 も');
      });

      // C の 3,300 を間違えて Amazonマスターに直して戻す: 100,000 − 22,500 − 3,300 ＝ 74,200
      for (final isSub in [true, false]) {
        for (final paid in [true, false]) {
          test('C（${isSub ? '定期' : '利用'} 3,300）を Amazonマスターに直して戻す（先に ${cards.first}${paid ? '・確定は引いた' : ''}）', () async {
            await start([...cards, amazon, 'C']);
            s.usage('a', olive, 10000, nov(4));
            s.usage('b', smbcB, 5000, nov(4));
            s.usage('z', amazon, 4000, nov(4));
            s.bank('k1', olive, 14000);
            s.bank('k2', smbcB, 8500);
            isSub ? s.sub('動画', 3300, 'C') : s.usage('c', 'C', 3300, nov(4));
            if (paid) {
              s.pay(14000);
              s.pay(8500);
            }
            await s.expectFar(74200, '前');
            s.type('C', CardType.amazon);
            s.type('C', CardType.credit);
            await s.expectFar(74200, '戻した');
          });
        }
      }

      // 三井OLIVE 10,000（ぴったり・引いた）と、三井B 8,500（中身 5,000）。動画を Amazonマスターに直して戻す: 81,500 − 動画
      for (final v in [1500, 2000, 3400]) {
        test('動画 $v を Amazonマスターに直して戻す（先に ${cards.first}）', () async {
          await start([...cards, amazon]);
          s.usage('a', olive, 10000, nov(4));
          s.usage('b', smbcB, 5000, nov(4));
          s.bank('k1', olive, 10000);
          s.bank('k2', smbcB, 8500);
          s.sub('動画', v, '');
          s.pay(10000);
          s.method('動画', amazon);
          s.method('動画', '');
          await s.expectFar(81500 - v, '戻した');
        });
      }

      // どちらの確定にも 3,500 円の余りがある（三井OLIVE 22,000 ＝ 17,000 ＋ Amazon 1,500 ＋ 3,500・三井B 12,700 ＝ 9,200 ＋ 3,500）。Amazonマスターの分が
      // どちらに入っているかで、余りは 5,000 円にも見える。まだの家賃 5,700 円は、どちらにも入らない: 100,000 − 34,700 − 5,700 ＝ 59,600
      test('どちらの確定に入っているか分からないとき、家賃を三井住友に直す（先に ${cards.first}）', () async {
        await start([...cards, amazon, 'C']);
        s.usage('a', olive, 17000, nov(4));
        s.usage('z', amazon, 1500, nov(4));
        s.usage('b', smbcB, 9200, nov(4));
        s.bank('k1', olive, 22000);
        s.bank('k2', smbcB, 12700);
        s.sub('家賃', 5700, 'C');
        await s.expectFar(59600, '前');
        for (final to in [olive, smbcB, 'C']) {
          s.method('家賃', to);
          await s.expectFar(59600, '家賃を $to に');
        }
      });

      // 三井OLIVE 22,900（9,700 ＋ Amazon 11,300 ＋ 1,900）・三井B 11,500（10,800 ＋ 700）: 65,600。
      // 締め日を間違えている間は、三井B の利用が 1 月の請求に出て、Amazonマスターの 11,300 円が三井B の方に合う
      test('もう 1 枚の締め日を間違えて直して戻す（先に ${cards.first}）', () async {
        await start([...cards, amazon]);
        s.usage('a', olive, 9700, nov(4));
        s.usage('z', amazon, 11300, nov(4));
        s.usage('b', smbcB, 10800, nov(20));
        s.bank('k1', olive, 22900);
        s.bank('k2', smbcB, 11500);
        await s.expectFar(65600, '前');
        s.a.setCardClosingDay(smbcB, 5);
        s.a.setCardClosingDay(smbcB, 31);
        await s.expectFar(65600, '戻した');
      });

      // 引いた Amazonマスターの 4,700 円は、1 通の確定（5,000）からだけ外す。もう 1 通（5,500）からは外さない: 100,000 − 10,500 ＝ 89,500
      for (final to in [CardType.prepaid, CardType.credit, CardType.debit]) {
        test('Amazonマスターの分を引いてから、三井OLIVE を ${to.name} に間違えて直して戻す（先に ${cards.first}）', () async {
          await start([...cards, amazon]);
          s.usage('z', amazon, 4700, nov(4));
          s.bank('k1', olive, 5000);
          s.bank('k2', smbcB, 5500);
          await s.expectFar(89500, '前');
          s.type(amazon, CardType.credit);
          s.pay(4700);
          s.type(amazon, CardType.amazon);
          await s.expectFar(89500, 'Amazonマスターに戻した');
          s.type(olive, to);
          s.type(olive, CardType.smbc);
          await s.expectFar(89500, '三井OLIVE も戻した');
        });
      }

      // 三井OLIVE 14,700（10,000 ＋ Amazon 4,000 ＋ 700）・三井B 8,500（5,000）: 76,800
      for (final to in [CardType.prepaid, CardType.debit, CardType.credit]) {
        test('Amazonマスターを ${to.name} に直して戻す（先に ${cards.first}）', () async {
          await start([...cards, amazon]);
          s.usage('a', olive, 10000, nov(4));
          s.usage('b', smbcB, 5000, nov(4));
          s.usage('z', amazon, 4000, nov(4));
          s.bank('k1', olive, 14700);
          s.bank('k2', smbcB, 8500);
          s.type(amazon, to);
          s.type(amazon, CardType.amazon);
          await s.expectFar(76800, '戻した');
        });
      }
    }

    // 確定 19,000 ＝ 三井 4,600 ＋ Amazon 12,500 ＋ 1,900。動画 5,400 は入らない: 100,000 − 19,000 − 5,400 ＝ 75,600
    for (final merges in [true, false]) {
      for (final (card, to) in [
        (amazon, CardType.prepaid), (amazon, CardType.debit), (amazon, CardType.credit), //
        (olive, CardType.prepaid), (olive, CardType.debit), (olive, CardType.credit),
      ]) {
        test('動画を Amazonマスターに${merges ? 'まとめて' : '直して'}、$card を ${to.name} に直して戻す', () async {
          await start([olive, amazon, 'C']);
          s.usage('a', olive, 4600, nov(12));
          s.usage('z', amazon, 12500, nov(12));
          s.sub('動画', 5400, 'C');
          s.bank('k1', olive, 19000);
          merges ? s.a.renameOrMergeCard('C', amazon) : s.method('動画', amazon);
          await s.expectFar(75600, 'Amazonマスターへ');
          s.type(card, to);
          s.type(card, card == olive ? CardType.smbc : CardType.amazon);
          await s.expectFar(75600, '戻した');
        });
      }
    }
  });

  group('Amazonマスターの別の 1 件を引いたあとで、ほかの利用がなくなって戻る', () {
    void trip(String id, {required bool toTrash}) {
      final m = s.mails[id]!, p = s.row(id).id;
      if (toTrash) {
        s.a.removePayment(p);
        s.a.restorePayment(p);
      } else {
        s.lose(id);
        s.mails[id] = m;
        s.fetch();
      }
    }

    // 確定 27,200 ＝ 6,500 ＋ Amazon 11,700 ＋ 7,100 ＋ 1,900。家賃 4,100（引いた）は別: 100,000 − 27,200 − 4,100（− 三井B 13,000）
    for (final two in [false, true]) {
      for (final toTrash in [false, true]) {
        test('家賃 4,100（三井住友 ${two ? 2 : 1} 枚・${toTrash ? 'ゴミ箱' : 'メール'}）', () async {
          final want = 68700 - (two ? 13000 : 0);
          await start([olive, if (two) smbcB, amazon]);
          s.usage('a', olive, 6500, nov(4));
          s.usage('y', amazon, 11700, nov(4));
          s.usage('z', amazon, 7100, nov(5));
          if (two) s.usage('b', smbcB, 13000, nov(4));
          s.bank('k1', olive, 27200);
          if (two) s.bank('k2', smbcB, 13000);
          s.sub('家賃', 4100, '');
          s.method('家賃', amazon);
          s.pay(4100);
          await s.expectFar(want, '引いた');
          trip('y', toTrash: toTrash);
          await s.expectFar(want, '戻った');
        });
      }
    }

    // 引いた C 2,200。確定 17,600 ＝ 12,600 ＋ 3,000 ＋ Amazon 2,000: 100,000 − 17,600 − 2,200 ＝ 80,200
    for (final merges in [false, true]) {
      for (final toTrash in [false, true]) {
        test('引いた C を Amazonマスターに${merges ? 'まとめた' : '直した'}（${toTrash ? 'ゴミ箱' : 'メール'}）', () async {
          await start([olive, amazon, 'C']);
          s.usage('a', olive, 12600, nov(12));
          s.usage('b', olive, 3000, nov(12));
          s.usage('z', amazon, 2000, nov(13));
          s.buy('C', 2200, nov(12));
          s.bank('k1', olive, 17600);
          s.pay(2200);
          merges ? s.a.renameOrMergeCard('C', amazon) : s.type('C', CardType.amazon);
          await s.expectFar(80200, 'Amazonマスターへ');
          trip('b', toTrash: toTrash);
          await s.expectFar(80200, '戻った');
        });
      }
    }
  });

  group('見込みで引いた C を、あとから Amazonマスターに直した・まとめた', () {
    // 確定の、何の分か分からない額に入りきらないなら、その確定からは外さない: 100,000 − 確定 − C
    for (final (known, bank, c) in [(0, 5700, 8000), (9900, 11800, 3400), (0, 5700, 31000), (6500, 8400, 31000)]) {
      for (final how in ['支払い方', 'まとめる', '名前だけ']) {
        test('確定 $bank（中身 $known）・C $c（$how）。取り消しても', () async {
          await start([olive, if (how != '名前だけ') amazon, 'C']);
          final want = 100000 - bank - c;
          if (known > 0) s.usage('a', olive, known, nov(4));
          s.usage('c', 'C', c, nov(12));
          s.bank('k1', olive, bank);
          s.pay(c);
          how == '支払い方' ? s.type('C', CardType.amazon) : s.a.renameOrMergeCard('C', amazon);
          await s.expectFar(want, '直した');
          s.undo(c);
          await s.expectFar(want, '取り消した');
        });
      }
    }
  });

  // 三井 30,000・確定 34,800。Amazonマスターの動画 3,000 も入っている: 100,000 − 34,800 ＝ 65,200。
  // ⚠️ 三井へ移すとき、前の中身の 3,000 と、入ってきた 3,000 の両方を数えると、入りきらないように見える
  test('確定に入っている支払いを、Amazonマスターから三井住友へ移して戻す', () async {
    await start([olive, amazon]);
    s.usage('a', olive, 30000, nov(4));
    s.sub('動画', 3000, amazon);
    s.bank('k1', olive, 34800);
    await s.expectFar(65200, '前');
    s.method('動画', olive);
    await s.expectFar(65200, '三井へ');
    s.method('動画', amazon);
    await s.expectFar(65200, '戻した');
  });

  // 同じ確定に、C からまとめた動画 3,000 が入っている。口座振替の家賃 5,000 を間違えて Amazonマスターに直すと、家賃の方が入って、動画が押し出される。
  // 戻したら、動画はまた入る: 100,000 − 34,800 − 5,000 ＝ 60,200
  test('間違えて直した支払いに押し出されただけのものは、入っていないと書かない', () async {
    await start([olive, amazon, 'C']);
    s.usage('a', olive, 30000, nov(4));
    s.sub('動画', 3000, 'C');
    s.sub('家賃', 5000, '');
    s.bank('k1', olive, 34800);
    s.a.renameOrMergeCard('C', amazon);
    await s.expectFar(60200, 'まとめた');
    s.method('家賃', amazon);
    s.method('家賃', '');
    await s.expectFar(60200, '戻した');
  });

  // 三井OLIVE の確定 20,000（ぴったり）。Amazonマスターの 13,700 は、決まりで入っていることにしている。C の確定 29,500（中身 10,800）:
  // 100,000 − 49,500 ＝ 50,500。C を三井住友に間違えて直すと、13,700 は C の確定の方に入る（三井OLIVE の方には入っていないと書く）。
  // C が三井住友でなくなったら、それは無かったことにする
  for (final to in [CardType.credit, CardType.debit, CardType.prepaid]) {
    test('確定の来ているほかのカードを三井住友に間違えて直して、${to.name} にする', () async {
      await start([olive, amazon, 'C']);
      s.usage('a', olive, 20000, nov(4));
      s.usage('z', amazon, 13700, nov(4));
      s.usage('c', 'C', 10800, nov(4));
      s.bank('k1', olive, 20000);
      s.bank('k2', 'C', 29500);
      await s.expectFar(50500, '前');
      s.type('C', CardType.smbc);
      await s.expectFar(50500, '三井住友に');
      s.type('C', to);
      await s.expectFar(50500, '直した');
    });
  }

  // 0 円になった Amazonマスターの 2 件目（引いたあとで返品）があり、確定が中身より 2,000 少ない月に、まだの 5,000 を Amazonマスターへ。
  // 三井 10,000 ＋ Amazon 5,000・確定 13,000。C 3,000 は引いた: 100,000 − 13,000 − 3,000 − 5,000 ＝ 79,000
  for (final refund in [false, true]) {
    test('0 円の 2 件目${refund ? '（返品）' : 'なし'}と、まだの 5,000', () async {
      await start([olive, amazon, 'C']);
      s.usage('a', olive, 10000, nov(4));
      s.usage('z', amazon, 5000, nov(12));
      s.usage('c', 'C', 3000, nov(12));
      s.sub('動画', 5000, '');
      s.bank('k1', olive, 13000);
      s.pay(3000);
      if (refund) s.usage('r', 'C', -3000, nov(25));
      s.a.renameOrMergeCard('C', amazon);
      await s.expectFar(79000, 'まとめた');
      s.method('動画', amazon);
      await s.expectFar(79000, 'Amazonマスターへ');
      s.method('動画', '');
      await s.expectFar(79000, '戻した');
    });
  }

  // 見込みで引いた C（と D）を、引いた Amazonマスターにまとめてから、三井住友の確定が届く。まとめた分（2 件目から）がその確定に入っているかは、
  // 額で決める。三井 10,000・Amazonマスター（引いた）・確定・C と D → 入っている額
  group('引いたカードを Amazonマスターにまとめたあとで、三井住友の確定が届く', () {
    for (final (name, amazonUse, confirmed, drawn, inside) in [
      // 中身 15,000 に 600 円足りない確定。余りが無いので、500 円は入っていない
      ('余りが無い', 5000, 14400, [500], 0),
      // 同じ。400 円足りない確定と、引いた 300 円（割引・手数料とみなせるほど小さくても、余りは無い）
      ('余りが無い（小さい額）', 5000, 14600, [300], 0),
      // 余り 5,000。6,200 は入りきらない。2,000 は入る
      ('片方だけ入る', 1000, 16000, [2000, 6200], 2000),
      // 余り 9,000。11,000 は入りきらない（入れた方が、差は小さく見える）
      ('入りきらない', 1000, 20000, [11000], 0),
      // 余り 3,000 とちょうど同じ
      ('ちょうど同じ', 5000, 18000, [3000], 3000),
      ('2 枚でちょうど同じ', 1000, 19200, [2000, 6200], 8200),
    ]) {
      test(name, () async {
        final cards = ['C', 'D'].sublist(0, drawn.length);
        await start([olive, amazon, ...cards]);
        s.usage('a', olive, 10000, nov(4));
        s.usage('z', amazon, amazonUse, nov(4));
        s.pay(amazonUse);
        for (final (i, card) in cards.indexed) {
          s.usage('u$i', card, drawn[i], nov(12));
          s.pay(drawn[i]);
          expect(s.a.renameOrMergeCard(card, amazon), isNull);
        }
        s.bank('k1', olive, confirmed);
        final int paid = drawn.fold(0, (sum, v) => sum + v);
        // 100,000 − 引いた分 −（確定 − その中に入っている、引いた分）
        final want = 100000 - amazonUse - paid - (confirmed - amazonUse - inside);
        await s.expectFar(want, '確定が届いた');
        s.a.setCardClosingDay(amazon, 20);
        s.a.setCardClosingDay(amazon, 31);
        await s.expectFar(want, 'Amazonマスターの締め日を直して戻した');
      });
    }

    // 三井 10,000（引いた）のあとで、定期 4,000 を三井に直した（別に聞く）。Amazonマスター 3,000。そのあとで届いた確定に、どれが入っていても、
    // 引いた分はもう聞かず、まだの分は 1 回だけ聞く: 100,000 − 10,000 − 3,000 − 4,000 ＝ 83,000。まとめた C の 2,000 は、入っていない: 81,000
    for (final (confirmed, drawn, due) in [
      (17000, true, [4000]), (13000, true, [4000]), (14000, true, [4000]), (10000, true, [4000]), // Amazonマスターも引いた
      (17000, false, [7000]), (13000, false, [3000, 4000]),
    ]) {
      for (final merged in [false, if (drawn) true]) {
        test('三井住友の請求も 2 件ある（確定 $confirmed・Amazonマスターは${drawn ? '引いた' : 'まだ'}${merged ? '・C も' : ''}）', () async {
          await start([olive, amazon, 'C']);
          s.usage('a', olive, 10000, nov(4));
          s.pay(10000);
          s.sub('家賃', 4000, '');
          s.method('家賃', olive);
          s.usage('z', amazon, 3000, nov(4));
          if (drawn) s.pay(3000);
          if (merged) {
            s.usage('u', 'C', 2000, nov(12));
            s.pay(2000);
            expect(s.a.renameOrMergeCard('C', amazon), isNull);
          }
          final want = merged ? 81000 : 83000;
          await s.expectFar(want, '確定の前');
          s.bank('k1', olive, confirmed);
          await s.expectFar(want, '確定が届いた');
          expect([for (final d in s.a.pendingDraws) d.amount]..sort(), due);
          due.forEach(s.pay);
          await s.expectFar(want, '引いた');
        });
      }
    }

    // 三井 10,000・Amazonマスター 1,000（引いた）・確定 20,000（余り 9,000）。まとめた C の 11,000（引いた）は入っていない。そのあとで、三井の中身が
    // 減って余りが増えても、入っていないまま: 締め日を直すと 3,000 は翌月の請求になる: 100,000 − 12,000 − 19,000 − 3,000 ＝ 66,000
    test('届いたときに入っていないと決めた分は、あとで余りが増えても、入らない', () async {
      await start([olive, amazon, 'C']);
      s.usage('a', olive, 7000, nov(4));
      s.usage('b', olive, 3000, nov(20));
      s.usage('z', amazon, 1000, nov(4));
      s.pay(1000);
      s.usage('u', 'C', 11000, nov(12));
      s.pay(11000);
      expect(s.a.renameOrMergeCard('C', amazon), isNull);
      s.bank('k1', olive, 20000);
      await s.expectFar(69000, '確定が届いた');
      s.a.setCardClosingDay(olive, 15);
      await s.expectFar(66000, '三井の締め日 15');
    });

    // 三井 10,000・Amazonマスター 5,000（引いた）・確定 19,500（余り 4,500）。口座振替の定期を Amazonマスターに直すと、引いた請求とは別の 1 件になる。確定に
    // 入っているかは、額で決める: 3,000 は入る（100,000 − 19,500 ＝ 80,500）。6,500 は入らない（74,000）
    for (final (amount, want) in [(3000, 80500), (6500, 74000)]) {
      test('引いた Amazonマスターに、まだの $amount を足す', () async {
        await start([olive, amazon]);
        s.usage('a', olive, 10000, nov(4));
        s.usage('z', amazon, 5000, nov(4));
        s.pay(5000);
        s.sub('動画', amount, '');
        s.bank('k1', olive, 19500);
        await s.expectFar(80500 - amount, '前');
        s.method('動画', amazon);
        await s.expectFar(want, 'Amazonマスターへ');
        s.method('動画', '');
        await s.expectFar(80500 - amount, '戻した');
      });
    }

    // 1 件目は、額によらず、いつも入っているとみなす（docs §4。公開中の版と同じ）: 100,000 − 11,000 −（19,000 − 11,000）＝ 81,000
    test('引いた C を Amazonマスターに直した（C の 1 件目）', () async {
      await start([olive, amazon, 'C']);
      s.usage('a', olive, 10000, nov(4));
      s.usage('u', 'C', 11000, nov(12));
      s.pay(11000);
      s.type('C', CardType.amazon);
      s.bank('k1', olive, 19000);
      await s.expectFar(81000, '確定が届いた');
    });
  });

  // 三井 30,000・確定 34,800（余り 4,800）。動画 3,000 を Amazonマスターに直すと、入っているかもしれない。次の家賃 4,500 は、残りの 1,800 に入らないので
  // 別に聞く。動画を口座振替に戻しても、家賃は別のまま: 100,000 − 34,800 − 4,500 ＝ 60,700 → 動画も引いて 57,700
  for (final how in ['支払い方', 'まとめる', 'カードの支払い方']) {
    test('入っているかもしれない支払いを外しても、別に引くことにした家賃は、確定に入らない（$how）', () async {
      await start([olive, amazon, if (how != '支払い方') 'C']);
      s.usage('a', olive, 30000, nov(4));
      s.sub('動画', 3000, '');
      s.sub('家賃', 4500, how == '支払い方' ? '' : 'C');
      s.bank('k1', olive, 34800);
      s.method('動画', amazon);
      await s.expectFar(60700, '動画');
      if (how == '支払い方') s.method('家賃', amazon);
      if (how == 'まとめる') s.a.renameOrMergeCard('C', amazon);
      if (how == 'カードの支払い方') s.type('C', CardType.amazon);
      await s.expectFar(60700, '家賃');
      s.method('動画', '');
      await s.expectFar(57700, '動画を戻した');
      s.a.setCardClosingDay(amazon, 20);
      s.a.setCardClosingDay(amazon, 31);
      await s.expectFar(57700, '締め日を直して戻した');
    });
  }

  // 三井 20,000・確定 24,000。Amazonマスターの 13,700 は、決まりで入っていることにしているが、額には入りきらない。このときは三井住友の分だけで余り
  // （4,000）を見る。口座振替の動画を三井住友に直すと: 3,000 は入っているかもしれないので、別には聞かない（76,000）。7,000 は入らない（69,000）
  for (final (amount, moved) in [(3000, 76000), (7000, 69000)]) {
    test('Amazonマスターの分が入りきらない確定の余りと、まだの $amount', () async {
      await start([olive, amazon]);
      s.usage('a', olive, 20000, nov(4));
      s.usage('z', amazon, 13700, nov(4));
      s.sub('動画', amount, '');
      s.bank('k1', olive, 24000);
      await s.expectFar(76000 - amount, '前');
      s.method('動画', olive);
      await s.expectFar(moved, '三井住友へ');
      s.method('動画', '');
      await s.expectFar(76000 - amount, '戻した');
    });
  }

  group('三井住友カードの設定を変える・まとめるときは、確定に入っている Amazonマスターの分も見る', () {
    // 5,700 でなく 6,000 なら、三井 13,800 ＋ 6,000 が確定とちょうど同じになる。Amazonマスターの 4,100 が入っているので、これも入らない:
    // 100,000 − 19,800 − 6,000 ＝ 74,200
    for (final paid in [false, true]) {
      test('締め日 15 → 31。Amazonマスターの分を忘れると、ちょうど同じ額になる${paid ? '・引いた' : ''}', () async {
        await start([olive, amazon]);
        s.a.setCardClosingDay(olive, 15);
        s.usage('a', olive, 13800, nov(4));
        s.usage('z', amazon, 4100, nov(12));
        s.usage('u', olive, 6000, nov(20));
        s.bank('k1', olive, 19800);
        if (paid) s.pay(19800);
        await s.expectFar(74200, '前');
        s.a.setCardClosingDay(olive, 31);
        await s.expectFar(74200, '締め日 31');
      });
    }

    // 確定 19,800 ＝ 三井 13,800 ＋ Amazon 4,100 ＋ 1,900。5,700 は入らない: 100,000 − 19,800 − 5,700 ＝ 74,500
    for (final paid in [false, true]) {
      test('締め日 15 → 31（11/20 の 5,700 が、確定の来た月に入る）${paid ? '・引いた' : ''}', () async {
        await start([olive, amazon]);
        s.a.setCardClosingDay(olive, 15);
        s.usage('a', olive, 13800, nov(4));
        s.usage('z', amazon, 4100, nov(12));
        s.usage('u', olive, 5700, nov(20));
        s.bank('k1', olive, 19800);
        if (paid) s.pay(19800);
        s.a.setCardClosingDay(olive, 31);
        await s.expectFar(74500, '締め日 31');
        s.a.setCardClosingDay(olive, 15);
        await s.expectFar(74500, '締め日 15');
      });
      for (final (from, to) in [(olive, 'C'), ('C', olive)]) {
        test('$from を $to にまとめる${paid ? '・引いた' : ''}', () async {
          await start([olive, amazon, 'C']);
          s.usage('a', olive, 13800, nov(4));
          s.usage('z', amazon, 4100, nov(12));
          s.usage('u', 'C', 5700, nov(20));
          s.bank('k1', olive, 19800);
          if (paid) s.pay(19800);
          s.a.renameOrMergeCard(from, to);
          await s.expectFar(74500, 'まとめた');
        });
      }
    }
  });

  group('デビット・プリペイドに直してある間に変えて、クレジットに戻す', () {
    final changes = <String, void Function()>{
      '締め日を 22 日に': () => s.a.setCardClosingDay('A', 22),
      '引落日を 12 日に': () => s.a.setCardPaymentDay('A', 12),
      'そのまま': () {},
    };
    for (final to in [CardType.debit, CardType.prepaid]) {
      changes.forEach((name, change) {
        // A の確定 6,700（中身 6,000）。C の 5,200 は入らない: 100,000 − 6,700 − 5,200 ＝ 88,100
        test('まとめたときに別の 1 件にした 5,200（${to.name}・$name）', () async {
          await start(['C']);
          s.buy('A', 6000, nov(12));
          s.bank('k1', 'A', 6700);
          s.buy('C', 5200, nov(13));
          s.a.renameOrMergeCard('C', 'A');
          await s.expectFar(88100, 'まとめた');
          s.type('A', to);
          change();
          s.type('A', CardType.credit);
          await s.expectFar(88100, 'クレジットに戻した');
        });

        // A の確定 3,900（中身は分からない）。動画 5,200 は入らない: 100,000 − 3,900 − 5,200 ＝ 90,900
        test('中身の分からない確定と、別の 1 件の動画（${to.name}・$name）', () async {
          await start([]);
          s.bank('k1', 'A', 3900);
          s.sub('動画', 5200, '');
          s.method('動画', 'A');
          s.type('A', to);
          change();
          s.type('A', CardType.credit);
          await s.expectFar(90900, 'クレジットに戻した');
        });

        // 見込みで引いた 6,000: 94,000
        test('見込みで引いた 6,000（${to.name}・$name）', () async {
          await start([]);
          s.buy('A', 6000, nov(12));
          s.pay(6000);
          s.type('A', to);
          change();
          s.type('A', CardType.credit);
          await s.expectFar(94000, 'クレジットに戻した');
        });
      });
    }

    // B の確定 26,500（中身 23,000）。デビットに直してある間に増えた支払いは入らない: 100,000 − 26,500 − 支払い
    for (final paid in [false, true]) {
      test('デビットの間に、家賃 24,000 を直した${paid ? '（確定は引いた）' : ''}', () async {
        await start(['C']);
        s.usage('a', 'B', 23000, nov(20));
        s.sub('家賃', 24000, 'C');
        s.bank('k1', 'B', 26500);
        if (paid) s.pay(26500);
        s.type('B', CardType.debit);
        s.method('家賃', 'B');
        await s.expectFar(49500, 'デビット');
        s.type('B', CardType.credit);
        await s.expectFar(49500, 'クレジットに戻した');
        s.method('家賃', 'C');
        await s.expectFar(49500, '家賃も戻した');
      });

      test('デビットの間に、5,000 を使った${paid ? '（確定は引いた）' : ''}', () async {
        await start([]);
        s.usage('a', 'B', 23000, nov(20));
        s.bank('k1', 'B', 26500);
        if (paid) s.pay(26500);
        s.type('B', CardType.debit);
        s.usage('u', 'B', 5000, nov(25));
        await s.expectFar(68500, '使った');
        s.type('B', CardType.credit);
        await s.expectFar(68500, 'クレジットに戻した');
      });
    }

    // デビットの C（定期 4,800。まだ）を Amazonマスターに直す。確定 17,100 ＝ Amazon 13,600 ＋ 3,500:
    // 100,000 − 17,100 − 4,800（− 三井B 15,000 − C の利用 30,800）
    for (final two in [false, true]) {
      for (final usage in [false, true]) {
        test('デビットの C を Amazonマスターに（三井住友 ${two ? 2 : 1} 枚${usage ? '・C の利用も' : ''}）', () async {
          await start([olive, if (two) smbcB, amazon, 'C']);
          s.type('C', CardType.debit);
          s.usage('z', amazon, 13600, nov(4));
          if (two) s.usage('b', smbcB, 11500, nov(4));
          s.bank('k1', olive, 17100);
          if (two) s.bank('k2', smbcB, 15000);
          if (usage) s.usage('c', 'C', 30800, nov(12));
          s.sub('動画', 4800, 'C');
          final want = 78100 - (two ? 15000 : 0) - (usage ? 30800 : 0);
          s.type('C', CardType.amazon);
          await s.expectFar(want, 'Amazonマスターに');
          s.type('C', CardType.debit);
          await s.expectFar(want, 'デビットに戻した');
        });
      }
    }
  });
}
