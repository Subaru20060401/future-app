// 💡 間違えて直して、すぐ戻したら、金額は元どおり（手計算）。中身の分からない額のある確定が来ているカードで、支払い・締め日・名前を動かす。
//   乱数の家計で総当たりするのは round_trip_invariant_test.dart。
//   残高 100,000 を 11/1 に書いた人の、12/29 の画面。カードは月末締め・翌月 10 日払い。期待値は 1 年先の月末 ＝ 100,000 − 払う全部
import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/domain/models/models.dart';
import 'package:my_counter_app/domain/rules/card_type.dart';

import 'support/bill_story.dart';

class _Story extends BillStory {
  void bankOn(String id, String card, int amount, DateTime day) {
    mails[id] = (cardName: card, amount: amount, date: day, source: PaymentSource.bank, sourceId: id, note: '');
    fetch();
  }

  void installment(String to) => a.commitmentRepository.editInstallment(a.installments.single.id, count: 2, cardName: to, interestFree: true);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Story s;
  Future<void> start({List<String> cards = const []}) => (s = _Story()).start(cards: cards);

  for (final paid in [false, true]) {
    final of = paid ? '引いた確定' : 'まだの確定';

    group('$of のカードに、まだの支払いを間違えて移して、戻す', () {
      // 100,000 − 確定 15,000（分かる中身は 13,600）− 定期 3,000 ＝ 82,000
      for (final home in ['', 'B']) {
        test('定期 3,000 を ${home.isEmpty ? '口座' : home} から A へ、また戻す', () async {
          await start();
          s.buy('A', 13600, nov(12));
          s.bank('k1', 'A', 15000);
          if (paid) s.pay(15000);
          s.sub('動画', 3000, home);
          await s.expectFar(82000, '前');
          s.method('動画', 'A');
          await s.expectFar(82000, '移した。差の 1,400 には入りきらないので、別に引く');
          s.method('動画', home);
          await s.expectFar(82000, '戻した');
        });
      }

      // 差の 1,400 に入る 900 円は、入っていたことにする（別には引かない）。戻したら、また別に引く: 100,000 − 15,000 − 900 ＝ 84,100
      test('差に入りきる定期 900 を A へ、また戻す', () async {
        await start();
        s.buy('A', 13600, nov(12));
        s.bank('k1', 'A', 15000);
        if (paid) s.pay(15000);
        s.sub('動画', 900, '');
        await s.expectFar(84100, '前');
        s.method('動画', 'A');
        s.method('動画', '');
        await s.expectFar(84100, '戻した');
      });

      // 100,000 − 7,900 − 30,000 ＝ 62,100
      test('中身の分からない確定 7,900 の A に、家賃 30,000 を移して、戻す', () async {
        await start();
        s.bank('k1', 'A', 7900);
        if (paid) s.pay(7900);
        s.sub('家賃', 30000, '');
        await s.expectFar(62100, '前');
        s.method('家賃', 'A');
        await s.expectFar(62100, '移した。7,900 の確定に 30,000 は入らない');
        s.method('家賃', '');
        await s.expectFar(62100, '戻した');
      });

      // 100,000 − 7,900 − 60,000（30,000 × 2 回）＝ 32,100
      test('分割 60,000（2 回）を A へ、また B へ', () async {
        await start();
        s.bank('k1', 'A', 7900);
        if (paid) s.pay(7900);
        s.a.addInstallment(name: '机', totalAmount: 60000, count: 2, startDate: nov(5), cardName: 'B');
        await s.expectFar(32100, '前');
        s.installment('A');
        await s.expectFar(32100, '移した');
        s.installment('B');
        await s.expectFar(32100, '戻した');
      });
    });

    group('$of のカードの締め日を間違えて直して、戻す', () {
      // 15 日締め: 11/20 の買い物は 1 月の請求。100,000 − 15,000 − 買い物
      for (final extra in [900, 1500, 1900, 8000]) {
        test('1 月の請求の $extra 円は、31 日にして 15 日に戻しても、1 月に引く', () async {
          await start();
          s.a.setCardClosingDay('A', 15);
          s.buy('A', 13600, nov(3));
          s.bank('k1', 'A', 15000);
          if (paid) s.pay(15000);
          s.buy('A', extra, nov(20));
          await s.expectFar(85000 - extra, '前');
          s.a.setCardClosingDay('A', 31);
          s.a.setCardClosingDay('A', 15);
          await s.expectFar(85000 - extra, '戻した');
        });
      }

      // 差が 10,000 円あって、6,000 円が入りうるときも。100,000 − 30,000 − 6,000 ＝ 64,000
      test('差が大きくても、戻したら 1 月に引く', () async {
        await start();
        s.a.setCardClosingDay('A', 15);
        s.buy('A', 20000, nov(3));
        s.bank('k1', 'A', 30000);
        if (paid) s.pay(30000);
        s.buy('A', 6000, nov(20));
        await s.expectFar(64000, '前');
        s.a.setCardClosingDay('A', 31);
        s.a.setCardClosingDay('A', 15);
        await s.expectFar(64000, '戻した');
      });
    });
  }

