// 💡 メールがなくなっている（本人が消した）間に、設定を変える・引く・取り消す。あとで戻っても、なくさずにしたのと同じになること。
//   あわせて「前に引いた記録が、どの請求のものか」「手入力とメールの同じ額が、同じ買い物か」を取り違えないこと（2026-12-26。独立レビュー V1〜V6）。
//   期待値は、コメントの計算から書いている（いまの出力の写しではない）
//   ・残高 … いまの残高　・月末 … 今月末の見込み　・待ち … 確認待ちの額
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/domain/pending/pending.dart';
import 'package:my_counter_app/domain/rules/card_type.dart';

import 'support/household_harness.dart';
import 'support/test_app.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  DateTime sep(int d) => DateTime(2026, 9, d);
  DateTime oct(int d) => DateTime(2026, 10, d);
  DateTime nov(int d) => DateTime(2026, 11, d);
  DateTime dec(int d) => DateTime(2026, 12, d);
  late DateTime now;
  late HouseholdHarness a;
  final mails = <String, MailPayment>{}; // 受信箱にあるメール

  // [on] に残高 100,000 を書いて、いまは [then]
  Future<void> start({DateTime? on, DateTime? then}) async {
    now = on ?? DateTime(2026, 12, 1, 9);
    a = await clockApp(() => now);
    a.updateBalance(100000);
    now = then ?? DateTime(2026, 12, 29, 10);
    mails.clear();
    for (final c in ['A', 'B']) {
      a.setCardPaymentDay(c, 10);
    }
  }

  void fetch() =>
      a.reconcilePayments(mails.values, since: DateTime(2026, 9), mailReceivedAt: {for (final m in mails.values) m.sourceId: m.date});
  void mail(String id, String card, int amount, DateTime day, PaymentSource source) {
    mails[id] = (cardName: card, amount: amount, date: day, source: source, sourceId: id, note: '');
    fetch();
  }

  void bank(String id, String card, int amount, [DateTime? day]) => mail(id, card, amount, day ?? dec(10), PaymentSource.bank);
  void usage(String id, String card, int amount, DateTime day) => mail(id, card, amount, day, PaymentSource.usage);
  void buy(String card, int amount, DateTime day) => a.addPayment(cardName: card, amount: amount, date: day);
  Payment row(String id) => a.payments.singleWhere((p) => p.sourceId == id);

  /// 明細 [id] をなくす（[deleted]: 本人が消す。違えばメールを捨てる）。戻り値: もとに戻す操作
  void Function() lose(String id, {bool deleted = false}) {
    if (deleted) {
      final p = row(id);
      a.removePayment(p.id);
      return () => a.restorePayment(p.id);
    }
    final m = mails.remove(id)!;
    fetch();
    return () {
      mails[id] = m;
      fetch();
    };
  }

  void pay(int amount) => expect(a.applyDraw(a.pendingDraws.firstWhere((d) => d.amount == amount).id, amount), isTrue);
  void undo(int amount) => a.undoBalanceEntry(a.balanceHistory.firstWhere((e) => e.amount == amount).id);
  Future<void> expectView(int balance, int end, List<int> due, String at) async {
    for (final reloaded in [false, true]) {
      if (reloaded) await a.importJson(a.exportJson());
      expect('残高 ${a.effectiveBalance} / 月末 ${a.thisMonthBalance} / 待ち ${a.pendingDraws.map((d) => d.amount).toList()..sort()}',
          '残高 $balance / 月末 $end / 待ち ${due..sort()}',
          reason: '$at${reloaded ? '（読み直したあと）' : ''}');
    }
  }

  /// 以前の版（形式 4）が書いたデータとして読み込む。[lost]: その版が消していた明細、[label]: 履歴の表示名
  Future<void> asFormat4({List<String> lost = const [], String? label}) async {
    final map = jsonDecode(a.exportJson()) as Map<String, dynamic>..['version'] = 4;
    for (final key in ['rowPayments', 'rowTraces', 'keptRows']) {
      map.remove(key);
    }
    (map['payments'] as List).removeWhere((p) => lost.contains((p as Map)['sourceId']));
    if (label != null) {
      for (final e in map['balanceHistory'] as List) {
        (e as Map)['label'] = label;
      }
    }
    await a.importJson(jsonEncode(map));
  }

  // カード A: 11/12 に 3,000 → 12/10 の請求。確定 b1 は 3,000 で、中身とぴったり合う。
  // あとから A に足す 980 は b1 に入っていない → 3,000 と 980 の 2 件を引く。月末 = 100,000 − 3,980 = 96,020（いつも）
  group('なくなっている間に A に足した支払い（V5）', () {
    final changes = <String, void Function()>{
      '定期': () => a.setSubscriptionMethod(a.subscriptions.single.id, 'A'),
      'ローン': () => a.updateLoan(a.loans.single.id, (l) => l.copyWith(method: 'A')),
      '頭金': () => a.updateLoan(a.loans.single.id, (l) => l.copyWith(downPaymentMethod: 'A')),
      'Amazon の注文': () => a.moveAmazonPaymentTo(row('amazon#amz').id, 'A'),
      'B をまとめる': () => a.renameOrMergeCard('B', 'A'),
    };
    for (final how in ['なくさない', 'メールを捨てる', '本人が消す']) {
      changes.forEach((what, change) {
        test('$what: $how', () async {
          await start();
          buy('A', 3000, nov(12));
          switch (what) {
            case '定期':
              a.addSubscription(title: '動画', amount: 980, payDay: 5, method: 'B', startMonth: nov(1), endMonth: nov(1));
            case 'ローン': // 1 回だけのローン
              a.addLoan(name: '机', principal: 980, totalCount: 1, startMonth: nov(1), method: 'B');
            case '頭金': // 残りの 0 円は出ない
              a.addLoan(
                  name: '机', principal: 0, totalCount: 1, startMonth: nov(1), method: 'B', downPayment: 980, downPaymentDate: nov(12), downPaymentMethod: 'B');
            case 'Amazon の注文':
              usage('amazon#amz', 'Amazonマスター', 980, nov(12));
              a.setCardPaymentDay('Amazonマスター', 10);
            case _:
              buy('B', 980, nov(12));
          }
          bank('b1', 'A', 3000);
          await expectView(100000, 96020, [3000, 980], '変える前');
          final back = how == 'なくさない' ? () {} : lose('b1', deleted: how == '本人が消す');
          await expectView(100000, 96020, [3000, 980], 'なくした');
          change();
          await expectView(100000, 96020, [3000, 980], '変えた'); // 確定に入っていないと分かっているので、別の 1 件にする
          back();
          await expectView(100000, 96020, [3000, 980], '戻った');
          fetch();
          pay(3000);
          await expectView(97000, 96020, [980], '確定を引いた');
        });
      });
    }
  });

  // ── カードをまとめる・設定を変える ──

  // A と B の両方に、中身とぴったり合う確定が来ている: A 3,980（11/12 の 3,000 ＋定期 980）・B 1,500（11/13 の 1,500）。
  // 定期を口座振替に直しても、11 月分は A の確定で払う。まとめたあとで A の確定だけがなくなったら、A の 3,000 と、定期の 980（口座から）を聞く。
  //   月末 = 100,000 − 3,980 − 1,500 = 94,520（いつも）
  test('確定の来ている 2 枚をまとめたあとで、片方の確定だけがなくなった', () async {
    await start(on: DateTime(2026, 11, 1, 9));
    buy('A', 3000, nov(12));
    buy('B', 1500, nov(13));
    a.addSubscription(title: '動画', amount: 980, payDay: 5, method: 'A', startMonth: nov(1), endMonth: nov(1));
    bank('a1', 'A', 3980);
    bank('b1', 'B', 1500);
    a.setSubscriptionMethod(a.subscriptions.single.id, '');
    await expectView(100000, 94520, [3980, 1500], '定期を直した');
    expect(a.renameOrMergeCard('A', 'B'), isNull);
    await expectView(100000, 94520, [3980, 1500], 'まとめた');
    final back = lose('a1');
    await expectView(100000, 94520, [3000, 980, 1500], 'A の確定がなくなった'); // 980 が黙って消えない
    back();
    await expectView(100000, 94520, [3980, 1500], '戻った');
  });

  // A の利用 7,000（11/16）はまだ確定が無い。B は 3,000（11/13）で、確定 3,000 と合う。
  // A の利用のメールがなくなっている間に B にまとめても、戻れば 7,000 と 3,000 の 2 件。月末 = 100,000 − 10,000 = 90,000
  for (final missing in [false, true]) {
    test('A の利用が${missing ? 'なくなっている間に' : 'あるときに'}、確定の来ている B にまとめる', () async {
      await start();
      usage('u1', 'A', 7000, nov(16));
      usage('u2', 'B', 3000, nov(13));
      bank('b1', 'B', 3000);
      await expectView(100000, 90000, [7000, 3000], '前');
      final back = missing ? lose('u1') : () {};
      expect(a.renameOrMergeCard('A', 'B'), isNull);
      back();
      await expectView(100000, 90000, [7000, 3000], '戻った'); // B の確定に入っていることにして消さない
    });
  }

  // A と B の両方に、同じ日・同じ額の確定 3,000。A の確定がなくなっている間に B にまとめても、戻れば 2 通（6,000）。月末 = 94,000
  for (final lost in [['bA'], ['bA', 'bB']]) {
    test('まとめて同じ内容になった 2 通は、$lost がなくなっている間にまとめても、2 通のまま', () async {
      await start();
      for (final c in ['A', 'B']) {
        buy(c, 3000, nov(12));
        bank('b$c', c, 3000);
      }
      final back = [for (final id in lost) lose(id)];
      expect(a.renameOrMergeCard('A', 'B'), isNull);
      for (final f in back) {
        f();
      }
      await expectView(100000, 94000, [3000, 3000], '戻った');
      expect(a.pendingDraws.map((d) => d.id), unorderedEquals(['bank:bA', 'bank:bB']));
    });
  }

  // A の 2 件（3,000 と 1,500）に、確定が 1 通ずつ。a1 → a2 の順になくなって、どの順に戻っても 2 通で払う。
  // なくなっている間に 980 の定期を A に直すと、確定には入っていない → 別の 1 件。月末 = 100,000 − 5,480 = 94,520
  for (final order in [[0, 1], [1, 0]]) {
    test('1 つの請求の 2 通の確定が、1 通ずつなくなって、$order の順に戻る', () async {
      await start();
      buy('A', 3000, nov(12));
      buy('A', 1500, nov(13));
      a.addSubscription(title: '動画', amount: 980, payDay: 5, method: 'B', startMonth: nov(1), endMonth: nov(1));
      bank('a1', 'A', 3000);
      bank('a2', 'A', 1500);
      final back = [lose('a1'), lose('a2')];
      a.setSubscriptionMethod(a.subscriptions.single.id, 'A');
      await expectView(100000, 94520, [4500, 980], '定期を直した');
      for (final i in order) {
        back[i]();
      }
      await expectView(100000, 94520, [3000, 1500, 980], '戻った');
    });
  }

  // B の確定 980（b1）と 1,480（b2）で、利用 3,000 を払う（額は合わないが、クレジットの請求）。b1 がなくなって、B をデビットにした。
  // 利用 3,000 は b2 で数えたまま（デビットの利用として、口座からもう一度は引かない）。b2 を消して戻しても同じ。
  // 残高 100,000 ／ 月末 = 100,000 − 1,480 = 98,520
  test('2 通のうち 1 通がなくなっている請求の、もう 1 通を消して戻す', () async {
    await start(on: DateTime(2026, 11, 1, 9));
    buy('B', 3000, nov(12));
    bank('b1', 'B', 980);
    bank('b2', 'B', 1480);
    lose('b1');
    a.cardRepository.setCardType('B', CardType.debit);
    await expectView(100000, 98520, [1480], 'デビットにした');
    final id = row('b2').id;
    a.removePayment(id);
    a.restorePayment(id);
    await expectView(100000, 98520, [1480], '消して戻した');
  });

  // A の利用 1,000（メール）と B の手入力 1,000 は、別の買い物。A のメールがなくなっている間に B にまとめると、同じ内容の 2 件になる。
  // メールが戻っても 2 件。月末 = 98,000
  test('まとめて手入力と同じ内容になった利用は、なくなっている間にまとめても、手入力と置き換わらない', () async {
    await start();
    usage('u1', 'A', 1000, nov(12));
    buy('B', 1000, nov(12));
    final back = lose('u1');
    expect(a.renameOrMergeCard('A', 'B'), isNull);
    back();
    await expectView(100000, 98000, [2000], '戻った');
  });

  // B の 12,500（定期 1,500 も入っている）に、確定 13,000（b1）と 12,500（b2）。b1 がなくなり、b2 でちょうど合う。
  // 定期を口座払いに直しても、11 月分は b2 で払う（b2 がなくなっている間に直しても同じ）。月末 = 100,000 − 12,500 = 87,500
  for (final lost in [false, true]) {
    test('別の確定がなくなって、残りの 1 通でちょうど合えば、中身はその 1 通で払う${lost ? '（それもなくなっている間に直す）' : ''}', () async {
      await start();
      buy('B', 11000, nov(12));
      a.addSubscription(title: '動画', amount: 1500, payDay: 5, method: 'B', startMonth: nov(1), endMonth: nov(1));
      bank('b1', 'B', 13000);
      bank('b2', 'B', 12500);
      lose('b1');
      await expectView(100000, 87500, [12500], 'b1 がなくなった');
      final back = lost ? lose('b2') : () {};
      a.setSubscriptionMethod(a.subscriptions.single.id, '');
      back();
      await expectView(100000, 87500, [12500], '定期を直した');
    });
  }

  // 三井住友の確定 6,480 = 三井 2,500 ＋ Amazonマスターの定期 3,980（980 ＋ 3,000。「確認した」）。残りは 2,500。月末 = 97,500。
  // 取り消された利用 7,000（u1。確定に入っていない）と確定がなくなっている間に、定期 980 を A に直しても、確認した 3,980 は変わらない
  test('確認した額は、そのあとで支払いを動かしても、変わらない', () async {
    await start();
    a.setCardPaymentDay('三井OLIVE', 26);
    a.setCardPaymentDay('Amazonマスター', 26);
    for (final amount in [980, 3000]) {
      a.addSubscription(title: '定期$amount', amount: amount, payDay: 5, method: 'Amazonマスター', startMonth: nov(1), endMonth: nov(1));
    }
    buy('三井OLIVE', 2500, nov(12));
    a.skipDraw(a.pendingDraws.singleWhere((d) => d.amount == 3980).id);
    usage('u1', '三井OLIVE', 7000, nov(20));
    lose('u1');
    bank('b1', '三井OLIVE', 6480, dec(28));
    await expectView(100000, 97500, [2500], '確定が届いた');
    final back = lose('b1');
    a.setSubscriptionMethod(a.subscriptions.first.id, 'A');
    back();
    await expectView(100000, 97500, [2500], '確定が戻った');
  });

  // A の確定 a1 980 = 定期 980。そのあと A に直した定期 1,500 は、別の 1 件で、確定 a2 2,000（額が違う）で引いた。残高 98,000。
  // このあとローン 2,000 を A に直す → a2 とちょうど同じ額でも、もう引いた a2 はローンの分ではない。
  // 待ち = a1 980 とローン 2,000。月末 = 98,000 − 2,980 = 95,020
  for (final lost in [false, true]) {
    test('引いた確定は、あとから同じ額の支払いが増えても、そちらのものにならない${lost ? '（別の確定がなくなっている間）' : ''}', () async {
      await start();
      for (final (amount, card) in [(980, 'A'), (1500, 'B')]) {
        a.addSubscription(title: '定期$amount', amount: amount, payDay: 5, method: card, startMonth: nov(1), endMonth: nov(1));
      }
      a.addLoan(name: '自転車', principal: 2000, totalCount: 1, startMonth: nov(1), payDay: 28);
      bank('a1', 'A', 980);
      a.setSubscriptionMethod(a.subscriptions.last.id, 'A');
      bank('a2', 'A', 2000);
      pay(2000);
      final back = lost ? lose('a1') : () {};
      a.updateLoan(a.loans.single.id, (l) => l.copyWith(method: 'A'));
      back();
      await expectView(98000, 95020, [980, 2000], 'ローンを A に直した');
    });
  }

  // 利用 1,000（u1）がなくなり、同じ内容のメール（u2。送り直し）が届いた。確定 1,000 とぴったり合う。あとから A に直した定期 980 は、入っていない。
  // u1 が戻っても 1 件。月末 = 100,000 − 1,980 = 98,020
  test('送り直しのメールの利用があれば、なくなった方は、なくなったまま数える', () async {
    await start();
    a.addSubscription(title: '動画', amount: 980, payDay: 5, method: 'B', startMonth: nov(1), endMonth: nov(1));
    usage('u1', 'A', 1000, nov(12));
    final back = lose('u1');
    usage('u2', 'A', 1000, nov(12));
    bank('b1', 'A', 1000);
    a.setSubscriptionMethod(a.subscriptions.single.id, 'A');
    await expectView(100000, 98020, [1000, 980], '定期を直した');
    back();
    await expectView(100000, 98020, [1000, 980], '戻った');
  });

  // 11/18 の 7,000 は、確定（12/10 に 7,000）で払う。確定がなくなっている間に締め日を 15 日に変えても、もう確定した利用は 12/10 のまま。
  //   月末 = 100,000 − 7,000 = 93,000。翌月末も 93,000（1 月の請求に入ってもう一度引かない・どこからも消えない）
  for (final lost in [<String>[], ['b1'], ['u1'], ['u1', 'b1']]) {
    test('$lost がなくなっている間に、締め日と名前を変える', () async {
      await start();
      usage('u1', 'A', 7000, nov(18));
      bank('b1', 'A', 7000);
      final back = [for (final id in lost) lose(id)];
      a.cardRepository.saveCard('A', closingDay: 15, paymentDay: 10, type: CardType.credit);
      expect(a.renameOrMergeCard('A', 'メイン'), isNull);
      for (final f in back) {
        f();
      }
      await expectView(100000, 93000, [7000], '戻った');
      expect([for (final m in a.forecastMonths(count: 3)) m.end], [93000, 93000, 93000]);
    });
  }

  // A の利用 1,000（11/12・メール）がなくなったので、手で打った。確定 1,000 とぴったり合う。
  // このあとで 980 の定期を A に直すと、確定には入っていない → 別の 1 件。月末 = 100,000 − 1,980 = 98,020
  test('なくなった利用を手で打ち直してあれば、メールの方は、なくなったまま数える', () async {
    await start();
    a.addSubscription(title: '動画', amount: 980, payDay: 5, method: 'B', startMonth: nov(1), endMonth: nov(1));
    usage('u1', 'A', 1000, nov(12));
    final back = lose('u1');
    buy('A', 1000, nov(12));
    bank('b1', 'A', 1000);
    a.setSubscriptionMethod(a.subscriptions.single.id, 'A');
    await expectView(100000, 98020, [1000, 980], '定期を直した');
    back();
    await expectView(100000, 98020, [1000, 980], '戻った');
    expect([for (final p in a.payments) if (p.source != PaymentSource.bank) p.sourceId], ['u1'], reason: '手入力は、メールの明細に置き換わる');
  });

  // 間違いの利用 3,000（11/3）を消した。そのあとの確定は 980（定期だけ）で、ぴったり合う。定期を口座振替に直しても、11 月分は確定で払う。
  //   月末 = 100,000 − 980 = 99,020
  test('消した利用が、あとから来た確定に入っていないなら、確定で数えた支払いはそのまま', () async {
    await start();
    a.addSubscription(title: '動画', amount: 980, payDay: 5, method: 'A', startMonth: nov(1), endMonth: nov(1));
    usage('u1', 'A', 3000, nov(3));
    lose('u1', deleted: true);
    bank('b1', 'A', 980);
    a.setSubscriptionMethod(a.subscriptions.single.id, '');
    await expectView(100000, 99020, [980], '定期を直した');
  });

  // 覚え書きの明細は、支払日が 1 年より前になったら消す（見込みも確認待ちも、それより前にはさかのぼらない）。
  // 別の買い物だと分かっている手入力の記録（u2）は残す
  test('なくなった明細の覚え書きは、1 年で消える', () async {
    await start();
    usage('u1', 'A', 1000, nov(12));
    usage('u2', 'A', 2000, nov(13));
    buy('A', 2000, nov(13));
    usage('u3', 'A', 3000, dec(12));
    lose('u1');
    lose('u2');
    expect(a.store.state.rowTraces.keys, ['m:u1', 'm:u2']);
    now = DateTime(2027, 12, 1);
    a.removePayment(row('u3').id);
    expect(a.store.state.rowTraces.keys, unorderedEquals(['m:u2', 'm:u3']));
    expect(a.store.state.rowTraces['m:u2'], isNot(contains('row')));
  });

  // ── なくなった確定の代わりに、別の確定が来ている ──

  // A: 2,020（11/12）＋定期 980 = 確定 b1 3,000。定期を B に直した（11 月分は b1 で払う）。b1 がなくなり、違う額の b2 2,500 が来た:
  //   b2 には定期が入っているか分からないので、B の 980 も聞く。月末 = 100,000 − 2,500 − 980 = 96,520
  // そのあいだに A の名前を M に変える。b2 がなくなって b1 が戻れば、元どおり: 定期は b1 で払う。月末 = 97,000
  test('代わりの確定が来ている間にカードの名前を変えても、前の確定が戻れば、同じ支払いを数える', () async {
    await start();
    buy('A', 2020, nov(12));
    a.addSubscription(title: '動画', amount: 980, payDay: 5, method: 'A', startMonth: nov(1), endMonth: nov(1));
    bank('b1', 'A', 3000);
    a.setSubscriptionMethod(a.subscriptions.single.id, 'B');
    await expectView(100000, 97000, [3000], '定期を直した');
    final back = lose('b1');
    bank('b2', 'A', 2500);
    await expectView(100000, 96520, [2500, 980], 'b2 が来た');
    expect(a.renameOrMergeCard('A', 'M'), isNull);
    await expectView(100000, 96520, [2500, 980], '名前を変えた');
    lose('b2');
    back();
    await expectView(100000, 97000, [3000], 'b1 が戻った');
  });

  // A: 2,020 ＋定期 980 = 確定 b1 3,000。同じ日付の b2 5,000 は、実は 11 月の請求（まだ月を選んでいないので、12 月は 2 通で 8,000）。
  // b1 がなくなっている間に、b2 を 11 月の請求だと選び、定期を B に直す。b1 が戻れば、12 月は b1 だけでぴったり合うので、定期は b1 で払う。
  //   月末 = 100,000 − 5,000 − 3,000 = 92,000（なくさずにしたのと同じ）
  for (final missing in [false, true]) {
    test('確定が何月の請求かを、別の確定が${missing ? 'なくなっている間に' : 'あるときに'}選ぶ', () async {
      await start();
      buy('A', 2020, nov(12));
      a.addSubscription(title: '動画', amount: 980, payDay: 5, method: 'A', startMonth: nov(1), endMonth: nov(1));
      bank('b1', 'A', 3000);
      bank('b2', 'A', 5000);
      await expectView(100000, 92000, [3000, 5000], '2 通来た');
      final back = missing ? lose('b1') : () {};
      a.setBankBillMonth(row('b2'), nov(1));
      a.setSubscriptionMethod(a.subscriptions.single.id, 'B');
      back();
      await expectView(100000, 92000, [3000, 5000], 'b1 がある');
    });
  }

  // A（クレジット）の 11/12 の利用 3,000 を、12/10 の見込みで引いた（97,000）。A をデビットに直しても、請求で引いた利用なので、もう引かない。
  // メールを捨てても残す。引いたのを取り消したら 100,000（残高を入力した 12/1 より前のデビットの利用は、その残高に入っている）
  test('請求で引いた利用は、デビットに直したあとでメールがなくなっても残る', () async {
    await start();
    usage('u1', 'A', 3000, nov(12));
    pay(3000);
    a.cardRepository.setCardType('A', CardType.debit);
    await expectView(97000, 97000, [], 'デビットに直した');
    lose('u1');
    await expectView(97000, 97000, [], 'メールがなくなった');
    undo(3000);
    await expectView(100000, 100000, [], '取り消した');
    expect(a.payments.map((p) => p.sourceId), ['u1']);
  });

  // D はデビット。定期 980 を 11/12 の利用 u1 で払った（99,020）。D をクレジットに直すと、利用は 12/10 の請求に入る。u1 がなくなっている間に、
  // 定期を口座振替に直し、その 980 を引いた。u1 が戻っても、定期は口座で払ったまま。u1 を本人が消しても、もう一度聞かない
  test('利用がなくなっている間に払った定期は、利用が戻ったあとで消えても、払ったまま', () async {
    await start(on: DateTime(2026, 11, 1, 9));
    a.cardRepository.setCardType('D', CardType.debit);
    a.setCardPaymentDay('D', 10);
    a.addSubscription(title: '動画', amount: 980, payDay: 12, method: 'D', startMonth: nov(1), endMonth: nov(1));
    usage('u1', 'D', 980, nov(12));
    await expectView(99020, 99020, [], '利用で払った');
    a.cardRepository.setCardType('D', CardType.credit);
    await expectView(100000, 99020, [980], 'クレジットに直した');
    final back = lose('u1');
    a.setSubscriptionMethod(a.subscriptions.single.id, '');
    pay(980);
    await expectView(99020, 99020, [], '口座で引いた');
    back();
    await expectView(99020, 98040, [980], '利用が戻った'); // 別の 1 件として聞く（同じ買い物なら、本人が消す）
    a.removePayment(row('u1').id);
    await expectView(99020, 99020, [], '利用を消した');
  });

  // A: 1,000（11/12）＋定期 980 = 確定 b1 1,980。定期を B に直した（11 月分は b1 で払う）。b1 がなくなり、A の見込み 1,000 を引いた（99,000）。
  // 定期を口座振替に直したので、980 を聞く。引いて取り消したら、また聞く（b1 は、まだなくなったまま）。月末は、いつも 98,020
  test('確定で数えていた支払いを、確定がなくなっている間に引いて取り消したら、また聞く', () async {
    await start(on: DateTime(2026, 11, 1, 9));
    buy('A', 1000, nov(12));
    a.addSubscription(title: '動画', amount: 980, payDay: 16, method: 'A', startMonth: nov(1), endMonth: nov(1));
    bank('b1', 'A', 1980);
    a.setSubscriptionMethod(a.subscriptions.single.id, 'B');
    final back = lose('b1');
    pay(1000);
    a.setSubscriptionMethod(a.subscriptions.single.id, '');
    await expectView(99000, 98020, [980], '口座振替に直した');
    pay(980);
    await expectView(98020, 98020, [], '引いた');
    undo(980);
    await expectView(99000, 98020, [980], '取り消した');
    back();
    await expectView(99000, 98020, [980], '確定が戻った'); // 確定の残り 980
  });

  // B: 1,000（11/12）= 確定 b1 1,000。A: 1,000（11/12）＋定期 980 = 確定 a1 1,980。両方なくなってから、定期を B に直した（11 月分は a1 で払う）。
  // a1 が無い間は、その 980 も聞く。b1 だけが戻っても、b1 には定期が入っていない（中身とぴったり合っていた）ので、聞いたまま。
  // 月末 = 100,000 − 1,000 − 1,000 − 980 = 97,020（いつも）
  test('2 枚の確定がなくなってから支払いを移して、移した先の確定だけが戻っても、移した分が消えない', () async {
    await start();
    buy('B', 1000, nov(12));
    buy('A', 1000, nov(12));
    a.addSubscription(title: '動画', amount: 980, payDay: 5, method: 'A', startMonth: nov(1), endMonth: nov(1));
    bank('b1', 'B', 1000);
    bank('a1', 'A', 1980);
    await expectView(100000, 97020, [1000, 1980], '確定が来た');
    final backB = lose('b1'), backA = lose('a1');
    a.setSubscriptionMethod(a.subscriptions.single.id, 'B');
    await expectView(100000, 97020, [1000, 1000, 980], '定期を直した');
    backB();
    await expectView(100000, 97020, [1000, 1000, 980], 'B の確定が戻った');
    backA();
    await expectView(100000, 97020, [1000, 1980], 'A の確定も戻った');
  });

  // 三井OLIVE（28 日払い）5,000 ＋ Amazonマスター 2,000 = 確定 m1 7,000。そのあとで定期 980 を Amazonマスターに直した: m1 に入っていないので
  // 別に聞いて、引いた（99,020）。中身の分からない確定 m2 3,000 も来た。月末 = 99,020 − 10,000 = 89,020。
  // 2 通がなくなって戻っても、引いた 980 を、2 通の中の 980 とはみなさない
  test('三井住友の確定が 2 通なくなって戻っても、別に引いた Amazonマスターの分を、確定から差し引かない', () async {
    await start(then: DateTime(2026, 12, 29, 10));
    buy('三井OLIVE', 5000, nov(12));
    buy('Amazonマスター', 2000, nov(12));
    bank('m1', '三井OLIVE', 7000, dec(28));
    a.addSubscription(title: '動画', amount: 980, payDay: 5, method: '現金', startMonth: nov(1), endMonth: nov(1));
    a.setSubscriptionMethod(a.subscriptions.single.id, 'Amazonマスター');
    pay(980);
    await expectView(99020, 92020, [7000], '定期を引いた');
    bank('m2', '三井OLIVE', 3000, dec(28));
    await expectView(99020, 89020, [7000, 3000], 'もう 1 通来た');
    final was = {...mails};
    mails.clear();
    fetch();
    mails.addAll(was);
    fetch();
    await expectView(99020, 89020, [7000, 3000], '2 通とも、なくなって戻った');
  });

  // 上と同じ（m2 は無し）。m1 がなくなっている間に三井OLIVE の見込み 5,000 を引いた（94,020）→ 戻ったら、残り 2,000（Amazonマスターの分）を聞く。
  // 取り消したら 7,000（99,020）。月末は、いつも 99,020 − 7,000 = 92,020
  test('三井住友の見込みを引いてから確定が戻っても、別に引いた Amazonマスターの分を、確定から差し引かない', () async {
    await start(then: DateTime(2026, 12, 29, 10));
    buy('三井OLIVE', 5000, nov(12));
    buy('Amazonマスター', 2000, nov(12));
    bank('m1', '三井OLIVE', 7000, dec(28));
    a.addSubscription(title: '動画', amount: 980, payDay: 5, method: '現金', startMonth: nov(1), endMonth: nov(1));
    a.setSubscriptionMethod(a.subscriptions.single.id, 'Amazonマスター');
    pay(980);
    final back = lose('m1');
    await expectView(99020, 92020, [5000, 2000], '確定がなくなった');
    pay(5000);
    await expectView(94020, 92020, [2000], '見込みで引いた');
    back();
    await expectView(94020, 92020, [2000], '確定が戻った');
    undo(5000);
    await expectView(99020, 92020, [7000], '取り消した');
  });

  // 三井OLIVE（28 日払い）1,500 を引いてから、定期 980 を三井OLIVE に直した: 2 件目として聞く。1,500 を取り消した（100,000）。
  // そこへ、Amazonマスター 21,000 と合わせた確定 m1 22,600 が来た（100 は、通知の来ていない利用）。月末 = 100,000 − 22,600 − 980 = 76,420。
  // m1 がなくなっている間に見込みの 1,500 を引いて、m1 が戻ったら、残りの 21,100 を聞く
  test('中身と合わない三井住友の確定がなくなっている間に一部を引いても、戻ったら、残りを聞く', () async {
    await start(then: DateTime(2026, 12, 29, 10));
    buy('三井OLIVE', 1500, nov(12));
    buy('Amazonマスター', 21000, nov(12));
    a.addSubscription(title: '動画', amount: 980, payDay: 5, method: '現金', startMonth: nov(1), endMonth: nov(1));
    pay(1500);
    a.setSubscriptionMethod(a.subscriptions.single.id, '三井OLIVE');
    undo(1500);
    bank('m1', '三井OLIVE', 22600, dec(28));
    await expectView(100000, 76420, [22600, 980], '確定が来た');
    final back = lose('m1');
    await expectView(100000, 76520, [1500, 21000, 980], '確定がなくなった');
    pay(1500);
    await expectView(98500, 76520, [21000, 980], '見込みで引いた');
    back();
    await expectView(98500, 76420, [21100, 980], '確定が戻った');
  });

  // D はデビット。定期 980 を 11/12 の利用 u1 で払った（99,020）。D をクレジットに直すと、u1 は 12/10 の請求に入る（100,000 → 月末 99,020）。
  // u1 がなくなっている間に、口座振替に直した定期を引いた（99,020）。u1 が戻ると 1 件多いが（月末 98,040）、引いたのを取り消したら、また
  // u1 で払ったことになる（100,000 → 月末 99,020）
  test('利用がなくなっている間に引いた定期を、利用が戻ってから取り消したら、また利用で払ったことにする', () async {
    await start(on: DateTime(2026, 11, 1, 9));
    a.cardRepository.setCardType('D', CardType.debit);
    a.setCardPaymentDay('D', 10);
    a.addSubscription(title: '動画', amount: 980, payDay: 12, method: 'D', startMonth: nov(1), endMonth: nov(1));
    usage('u1', 'D', 980, nov(12));
    a.cardRepository.setCardType('D', CardType.credit);
    a.setSubscriptionMethod(a.subscriptions.single.id, '');
    await expectView(100000, 99020, [980], '口座振替に直した');
    for (final again in [false, true]) {
      final back = lose('u1');
      if (!again) pay(980);
      await expectView(99020, 99020, [], '定期を引いてある（$again）');
      back();
      await expectView(99020, 98040, [980], '利用が戻った（$again）');
    }
    undo(980);
    await expectView(100000, 99020, [980], '取り消した');
    expect(a.pendingDraws.single.label, startsWith('D'));
  });

  // B: 3,000（11/20）と 3,000（11/24）= 6,000。確定 b1 は 3,000 で、どちらの分か分からない。b1 を消してから、11/24 の通知がなくなった。
  // そのあいだに締め日を 15 日に直すと、どちらの利用も 1/10 の請求になる。11/24 の分がなかったからといって、11/20 の分を b1 で数えたとはみなさない
  test('なくなった確定と利用は、なくなったのと逆の順に戻して考える', () async {
    await start();
    usage('u1', 'B', 3000, nov(20));
    usage('u2', 'B', 3000, nov(24));
    bank('b1', 'B', 3000);
    lose('b1', deleted: true);
    await expectView(100000, 94000, [6000], '確定を消した');
    final back = lose('u2');
    a.setCardClosingDay('B', 15);
    await expectView(100000, 100000, [], '締め日を直した');
    back();
    await expectView(100000, 100000, [], '通知が戻った');
    expect([for (final m in a.forecastMonths(count: 2)) m.end], [100000, 94000]);
  });

  // 三井OLIVE（28 日払い）の利用 3,000 = 確定 b1 3,000（12/28）を引いた → 97,000。そのあと b1 を消した。
  // あとから入れた・遅れて届いた Amazonマスターの 11 月の利用は、三井住友の確定に入っている（b1 があるときと同じ）ので、聞かない
  test('引いた三井住友の確定を消したあとで、Amazonマスターの利用が増えても、別に聞かない', () async {
    for (final how in ['手入力', '通知', '分割']) {
      await start(on: DateTime(2026, 11, 1, 9));
      a.setCardPaymentDay('Amazonマスター', 28);
      buy('三井OLIVE', 3000, nov(5));
      bank('b1', '三井OLIVE', 3000, dec(28));
      pay(3000);
      a.removePayment(row('b1').id);
      await expectView(97000, 97000, [], '$how: 確定を消した');
      switch (how) {
        case '手入力':
          buy('Amazonマスター', 1000, nov(8));
        case '通知':
          usage('amazon#u1', 'Amazonマスター', 1000, nov(8));
        default:
          a.addInstallment(name: '本', cardName: 'Amazonマスター', totalAmount: 3000, count: 3, startDate: nov(8));
      }
      await expectView(97000, 97000, [], '$how: 増えた');
      undo(3000);
      await expectView(100000, 96000, [1000, 3000], '$how: 引いたのを取り消した');
    }
  });

  // 三井OLIVE（28 日払い）の定期 980 = 確定 b1 980（12/28）。Amazonマスター 7,000（11/8）は、三井住友の確定に入っているとみなす（合算）。
  // そのあと A の定期 1,000 を Amazonマスターに直した → 確定より後に直したので、b1 には入っていない。別に聞く。
  // 100,000 − 980 − 1,000 = 98,020。b1 がなくなっている間は、合わせて 1 件で引かれるはずの 7,000 も、まだに戻る: 91,020
  test('三井住友の確定がなくなって戻っても、別に聞いている Amazonマスターの分が、確定に紛れて消えない', () async {
    await start(on: DateTime(2026, 11, 1, 9));
    a.addSubscription(title: '動画', amount: 980, payDay: 5, method: '三井OLIVE', startMonth: nov(1), endMonth: nov(1));
    a.addSubscription(title: '音楽', amount: 1000, payDay: 5, method: 'A', startMonth: nov(1), endMonth: nov(1));
    bank('b1', '三井OLIVE', 980, dec(28));
    buy('Amazonマスター', 7000, nov(8));
    a.setSubscriptionMethod(a.subscriptions.singleWhere((s) => s.title == '音楽').id, 'Amazonマスター');
    await expectView(100000, 98020, [980, 1000], 'Amazonマスターに直した');
    for (final deleted in [false, true]) {
      final back = lose('b1', deleted: deleted);
      await expectView(100000, 91020, [980, 1000, 7000], '確定がなくなった');
      back();
      await expectView(100000, 98020, [980, 1000], '確定が戻った');
    }
  });

  // A: 1,000（11/12）＋定期 980 = 確定 b1 1,980。b1 がなくなっている間に、定期を B に直して、B の見込み 980 を引いた（99,020）。
  // そのあと定期を口座振替に直しても、もう引いた 980 は、b1 が戻っても・またなくなっても、もう一度聞かない。月末は、いつも 98,020
  test('確定がなくなっている間に、移した先の見込みで引いた支払いは、そのあと支払い方を直しても、もう一度聞かない', () async {
    await start(on: DateTime(2026, 11, 1, 9));
    buy('A', 1000, nov(12));
    a.addSubscription(title: '動画', amount: 980, payDay: 5, method: 'A', startMonth: nov(1), endMonth: nov(1));
    bank('b1', 'A', 1980);
    var back = lose('b1');
    a.setSubscriptionMethod(a.subscriptions.single.id, 'B');
    pay(980);
    await expectView(99020, 98020, [1000], 'B の見込みで引いた');
    a.setSubscriptionMethod(a.subscriptions.single.id, '');
    await expectView(99020, 98020, [1000], '口座振替に直した');
    for (var n = 0; n < 2; n++) {
      back();
      await expectView(99020, 98020, [1000], '確定が戻った');
      back = lose('b1');
      await expectView(99020, 98020, [1000], '確定がまたなくなった');
    }
    undo(980);
    await expectView(100000, 98020, [1000, 980], '取り消した');
    back();
    await expectView(100000, 98020, [1980], '確定が戻った（取り消したあと）');
  });

  // Amazonマスター（10 日払い）: 11/20 の通知 u1 3,000 ＋定期 980 = 確定 b1 3,980。同じ買い物の Amazon の注文は「記録のみ」。
  // 定期を B に直した（どちらも b1 で数えた）。u1 がなくなり、注文の方で数える。そのあとで締め日を 15 日に直すと、11/20 の利用は 1/10 の請求に
  // なるが、b1 で数えた分なので動かない。今月末も来月末も 100,000 − 3,980 = 96,020
  test('確定で数えた利用がなくなって、注文の方で数えるときも、その確定で数えたまま', () async {
    await start();
    a.setCardPaymentDay('Amazonマスター', 10);
    a.addSubscription(title: '動画', amount: 980, payDay: 5, method: 'Amazonマスター', startMonth: nov(1), endMonth: nov(1));
    usage('u1', 'Amazonマスター', 3000, nov(20));
    usage('amazon#o1', 'Amazonマスター', 3000, nov(20));
    bank('b1', 'Amazonマスター', 3980);
    a.setSubscriptionMethod(a.subscriptions.single.id, 'B');
    await expectView(100000, 96020, [3980], '定期を直した');
    lose('u1');
    await expectView(100000, 96020, [3980], '注文の方で数える');
    a.setCardClosingDay('Amazonマスター', 15);
    await expectView(100000, 96020, [3980], '締め日を直した');
    expect([for (final m in a.forecastMonths(count: 2)) m.end], [96020, 96020]);
  });

  // A の 3,000（11/12）＋定期 980 ＝ 確定 b1 3,980。定期を B に直した（11 月分は b1 で払う）。
  //   b1 が、訂正の確定 b2 3,000 に替わった → 980 は確定に入っていないので、B で聞く。3,000 ＋ 980 ＝ 3,980。月末 96,020
  for (final together in [true, false]) {
    test('確定が、額の違う確定に${together ? '1 回の取得で' : '2 回の取得に分かれて'}替わったら、入っていない支払いを聞く', () async {
      await start();
      buy('A', 3000, nov(12));
      a.addSubscription(title: '動画', amount: 980, payDay: 5, method: 'A', startMonth: nov(1), endMonth: nov(1));
      bank('b1', 'A', 3980);
      a.setSubscriptionMethod(a.subscriptions.single.id, 'B');
      await expectView(100000, 96020, [3980], '直した');
      mails.remove('b1');
      if (!together) fetch();
      bank('b2', 'A', 3000);
      await expectView(100000, 96020, [980, 3000], '替わった');
    });
  }

  // B の 1,000 を見込みで引いた（残高 99,000）。定期 980 は A の確定 b1 980 で数え、A を B にまとめた（B の 2 件目）。
  //   定期 3,000 は C の確定 c1 3,000 で数えてから、B に直した。どちらの確定もまだ引いていない → 月末 = 99,000 − 980 − 3,000 = 95,020
  test('2 通の確定がなくなっている間に、片方の支払いを引いて、戻ってから取り消しても、もう片方が消えない', () async {
    await start();
    a.setCardPaymentDay('C', 10);
    a.addSubscription(title: '動画', amount: 980, payDay: 5, method: 'A', startMonth: nov(1), endMonth: nov(1));
    a.addSubscription(title: '保険', amount: 3000, payDay: 5, method: 'C', startMonth: nov(1), endMonth: nov(1));
    bank('b1', 'A', 980);
    buy('B', 1000, nov(25));
    pay(1000);
    expect(a.renameOrMergeCard('A', 'B'), isNull);
    bank('c1', 'C', 3000);
    a.setSubscriptionMethod(a.subscriptions.last.id, 'B');
    await expectView(99000, 95020, [980, 3000], '直した');
    final lost = {for (final id in ['b1', 'c1']) id: mails.remove(id)!};
    fetch();
    await expectView(99000, 95020, [980, 3000], 'なくなった');
    for (final amount in [980, 3000]) {
      pay(amount);
      await expectView(99000 - amount, 95020, [3980 - amount], '$amount を引いた');
      mails.addAll(lost);
      fetch();
      await expectView(99000 - amount, 95020, [3980 - amount], '$amount: 戻った');
      undo(amount);
      await expectView(99000, 95020, [980, 3000], '$amount: 取り消した');
      lost.keys.forEach(mails.remove);
      fetch();
      await expectView(99000, 95020, [980, 3000], '$amount: またなくなった');
    }
  });

  // ── 引いた記録と請求の対応（以前の版のデータ） ──

  // 残高 100,000（10/1）。A: 9/12 に 3,000 → 10/10 の請求（まだ）。10/12 に 2,800 → 11/10 の請求で、確定は 3,000（通知の来ない 200）。確定を引いた。
  // 以前の版が確定の明細を消した。残高 97,000。10 月の 3,000 はまだなので、必ず聞く（V1）
  test('引いた記録と同じ額の、別の月の請求を、済んだことにしない', () async {
    await start(on: DateTime(2026, 10, 1, 9), then: DateTime(2026, 11, 12, 10));
    buy('A', 3000, sep(12));
    buy('A', 2800, oct(12));
    bank('b1', 'A', 3000, nov(10));
    expect(a.applyDraw('bank:b1', 3000), isTrue);
    await expectView(97000, 94000, [3000], '引いた');
    await asFormat4(lost: ['b1']);
    // 11 月の 2,800 は、済んだと言い切れないので、もう一度聞く（引いた記録があると知らせる）。月末 = 97,000 − 3,000 − 2,800 = 91,200
    await expectView(97000, 91200, [3000, 2800], '移行した');
    expect({for (final d in a.pendingDraws) d.amount: a.session.calc.pending.reflectionOf(d) == DrawReflection.maybeDrawn}, {3000: true, 2800: true});
  });

  // A: 11/12 に 3,000 → 確定 3,200 を引いた。B: 11/13 に 3,200（まだ）。以前の版の記録には、カードの名前が無い。残高 96,800（V2）
  //   A の 3,000 も B の 3,200 も聞く。月末 = 96,800 − 3,000 − 3,200 = 90,600
  test('カードの名前の無い記録で、ほかのカードの請求を済んだことにしない', () async {
    await start(then: DateTime(2026, 12, 12, 10));
    buy('A', 3000, nov(12));
    buy('B', 3200, nov(13));
    bank('b1', 'A', 3200);
    expect(a.applyDraw('bank:b1', 3200), isTrue);
    await expectView(96800, 93600, [3200], '引いた');
    await asFormat4(lost: ['b1'], label: '引き落とし');
    await expectView(96800, 90600, [3000, 3200], '移行した');
  });

  // 同じカードで 2 か月続けて引いた: 10/13（10〜12 日は休み）に 3,000・11/10 に 3,000。どちらの確定も、以前の版が消した。古い記録から順に、1 つずつ決まる。
  //   残高 = 100,000 − 6,000 = 94,000 で、もう聞かない
  test('同じ額の請求を 2 か月続けて引いてあれば、どちらも済み', () async {
    await start(on: DateTime(2026, 10, 1, 9), then: DateTime(2026, 10, 14, 10));
    buy('A', 3000, sep(12));
    bank('b1', 'A', 3000, oct(13));
    expect(a.applyDraw('bank:b1', 3000), isTrue);
    now = DateTime(2026, 11, 12, 10);
    buy('A', 3000, oct(12));
    bank('b2', 'A', 3000, nov(10));
    expect(a.applyDraw('bank:b2', 3000), isTrue);
    await asFormat4(lost: ['b1', 'b2']);
    await expectView(94000, 94000, [], '移行した');
  });

  // A（27 日払い）: 9/12 に 3,000 → 10/27 の請求。確定 b1 3,000 を、11/11 に引いた。10/12 に 3,000 → 11/27 の請求（まだ）。
  //   以前の版が b1 の明細を消した。11/27 の請求は、引いた日よりあとに落ちるので、その記録の分ではない → 10 月の分は済み・11 月の分は聞く。
  //   残高 97,000・月末 94,000
  test('引いた日よりあとに落ちる請求は、その記録の分とみなさない', () async {
    await start(on: DateTime(2026, 10, 1, 9), then: DateTime(2026, 11, 11, 10));
    a.setCardPaymentDay('A', 27);
    buy('A', 3000, sep(12));
    buy('A', 3000, oct(12));
    bank('b1', 'A', 3000, oct(27));
    expect(a.applyDraw('bank:b1', 3000), isTrue);
    now = DateTime(2026, 11, 28, 10);
    await expectView(97000, 94000, [3000], '引いた');
    await asFormat4(lost: ['b1']);
    await expectView(97000, 94000, [3000], '移行した');
    expect(a.session.calc.pending.reflectionOf(a.pendingDraws.single), isNot(DrawReflection.maybeDrawn));
  });

  // 口座払いのローン 5,000（27 日・10 月から）。11/27 の分は見込みで引いてある。12/28 の分は、請求元の確定 b2 で引いた → 残高 90,000。
  //   以前の版が b2 の明細を消した。11 月の分は済んでいるので、記録に合うのは 12 月の分だけ → もう聞かない
  test('ローンの引いた確定がもう無くても、済んでいる月を除いて 1 つに決まれば、もう聞かない', () async {
    await start(on: DateTime(2026, 11, 1, 9), then: DateTime(2026, 11, 28, 10));
    a.addLoan(name: '車', principal: 50000, totalCount: 10, startMonth: oct(1), payDay: 27);
    a.linkBankBillingToLoan('オリコ', a.loans.single.id);
    pay(5000);
    now = DateTime(2026, 12, 29, 10);
    bank('b2', 'オリコ', 5000, dec(28));
    expect(a.applyDraw('bank:b2', 5000), isTrue);
    await expectView(90000, 90000, [], '引いた');
    await asFormat4(lost: ['b2']);
    await expectView(90000, 90000, [], '移行した');
  });

  // ── 1 通の確定に充てた記録 ──

  // 確定 b1 3,980 = 3,000（A）＋定期 980。定期を B に直した（11 月分は b1 で払う）。b1 がなくなっている間に、B の 980 を引いた。戻った b1 は残り 3,000。
  // 別の端末（以前の版）で b1 を引いた → 残高 96,020 で、もう聞かない（V3）
  test('以前の版の端末で引いた確定は、充てた記録に残りが無くても、全額済み', () async {
    await start();
    buy('A', 3000, nov(12));
    a.addSubscription(title: '動画', amount: 980, payDay: 5, method: 'A', startMonth: nov(1), endMonth: nov(1));
    bank('b1', 'A', 3980);
    a.setSubscriptionMethod(a.subscriptions.single.id, 'B');
    final back = lose('b1');
    pay(980);
    back();
    await expectView(99020, 96020, [3000], '戻った');
    final here = a.store.copyState();
    pay(3000);
    final map = jsonDecode(a.exportJson()) as Map<String, dynamic>..['version'] = 4;
    for (final key in ['rowPayments', 'rowTraces', 'keptRows']) {
      map.remove(key);
    }
    a.store.replaceState(here);
    a.store.debugBumpRevision();
    await a.session.runWithDataLock('ドライブ', (lock) => a.session.importFromDrive(jsonEncode(map), lock: lock));
    await expectView(96020, 96020, [], '取り込んだ');
    // どちらを取り消しても、その分だけをまた聞く
    undo(980);
    await expectView(97000, 96020, [980], 'B の方を取り消した');
    pay(980);
    undo(3000);
    await expectView(99020, 96020, [3000], 'b1 の方を取り消した');
  });

  // A: 3,000（11/12）＋定期 980 = 確定 b1 3,980。b1 がなくなっている間に、定期を B に直し、A の見込み 3,000 を引いた → 残高 97,000。
  //   b1 がある間は、b1 の残り 980 を聞く。ない間は、B の 980 を聞く。何度なくなって戻っても、どちらか 1 件。月末 = 100,000 − 3,980 = 96,020
  test('見込みを引いたあとで戻った確定が、もう一度なくなった', () async {
    await start();
    buy('A', 3000, nov(12));
    a.addSubscription(title: '動画', amount: 980, payDay: 5, method: 'A', startMonth: nov(1), endMonth: nov(1));
    bank('b1', 'A', 3980);
    var back = lose('b1');
    a.setSubscriptionMethod(a.subscriptions.single.id, 'B');
    await expectView(100000, 96020, [3000, 980], '定期を直した');
    pay(3000);
    for (var i = 0; i < 2; i++) {
      await expectView(97000, 96020, [980], 'b1 がない間');
      expect(a.pendingDraws.single.id, 'card:B:2026-12');
      back();
      await expectView(97000, 96020, [980], '戻った');
      expect(a.pendingDraws.single.id, 'bank:b1');
      back = lose('b1', deleted: i == 1);
    }
    await expectView(97000, 96020, [980], '本人が消した');
    back();
    undo(3000);
    await expectView(100000, 96020, [3980], '取り消した');
  });

  // A の確定 a1 2,480 = 定期 980 ＋定期 1,500。a1 がなくなったので、1,500 の方を B に直した。B の確定 b1 は 1,500 で、ぴったり合う。
  // このあと 1,500 を口座振替に直しても、11 月分は b1 で払う。月末 = 100,000 − 980 − 1,500 = 97,520
  test('なくなっている確定で数えていた支払いを、いまある確定で数えてあれば、そちらのまま', () async {
    await start(on: DateTime(2026, 11, 1, 9));
    for (final amount in [980, 1500]) {
      a.addSubscription(title: '定期$amount', amount: amount, payDay: 5, method: 'A', startMonth: nov(1), endMonth: nov(1));
    }
    final id = a.subscriptions.last.id;
    bank('a1', 'A', 2480);
    lose('a1');
    a.setSubscriptionMethod(id, 'B');
    bank('b1', 'B', 1500);
    await expectView(100000, 97520, [980, 1500], 'b1 が届いた');
    final back = lose('b1'); // 2 通ともなくなっていても同じ（あとで数えた b1 の方）
    a.setSubscriptionMethod(id, '');
    back();
    await expectView(100000, 97520, [980, 1500], '口座振替に直した');
  });

  // 三井住友の確定 4,000 = 三井 3,000 ＋ Amazonマスター 1,000。なくなったので、Amazonマスターの 1,000 を「確認した」（残高 100,000 に入っている）。
  // 確定が戻ったら、残り 3,000。またなくなったら、三井の 3,000。Amazonマスターは、もう聞かない。月末 = 100,000 − 3,000 = 97,000
  test('確認した請求の分は、確定が何度なくなって戻っても、もう聞かない', () async {
    await start();
    a.setCardPaymentDay('三井OLIVE', 26);
    a.setCardPaymentDay('Amazonマスター', 26);
    buy('三井OLIVE', 3000, nov(12));
    buy('Amazonマスター', 1000, nov(13));
    bank('b1', '三井OLIVE', 4000, dec(28));
    var back = lose('b1');
    final d = a.pendingDraws.singleWhere((d) => d.amount == 1000);
    a.skipDraw(d.id);
    for (var i = 0; i < 2; i++) {
      await expectView(100000, 97000, [3000], 'なくなっている間');
      a.addSubscription(title: '動画$i', amount: 500, payDay: 5, method: '', startMonth: DateTime(2027, 2));
      a.setSubscriptionMethod(a.subscriptions.last.id, 'A'); // 関係の無い変更
      await expectView(100000, 97000, [3000], '設定を変えた');
      back();
      await expectView(100000, 97000, [3000], '戻った');
      back = lose('b1');
    }
  });

  // A: 1,500 ＋定期 980 = 2,480 を、確定 2 通（1,500 と 980）で引いた。残高 97,520。2 通とも消してから、1,500 を取り消す（V4）。
  // 確定がもう無いので、請求 2,480 をまた聞く（引いた 980 の記録があると知らせる）。⚠️ 済んだままにすると、1,500 をもう誰も聞かない
  test('2 通とも消した確定の、片方だけを取り消したら、請求をまた聞く', () async {
    await start();
    buy('A', 1500, nov(20));
    a.addSubscription(title: '動画', amount: 980, payDay: 5, method: 'A', startMonth: nov(1), endMonth: nov(1));
    bank('b1', 'A', 1500);
    bank('b2', 'A', 980);
    pay(1500);
    pay(980);
    final back = [for (final id in ['b1', 'b2']) lose(id, deleted: true)];
    await expectView(97520, 97520, [], '2 通とも消した');
    undo(1500);
    await expectView(99020, 96540, [2480], '1,500 を取り消した');
    expect(a.session.calc.pending.reflectionOf(a.pendingDraws.single), DrawReflection.maybeDrawn);
    for (final f in back) {
      f();
    }
    await expectView(99020, 97520, [1500], '2 通とも戻した'); // 980 は引いてある
  });

  // ── 手入力の買い物を分割にする（V6） ──

  // A: メールの 6,000（11/12）と、手入力の 6,000（同じ日。別の買い物）。手入力の方を 3 回払いにする。
  group('手入力の買い物を分割にしたとき、同じ日・同じ額のメールの買い物は', () {
    Future<List<int>> convert({required bool mailFirst}) async {
      await start(on: DateTime(2026, 11, 1, 9), then: DateTime(2026, 11, 20, 10));
      if (mailFirst) usage('u1', 'A', 6000, nov(12));
      buy('A', 6000, nov(12));
      a.convertPaymentToInstallment(a.payments.firstWhere((p) => p.source == PaymentSource.manual).id, 3);
      return [for (final m in a.forecastMonths(count: 4)) m.end];
    }

    test('もうあれば、別の買い物なので残す', () async {
      final before = await convert(mailFirst: true);
      // 11 月は 0。12 月は 6,000 と初回、1・2 月は 2 回目・3 回目
      final part = a.installments.single.monthlyAmount;
      expect(before.take(2), [100000, 100000 - 6000 - part]);
      for (var i = 0; i < 2; i++) {
        fetch();
        expect(a.payments.map((p) => p.sourceId), ['u1'], reason: '取得し直した');
        expect([for (final m in a.forecastMonths(count: 4)) m.end], before);
        await a.importJson(a.exportJson());
      }
      lose('u1')();
      expect(a.payments.map((p) => p.sourceId), ['u1'], reason: 'なくなって、また戻った');
      usage('u2', 'A', 6000, nov(12).add(const Duration(hours: 3))); // 手入力の方の通知（時刻が違う）
      expect(a.payments.map((p) => p.sourceId), ['u1']);
      expect([for (final m in a.forecastMonths(count: 4)) m.end], before);
    });

    test('あとから届いたなら、その買い物の通知なので足さない', () async {
      final before = await convert(mailFirst: false);
      usage('u1', 'A', 6000, nov(12));
      expect(a.payments, isEmpty);
      expect([for (final m in a.forecastMonths(count: 4)) m.end], before);
    });
  });
}
