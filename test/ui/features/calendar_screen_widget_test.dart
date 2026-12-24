// 💡 Phase 5-4b で ViewModel に移したカレンダーの画面と、シフトの追加のシート（履歴から追加・繰り返し）。
//   画面が ViewModel の状態を出し、操作が保存まで届くこと。今日＝2026-12-18（金）。カレンダーへの自動の書き出しは OFF
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import '../../support/household_harness.dart';
import 'package:my_counter_app/ui/features/calendar/widgets/calendar_screen.dart';

import '../../support/test_app.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => initializeDateFormatting('ja_JP', null));

  final cafe = Workplace(id: 'w1', name: 'カフェ', wagePeriods: [WagePeriod(hourlyWage: 1000)]);

  Future<HouseholdHarness> data() async {
    final app = await fixedApp(kTestNow);
    app.shiftRepository.addWorkplace(cafe);
    addShift(app, shiftAt(cafe, DateTime(2026, 12, 3, 10), DateTime(2026, 12, 3, 15)));
    app.cardPaymentDays['A'] = 26;
    app.payments.addAll([
      usage('A', 6000, DateTime(2026, 11, 10, 12), id: 'a1', note: 'お店'),
      Payment(id: 'a2', cardName: 'A', amount: 1500, paymentDate: DateTime(2026, 11, 20), source: PaymentSource.manual),
    ]);
    app.events['2026-12-18'] = [
      EventData(id: 'e1', title: '歯医者', start: DateTime(2026, 12, 18, 14), end: DateTime(2026, 12, 18, 15)),
    ];
    app.store.debugBumpRevision();
    return app;
  }

  Future<void> pump(WidgetTester t, HouseholdHarness app) async {
    t.view.physicalSize = const Size(430, 1400);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await t.pumpWidget(hostApp(
      app,
      const MaterialApp(
        builder: withNoticeHost,
        locale: Locale('ja'),
        localizationsDelegates: [
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: [Locale('ja'), Locale('en')],
        home: CalendarScreen(),
      ),
    ));
    await t.pumpAndSettle();
  }

  testWidgets('今日の予定を出し、引き落としの日を選ぶと詳細に見出しと同じ額の明細が並ぶ', (t) async {
    final app = await data();
    await pump(t, app);
    expect(find.text('歯医者'), findsOneWidget);
    // 印（読み上げの言葉で確かめる。色・形は View）
    Finder mark(String label) => find.byWidgetPredicate((w) => w is Semantics && w.properties.label == label);
    expect(mark('12月3日: シフトあり'), findsOneWidget);
    expect(mark('12月28日: 引き落としあり'), findsOneWidget);
    expect(mark('12月18日: 予定あり'), findsOneWidget);

    await t.tap(find.text('28'));
    await t.pumpAndSettle();
    expect(find.text('A'), findsOneWidget);
    expect(find.text('引き落とし（請求予定）'), findsOneWidget);
    await t.tap(find.text('A'));
    await t.pumpAndSettle();
    // 見出し −¥7,500、明細 お店 −¥6,000 ＋ 手動 −¥1,500（以前は前の月の請求予定だけで空だった）
    expect(find.text('−¥7,500'), findsNWidgets(2)); // 行と詳細の見出し
    expect(find.text('お店'), findsOneWidget);
    expect(find.text('−¥6,000'), findsOneWidget);
    expect(find.text('−¥1,500'), findsOneWidget);
  });

  testWidgets('引き落としの詳細: カレンダーに出していない定期があれば、同じ日に落ちると書く', (t) async {
    final app = await data();
    app.subscriptions.add(Subscription(id: 's', title: '動画', amount: 990, payDay: 5, method: 'A'));
    await pump(t, app);
    await t.tap(find.text('28'));
    await t.pumpAndSettle();
    await t.tap(find.text('A'));
    await t.pumpAndSettle();
    expect(find.text('−¥7,500'), findsNWidgets(2)); // 額は変えない
    expect(find.text('このカードで払う定期 ¥990 も同じ日に落ちます（カレンダーには出していません）'), findsOneWidget);
  });

  testWidgets('シフトの日を選んで、シフトを編集すると保存まで届く', (t) async {
    final app = await data();
    await pump(t, app);
    await t.tap(find.text('3'));
    await t.pumpAndSettle();
    expect(find.text('カフェ'), findsOneWidget);
    expect(find.text('¥5,000'), findsOneWidget);
    await t.tap(find.text('カフェ'));
    await t.pumpAndSettle();
    expect(find.text('シフトを編集'), findsOneWidget);
    await t.enterText(find.widgetWithText(TextField, '0'), '30'); // 休憩 0 → 30 分
    await t.tap(find.text('保存'));
    await t.pumpAndSettle();
    expect(app.shifts['2026-12-03']!.single.breakMinutes, 30);
    // 4.5 時間 × 1,000 ＝ 4,500
    expect(find.text('¥4,500'), findsOneWidget);
  });

  testWidgets('履歴から追加: 押すと選んだ日にシフトが増える', (t) async {
    final app = await data();
    await pump(t, app);
    await t.tap(find.byIcon(Icons.add).last); // 右下の追加
    await t.pumpAndSettle();
    await t.tap(find.text('シフトを追加'));
    await t.pumpAndSettle();
    expect(find.text('12月18日 にシフト追加'), findsOneWidget);
    await t.tap(find.text('10:00 - 15:00  カフェ'));
    await t.pumpAndSettle();
    expect(find.text('「カフェ」のシフトを追加しました'), findsOneWidget);
    final s = app.shifts['2026-12-18']!.single;
    expect((s.workplaceId, s.start, s.end), ('w1', DateTime(2026, 12, 18, 10), DateTime(2026, 12, 18, 15)));
  });

  testWidgets('繰り返し: 既定はその日の曜日で 1 か月。まとめて足した件数を知らせる', (t) async {
    final app = await data();
    await pump(t, app);
    await t.tap(find.byIcon(Icons.add).last);
    await t.pumpAndSettle();
    await t.tap(find.text('繰り返しシフトを追加'));
    await t.pumpAndSettle();
    expect(find.text('2026/12/18 〜 2027/1/18'), findsOneWidget);
    await t.tap(find.text('まとめて追加'));
    await t.pumpAndSettle();
    // 12/18〜1/18 の金曜: 12/18・12/25・1/1・1/8・1/15 の 5 件
    expect(find.text('5件のシフトを追加しました'), findsOneWidget);
    expect([for (final k in ['2026-12-18', '2026-12-25', '2027-01-01', '2027-01-08', '2027-01-15']) app.shifts[k]?.length],
        [1, 1, 1, 1, 1]);
  });
}
