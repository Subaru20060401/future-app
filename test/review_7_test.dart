// 💡 GPT 第 7 回レビューの修正を、独立に見直して見つかったもの（2027-01-01。docs/migration-progress.md 10-12）。
//   残高 100,000 を 11/1 に入力。カードは 10 日払い。期待値は、どれもコメントの計算から書いている
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/domain/rules/card_type.dart';
import 'package:my_counter_app/domain/rules/difference_records.dart';

import 'support/bill_story.dart';
import 'support/old_app.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final x = BillStory(), since = differencesSince;
  setUp(() => differencesSince = dec(1));
  tearDown(() => differencesSince = since);
  void type(int shown, int actual) => expect(x.a.applyDraw(x.a.pendingDraws.singleWhere((d) => d.amount == shown).id, actual), isTrue);
  List<int> due() => [for (final d in x.a.pendingDraws) d.amount]..sort();
  List<int> over() => [for (final d in x.a.session.calc.pending.overpaidDraws) d.amount]..sort();

  // 1,000 ＋ 5,000 ＋ 定期 980 ＝ 6,980。確定は 3,000 と 6,980 の 2 通で、6,980 の方を引いた（93,020）。3,000 のメールがなくなる。
  //   中身は引いた 6,980 の分なので、カードの設定・支払い方を変えても、もう一度は引かない
  group('引いた確定の中身は、もう 1 通がなくなっている間に変えても、もう一度引かない', () {
    for (final MapEntry(:key, :value) in <String, void Function()>{
      '締め日を変える': () => x.a.setCardClosingDay('A', 25),
      '定期を B へ': () => x.method('動画', 'B'),
    }.entries) {
      test(key, () async {
        await x.start();
        x.usage('u1', 'A', 1000, nov(12));
        x.usage('u3', 'A', 5000, nov(28));
        x.sub('動画', 980, 'A');
        x.bank('b1', 'A', 3000);
        x.bank('b2', 'A', 6980);
        x.pay(6980);
        x.lose('b1');
        await x.expectFar(93020, '引いた');
        value();
        await x.expectFar(93020, '変えた');
      });
    }
  });

  // 8,000 を 1 回だけ使った。同じ内容のメールが 2 通ある（前のメールがなくなって、別の ID で届き、前のも戻った）
  group('同じ内容のメールが 2 通あるカードの名前を変えても、明細は増えない', () {
    for (final to in ['N', 'B']) {
      test('確定。$to に', () async {
        await x.start();
        x.buy('A', 8000, nov(12));
        x.pay(8000);
        x.bank('k5', 'A', 8000);
        x.lose('k5');
        x.bank('k6', 'A', 8000);
        x.bank('k5', 'A', 8000);
        await x.expectView(92000, 92000, [], '両方ある');
        x.a.mergeCardName('A', to);
        x.fetch();
        await x.expectView(92000, 92000, [], '取り込み');
      });

      test('利用。$to に', () async {
        await x.start();
        x.usage('k5', 'A', 8000, nov(12));
        x.lose('k5');
        x.usage('k6', 'A', 8000, nov(12));
        x.usage('k5', 'A', 8000, nov(12));
        x.a.mergeCardName('A', to);
        x.fetch();
        await x.expectView(100000, 92000, [8000], '取り込み');
      });
    }
  });

  // 10,000 の請求を 9,000 と打って引き、確定 10,000 の残り 1,000 も引いてから、9,000 を取り消す（99,000。まだなのは 9,000）。
  //   確定を消すと、見込みの全額を聞く（設計 §7）。戻せば、残りの 9,000
  group('一部だけ引いた確定を消しているときに、カードを変えても、残りは消えない', () {
    Future<void> partly() async {
      await x.start();
      x.buy('A', 10000, nov(12));
      type(10000, 9000);
      x.bank('b1', 'A', 10000);
      x.pay(1000);
      x.undo(9000);
      await x.expectView(99000, 90000, [9000], '取り消した');
      x.delete('b1');
      await x.expectView(99000, 89000, [10000], '消した');
    }

    for (final MapEntry(:key, :value) in <String, void Function()>{
      '支払い方を変えて戻す': () {
        x.type('A', CardType.debit);
        x.type('A', CardType.credit);
      },
      '締め日を変えて戻す': () {
        x.a.setCardClosingDay('A', 25);
        x.a.setCardClosingDay('A', 31);
      },
      '名前を変える': () => x.a.mergeCardName('A', 'N'),
      'B をまとめる': () => x.a.mergeCardName('B', 'A'),
    }.entries) {
      test(key, () async {
        await partly();
        value();
        await x.expectView(99000, 89000, [10000], '変えた');
        x.a.restorePayment(x.a.trashedPayments.single.id);
        await x.expectView(99000, 90000, [9000], '戻した');
      });
    }
  });

  // 見込み 10,000 は 9,900 だった。確定 10,000 と 2,000 の、2,000 の方を引いて消した（引いた合計 11,900、多い 1,900）。1,900 を残高に戻すと、
  //   引いたのは 10,000。消した確定を戻せば、12,000 − 10,000 ＝ 2,000 がまだ
  test('多く引いた分を残高に戻してから、消した確定を戻すと、戻した分も聞く', () async {
    await x.start();
    x.buy('A', 10000, nov(12));
    type(10000, 9900);
    x.bank('b1', 'A', 10000);
    x.bank('b2', 'A', 2000);
    x.pay(2000);
    x.delete('b2');
    final d = x.a.session.calc.pending.overpaidDraws.single;
    expect(d.amount, 1900);
    expect(x.a.balanceRepository.returnOverpaid(d), isTrue);
    await x.expectView(90000, 90000, [], '残高に戻した');
    x.a.restorePayment(x.a.trashedPayments.single.id);
    expect((x.a.effectiveBalance, x.a.thisMonthBalance, due().fold(0, (sum, v) => sum + v), '${over()}'), (90000, 88000, 2000, '[]'));
  });

  // A 2,400 ＋ 定期 980 ＝ 3,380 と、B 9,000 を引いた（合計 12,380）。定期を B に直して、確定は A 2,400・B 9,980（ちょうど 12,380）。
  //   A の確定が直ると、その差だけ: 2,410 → 足りない 10、2,390 → 多い 10
  group('引いた定期を別のカードに直したあとで確定の額が直ったら、直った分だけを聞く', () {
    for (final (to, lack, extra) in [(2410, [10], <int>[]), (2390, <int>[], [10])]) {
      test('A の確定が $to に', () async {
        await x.start();
        x.buy('A', 2400, nov(12));
        x.sub('動画', 980, 'A');
        x.buy('B', 9000, nov(13));
        x.pay(3380);
        x.pay(9000);
        x.method('動画', 'B');
        x.bank('k0', 'A', 2400);
        x.bank('k1', 'B', 9980);
        expect('${due()} ${over()}', '[] []', reason: '届いた');
        x.bank('k0', 'A', to);
        expect('${due()} ${over()}', '$lack $extra', reason: '直った');
      });
    }
  });

  // 見込み 10,000 を引いて（90,000）、確定は 6,000 と 8,000（足りない 4,000）。1 円の出金を 305 件（89,695）。公開中の版が古い行を消し、そこで 1 件引いて
  //   取り消して、履歴が 299 件になっても、引いた 10,000 の行は戻る
  test('公開中の版が古い行を消してから、300 件を下回っても、引いた額は失わない', () async {
    await x.start();
    x.buy('A', 10000, nov(12));
    x.pay(10000);
    x.bank('b1', 'A', 6000);
    x.bank('b2', 'A', 8000);
    for (var i = 0; i < 305; i++) {
      x.now = x.now.add(const Duration(minutes: 1));
      x.a.subtractFromBalance(1);
    }
    await x.expectView(89695, 85695, [4000], '出金');
    final m = toVersion1(jsonDecode(x.a.exportJson()) as Map<String, dynamic>);
    (m['balanceHistory'] as List).length = 299;
    await x.a.importJson(jsonEncode(m));
    final mails = {...x.mails};
    x.mails.clear();
    x.fetch();
    x.mails.addAll(mails);
    x.fetch();
    await x.expectView(89695, 85695, [4000], '取り直した');
  });

  // ここから: 支払った合計と確定の合計を、乱数の操作順で比べて見つかったもの（2552369 でも同じ）。三井住友と Amazonマスターは 2 枚で 1 通の確定
  group('引いた額・確定の額は、1 回だけ数える', () {
    Future<void> check(int balance, List<int> waiting, List<int> extra, String at) async {
      expect('残高 ${x.a.effectiveBalance} まだ ${due()} 多い ${over()}', '残高 $balance まだ $waiting 多い $extra', reason: at);
      await x.expectView(balance, balance - waiting.fold(0, (sum, v) => sum + v), waiting, at);
    }

    void restore() => x.a.restorePayment(x.a.trashedPayments.first.id);

    // 三井 6,000 を引いた（94,000）。確定 6,400 と 5,000 ＝ 三井 6,000 ＋ Amazon 5,400 → まだ 400 と 5,000。6,400 が 5,000 に直る → 1,000 多い。
    //   戻すと 95,000 で、もう 1 通の 5,000 は 1 円も払っていない（合計 10,000）
    test('多く引いた分を残高に戻しても、もう 1 通の確定は減らない', () async {
      await x.start(cards: [olive, amazon]);
      x.usage('a', olive, 6000, nov(4));
      x.usage('z', amazon, 5400, nov(4));
      x.pay(6000);
      x.bank('k0', olive, 6400);
      x.bank('k1', olive, 5000);
      await check(94000, [400, 5000], [], '届いた');
      x.bank('k0', olive, 5000);
      await check(94000, [5000], [1000], '直った');
      expect(x.a.balanceRepository.returnOverpaid(x.a.session.calc.pending.overpaidDraws.single), isTrue);
      await check(95000, [5000], [], '戻した');
    });

    // A 9,000 ＋ 動画 980 ＝ 9,980 の確定。動画を B（3,000）へ直して、確定を消す。B の 3,980 は 0 円と打ち、A の 9,000 を引いた（91,000）。
    //   確定を戻せば、残りは 9,980 − 9,000 ＝ 980（B では 1 円も引いていない）
    test('0 円と打って済ませた請求の中身を、確定から引かない', () async {
      await x.start();
      x.usage('u', 'A', 9000, nov(4));
      x.sub('動画', 980, 'A');
      x.usage('v', 'B', 3000, nov(4));
      x.bank('k0', 'A', 9980);
      x.method('動画', 'B');
      x.delete('k0');
      type(3980, 0);
      x.pay(9000);
      await check(91000, [], [], '引いた');
      restore();
      await check(91000, [980], [], '戻した');
    });

    // 三井 3,000・Amazon 5,000 を、どちらも 0 円と打った。確定 8,000 が届けば、8,000 の全部がまだ。0 円の片方を取り消しても、合計は 8,000
    for (final lost in [false, true]) {
      test('0 円と打った片方を取り消しても、確定の残りは消えない${lost ? '（ほかのカードの確定がなくなっている間）' : ''}', () async {
        await x.start(cards: [olive, amazon]);
        x.usage('a', olive, 3000, nov(4));
        x.usage('z', amazon, 5000, nov(4));
        if (lost) {
          x.bank('k9', 'B', 1000);
          x.delete('k9');
        }
        type(3000, 0);
        type(5000, 0);
        x.bank('k0', olive, 8000);
        await check(100000, [8000], [], '届いた');
        x.a.undoBalanceEntry(x.a.balanceHistory.firstWhere((e) => (e.sourceKey ?? '').contains(olive)).id);
        expect((x.a.effectiveBalance, due().fold(0, (sum, v) => sum + v)), (100000, 8000), reason: '取り消した');
      });
    }

    // 三井 3,000 ＋ 動画 980 ＝ 3,980 と Amazon 4,500 を引いた（91,520）。動画を A（10,000）へ。確定は A 10,980（動画の分は引いてある → まだ 10,000）と
    //   三井 7,500（3,000 ＋ 4,500 → 済み）。A の確定がなくなっている間に Amazon を取り消して（96,020）、確定の残り 4,500 を引く（91,520）
    test('ほかのカードの確定に充てた額は、その確定がなくなっている間も使わない', () async {
      await x.start(cards: [olive, amazon]);
      x.usage('a', olive, 3000, nov(4));
      x.sub('動画', 980, olive);
      x.usage('z', amazon, 4500, nov(4));
      x.usage('u', 'A', 10000, nov(4));
      x.pay(4500);
      x.pay(3980);
      x.method('動画', 'A');
      x.bank('k0', 'A', 10980);
      x.bank('k1', olive, 7500);
      await check(91520, [10000], [], '届いた');
      x.lose('k0');
      x.undo(4500);
      await check(96020, [4500, 10000], [], '取り消した');
      x.pay(4500);
      x.bank('k0', 'A', 10980);
      await check(91520, [10000], [], '戻った');
    });

    // 三井 2,200 を引いた（97,800）。確定 5,000 と 3,300 ＝ 三井 2,200 ＋ Amazon 6,100 → まだ 2,800 と 3,300
    for (final to in [CardType.credit, CardType.prepaid, CardType.debit]) {
      test('2 通のうちの 1 通の一部だけ引いてあるとき、三井住友を ${to.name} にして戻しても、もう 1 通は消えない', () async {
        await x.start(cards: [olive, amazon]);
        x.usage('a', olive, 2200, nov(4));
        x.usage('z', amazon, 6100, nov(4));
        x.pay(2200);
        x.bank('k1', olive, 5000);
        x.bank('k2', olive, 3300);
        await check(97800, [2800, 3300], [], '届いた');
        x.type(olive, to);
        x.type(olive, CardType.smbc);
        await check(97800, [2800, 3300], [], '直して戻した');
      });
    }

    // 三井 9,500 ＋ Amazon 9,800 ＝ 19,300 の確定を消して、2 枚とも見込みで引いた（80,700）。確定を戻せば、済み。19,310 に直れば、10 だけ
    test('確定がない間に引いた請求は、戻った確定の額が直っても、もう一度聞かない', () async {
      await x.start(cards: [olive, amazon]);
      x.usage('a', olive, 9500, nov(4));
      x.usage('z', amazon, 9800, nov(4));
      x.bank('k0', olive, 19300);
      x.delete('k0');
      x.pay(9800);
      x.pay(9500);
      restore();
      await check(80700, [], [], '戻した');
      x.bank('k0', olive, 19310);
      await check(80700, [10], [], '直った');
    });

    // A 9,000 に、確定 7,200 と 4,800。4,800 を引いて（95,200）、2 通とも消して、見込みの 9,000 も引いた（86,200）。引いた合計 13,800 は、
    //   確定の合計 12,000 より 1,800 多い。どの順に戻しても同じ
    test('全部を引いた確定を戻しても、多く引いた額は見えなくならない', () async {
      await x.start(cards: [olive, amazon]);
      x.usage('a', olive, 9000, nov(4));
      x.usage('z', amazon, 3000, nov(4));
      x.bank('k0', olive, 7200);
      x.bank('k1', olive, 4800);
      x.pay(4800);
      x.delete('k0');
      x.delete('k1');
      x.pay(9000);
      expect(x.a.effectiveBalance, 86200);
      while (x.a.trashedPayments.isNotEmpty) {
        restore();
      }
      expect((x.a.effectiveBalance, '${due()}', '${over()}'), (86200, '[]', '[1800]'));
    });

    // 三井 7,500・Amazon 4,300・A 10,000 ＋ 動画 980。Amazon と A の 10,980 を引いて（84,720）、動画を三井へ。三井の確定 12,780 ＝ 7,500 ＋ 4,300 ＋ 980
    test('直した支払いの分と、引いた Amazonマスターの分の、両方を充てる', () async {
      await x.start(cards: [olive, amazon]);
      x.usage('a', olive, 7500, nov(4));
      x.usage('z', amazon, 4300, nov(4));
      x.usage('u', 'A', 10000, nov(4));
      x.sub('動画', 980, 'A');
      x.pay(4300);
      x.pay(10980);
      x.method('動画', olive);
      x.bank('k0', olive, 12780);
      await check(84720, [7500], [], '届いた');
    });

    // Amazon 7,200 を引いてから、確定 9,500 が届く（まだ 2,300）。確定を消して、三井 2,300 を見込みで引く（90,500）。戻せば、済み
    test('一部を引いた確定がない間に、残りを見込みで引いたら、戻っても聞かない', () async {
      await x.start(cards: [olive, amazon]);
      x.usage('a', olive, 2300, nov(4));
      x.usage('z', amazon, 7200, nov(4));
      x.pay(7200);
      x.bank('k0', olive, 9500);
      await check(92800, [2300], [], '届いた');
      x.delete('k0');
      x.pay(2300);
      restore();
      await check(90500, [], [], '戻した');
    });
  });
}
