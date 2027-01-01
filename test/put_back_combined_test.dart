// 💡 いくつか間違えて直したあとで、全部（または一部を）戻す。手計算（第 5 回の独立レビューで見つけた形。1 つだけ直して戻すのは put_back_test.dart）。
//   残高 100,000 を 11/1 に書いた人の、12/29 の画面。カードは月末締め・翌月 10 日払い。期待値は 1 年先の月末 ＝ 100,000 − 払う全部
import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/domain/rules/card_type.dart';

import 'support/bill_story.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late BillStory s;
  Future<void> start({List<String> cards = const []}) => (s = BillStory()).start(cards: cards);

  group('間違えて直して戻したカードを、まとめる・設定を変える', () {
    // A の確定 11,700（中身 11,000）・B の確定 2,200（中身は分からない）。家賃 30,000 はどちらにも入らない:
    // 100,000 − 11,700 − 2,200 − 30,000 ＝ 56,100
    for (final paid in [false, true]) {
      test('家賃を B に直して戻し、B を A にまとめて、家賃を A に${paid ? '（確定は引いた）' : ''}', () async {
        await start();
        s.buy('A', 11000, nov(12));
        s.bank('k1', 'A', 11700);
        s.bank('k2', 'B', 2200);
        s.sub('家賃', 30000, '');
        if (paid) {
          s.pay(11700);
          s.pay(2200);
        }
        s.method('家賃', 'B');
        await s.expectFar(56100, 'B へ');
        s.method('家賃', '');
        s.a.renameOrMergeCard('B', 'A');
        await s.expectFar(56100, 'まとめた');
        s.method('家賃', 'A');
        await s.expectFar(56100, 'A へ');
        s.method('家賃', '');
        await s.expectFar(56100, '口座へ戻した');
      });
    }

    // A の確定 10,000（中身 9,000）・C の確定 9,000（中身 4,000）: 100,000 − 19,000 − 定期
    for (final v in [30000, 3000]) {
      test('A とは別に引くことにした定期 $v を口座に戻し、C を A にまとめて、また A へ', () async {
        await start(cards: ['C']);
        s.buy('A', 9000, nov(12));
        s.bank('k1', 'A', 10000);
        s.buy('C', 4000, nov(13));
        s.bank('k2', 'C', 9000);
        s.sub('家賃', v, '');
        s.method('家賃', 'A');
        await s.expectFar(81000 - v, 'A へ');
        s.method('家賃', '');
        s.a.renameOrMergeCard('C', 'A');
        await s.expectFar(81000 - v, 'まとめた');
        s.method('家賃', 'A');
        await s.expectFar(81000 - v, 'また A へ');
      });
    }

    // A の確定 5,700（中身 5,000）と、まだの B の 10,000。家賃は差の 700 に入らない: 100,000 − 5,700 − 10,000 − 30,000 ＝ 54,300
    test('家賃を A に直して戻し、A を B（まだの請求がある）にまとめて、家賃を B に', () async {
      await start();
      s.buy('A', 5000, nov(12));
      s.bank('k1', 'A', 5700);
      s.buy('B', 10000, nov(13));
      s.sub('家賃', 30000, '');
      s.method('家賃', 'A');
      s.method('家賃', '');
      s.a.renameOrMergeCard('A', 'B');
      await s.expectFar(54300, 'まとめた');
      s.method('家賃', 'B');
      await s.expectFar(54300, 'B へ');
    });

    // A の確定 6,900（中身 5,000）。動画 6,000 は差の 1,900 に入らない: 100,000 − 6,900 − 6,000 ＝ 87,100
    for (final paid in [false, true]) {
      final changes = <String, void Function()>{
        '引落日を 12 日に': () => s.a.setCardPaymentDay('A', 12),
        '締め日を 25 日に': () => s.a.setCardClosingDay('A', 25),
        '支払い方を三井住友に': () => s.type('A', CardType.smbc),
        '一覧から外して足す': () {
          s.a.removeCard('A');
          s.a.setCardPaymentDay('A', 10);
        },
      };
      changes.forEach((name, change) {
        test('動画を A に直して戻し、$name、動画をまた A に${paid ? '（確定は引いた）' : ''}', () async {
          await start();
          s.buy('A', 5000, nov(12));
          s.bank('k1', 'A', 6900);
          s.sub('動画', 6000, '');
          if (paid) s.pay(6900);
          s.method('動画', 'A');
          s.method('動画', '');
          change();
          await s.expectFar(87100, name);
          s.method('動画', 'A');
          await s.expectFar(87100, 'また A へ');
          s.method('動画', '');
          await s.expectFar(87100, 'また口座へ');
        });
      });
    }
  });

  group('三井住友の確定（Amazonマスターの分も入る 1 通）', () {
    // 中身 [known] 円の確定 [bank]。家賃は差に入りきらないので別に引く: 100,000 − 確定 − 家賃
    for (final (known, bank, rent) in [(0, 9000, 11000), (11000, 20000, 11000)]) {
      for (final paid in [false, true]) {
        test('確定 $bank（中身 $known）の月に、家賃 $rent を Amazonマスターへ、また戻す${paid ? '（確定は引いた）' : ''}', () async {
          await start(cards: [olive, amazon]);
          if (known > 0) s.buy(olive, known, nov(12));
          s.bank('k1', olive, bank);
          if (paid) s.pay(bank);
          s.sub('家賃', rent, '');
          s.method('家賃', amazon);
          await s.expectFar(100000 - bank - rent, 'Amazonマスターへ');
          s.method('家賃', '');
          await s.expectFar(100000 - bank - rent, '戻した');
        });
      }
    }

    // 引いた確定 12,100（中身 8,100）。動画 6,000 と音楽 2,000 は C: 100,000 − 12,100 − 8,000 ＝ 79,900
    test('動画を三井住友に、音楽を Amazonマスターに直して、両方戻す', () async {
      await start(cards: [olive, amazon, 'C']);
      s.buy(olive, 8100, nov(12));
      s.bank('k1', olive, 12100);
      s.pay(12100);
      s.sub('動画', 6000, 'C');
      s.sub('音楽', 2000, 'C');
      await s.expectFar(79900, '前');
      s.method('動画', olive);
      s.method('音楽', amazon);
      s.method('動画', 'C');
      s.method('音楽', 'C');
      await s.expectFar(79900, '戻した');
    });

    // 引いた確定 ＝ 15,000 ＋ 家賃 30,000 ＋ Amazonマスターの 9,000 ＋ 差。その 1 通で全部: 100,000 − 54,000 − 差
    for (final diff in [0, 700, 9000]) {
      test('差 $diff: 家賃・Amazonマスターの支払い方・締め日を直して、順に戻す', () async {
        await start(cards: [olive, amazon]);
        s.a.setCardClosingDay(amazon, 15);
        s.buy(olive, 15000, nov(4));
        s.usage('u1', amazon, 9000, nov(4));
        s.sub('家賃', 30000, olive);
        s.bank('k1', olive, 54000 + diff);
        s.pay(54000 + diff);
        await s.expectFar(46000 - diff, '前');
        s.method('家賃', 'C');
        s.type(amazon, CardType.debit);
        s.a.setCardClosingDay(amazon, 5);
        s.type(amazon, CardType.amazon);
        s.method('家賃', olive);
        s.a.setCardClosingDay(amazon, 15);
        await s.expectFar(46000 - diff, '戻した');
      });
    }

    // 確定 27,000 ＝ 12,000 ＋ Amazonマスターの 7,500 ＋ 分からない 7,500: 100,000 − 27,000 ＝ 73,000
    for (final paid in [false, true]) {
      test('Amazonマスターをデビットに、締め日を 15 日に直して、両方戻す${paid ? '（確定は引いた）' : ''}', () async {
        await start(cards: [olive, amazon]);
        s.buy(olive, 12000, nov(4));
        s.usage('u1', amazon, 7500, nov(24));
        s.bank('k1', olive, 27000);
        if (paid) s.pay(27000);
        s.type(amazon, CardType.debit);
        s.a.setCardClosingDay(amazon, 15);
        s.type(amazon, CardType.amazon);
        s.a.setCardClosingDay(amazon, 31);
        await s.expectFar(73000, '戻した');
      });
    }

    // 確定 18,600（中身 5,000 ＋ Amazonマスターの 12,100）はまだ。B の 3,100 は引いた: 100,000 − 3,100 − 18,600 ＝ 78,300
    for (final types in [
      [CardType.amazon],
      [CardType.debit, CardType.amazon],
    ]) {
      test('引いてあるカードの支払い方を ${types.map((t) => t.name).join('・')} に直して、戻す', () async {
        await start(cards: [olive, amazon]);
        s.usage('u5', 'B', 3100, nov(12));
        s.usage('u1', olive, 5000, nov(12));
        s.usage('u4', amazon, 12100, nov(12));
        s.bank('k1', olive, 18600);
        s.pay(3100);
        for (final t in types) {
          s.type('B', t);
        }
        s.type('B', CardType.credit);
        await s.expectFar(78300, '戻した');
      });
    }

    // 確定 25,300 ＝ 19,000 ＋ Amazonマスターの 5,600 ＋ 差 700: 100,000 − 25,300 ＝ 74,700
    test('確定のメールがない間に、三井住友をクレジットに直し、Amazonマスターを引いて取り消し、戻す', () async {
      await start(cards: [olive, amazon]);
      s.usage('u1', olive, 19000, nov(12));
      s.usage('u4', amazon, 5600, nov(20));
      s.bank('k1', olive, 25300);
      s.lose('k1');
      s.type(olive, CardType.credit);
      s.pay(5600);
      s.undo(5600);
      s.bank('k1', olive, 25300);
      s.type(olive, CardType.smbc);
      await s.expectFar(74700, '戻した');
    });

    // 確定 5,700（中身は分からない）と、見込みで引いた C の 31,000。C を Amazonマスターに直してから、引いたのを取り消す。31,000 は 5,700 に
    // 入らないので、まだに戻す: 100,000 − 5,700 − 31,000 ＝ 63,300
    test('引いた請求のカードを Amazonマスターに直してから、取り消す', () async {
      await start(cards: [olive, amazon, 'C']);
      s.buy('C', 31000, nov(12));
      s.bank('k1', olive, 5700);
      s.pay(31000);
      await s.expectFar(63300, '前');
      s.type('C', CardType.amazon);
      await s.expectFar(63300, '直した');
      s.undo(31000);
      await s.expectFar(63300, '取り消した');
      expect(s.a.pendingDraws.map((d) => d.amount).toList()..sort(), [5700, 31000]);
    });

    // 三井住友のカード 2 枚の確定: 8,500（中身 5,000・差 3,500）と 8,000（中身 4,000・差 4,000）。C の動画 6,000 は、どちらの差にも
    // 入らない（足すと 7,500 で、入りそうに見える）: 100,000 − 8,500 − 8,000 − 6,000 ＝ 77,500
    test('確定が 2 通あっても、差を足して「入っている」ことにしない', () async {
      await start(cards: [olive, '三井B', 'C']);
      s.type('三井B', CardType.smbc);
      s.buy(olive, 5000, nov(12));
      s.buy('三井B', 4000, nov(13));
      s.bank('k1', olive, 8500);
      s.bank('k2', '三井B', 8000);
      s.sub('動画', 6000, 'C');
      await s.expectFar(77500, '前');
      s.type('C', CardType.amazon);
      await s.expectFar(77500, 'Amazonマスターに直した');
      s.type('C', CardType.credit);
      await s.expectFar(77500, '戻した');
    });
  });

  group('クレジットだったデビットのカード', () {
    // クレジットの頃の確定 60,900（中身 30,000）は引いた。家賃 30,000 はデビットで払う: 100,000 − 60,900 − 30,000 ＝ 9,100
    test('締め日を変えても、デビットで払う家賃は、前の確定に入っていたことにならない', () async {
      await start();
      s.usage('u1', 'B', 30000, nov(20));
      s.bank('k2', 'B', 60900);
      s.pay(60900);
      s.type('B', CardType.debit);
      s.sub('家賃', 30000, 'B');
      await s.expectFar(9100, '前');
      s.a.setCardClosingDay('B', 20);
      await s.expectFar(9100, '締め日');
      s.a.renameOrMergeCard('B', 'B デビット');
      await s.expectFar(9100, '名前');
    });
  });
}
