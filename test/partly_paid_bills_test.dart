// 💡 確定 1 通のうち何円分が済んだか・どの支払いが入っているかを、中身・設定・確定が変わったあとも取り違えないこと
//   （2026-12-26。3 回目の独立レビューが見つけた 9 件と、そのあと乱数で見つけたもの。docs/bill-and-debit-design.md §9-10）
//   期待値は、コメントの計算から書いている（いまの出力の写しではない）
import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/domain/rules/card_type.dart';

import 'support/bill_story.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final x = BillStory();

  // A の利用 2,020 ＋定期 980 ＝ 確定 b1 3,000。定期を B に直した（11 月分は b1 で数えた）。b1 が、額の違う b2 2,500 に替わる
  //   → 980 は、もうどの確定にも入っていない。月末 = 100,000 − 2,500 − 980 = 96,520
  group('確定が、額の違う 1 通に替わったら、入っていない支払いを聞く', () {
    for (final (how, replace) in <(String, void Function())>[
      ('1 回の取得で替わる', () => x.bank('b2', 'A', 2500, without: 'b1')),
      (
        '前の方が先になくなる',
        () {
          x.lose('b1');
          x.bank('b2', 'A', 2500);
        }
      ),
      (
        '新しい方が先に届く',
        () {
          x.bank('b2', 'A', 2500);
          x.lose('b1');
        }
      ),
      (
        '新しい方が先に届いて、前の方を本人が消す',
        () {
          x.bank('b2', 'A', 2500);
          x.delete('b1');
        }
      ),
    ]) {
      test(how, () async {
        await x.start();
        x.buy('A', 2020, nov(12));
        x.sub('動画', 980, 'A');
        x.bank('b1', 'A', 3000);
        x.method('動画', 'B');
        await x.expectView(100000, 97000, [3000], '直した');
        replace();
        await x.expectView(100000, 96520, [980, 2500], how);
      });
    }

    // b1 3,980 ＝ 利用 3,000 ＋定期 980。訂正の b2 3,000 と 2 通並んでから、b1 がなくなる。そのあとで定期を口座振替に直す
    //   → 月末 = 100,000 − 3,000 − 980 = 96,020
    for (final byHand in [false, true]) {
      test('2 通並んでから前の方が${byHand ? '消され' : 'なくなっ'}て、定期を口座振替に直す', () async {
        await x.start();
        x.buy('A', 3000, nov(12));
        x.sub('動画', 980, 'A');
        x.bank('b1', 'A', 3980);
        x.bank('b2', 'A', 3000);
        byHand ? x.delete('b1') : x.lose('b1');
        x.method('動画', '');
        await x.expectView(100000, 96020, [980, 3000], '直した');
      });
    }

    // 額の同じ送り直しなら、同じ確定（980 も入っている）。中身がそのあとで増えていても同じ: 月末 = 100,000 − 3,000
    test('額の同じ送り直しなら、入っていた支払いを別に聞かない', () async {
      await x.start();
      x.buy('A', 2020, nov(12));
      x.sub('動画', 980, 'A');
      x.bank('b1', 'A', 3000);
      x.buy('A', 6000, nov(20)); // 確定のあとで足した利用（確定の額が正しい）
      x.method('動画', 'B');
      x.bank('b2', 'A', 3000, without: 'b1');
      await x.expectView(100000, 97000, [3000], '送り直し');
    });
  });

  // 三井 10,000 ＋ Amazonマスター 2,000 ＝ 確定 12,000。三井の 10,000 だけを、確定の来る前に見込みで引いた。
  //   残高 = 90,000。確定の残りは 2,000 で、中身がどう変わっても、確定の額は変わらない: 月末 = 88,000
  group('一部だけ引いてある確定の残りは、中身が変わっても消えない', () {
    Future<void> drawn({bool asSub = false, required int first, int extra = 0}) async {
      await x.start(cards: [olive, amazon]);
      x.usage('u1', olive, 10000, nov(12));
      asSub ? x.sub('会費', 2000, amazon) : x.usage('amazon#1', amazon, 2000, nov(13));
      x.pay(first);
      x.bank('b1', olive, 12000 + extra);
      await x.expectView(100000 - first, 88000 - extra, [12000 + extra - first], '確定が届いた');
    }

    for (final (what, change) in <(String, void Function())>[
      ('三井の利用 3,000 を足す', () => x.buy(olive, 3000, nov(29))),
      ('Amazonマスターの利用 5,000 を足す', () => x.buy(amazon, 5000, nov(29))),
      ('注文を消す', () => x.delete('amazon#1')),
      ('注文のメールを捨てる', () => x.lose('amazon#1')),
    ]) {
      test(what, () async {
        await drawn(first: 10000);
        change();
        await x.expectView(90000, 88000, [2000], what);
      });
    }

    for (final to in ['A', '']) {
      test('Amazonマスターで払う定期を ${to.isEmpty ? '口座振替' : to} に直す', () async {
        await drawn(asSub: true, first: 10000);
        x.method('会費', to);
        await x.expectView(90000, 88000, [2000], '直した');
      });
    }

    // 注文は A で買ったものだった: 確定の残り 2,000 に加えて、A の請求 2,000 → 月末 = 86,000
    test('注文を A に付け替える', () async {
      await drawn(first: 10000);
      expect(x.a.moveAmazonPaymentTo(x.row('amazon#1').id, 'A'), isTrue);
      await x.expectView(90000, 86000, [2000, 2000], '付け替えた');
    });

    // 両方を見込みで引いた（残高 88,000）。そのあとで Amazonマスターの利用が増えてから、2,000 の方を取り消すと、確定の残りは 2,000
    test('両方を引いたあとで利用が増えて、片方を取り消す', () async {
      await x.start(cards: [olive, amazon]);
      x.usage('u1', olive, 10000, nov(12));
      x.usage('amazon#1', amazon, 2000, nov(13));
      x.pay(10000);
      x.pay(2000);
      x.bank('b1', olive, 12000);
      x.buy(amazon, 3000, nov(28));
      await x.expectView(88000, 88000, [], '増えた');
      x.undo(2000);
      await x.expectView(90000, 88000, [2000], '取り消した');
    });

    // Amazonマスターの 2,000 だけを引いた（残高 98,000）。確定は、見込みより 100 多い 12,100 → 残り 10,100。月末 = 87,900
    for (final (what, change) in <(String, void Function())>[
      ('三井の利用 9,000 を足す', () => x.buy(olive, 9000, nov(29))),
      ('引いた定期を A に直す', () => x.method('会費', 'A')),
      ('引いた定期を口座振替に直す', () => x.method('会費', '')),
    ]) {
      test('Amazonマスターの分だけ引いてあるときも、引いた分をもう一度引かない: $what', () async {
        await drawn(asSub: true, first: 2000, extra: 100);
        change();
        await x.expectView(98000, 87900, [10100], what);
      });
    }

    // A 3,000 を引いてから、定期 980 を B から A に直す（A の 2 件目）。3,000 を取り消して、980 を引く（残高 99,020）。
    //   2 件の合計の確定 3,980 → 残り 3,000。月末 = 96,020。利用が増えても同じ
    test('同じカードの 2 件を合わせた確定で、2 件目だけを引いてあるとき', () async {
      await x.start();
      x.buy('A', 3000, nov(12));
      x.sub('動画', 980, 'B');
      x.pay(3000);
      x.method('動画', 'A');
      x.undo(3000);
      x.pay(980);
      x.bank('b1', 'A', 3980);
      await x.expectView(99020, 96020, [3000], '確定');
      x.buy('A', 500, nov(29));
      await x.expectView(99020, 96020, [3000], '足した');
    });

    // もう 1 通、別の確定 10,000 が届いた。引いた 10,000 は 1 回だけ充てる: 残り = 2,000 ＋ 10,000。月末 = 90,000 − 12,000
    test('同じ月にもう 1 通の確定が届いても、引いた分は 1 回しか充てない', () async {
      await drawn(first: 10000);
      x.buy(amazon, 300, nov(29));
      x.bank('b2', olive, 10000);
      await x.expectView(90000, 78000, [2000, 10000], '2 通目');
    });
  });

  // A は、締め日を決めていない（月末締め）。11/12 の 3,000 ＋定期 980 ＝ 確定 3,980。定期を B に直してから、11/25 の利用を手で足す。
  //   締め日を 15 日に直すと、11/25 の利用は次の月（1/10）の請求: 12 月末 = 96,020、1 月末 = 96,020 − 利用
  for (final amount in [1000, 2500, 5000]) {
    test('定期を動かしたあとで締め日を直しても、確定に入っていない利用 $amount が消えない', () async {
      await x.start();
      x.buy('A', 3000, nov(12));
      x.sub('動画', 980, 'A');
      x.bank('b1', 'A', 3980);
      x.method('動画', 'B');
      x.buy('A', amount, nov(25));
      expect(x.ends(2), [96020, 96020]);
      x.a.setCardClosingDay('A', 15);
      expect(x.ends(2), [96020, 96020 - amount]);
    });
  }

  group('Amazon の注文を付け替えて戻したら、入っていた確定に入る', () {
    // A 3,000 ＋注文 500 ＝ 確定 3,500。B で買ったことにすると、確定 3,500 と B の 500（月末 96,000）。A に戻せば、前と同じ 96,500
    test('A → B → A', () async {
      await x.start(cards: [amazon]);
      x.buy('A', 3000, nov(12));
      x.usage('amazon#1', amazon, 500, nov(13));
      x.a.moveAmazonPaymentTo(x.row('amazon#1').id, 'A');
      x.bank('b1', 'A', 3500);
      await x.expectView(100000, 96500, [3500], '前');
      x.a.moveAmazonPaymentTo(x.row('amazon#1').id, 'B');
      await x.expectView(100000, 96000, [500, 3500], 'B に');
      x.a.moveAmazonPaymentTo(x.row('amazon#1').id, 'A');
      await x.expectView(100000, 96500, [3500], '戻した');
    });

    // 三井 10,000 ＋ Amazonマスター 2,000 ＝ 確定 12,000
    test('Amazonマスター → A → Amazonマスター', () async {
      await x.start(cards: [olive, amazon]);
      x.usage('u1', olive, 10000, nov(12));
      x.usage('amazon#1', amazon, 2000, nov(13));
      x.bank('b1', olive, 12000);
      x.a.moveAmazonPaymentTo(x.row('amazon#1').id, 'A');
      await x.expectView(100000, 86000, [2000, 12000], 'A に');
      x.a.moveAmazonPaymentTo(x.row('amazon#1').id, amazon);
      await x.expectView(100000, 88000, [12000], '戻した');
    });

    // 確定 3,500 とぴったり合っている A に、もともと入っていなかった B の注文 500 を付け替えても、別に聞く: 月末 96,000
    test('もともと入っていなかった注文は、別に聞く', () async {
      await x.start(cards: [amazon]);
      x.buy('A', 3500, nov(12));
      x.usage('amazon#1', amazon, 500, nov(13));
      x.a.moveAmazonPaymentTo(x.row('amazon#1').id, 'B');
      x.bank('b1', 'A', 3500);
      x.a.moveAmazonPaymentTo(x.row('amazon#1').id, 'A');
      await x.expectView(100000, 96000, [500, 3500], '付け替えた');
    });
  });

  group('引いた三井住友の確定を消したあとで、Amazonマスターの注文が届く', () {
    // 三井住友のカードが 2 枚。三井OLIVE 10,000 を引いて、その確定を消した（残高 90,000）。
    //   もう 1 枚の確定 22,000 ＝ 20,000 ＋ Amazonマスター 2,000。全部まだ: 月末 = 68,000
    for (final deleted in [false, true]) {
      test('三井住友のカードが 2 枚なら、もう 1 枚の確定に入っているかもしれない（消${deleted ? 'した' : 'していない'}）', () async {
        await x.start(cards: [olive, amazon, '三井住友カード']);
        x.usage('u1', olive, 10000, nov(12));
        x.bank('b1', olive, 10000);
        x.pay(10000);
        if (deleted) x.delete('b1');
        x.usage('u2', '三井住友カード', 20000, nov(12));
        x.usage('amazon#1', amazon, 2000, nov(13));
        x.bank('b2', '三井住友カード', 22000);
        await x.expectView(90000, 68000, [22000], '届いた');
      });
    }

    // 確定 12,000 を引いた（残高 88,000）。遅れて届いた注文 2,000 は、その 12,000 に入っていた。Amazonマスターを一覧から外していても同じ
    for (final deleted in [false, true]) {
      test('Amazonマスターを一覧から外していても、もう一度聞かない（消${deleted ? 'した' : 'していない'}）', () async {
        await x.start(cards: [olive]);
        x.a.removeCard(amazon);
        x.usage('u1', olive, 10000, nov(12));
        x.bank('b1', olive, 12000);
        x.pay(12000);
        if (deleted) x.delete('b1');
        x.usage('amazon#1', amazon, 2000, nov(20));
        await x.expectView(88000, 88000, [], '届いた');
      });
    }
  });

  group('引いた請求で払った支払いは、中身・支払い方が変わったあとも、もう一度引かない', () {
    // 定期 980 を A の見込みで引いて（残高 99,020）、確定 980 が届いた（ぴったり）。同じ月の利用 300 を、あとから手で足す。
    //   引き落としを取り消すと、確定の 980 だけ（確定の額が正しい）: 月末 = 99,020。定期を口座振替に直しても、11 月分はその確定で払う
    test('見込みで引いて、確定が届いて、利用が増えてから、取り消して、支払い方を直す', () async {
      await x.start();
      x.sub('動画', 980, 'A');
      x.pay(980);
      x.bank('b1', 'A', 980);
      x.buy('A', 300, nov(19));
      await x.expectView(99020, 99020, [], '増えた');
      x.undo(980);
      await x.expectView(100000, 99020, [980], '取り消した');
      x.method('動画', '');
      await x.expectView(100000, 99020, [980], '直した');
    });

    // X（デビット）で払う定期 2,002 を引いて（残高 97,998）、その利用の明細も届いた（同じ 1 回）。支払い方を直してから引き落としを取り消すと、
    //   2,002 は、明細の方で引いてある: 残高 97,998。直した先でも、もう一度聞かない
    for (final to in ['', 'A', 'X']) {
      test('デビットで払った定期の支払い方を ${to.isEmpty ? '口座振替' : to} に直して、引き落としを取り消す', () async {
        await x.start(cards: ['X']);
        x.a.cardRepository.setCardType('X', CardType.debit);
        x.sub('動画', 2002, 'X');
        x.pay(2002);
        x.usage('u1', 'X', 2002, nov(5));
        await x.expectView(97998, 97998, [], '届いた');
        x.method('動画', to);
        await x.expectView(97998, 97998, [], '直した');
        x.undo(2002);
        await x.expectView(97998, 97998, [], '取り消した');
      });
    }

    // A の利用 6,009 を見込みで引いた（残高 93,991）。その利用を消して、A をデビットに直して、ゴミ箱から戻す
    //   → もう引いてあるので、デビットの利用としては引かない
    for (final (what, change) in <(String, void Function())>[
      ('デビットに直す', () => x.a.cardRepository.setCardType('A', CardType.debit)),
      ('B にまとめる', () => x.a.renameOrMergeCard('A', 'B')),
      ('締め日を 15 日に直す', () => x.a.setCardClosingDay('A', 15)),
    ]) {
      test('引いた利用を消している間に$whatと、戻しても引かない', () async {
        await x.start();
        x.usage('u1', 'A', 6009, nov(25));
        x.pay(6009);
        final id = x.row('u1').id;
        x.a.removePayment(id);
        await x.expectView(93991, 93991, [], '消した');
        change();
        await x.expectView(93991, 93991, [], what);
        x.a.restorePayment(x.a.trashedPayments.single.id);
        await x.expectView(93991, 93991, [], '戻した');
        expect(x.ends(3), [93991, 93991, 93991]);
      });
    }
  });

  // メールがなくなっている間の、途中の姿で決めたことを、残さない（2026-12-26。乱数の種 201106・202083・202091）
  group('なくなっている明細があるときに変えても、来ている確定の扱いは変わらない', () {
    // A: 前に消した利用 7,000・利用 1,000 ＋定期 980 ＝ 確定 b1 1,980（消した）。定期 1,500 は A の 2 件目で、見込みで引いた（残高 98,500）。
    //   訂正の確定 2,000 は 1 件目のもの: 月末 = 96,500。関係のない支払い方を直しても同じ
    //   ⚠️ 直す途中で、消した 7,000 を戻すと、1 件目は 8,980 に見えて、2,000 は 2 件目（1,500）の方に近い
    test('同じ月に 2 件あるとき、確定がどちらのものかは変わらない', () async {
      await x.start();
      x.usage('u0', 'A', 7000, nov(4));
      x.delete('u0');
      x.usage('u1', 'A', 1000, nov(13));
      x.sub('動画', 980, 'A');
      x.sub('音楽', 1500, 'B');
      x.bank('b1', 'A', 1980);
      x.lose('b1');
      x.method('音楽', 'A');
      x.pay(1500);
      x.bank('b2', 'A', 2000);
      await x.expectView(98500, 96500, [2000], '訂正');
      x.sub('新聞', 300, '');
      x.method('新聞', kManualPayMethod);
      await x.expectView(98500, 96200, [300, 2000], '直した');
    });

    // 三井の 1,500 を見込みで引いて（残高 98,500）、確定は 2,000 だった（見込みで引いた請求は、全額を済みとする）。
    //   A の確定 980 ＝ 定期 980。定期を Amazonマスターに直しても、11 月分は A の確定で払う: 月末 = 97,520。
    //   A の確定がなくなっている間は、980 が三井の確定に入って見える。戻れば、前と同じ
    test('ほかの確定がなくなっている間に混ざった支払いで、済んだ額を決めない', () async {
      await x.start(cards: [olive, amazon]);
      x.sub('会費', 1500, olive);
      x.pay(1500);
      x.bank('b1', olive, 2000);
      x.sub('動画', 980, 'A');
      x.bank('b2', 'A', 980);
      x.method('動画', amazon);
      await x.expectView(98500, 97520, [980], '直した');
      x.bank('b3', 'B', 100, without: 'b2'); // B の確定 100 も届く
      x.bank('b2', 'A', 980);
      await x.expectView(98500, 97420, [100, 980], '戻った');
    });

    // A の確定 980 ＝ 定期 980。定期を [to] に直しても、11 月分は A の確定で払う: 月末 = 100,000 − 980 − 1,000 ＝ 98,020。
    //   確定がなくなっている間は、[to] の請求が 1,980 に見える。それを引いて、戻ってから取り消せば、引く前と同じ
    //   （前は、取り消すと [to] の 1,000 も A の確定 980 で払ったことになって、どこからも引かれなかった）
    //   100 円までの差は「合っている」とみなす幅に入るので、90 円の買い物でも確かめる: 月末 = 100,000 − 980 − 90 ＝ 98,930
    for (final (to, other) in [('B', 1000), (amazon, 1000), ('B', 90), (amazon, 90)]) {
      test('確定がなくなっている間に $to を引いて、戻ってから取り消しても、ほかの買い物 $other 円を、その確定で払ったことにしない', () async {
        final drawn = 980 + other, end = 100000 - drawn;
        await x.start(cards: [amazon]);
        x.buy(to, other, nov(3));
        x.bank('b1', 'A', 980);
        x.sub('動画', 980, 'A');
        x.method('動画', to);
        await x.expectView(100000, end, [980, other]..sort(), '直した');
        x.lose('b1');
        x.pay(drawn);
        x.bank('b1', 'A', 980);
        await x.expectView(end, end, [], '戻った');
        x.undo(drawn);
        await x.expectView(100000, end, [980, other]..sort(), '取り消した');
      });
    }

    // 三井 3,000 ＋ Amazonマスター 2,333 ＝ 確定 5,333。定期 980 は、あとから三井に直した 2 件目で、その確定 980 も来た。
    //   どちらもまだ: 月末 = 100,000 − 6,313 = 93,687。2 通ともなくなって戻っても、Amazonマスターの分は 5,333 に入っている
    test('2 通の確定がいっしょになくなっても、片方で数えた支払いを、別に聞かない', () async {
      await x.start(cards: [olive, amazon]);
      x.buy(olive, 3000, nov(20));
      x.buy(amazon, 2333, nov(20));
      x.sub('動画', 980, 'A');
      x.bank('b1', olive, 5333);
      x.method('動画', olive);
      x.bank('b2', olive, 980);
      await x.expectView(100000, 93687, [980, 5333], '2 通');
      final mails = {...x.mails};
      x.mails.clear();
      x.fetch();
      await x.expectView(100000, 93687, [980, 2333, 3000], 'なくなった'); // 請求ごとの見込みになる（合計は同じ）
      x.mails.addAll(mails);
      x.fetch();
      await x.expectView(100000, 93687, [980, 5333], '戻った');
    });

    // 三井の定期 980・3,000 ＋ Amazonマスターの定期 1,500（見込みで引いた。残高 98,500）＝ 確定 5,480。残りは 3,980: 月末 = 94,520。
    //   確定を消している間に、定期 3,000 を Amazonマスターに直しても、11 月分は、その確定で払う
    test('消した確定が戻ったら、同じ確定に入っている Amazonマスターの分も、その確定で数える', () async {
      await x.start(cards: [olive, amazon]);
      x.sub('動画', 980, olive);
      x.sub('音楽', 3000, olive);
      x.sub('会費', 1500, amazon);
      x.pay(1500);
      x.bank('b1', olive, 5480);
      await x.expectView(98500, 94520, [3980], '確定');
      x.delete('b1');
      x.method('音楽', amazon);
      x.a.restorePayment(x.a.trashedPayments.single.id);
      await x.expectView(98500, 94520, [3980], '戻した');
    });
  });

  group('カードをまとめる・支払い方を直す', () {
    // 三井 10,000 ＋ Amazonマスター 2,000 ＝ 確定 12,000（まだ）。C の 3,000 は見込みで引いた（残高 97,000）。
    //   C を Amazonマスターにまとめても、引いた 3,000 は、12,000 に入っていない: 月末 = 85,000
    for (final grew in [false, true]) {
      test('引いたカードを Amazonマスターにまとめても、三井住友の確定から差し引かない${grew ? '（中身が増えていた）' : ''}', () async {
        await x.start(cards: [olive, amazon, 'C']);
        x.usage('u1', olive, 10000, nov(12));
        x.usage('u2', amazon, 2000, nov(13));
        x.usage('u3', 'C', 3000, nov(14));
        x.bank('b1', olive, 12000);
        if (grew) x.buy(olive, 500, nov(28));
        x.pay(3000);
        await x.expectView(97000, 85000, [12000], 'C を引いた');
        expect(x.a.renameOrMergeCard('C', amazon), isNull);
        await x.expectView(97000, 85000, [12000], 'まとめた');
      });
    }

    // C の 3,000 ＝ C の確定 3,000。Amazonマスターの 2,000 は、まだ確定が来ていない: 月末 = 95,000。
    //   C が三井住友カードになると「三井住友の確定に Amazonマスターの分も入っている」とみなす決まりだが、この確定は C の分だけで合っている
    for (final drawn in [false, true]) {
      for (final (what, change) in <(String, bool Function())>[
        ('三井住友にまとめる', () => x.a.renameOrMergeCard('C', olive) == null),
        ('三井住友の名前にする', () => x.a.renameOrMergeCard('C', '三井住友カード') == null),
        ('支払い方を三井住友に直す', () => x.a.cardRepository.setCardType('C', CardType.smbc)),
      ]) {
        test('確定の来たカードを$whatとき、まだの Amazonマスターの分は消えない${drawn ? '（引いてから）' : ''}', () async {
          await x.start(cards: [amazon, 'C']);
          if (what == '三井住友にまとめる') x.a.setCardPaymentDay(olive, 10);
          x.usage('u1', 'C', 3000, nov(12));
          x.usage('u2', amazon, 2000, nov(13));
          x.bank('b1', 'C', 3000);
          if (drawn) x.pay(3000);
          final balance = drawn ? 97000 : 100000;
          await x.expectView(balance, 95000, [if (!drawn) 3000, 2000], '前');
          expect(change(), isTrue);
          await x.expectView(balance, 95000, [if (!drawn) 3000, 2000], what);
        });
      }
    }
  });

  group('来ている確定が何の分か分かっているときは、カードの設定・支払い方を直しても、その分のまま', () {
    // 確定 5,000 ＝ 利用 2,000 ＋ 定期 3,000。その確定がなくなって、6,000・6,500 と替わり、6,000 は本人が消した。そこへ 5,000 も戻った:
    //   確定は 6,500 と 5,000 で 11,500。定期を口座振替に直すと、どの確定に入っていたか分からないので、別に聞く: 100,000 − 11,500 − 3,000 = 85,500。
    //   6,500 のメールが一時的になくなって戻っても、同じ
    test('代わりの確定が来ているときに戻った確定は、代わりの方がなくなって戻っても、数え直さない', () async {
      await x.start();
      x.usage('u1', 'A', 2000, nov(5));
      x.sub('動画', 3000, 'A');
      x.bank('b1', 'A', 5000);
      final b1 = x.mails['b1']!;
      x.lose('b1');
      x.bank('b2', 'A', 6000);
      x.delete('b2');
      x.bank('b3', 'A', 6500);
      x.mails['b1'] = b1;
      x.fetch();
      x.method('動画', '');
      await x.expectView(100000, 85500, [3000, 5000, 6500], '直した');
      final b3 = x.mails['b3']!;
      x.lose('b3');
      x.mails['b3'] = b3;
      x.fetch();
      await x.expectView(100000, 85500, [3000, 5000, 6500], 'なくなって戻った');
    });

    // B の利用 1,000 ＝ 確定 1,000。あとから B に直した定期 980 は、この確定に入っていない。A の確定 1,480（中身は分からない）は、A を B に
    //   まとめたあとでメールがなくなり、同じ内容の別のメールで届き直した。定期はこの 1,480 に入っているとみなす: 100,000 − 1,000 − 1,480 = 97,520。
    //   前のメールも戻って、代わりに届いた方がなくなっても（同じ内容の 1 件のまま）、変わらない
    test('同じ内容の 2 通の確定は、どちらが残っても、同じ請求の確定', () async {
      await x.start();
      x.bank('m0', 'A', 1480);
      x.buy('B', 1000, nov(23));
      x.bank('m1', 'B', 1000);
      x.sub('動画', 980, '');
      x.method('動画', 'B'); // 確定 1,000 とは別の 1 件（B の 2 件目）
      expect(x.a.renameOrMergeCard('A', 'B'), isNull);
      final m0 = x.mails['m0']!;
      x.lose('m0');
      x.bank('m4', 'B', 1480);
      x.pay(1000);
      await x.expectView(99000, 97520, [1480], '届き直した');
      x.mails['m0'] = m0;
      x.fetch();
      await x.expectView(99000, 97520, [1480], '前のメールも戻った');
      final m4 = x.mails['m4']!;
      x.lose('m4');
      await x.expectView(99000, 97520, [1480], '代わりの方がなくなった');
      x.mails['m4'] = m4;
      x.fetch();
      await x.expectView(99000, 97520, [1480], '両方ある');
    });

    // 引き落とし日の設定が 31 日のカード: 11 月の利用は 12/31 → 休みなので 1/4 に落ちる。その確定が来たあとで、引き落とし日を 4 日に直す
    //   （新しい設定では、1/4 は 1 月の請求〔12 月の利用〕の日）
    for (final (name, november, december, bill, end, next) in [
      // 確定 5,000 は 11 月の利用とぴったり合い、12 月の利用とは合わない → 11 月の分のまま:
      //   今月は無し 100,000、1 月に 5,000 と 2,000 で 93,000
      ('前の月とだけ合う', 5000, 2000, 5000, 100000, 93000),
      // 確定 5,000 は 12 月の利用と合う（設定の間違いを直した）→ 1 月の請求。11 月の 3,000 は 12/4 の分として聞く:
      //   今月 97,000、1 月 92,000
      ('直した先の月と合う', 3000, 5000, 5000, 97000, 92000),
      // どちらの月とも合う → 新しい設定のとおり: 今月 97,000、1 月 94,000
      ('どちらの月とも合う', 3000, 3000, 3000, 97000, 94000),
    ]) {
      test('引き落とし日を直す: $name', () async {
        await x.start();
        x.a.setCardPaymentDay('A', 31);
        x.usage('u11', 'A', november, nov(20));
        x.usage('u12', 'A', december, dec(20));
        x.mails['b'] = (cardName: 'A', amount: bill, date: DateTime(2027, 1, 4), source: PaymentSource.bank, sourceId: 'b', note: '');
        x.fetch();
        x.a.setCardPaymentDay('A', 4);
        expect(x.ends(2), [end, next]);
      });
    }

    // C（引き落とし日 31 日）で払う毎月の定期 1,001（11・12 月）。11 月分の確定 1,001 が 1/4 に来たあと、デビットに直した:
    //   12 月分は使った日（12/5）に払う。今月 100,000 − 1,001 = 98,999、1 月 98,999 − 1,001 = 97,998。引き落とし日を 4 日に直しても同じ
    test('デビットに直したカードの確定は、引き落とし日を直しても、数えた月のまま', () async {
      await x.start(cards: ['C']);
      x.a.setCardPaymentDay('C', 31);
      x.a.addSubscription(title: '動画', amount: 1001, payDay: 5, method: 'C', startMonth: nov(1), endMonth: dec(1));
      x.mails['b'] = (cardName: 'C', amount: 1001, date: DateTime(2027, 1, 4), source: PaymentSource.bank, sourceId: 'b', note: '');
      x.fetch();
      x.a.cardRepository.setCardType('C', CardType.debit);
      expect(x.ends(3), [98999, 97998, 97998]);
      x.a.setCardPaymentDay('C', 4);
      expect(x.ends(3), [98999, 97998, 97998]);
    });

    // C（クレジット）の 1,000 を見込みで引いた（残高 99,000）あと、デビットに直した。11/20 の 500 はデビットの利用として引いた: 98,500。
    //   クレジット（Amazonマスター）に直すと、500 は残高に戻るが、引いた 1,000 には入っていないので、別に聞く: 残高 99,000・月末 98,500
    for (final to in [CardType.credit, CardType.amazon]) {
      test('デビットで引いた利用は、${to.name} に直しても、前に引いた請求に紛れない', () async {
        await x.start(cards: ['C']);
        x.usage('c1', 'C', 1000, nov(5));
        x.pay(1000);
        x.a.cardRepository.setCardType('C', CardType.debit);
        x.usage('c2', 'C', 500, nov(20));
        await x.expectView(98500, 98500, [], 'デビット');
        x.a.cardRepository.setCardType('C', to);
        await x.expectView(99000, 98500, [500], '直した');
      });

      // 同じで、直す前に別の支払い 200 を引いた（残高を動かしたので、500 も残高から引いた記録がある。98,300）: 記録の有る無しで変わらない。
      //   500 は残高に戻って、別に聞く: 残高 98,800・月末 98,300。取り消した 1,000 は、もう一度聞く
      test('残高から引いた記録のある利用も、${to.name} に直すと、別に聞く', () async {
        await x.start(cards: ['C']);
        x.usage('c1', 'C', 1000, nov(5));
        x.pay(1000);
        x.a.cardRepository.setCardType('C', CardType.debit);
        x.usage('c2', 'C', 500, nov(20));
        x.sub('会費', 200, '');
        x.pay(200);
        await x.expectView(98300, 98300, [], 'デビット');
        x.a.cardRepository.setCardType('C', to);
        await x.expectView(98800, 98300, [500], '直した');
        x.undo(1000);
        await x.expectView(99800, 98300, [500, 1000], '取り消した');
      });
    }

    // 三井住友の利用 3,000 と、C の利用（か定期）500。C は、ほんとうは Amazonマスターだった
    for (final (name, debit, isSub) in [
      ('デビットの利用', true, false),
      ('デビットの定期', true, true),
      ('クレジットの利用', false, false),
      ('クレジットの定期', false, true),
    ]) {
      // 確定 3,000 は三井住友の分だけでぴったり → 500 は入っていないので、別に聞く: 月末 100,000 − 3,000 − 500 = 96,500
      // 確定 3,500 なら、500 も入っている: 月末 100,000 − 3,500 = 96,500
      for (final (bill, due) in [(3000, [500, 3000]), (3500, [3500])]) {
        test('$name のカードを Amazonマスターに直す（三井住友の確定 $bill）', () async {
          await x.start(cards: [olive, 'C']);
          if (debit) x.a.cardRepository.setCardType('C', CardType.debit);
          x.usage('o', olive, 3000, nov(20));
          isSub ? x.sub('動画', 500, 'C') : x.usage('c', 'C', 500, nov(20));
          x.bank('b', olive, bill);
          x.a.cardRepository.setCardType('C', CardType.amazon);
          await x.expectView(100000, 96500, [...due], '直した');
        });
        // 直す前に別の支払い 200 を引いた（残高を動かした）あとでも同じ。残高 99,800・月末 96,300
        test('$name のカードを Amazonマスターに直す（三井住友の確定 $bill・残高を動かしたあと）', () async {
          await x.start(cards: [olive, 'C']);
          if (debit) x.a.cardRepository.setCardType('C', CardType.debit);
          x.usage('o', olive, 3000, nov(20));
          isSub ? x.sub('動画', 500, 'C') : x.usage('c', 'C', 500, nov(20));
          x.bank('b', olive, bill);
          x.sub('会費', 200, '');
          x.pay(200);
          x.a.cardRepository.setCardType('C', CardType.amazon);
          await x.expectView(99800, 96300, [...due], '直した');
        });
      }
    }
  });
}