  group('来ている確定とは別にしておいた支払いは、カードの設定・名前をどう直しても残る', () {
    // A: 利用 5,000・確定 10,000。B: まだの利用 4,000 → A にまとめる。100,000 − 10,000 − 4,000 ＝ 86,000
    final changes = <String, void Function()>{
      '引落日 12': () => s.a.setCardPaymentDay('A', 12),
      '締め日 25': () => s.a.setCardClosingDay('A', 25),
      '三井住友に': () => s.type('A', CardType.smbc),
      'Amazon に': () => s.type('A', CardType.amazon),
      'デビットにして戻す': () {
        s.type('A', CardType.debit);
        s.type('A', CardType.credit);
      },
      '名前を三井カードに': () => s.a.renameOrMergeCard('A', '三井カード'),
      '名前を C に': () => s.a.renameOrMergeCard('A', 'C'),
    };
    changes.forEach((name, change) {
      for (final paid in [false, true]) {
        test('$name${paid ? '（確定は引いた）' : ''}', () async {
          await start();
          s.buy('A', 5000, nov(12));
          s.bank('k1', 'A', 10000);
          s.buy('B', 4000, nov(14));
          s.a.renameOrMergeCard('B', 'A');
          await s.expectFar(86000, 'まとめた');
          if (paid) s.pay(10000);
          change();
          await s.expectFar(86000, name);
        });
      }
    });

    // 1 月の確定 3,000 が、銀行の表記の名前で届いたのでまとめる: 86,000 − 3,000 ＝ 83,000
    test('銀行の表記の名前を A にまとめる', () async {
      await start();
      s.buy('A', 5000, nov(12));
      s.bank('k1', 'A', 10000);
      s.buy('B', 4000, nov(14));
      s.a.renameOrMergeCard('B', 'A');
      s.bankOn('k2', 'カ）エー', 3000, DateTime(2027, 1, 12));
      await s.expectFar(83000, '1 月の確定');
      s.a.renameOrMergeCard('カ）エー', 'A');
      await s.expectFar(83000, 'まとめた');
    });

    // 締め日の違う 2 枚。A の 10/20 の 8,000 は 11/10、B の 11/3 の 3,000 は 12/10（確定 13,000）。100,000 − 8,000 − 13,000 ＝ 79,000
    test('締め日の違うカードをまとめてから、引落日を 12 日に', () async {
      await start();
      s.a.setCardClosingDay('B', 15);
      s.buy('A', 8000, DateTime(2026, 10, 20));
      s.buy('B', 3000, nov(3));
      s.bank('k1', 'B', 13000);
      s.a.renameOrMergeCard('A', 'B');
      await s.expectFar(79000, 'まとめた');
      s.a.setCardPaymentDay('B', 12);
      await s.expectFar(79000, '引落日 12');
    });
  });

