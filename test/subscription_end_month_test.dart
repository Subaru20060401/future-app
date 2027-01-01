// 💡 定期支払いの終了月（＝最後の利用月。この月も含む）。終了月より後の支出・引き落とし・確認待ちには載せない。
//   口座振替・手動払いは利用した月に、カード払いは翌月（カードの引落日）に口座から落ちるので、
//   カード払いは終了月の翌月にもう 1 回落ちる。終了しても、払っていた月の支出は消えない。
//   期待値はすべてコメントの手計算から書いた。今日は 2026-11-19（木）に固定する。
//
//   使う暦: 11/27 金、12/26 土 → 12/28 月、12/27 日 → 12/28 月、2027-01-26 火、01-27 水、02-27 土 → 03-01 月
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/domain/household/backup_format.dart';
import 'package:my_counter_app/domain/household/household_codec.dart';
import 'package:my_counter_app/domain/household/household_state.dart';
import 'package:my_counter_app/ui/features/payments/widgets/subscriptions_tab.dart';

import 'support/household_harness.dart';
import 'support/old_app.dart' show keysAddedAfterVersion1;
import 'support/test_app.dart';

void main() {
  final today = DateTime(2026, 11, 19, 10);

  // 口座 100,000円、残高を書いたのは今日の 9:00。カードA は 26日払い・月末締め。ほかの動きは無い
  Future<HouseholdHarness> base([DateTime? now]) async {
    final app = await fixedApp(now ?? today);
    app.currentBalance = 100000;
    app.balanceUpdatedAt = DateTime((now ?? today).year, (now ?? today).month, (now ?? today).day, 9);
    app.cardPaymentDays['カードA'] = 26;
    return app;
  }

  Subscription sub({DateTime? start, DateTime? end, int payDay = 27, String method = ''}) =>
      Subscription(id: 's1', title: '動画', amount: 1000, payDay: payDay, method: method, startMonth: start, endMonth: end);

  List<int> forecast(HouseholdHarness app) => [app.thisMonthBalance, app.nextMonthBalance, app.monthAfterNextBalance];

  group('口座振替・毎月27日・1,000円', () {
    test('12月で終了: 支出は12月まで。予想は 99,000（11/27）→ 98,000（12/28）→ 98,000', () async {
      final app = await base();
      app.subscriptions.add(sub(end: DateTime(2026, 12)));
      expect([for (final m in [11, 12, 13]) app.subscriptionTotalOf(DateTime(2026, m))], [1000, 1000, 0]);
      expect(app.expenseDetailOf(DateTime(2026, 12), '定期支払い').single.amount, 1000);
      expect(app.expenseDetailOf(DateTime(2027, 1), '定期支払い'), isEmpty);
      expect(forecast(app), [99000, 98000, 98000]);
    });

    test('終了月が今月なら今月ぶんまで。先月で終了していれば予想に出ないが、先月までの支出は残る', () async {
      final app = await base();
      app.subscriptions.add(sub(end: DateTime(2026, 11)));
      expect(forecast(app), [99000, 99000, 99000]);
      expect(app.subscriptionTotal, 1000);
      app.subscriptions[0] = sub(end: DateTime(2026, 10));
      expect(forecast(app), [100000, 100000, 100000]);
      expect(app.subscriptionTotalOf(DateTime(2026, 10)), 1000);
      expect(app.subscriptionTotal, 0, reason: '毎月の固定費には数えない');
    });

    // 2/27 は土曜 → 3/1（月）。2 月の利用ぶんが 3 月に落ちる。1 月末 99,000（1/27）、2 月末 99,000、3 月末 98,000（3/1）
    test('終了月の引き落としが、休みで翌月にずれても残る', () async {
      final app = await base(DateTime(2027, 1, 15, 10));
      app.subscriptions.add(sub(end: DateTime(2027, 2)));
      expect(forecast(app), [99000, 99000, 98000]);
    });

    test('年間支出: 3月から12月で終了 → 2026年は 10 か月で 10,000、2027年は 0', () async {
      final app = await base();
      app.subscriptions.add(sub(start: DateTime(2026, 3), end: DateTime(2026, 12)));
      expect((app.expenseSummaryOfYear(2026).total, app.expenseSummaryOfYear(2027).total), (10000, 0));
    });

    test('確認待ち（毎月5日）: 10月で終了 → 10/5 は出る、11/5 は出ない', () async {
      final app = await base();
      app.subscriptions.add(sub(end: DateTime(2026, 10), payDay: 5));
      expect([for (final d in app.pendingDraws) d.id], ['sub:s1:2026-10']);
    });
  });

  // 11/26 は 10 月、12/28 は 11 月、1/26 は 12 月の利用ぶん。
  // 11 月で終了 → 99,000（10 月ぶん）→ 98,000（11 月ぶん）→ 98,000（12 月は使っていない）
  test('カード払い（26日払い）: 終了月の利用ぶんは、翌月のカードの引き落としに入る', () async {
    final app = await base();
    app.subscriptions.add(sub(end: DateTime(2026, 11), method: 'カードA'));
    expect(forecast(app), [99000, 98000, 98000]);
    expect(app.subscriptionDrawMonthOf('カードA', DateTime(2026, 11)), DateTime(2026, 12));
    expect(app.subscriptionTotalOf(DateTime(2026, 11)), 1000);
    // 12 月の引き落としが銀行で 5,000 円と確定した → 定期は確定額に含まれるので足さない（100,000 − 1,000 − 5,000）
    app.payments.add(bank('カードA', 5000, DateTime(2026, 12, 28)));
    expect(forecast(app), [99000, 94000, 94000]);
  });

  group('保存と形式', () {
    HouseholdState state(Subscription s) => HouseholdState()..subscriptions = [s];
    Map<String, dynamic> file(HouseholdState s, {int version = kBackupVersion}) => jsonDecode(jsonEncode(
        {'version': version, 'exportedAt': '2026-12-23T09:00:00.000', ...HouseholdCodec.toExport(s.view())})) as Map<String, dynamic>;

    test('終了月は端末・書き出しで残る。無いときはキーを書かない（以前の版と同じ形）', () async {
      final app = await base();
      app.addSubscription(title: '動画', amount: 1000, payDay: 27, endMonth: DateTime(2026, 12, 9));
      await settle();
      final again = await reloadApp(today);
      expect(again.subscriptions.single.endMonth, DateTime(2026, 12));
      await (await base()).importJson(again.exportJson());
      expect(jsonEncode(sub().toJson()), isNot(contains('endMonth')));
      expect(sub().endMonth, isNull);
    });

    test('開始月より前の終了月は、保存も取り込みも断る（どの月にも載らず、予想から黙って消える）', () async {
      final app = await base();
      app.addSubscription(title: '動画', amount: 1000, payDay: 27, startMonth: DateTime(2026, 12));
      final id = app.subscriptions.single.id;
      expect(() => app.editSubscription(id, method: '', startMonth: DateTime(2026, 12), endMonth: DateTime(2026, 11)), throwsA(anything));
      expect(app.subscriptions.single.endMonth, isNull);
      app.editSubscription(id, method: '', startMonth: DateTime(2026, 12), endMonth: DateTime(2026, 12)); // 1 か月だけ
      expect(app.subscriptions.single.endMonth, DateTime(2026, 12));
      final bad = file(state(sub(start: DateTime(2026, 12), end: DateTime(2026, 12))));
      parseHouseholdBackup(jsonEncode(bad));
      (bad['subscriptions'] as List).single['endMonth'] = '2026-11';
      expect(() => parseHouseholdBackup(jsonEncode(bad)), throwsA(isA<BackupFormatException>()));
      (bad['subscriptions'] as List).single['endMonth'] = '2026-13';
      expect(() => parseHouseholdBackup(jsonEncode(bad)), throwsA(isA<BackupFormatException>()));
    });

    test('形式 2 のファイル（確保しておきたい金額が無い）は取り込める。形式 3 で無ければ「欠けている」', () {
      final m = file(state(sub())..reserveAmount = 30000, version: 2);
      keysAddedAfterVersion1.where((k) => k != 'salaryReceipts').forEach(m.remove);
      expect(parseHouseholdBackup(jsonEncode(m)).toState(HouseholdState()..reserveAmount = 5).reserveAmount, 0);
      m.remove('salaryReceipts');
      expect(() => parseHouseholdBackup(jsonEncode(m)), throwsA(isA<BackupFormatException>()));
      final now = file(state(sub())..reserveAmount = 30000);
      expect(parseHouseholdBackup(jsonEncode(now)).toState(HouseholdState()).reserveAmount, 30000);
      for (final bad in [-1, 1.5, null]) {
        expect(() => parseHouseholdBackup(jsonEncode({...now, 'reserveAmount': bad})), throwsA(isA<BackupFormatException>()), reason: '$bad');
      }
      expect(() => parseHouseholdBackup(jsonEncode(now..remove('reserveAmount'))), throwsA(isA<BackupFormatException>()));
    });
  });

  group('画面', () {
    Future<HouseholdHarness> open(WidgetTester t, List<Subscription> subs) async {
      final app = (await t.runAsync(base))!;
      app.subscriptions.addAll(subs);
      await t.pumpWidget(hostApp(app, const MaterialApp(home: Scaffold(body: SubscriptionsTab()))));
      return app;
    }

    testWidgets('終了月を選んで保存 → 「〜まで」。過ぎると「終了」として下に残る', (t) async {
      final app = await open(t, [
        sub(end: DateTime(2026, 10)),
        Subscription(id: 's2', title: '音楽', amount: 980, payDay: 5, method: 'カードA', startMonth: DateTime(2026, 4)),
      ]);
      expect(find.text('終了'), findsOneWidget); // 色だけでなく文字で分かる
      expect(find.text('口座振替 ・ 2026年10月まで'), findsOneWidget);
      expect(t.getTopLeft(find.text('動画')).dy, greaterThan(t.getTopLeft(find.text('音楽')).dy));
      await t.tap(find.text('音楽'));
      await t.pumpAndSettle();
      expect(find.text('指定しない'), findsOneWidget);
      await t.ensureVisible(find.byTooltip('1か月後').last);
      await t.tap(find.byTooltip('1か月後').last); // 今月（11 月）の次
      await t.pumpAndSettle();
      expect(find.text('2026年12月の利用まで支出に載せます。口座から最後に落ちるのは2027年1月（カードの引き落とし日）です'), findsOneWidget);
      await t.tap(find.text('保存'));
      await t.pumpAndSettle();
      expect(app.subscriptions.last.endMonth, DateTime(2026, 12));
      expect(find.text('毎月5日 ・ カードA ・ 2026年4月〜2026年12月'), findsOneWidget);
    });

    testWidgets('開始月より前は選べない。開始月を後ろへ動かして前後が逆なら、理由を出して保存しない。外すと保存できる', (t) async {
      final app = await open(t, [sub(start: DateTime(2026, 11), end: DateTime(2026, 11))]);
      await t.tap(find.text('動画'));
      await t.pumpAndSettle();
      await t.ensureVisible(find.byTooltip('1か月前').last);
      await t.tap(find.byTooltip('1か月前').last);
      await t.pumpAndSettle();
      await t.tap(find.text('2026年11月').last);
      await t.pumpAndSettle();
      expect(t.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, '10月')).onSelected, isNull);
      expect(t.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, '11月')).onSelected, isNotNull);
      await t.tap(find.text('キャンセル').last);
      await t.pumpAndSettle();
      await t.ensureVisible(find.byTooltip('1か月後').first);
      await t.tap(find.byTooltip('1か月後').first);
      await t.pumpAndSettle();
      await t.tap(find.text('保存'));
      await t.pumpAndSettle();
      expect(find.text('終了月は、開始月と同じか後の月にしてください'), findsOneWidget);
      expect(app.subscriptions.single.startMonth, DateTime(2026, 11));
      await t.ensureVisible(find.text('終了月を外す'));
      await t.tap(find.text('終了月を外す'));
      await t.pumpAndSettle();
      await t.tap(find.text('保存'));
      await t.pumpAndSettle();
      expect((app.subscriptions.single.startMonth, app.subscriptions.single.endMonth), (DateTime(2026, 12), null));
    });
  });
}
