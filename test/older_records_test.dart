// 💡 以前の版（公開中＝形式 1）が書いたデータを、いまの版の記録とそろえる（lib/domain/household/older_records.dart。GPT 第 4 回レビュー A・D・C）。
//   期待値は手計算。どれも 12/1 9:00 に残高 200,000 を入力し、いまは 12/29。カードは月末締め・翌月 10 日払いで、買い物は 11 月（12/10 に落ちる）。
//   実際に公開中の版で作ったデータは test/gpt4（A・D の GPT の見本と、控えを入れる版で作り直した見本）
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/domain/household/household_codec.dart';
import 'package:my_counter_app/domain/household/kept_records.dart';
import 'package:my_counter_app/domain/household/older_records.dart';
import 'package:my_counter_app/domain/pending/pending.dart';
import 'package:my_counter_app/ui/features/balance/view_models/balance_actions_view_model.dart' show drawReflectionTextOf;
import 'package:shared_preferences/shared_preferences.dart';

import 'support/household_harness.dart';
import 'support/old_app.dart';
import 'support/random_household.dart';
import 'support/test_app.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late DateTime now;
  late HouseholdHarness a;
  const debit = '三菱UFJデビット', amazon = 'Amazonマスター';
  DateTime nov(int d) => DateTime(2026, 11, d);
  final dec10 = DateTime(2026, 12, 10);

  setUp(() async {
    now = DateTime(2026, 12, 1, 9);
    a = await clockApp(() => now);
    a.updateBalance(200000);
    now = DateTime(2026, 12, 29, 10);
    a.store.debugBumpRevision();
    for (final card in ['A', 'B', amazon]) {
      a.setCardPaymentDay(card, 10);
    }
  });

  void buy(String card, int amount, [DateTime? day]) => a.addPayment(cardName: card, amount: amount, date: day ?? nov(5));
  PendingDraw due(int amount) => a.pendingDraws.singleWhere((d) => d.amount == amount);
  void draw(int amount, {int? actual}) => expect(a.applyDraw(due(amount).id, actual ?? amount), isTrue);
  void skip(int amount) => expect(a.skipDraw(due(amount).id), isTrue);
  void cancel(int amount) => a.undoBalanceEntry(a.balanceHistory.firstWhere((e) => e.amount == amount).id);
  void mails(List<(String card, int amount, DateTime date, PaymentSource source, String id)> list) => a.reconcilePayments([
        for (final (card, amount, date, source, id) in list)
          (cardName: card, amount: amount, date: date, source: source, sourceId: id, note: ''),
      ], since: nov(1), mailReceivedAt: {for (final m in list) m.$5: m.$3});

  /// 残高・今月末・確認待ちの額
  List<int> view() => [a.effectiveBalance, a.thisMonthBalance, ...[for (final d in a.pendingDraws) d.amount]..sort()];

  /// いまのデータを、以前の版で [change] したファイルにして、空の端末に取り込む。[noted]: いまの版の控えが残っている
  Future<void> throughVersion1(void Function(Map<String, dynamic> m) change, {bool noted = false}) async {
    final m = toVersion1(jsonDecode(a.exportJson()) as Map<String, dynamic>);
    if (!noted) asOnlyVersion(1, m);
    change(m);
    a = await fixedApp(now);
    await a.importJson(jsonEncode(m));
  }

  /// 保存して開き直しても、もう一度書き出して読んでも、同じ
  Future<void> expectStays(List<int> expected) async {
    expect(view(), expected);
    final json = a.exportJson();
    await a.store.drain();
    SharedPreferences.resetStatic();
    a = await reloadApp(now);
    expect(view(), expected, reason: '開き直した');
    a = await fixedApp(now);
    await a.importJson(json);
    expect(view(), expected, reason: '書き出して取り込んだ');
    await throughVersion1((_) {}, noted: true);
    expect(view(), expected, reason: '以前の版を通した');
  }

  String text(int amount) {
    final d = due(amount), pending = a.session.calc.pending;
    expect(pending.reflectionOf(d), DrawReflection.maybeDrawn);
    return drawReflectionTextOf(DrawReflection.maybeDrawn, a.balanceEnteredAt,
        earlier: pending.earlierDrawFor(d), isPart: pending.unsureDrawFor(d) != null);
  }

  group('A: 以前の版でカードの名前を変えた・まとめた', () {
    test('引いた請求のカードの名前を変えた: 額が合うので、引いたまま。取り消せば、新しい名前で戻る', () async {
      buy('A', 12000);
      draw(12000);
      await throughVersion1((m) => renameInVersion1(m, 'A', 'C'));
      await expectStays([188000, 188000]); // 200,000 − 12,000。まとめて引かない（以前は、もう一度 12,000 引いていた）
      cancel(12000);
      await expectStays([200000, 188000, 12000]);
      expect(a.pendingDraws.single.label, contains('C'));
    });

    test('引いたカードを、まだのカードにまとめた: まだの分だけを聞く', () async {
      buy('A', 12000);
      buy('B', 5000);
      draw(12000);
      await throughVersion1((m) => renameInVersion1(m, 'A', 'B'));
      await expectStays([188000, 183000, 5000]); // 188,000 − 5,000
      expect(text(5000), contains('12/29 に「A（予定）」¥12,000 を残高から引いた記録があります'));
      draw(5000);
      await expectStays([183000, 183000]);
      cancel(12000); // 片方だけ取り消せる
      await expectStays([195000, 183000, 12000]);
    });

    test('まだのカードを、引いたカードにまとめた: 引いた額と合わない残りを聞く（黙って済みにしない）', () async {
      buy('A', 12000);
      buy('B', 5000);
      draw(5000);
      await throughVersion1((m) => renameInVersion1(m, 'A', 'B'));
      await expectStays([195000, 183000, 12000]); // 195,000 − 12,000
    });

    test('両方引いてからまとめた: 聞くことは無い。片方ずつ取り消せる', () async {
      buy('A', 12000);
      buy('B', 5000);
      draw(12000);
      draw(5000);
      await throughVersion1((m) => renameInVersion1(m, 'A', 'B'));
      await expectStays([183000, 183000]);
      cancel(5000);
      await expectStays([188000, 183000, 5000]);
    });

    // 💡 2026-12-28 まで、近い方（12,000）を済みとみなしていた（[187660, 182660, 5000]）。額の近いまだの請求が残っただけのデータと見分けられない
    test('実際の額（12,340）で引いた: どの中身とも同じ額でないので、決めずに、引いた記録を見せて聞く', () async {
      buy('A', 12000);
      buy('B', 5000);
      draw(12000, actual: 12340);
      await throughVersion1((m) => renameInVersion1(m, 'A', 'B'));
      await expectStays([187660, 170660, 17000]); // 200,000 − 12,340 − 17,000
      expect(text(17000), contains('¥12,340 を残高から引いた記録があります'));
    });

    test('「残高はそのまま」で済ませた請求: 額の記録が無いので決めない。全額を、前に処理した記録があると知らせて聞く', () async {
      buy('A', 12000);
      buy('B', 5000);
      skip(12000);
      await throughVersion1((m) => renameInVersion1(m, 'A', 'B'));
      await expectStays([200000, 183000, 17000]); // 200,000 − 17,000
      expect(text(17000), startsWith('前に処理した記録があります'));
      skip(17000);
      await expectStays([200000, 200000]);
    });

    test('引いた額が、どの中身とも合わない: 決めないで聞く', () async {
      buy('A', 12000);
      buy('B', 9000);
      draw(12000);
      await throughVersion1((m) {
        renameInVersion1(m, 'A', 'B');
        (m['payments'] as List).removeWhere((p) => (p as Map)['amount'] == 12000); // 引いた方の明細が、もう無い
      });
      await expectStays([188000, 179000, 9000]); // 188,000 − 9,000。9,000 と 12,000 は近いだけなので、済みにしない
      expect(text(9000), contains('¥12,000 を残高から引いた記録があります'));
    });

    test('銀行の確定で引いたあとにまとめた: 確定の 1 通ずつで分ける', () async {
      buy('A', 12000);
      buy('B', 5000);
      mails([('A', 12100, dec10, PaymentSource.bank, 'ka'), ('B', 5200, dec10, PaymentSource.bank, 'kb')]);
      draw(12100);
      await throughVersion1((m) => renameInVersion1(m, 'A', 'B'));
      await expectStays([187900, 182700, 5200]); // 200,000 − 12,100 − 5,200
    });

    test('残高・基準日・履歴の額は変えない。取り込みを 2 回しても同じ', () async {
      buy('A', 12000);
      buy('B', 5000);
      draw(12000);
      final before = (a.currentBalance, a.balanceEnteredAt, a.balanceUpdatedAt, [for (final e in a.balanceHistory) (e.amount, e.balanceAfter, e.at)].toString());
      final m = asOnlyVersion(1, toVersion1(jsonDecode(a.exportJson()) as Map<String, dynamic>));
      renameInVersion1(m, 'A', 'B');
      a = await fixedApp(now);
      for (var i = 0; i < 2; i++) {
        await a.importJson(jsonEncode(m));
        expect((a.currentBalance, a.balanceEnteredAt, a.balanceUpdatedAt, [for (final e in a.balanceHistory) (e.amount, e.balanceAfter, e.at)].toString()), before);
        expect(view(), [188000, 183000, 5000]);
      }
    });
  });

  group('D: いまの版が書いたデータを、以前の版が書き戻した', () {
    void drop(Map<String, dynamic> m, int amount) => (m['payments'] as List).removeWhere((p) => (p as Map)['amount'] == amount);

    test('メールのなくなったデビットの利用を、以前の版が消した: 使ったお金を残高に戻さない', () async {
      mails([(debit, 3000, DateTime(2026, 12, 5, 14), PaymentSource.usage, 'd')]);
      mails([]);
      expect(view(), [197000, 197000]);
      await throughVersion1((m) => drop(m, 3000), noted: true);
      await expectStays([197000, 197000]);
    });

    test('ATM のあとでも同じ（以前の版の台帳を、もう一度引かない・戻さない）', () async {
      mails([(debit, 3000, DateTime(2026, 12, 5, 14), PaymentSource.usage, 'd')]);
      a.addWithdrawal(date: now, amount: 5000);
      mails([]);
      await throughVersion1((m) => drop(m, 3000), noted: true);
      await expectStays([192000, 192000]); // 200,000 − 3,000 − 5,000
    });

    test('引いた確定の明細を、以前の版が消した: もう一度聞かない', () async {
      buy('A', 12000);
      mails([('A', 12100, dec10, PaymentSource.bank, 'ka')]);
      draw(12100);
      mails([]);
      await throughVersion1((m) => drop(m, 12100), noted: true);
      await expectStays([187900, 187900]);
    });

    test('本人が以前の版で消した明細（ゴミ箱・ただ無くなった手入力）は戻さない', () async {
      mails([('A', 12000, nov(5), PaymentSource.usage, 'u')]);
      buy('B', 5000);
      buy('B', 700);
      await throughVersion1((m) {
        final rows = m['payments'] as List;
        (m['trashedPayments'] as List).add(rows.firstWhere((p) => (p as Map)['amount'] == 12000));
        m['deletedSourceIds'] = ['u'];
        drop(m, 12000);
        drop(m, 5000);
      }, noted: true);
      expect([for (final p in a.payments) p.amount], [700]);
      expect(view(), [200000, 199300, 700]);
    });

    test('以前の版が、銀行の確定に置き換えた手入力は戻す', () async {
      buy('A', 3000); // 11 月の分。12/10 に落ちる
      buy('A', 3000, dec10); // 別の買い物。1 月に落ちる
      mails([('A', 3000, dec10, PaymentSource.bank, 'ka')]);
      expect(a.nextMonthBalance, 194000);
      await throughVersion1((m) => (m['payments'] as List).removeWhere((p) => (p as Map)['source'] == 0 && '${p['paymentDate']}'.startsWith('2026-12-10')), noted: true);
      expect(a.payments, hasLength(3));
      expect([...view(), a.nextMonthBalance], [200000, 197000, 3000, 194000]);
    });

    // 以前の版の中で届いたメール（控えに無い）。先に手入力があれば、以前の版が置き換える
    Map<String, dynamic> mailRow(int amount, DateTime at) => {
          ...usage('A', amount, at, id: 'v1').toJson(),
          'mailReceivedAt': at.toIso8601String(),
        };

    test('以前の版でメールが届いたあとに、同じ日・同じ額の買い物を手で足した: 2 件のまま', () async {
      buy('B', 1000, nov(4));
      await throughVersion1((m) => (m['payments'] as List).addAll([mailRow(3000, nov(5)), {...mailRow(3000, nov(5)), 'id': 'x', 'source': 0, 'sourceId': '', 'mailReceivedAt': null}]), noted: true);
      await expectStays([200000, 193000, 1000, 6000]);
    });

    test('同じ（前からあった手入力は、そのメールに置き換わる）', () async {
      buy('A', 3000);
      buy('A', 700); // ほかの明細
      await throughVersion1((m) {
        final rows = m['payments'] as List;
        rows
          ..removeWhere((p) => (p as Map)['amount'] == 3000) // 届いたメールに置き換えた
          ..add(mailRow(3000, nov(5)))
          ..add({...mailRow(3000, nov(5)), 'id': 'x', 'source': 0, 'sourceId': '', 'mailReceivedAt': null}); // そのあとで足した
      }, noted: true);
      expect([for (final p in a.payments) '${p.amount} ${p.sourceId}']..sort(), ['3000 ', '3000 v1', '700 ']);
      await expectStays([200000, 193300, 6700]);
      expect(a.store.state.rowTraces, isEmpty, reason: '読み直しのための覚え書きは残さない');
    });

    test('「残高はそのまま」で済ませた請求も、控えにカードの名前があるので、まとめたあとで分けられる', () async {
      buy('A', 12000);
      buy('B', 5000);
      skip(12000);
      await throughVersion1((m) => renameInVersion1(m, 'A', 'B'), noted: true);
      await expectStays([200000, 195000, 5000]);
    });

    test('同じ（逆向き）: まとめ先の方を「残高はそのまま」で済ませていた', () async {
      buy('A', 7000);
      buy('B', 5000);
      skip(5000);
      await throughVersion1((m) => renameInVersion1(m, 'A', 'B'), noted: true);
      await expectStays([200000, 193000, 7000]);
    });

    // カード A の請求の中身が、明細ではないとき（11 月の利用 → 12/10 の請求。どれも 1 回 3,000 円）
    final contents = <String, void Function()>{
      '定期': () => a.addSubscription(title: '動画', amount: 3000, payDay: 5, method: 'A', startMonth: nov(1), endMonth: nov(1)),
      'ローン': () => a.addLoan(name: '車', principal: 3000, interestRate: 0, totalCount: 1, startMonth: nov(1), payDay: 5, method: 'A'),
      '分割': () => a.addInstallment(name: '机', totalAmount: 6000, count: 2, cardName: 'A', startDate: nov(5)),
    };
    for (final MapEntry(key: name, value: add) in contents.entries) {
      test('「残高はそのまま」で済ませた請求の中身が$nameでも、まとめたあとで分けられる', () async {
        add();
        buy('B', 5000);
        skip(3000);
        await throughVersion1((m) => renameInVersion1(m, 'A', 'B'), noted: true);
        // 200,000 − B の 5,000。$nameの 11 月分の 3,000 は済んでいる（分割の 2 回目は 1/10 の請求で、12 月末には入らない）
        await expectStays([200000, 195000, 5000]);
      });
    }

    test('2 枚に来た、同じ日・同じ額の確定を、以前の版でまとめた: 2 件のまま', () async {
      buy('A', 3000);
      await throughVersion1((m) {
        final row = {...(m['payments'] as List).single as Map, 'source': PaymentSource.bank.index, 'paymentDate': dec10.toIso8601String()};
        (m['payments'] as List).addAll([for (final id in ['ka', 'kb']) {...row, 'id': id, 'sourceId': id, 'cardName': 'A'}]);
      }, noted: true);
      await expectStays([200000, 194000, 3000, 3000]);
    });

    test('以前の版で処理を取り消した: 前の処理の記録（どこで数えたか・何円分か）は使わない', () async {
      buy('A', 12000);
      mails([('A', 12100, dec10, PaymentSource.bank, 'ka')]);
      draw(12100);
      expect(a.store.state.rowPayments.isNotEmpty || a.store.state.settledAt.isEmpty, isTrue);
      await throughVersion1((m) {
        m
          ..['handledDrawIds'] = <String>[]
          ..['balanceHistory'] = <Object>[]
          ..['currentBalance'] = 200000;
      }, noted: true);
      await expectStays([200000, 187900, 12100]);
    });
  });

  group('C: 以前の版が、銀行の確定と同じ買い物とみなした Amazon の注文', () {
    // 11 月に 3,000（12/10 に落ちる）。12/10 に、別の 3,000 の注文（1 月に落ちる）
    Future<void> hidden({void Function(Map<String, dynamic> m)? also}) async {
      buy(amazon, 3000);
      mails([(amazon, 3000, dec10, PaymentSource.bank, 'k'), (amazon, 3000, dec10.add(const Duration(hours: 9)), PaymentSource.usage, 'amazon#1')]);
      expect(a.nextMonthBalance, 194000);
      await throughVersion1((m) {
        (m['payments'] as List).cast<Map>().firstWhere((p) => p['sourceId'] == 'amazon#1')['infoOnly'] = true;
        also?.call(m);
      });
    }

    test('同じ買い物の明細がどこにも無ければ、注文の方で数える', () async {
      await hidden();
      expect([...view(), a.nextMonthBalance], [200000, 197000, 3000, 194000]); // 1 月末 = 200,000 − 3,000 − 3,000
      await expectStays([200000, 197000, 3000]);
    });

    test('カードの通知がある・本人が通知を捨てた・分割にしたのなら、「記録のみ」のまま', () async {
      Map<String, dynamic> usage(Map<String, dynamic> m) =>
          {...(m['payments'] as List).cast<Map<String, dynamic>>().firstWhere((p) => p['source'] == PaymentSource.bank.index), 'id': 'n', 'source': 1, 'sourceId': 'n'};
      await hidden(also: (m) => (m['payments'] as List).add(usage(m)));
      expect(a.nextMonthBalance, 194000, reason: '通知の方で数えている');
      expect(a.payments.where((p) => p.infoOnly), hasLength(1));
      for (final keep in <void Function(Map<String, dynamic>)>[
        (m) => (m['trashedPayments'] as List).add(usage(m)),
        (m) => m['convertedPaymentKeys'] = ['$amazon|3000|2026-12-10T14:00:00.000|usage'],
      ]) {
        now = DateTime(2026, 12, 1, 9);
        a = await clockApp(() => now);
        a.updateBalance(200000);
        now = DateTime(2026, 12, 29, 10);
        a.store.debugBumpRevision();
        a.setCardPaymentDay(amazon, 10);
        await hidden(also: keep);
        expect(a.nextMonthBalance, 197000);
        expect(a.payments.where((p) => p.infoOnly), hasLength(1));
      }
    });
  });

  // 200,000 から、Amazonマスターの見込み 10,000・三井住友の確定 40,000 の残り 30,000・C 5,000・A 13,000（定期 1,000 を含む）を引き、デビットで
  // 3,000 使った（そのメールはなくなった）。D 2,000 はまだ。1 月に、C へ付け替えた定期 1,000
  test('形式 5・6 の版が書いた見本（あとの版で足した記録を一通り持つ）は、取り込んでも金額が変わらない', () async {
    for (final name in ['2026-12-26_e826ef9', '2026-12-26_format6']) {
      a = await fixedApp(now);
      await a.importJson(File('test/fixtures/backups/$name.json').readAsStringSync());
      expect(a.nextMonthBalance, 136000, reason: name);
      await expectStays([139000, 137000, 2000]);
      expect(a.nextMonthBalance, 136000, reason: name);
      // 三井住友の 1 通は、2 回に分けて引いた。あとの方だけ取り消すと、その分だけ戻る
      cancel(30000);
      expect(view(), [169000, 137000, 2000, 30000], reason: name);
    }
  });

  test('いまの版のデータでは、何も変えない（乱数の家計 20 件）', () async {
    for (var seed = 0; seed < 20; seed++) {
      final app = await randomHousehold(seed), s = app.session.store.copyState();
      final before = jsonEncode(HouseholdCodec.toExport(s.view()));
      final kept = KeptRecords.parse(KeptRecords.of(s.view(), HouseholdCodec.toExport(s.view())).toText());
      expect(kept, isNotNull);
      expect(settleOlderRecords(s, app.session.clock(), kept: kept, lostLinks: false, newId: () => 'x'), isFalse, reason: '$seed');
      expect(jsonEncode(HouseholdCodec.toExport(s.view())), before, reason: '$seed');
    }
  });
}