  group('入りきらない支払いは、来ている確定に入れない', () {
    // 100,000 − 17,900 − 20,000 ＝ 62,100（差は 6,900）
    test('確定 17,900（中身 11,000）の A に、20,000 の家賃', () async {
      await start();
      s.buy('A', 11000, nov(12));
      s.bank('k1', 'A', 17900);
      s.sub('家賃', 20000, '');
      s.method('家賃', 'A');
      await s.expectFar(62100, '移した');
    });

    // 100,000 − (13,700 + 差) − 3,000。三井住友の 1 通には Amazonマスターの分も入るが、差は 0・30 しか無い
    for (final diff in [0, 30]) {
      test('三井住友の確定（差 $diff）の月に、3,000 の定期を Amazonマスターへ', () async {
        await start(cards: [olive, amazon]);
        s.buy(olive, 13700, nov(3));
        s.bank('k1', olive, 13700 + diff);
        s.sub('動画', 3000, '');
        await s.expectFar(83300 - diff, '前');
        s.method('動画', amazon);
        await s.expectFar(83300 - diff, '移した');
      });
    }

    // 引いた B の確定 9,806（中身 6,207・差 3,599）と、まだの A の確定 28,980（中身 20,000・差 8,980）。2 枚をまとめると、
    // B の 1 月の 13,607 が 12 月に来るが、どちらの差にも入らない（2 つの差を足すと 12,579 で、入りそうに見える）。
    // 100,000 − 9,806 − 28,980 − 13,607 ＝ 47,607
    test('2 枚の確定の差を足して、まだの 13,607 が入っていたことにしない', () async {
      await start();
      s.a.setCardClosingDay('B', 15);
      s.buy('A', 20000, nov(12));
      s.buy('B', 6207, nov(10));
      s.buy('B', 13607, nov(21));
      s.bank('k1', 'A', 28980);
      s.bank('k2', 'B', 9806);
      s.pay(9806);
      await s.expectFar(47607, '前');
      s.a.renameOrMergeCard('B', 'A');
      await s.expectFar(47607, 'まとめた');
    });
  });

  group('確定に入っていた支払いを移しても、二重に引かない', () {
    // 三井住友の 1 通 10,300 に、両方の中身 10,000（手数料 300）。980 はその確定で払っている: 100,000 − 10,300 ＝ 89,700
    for (final (own, other) in [(3020, 6000), (6020, 3000)]) {
      test('三井住友 $other ＋ Amazonマスター $own ＋ 定期 980 の 1 通。定期を口座へ', () async {
        await start(cards: [olive, amazon]);
        s.buy(olive, other, nov(3));
        s.buy(amazon, own, nov(4));
        s.sub('動画', 980, amazon);
        s.bank('k1', olive, 10300);
        await s.expectFar(89700, '前');
        s.method('動画', '');
        await s.expectFar(89700, '移した');
      });
    }

    // 12/31 は休みで 1/4 に落ちる。引落日を 4 日に直しても、同じ 1/4 の確定。100,000 − 10,300 ＝ 89,700
    test('月末払いの 12 月分（1/4 の確定・手数料 300）のあとで、引落日を 4 日に', () async {
      await start();
      s.a.setCardPaymentDay('A', 31);
      s.buy('A', 10000, nov(12));
      s.bankOn('k1', 'A', 10300, DateTime(2027, 1, 4));
      await s.expectFar(89700, '前');
      s.a.setCardPaymentDay('A', 4);
      await s.expectFar(89700, '引落日 4');
    });
    // 12/4 の 4,000 はまだ。1/4 の確定 10,300 は 12 月の買い物。100,000 − 4,000 − 10,300 ＝ 85,700
    test('4 日払いの 1 月分（1/4 の確定・手数料 300）のあとで、引落日を 31 日に', () async {
      await start();
      s.a.setCardPaymentDay('A', 4);
      s.buy('A', 4000, nov(12));
      s.buy('A', 10000, dec(12));
      s.bankOn('k1', 'A', 10300, DateTime(2027, 1, 4));
      await s.expectFar(85700, '前');
      s.a.setCardPaymentDay('A', 31);
      await s.expectFar(85700, '引落日 31');
    });
  });

  group('同じ月に請求が 2 件あるカード', () {
    // A の確定 20,000（中身 12,000）と、まとめた B の確定 9,000（中身 4,000 ＋ 定期 1,000）。定期は、B の確定に入っているかもしれないので
    // 別には引かない: 100,000 − 20,000 − 9,000 ＝ 71,000
    for (final to in ['', 'C']) {
      test('2 件目の確定に入れてあった定期を ${to.isEmpty ? '口座' : to} に直して、戻す', () async {
        await start(cards: ['C']);
        s.buy('A', 12000, nov(12));
        s.buy('B', 4000, nov(13));
        s.sub('動画', 1000, 'B');
        s.bank('k1', 'A', 20000);
        s.bank('k2', 'B', 9000);
        s.a.renameOrMergeCard('B', 'A');
        await s.expectFar(71000, 'まとめた');
        s.method('動画', to);
        s.method('動画', 'A');
        await s.expectFar(71000, '戻した');
      });
    }

    // 別にしておいた 3,000（まだ）を B に直して、戻しても、別のまま。100,000 − 10,000 − 3,000 ＝ 87,000
    test('確定とは別にしておいた定期を B に直して、戻す', () async {
      await start();
      s.buy('A', 9000, nov(12));
      s.bank('k1', 'A', 10000);
      s.sub('動画', 3000, '');
      s.method('動画', 'A');
      await s.expectFar(87000, '別に引く');
      s.method('動画', 'B');
      await s.expectFar(87000, 'B へ');
      s.method('動画', 'A');
      await s.expectFar(87000, '戻した');
    });
  });

  group('三井住友カードと Amazonマスター', () {
    // C の確定 17,000（中身 7,000）と、見込みで引いた Amazonマスターの 8,000。C を三井住友に間違えて直すと、17,000 の中に Amazonマスターの
    // 8,000 が入っていることになる（残りの 9,000 だけを引く）。クレジットに戻したら、17,000 を全部引く: 100,000 − 8,000 − 17,000 ＝ 75,000
    test('ほかのカードを三井住友に間違えて直して、戻す（見込みで引いた Amazonマスターの分を、引いたままにしない）', () async {
      await start(cards: ['C', amazon]);
      s.buy('C', 7000, nov(3));
      s.buy(amazon, 8000, nov(4));
      s.pay(8000);
      s.bank('k1', 'C', 17000);
      await s.expectFar(75000, '前');
      s.type('C', CardType.smbc);
      s.type('C', CardType.credit);
      await s.expectFar(75000, '戻した');
      s.pay(17000);
      await s.expectFar(75000, '引いた');
      expect(s.a.effectiveBalance, 75000);
    });

    // 三井住友の確定 15,000 ＝ 9,000 ＋ Amazonマスターの 6,000。100,000 − 15,000 ＝ 85,000
    for (final to in [CardType.credit, CardType.debit, CardType.prepaid]) {
      test('Amazonマスターの支払い方を ${to.name} にして、戻す', () async {
        await start(cards: [olive, amazon]);
        s.buy(olive, 9000, nov(3));
        s.buy(amazon, 6000, nov(4));
        s.bank('k1', olive, 15000);
        await s.expectFar(85000, '前');
        s.type(amazon, to);
        s.type(amazon, CardType.amazon);
        await s.expectFar(85000, '戻した');
      });
    }
  });
}
