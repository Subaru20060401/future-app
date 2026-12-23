// 💡 全画面のスクリーンショットを撮る（変更前後の見比べ用）。普段のテストでは動かさない。
//   撮るとき:
//     flutter test test/screenshots/capture_test.dart --update-goldens --dart-define=CAPTURE=before
//   出力先: docs/screenshots/<CAPTURE>/ （CAPTURE に before / after などを入れる）
//
//   ・データは架空（test/support/rich_fixture.dart ＋ ここで足す予定・やること）。今日は 2026-11-20 10:00 に固定
//   ・日本語は同梱の NotoSansJP、アイコンは Flutter 同梱の MaterialIcons を読み込んで描く
//   ・画面は単体で組み立てる（下のタブバー・起動時の同期・ロック画面は含まない）。
//     テーマは lib/main.dart の MyApp と同じ設定を写している（⚠️ main.dart を変えたらここも合わせる）
//   ⚠️ 実際のブラウザの描画ではない（ブラウザでの確認は別に行う）。見た目の比較・崩れの発見に使う
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../support/household_harness.dart';
import 'package:my_counter_app/app/event_log.dart';
import 'package:my_counter_app/background_themes.dart';
import 'package:my_counter_app/ui/features/balance_history/widgets/balance_history_screen.dart';
import 'package:my_counter_app/ui/features/budget/widgets/budget_screen.dart';
import 'package:my_counter_app/ui/features/calendar/widgets/calendar_screen.dart';
import 'package:my_counter_app/ui/features/cards/widgets/card_settings_screen.dart';
import 'package:my_counter_app/ui/features/events/widgets/event_edit_screen.dart';
import 'package:my_counter_app/ui/features/history/widgets/history_screen.dart';
import 'package:my_counter_app/ui/features/home/widgets/home_screen.dart';
import 'package:my_counter_app/ui/features/payments/widgets/payment_screen.dart';
import 'package:my_counter_app/ui/features/settings/widgets/settings_screen.dart';
import 'package:my_counter_app/ui/features/sync/widgets/event_log_screen.dart';
import 'package:my_counter_app/ui/features/todo/widgets/todo_screen.dart';
import 'package:my_counter_app/ui/features/trash/widgets/trash_screen.dart';
import 'package:my_counter_app/ui/features/history/widgets/trend_screen.dart';
import 'package:my_counter_app/ui/features/workplaces/widgets/workplace_edit_screen.dart';
import 'package:my_counter_app/ui/features/workplaces/widgets/workplace_list_screen.dart';
import 'package:my_counter_app/ui/features/home/widgets/home_layout_screen.dart';
import 'package:my_counter_app/ui/features/home/widgets/home_sections.dart';
import 'package:my_counter_app/ui/features/home/widgets/spending_simulation_screen.dart';

import '../support/rich_fixture.dart';
import '../support/test_app.dart';

const capture = String.fromEnvironment('CAPTURE');
final now = DateTime(2026, 11, 20, 10);

Future<void> loadFonts() async {
  Future<ByteData> file(String path) async => ByteData.sublistView(await File(path).readAsBytes());
  final noto = FontLoader('NotoSansJP')
    ..addFont(file('assets/fonts/NotoSansJP-Regular.ttf'))
    ..addFont(file('assets/fonts/NotoSansJP-Bold.ttf'));
  await noto.load();
  final sdk = Platform.environment['FLUTTER_ROOT'] ?? '/opt/flutter-sdk/flutter';
  final icons = FontLoader('MaterialIcons')
    ..addFont(file('$sdk/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf'));
  await icons.load();
}

// lib/main.dart の MyApp と同じテーマ
ThemeData appTheme() {
  final scheme = ColorScheme.fromSeed(seedColor: Colors.pink);
  return ThemeData(
    colorScheme: scheme,
    useMaterial3: true,
    fontFamily: 'NotoSansJP',
    scaffoldBackgroundColor: Colors.transparent,
    appBarTheme: const AppBarTheme(
      backgroundColor: Colors.transparent,
      foregroundColor: Color(0xFFAD1457),
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: true,
    ),
    cardTheme: CardThemeData(
      elevation: 0,
      color: Colors.white.withValues(alpha: 0.85),
      surfaceTintColor: Colors.transparent,
      shadowColor: Colors.pink.withValues(alpha: 0.15),
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
    ),
    listTileTheme: const ListTileThemeData(iconColor: Colors.pink),
    floatingActionButtonTheme: const FloatingActionButtonThemeData(
      backgroundColor: Colors.pink,
      foregroundColor: Colors.white,
    ),
    chipTheme: ChipThemeData(
      selectedColor: Colors.pink[100],
      backgroundColor: Colors.pink[50],
      labelStyle: TextStyle(fontSize: 13, fontFamily: 'NotoSansJP', color: scheme.onSurface),
    ),
    snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating),
  );
}

Widget host(HouseholdHarness app, Widget screen, {double textScale = 1.0}) =>
    hostApp(app, MaterialApp(
        debugShowCheckedModeBanner: false,
        locale: const Locale('ja'),
        localizationsDelegates: const [
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: const [Locale('ja'), Locale('en')],
        theme: appTheme(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: backgroundThemeByKey(app.backgroundTheme).colors,
                stops: const [0.0, 0.5, 1.0],
              ),
            ),
            child: child,
          ),
        ),
        home: screen,
      ),
    );

// 架空の家計データ（回帰テストと同じもの＋予定・やること）
Future<HouseholdHarness> richData() async {
  final app = await richApp(now);
  app.events['2026-11-22'] = [
    EventData(id: 'e1', title: '歯医者', start: DateTime(2026, 11, 22, 15), end: DateTime(2026, 11, 22, 16)),
  ];
  app.events['2026-11-28'] = [EventData(id: 'e2', title: '友だちと映画', allDay: true)];
  app.todos['2026-11-21'] = [
    TodoData(id: 't1', title: '家賃の振込', deadline: DateTime(2026, 11, 21, 18), hasTime: true),
    TodoData(id: 't2', title: '書類を出す', deadline: DateTime(2026, 11, 21), completed: true),
  ];
  return app;
}

// 大量のデータ（明細 2,000 件・シフト 400 件）
Future<HouseholdHarness> bigData() async {
  final app = await richData();
  final cards = ['三井OLIVE', '楽天カード', '三菱カード', 'Amazonマスター'];
  for (var i = 0; i < 2000; i++) {
    final d = DateTime(now.year, now.month - (i % 24), 1 + (i % 27), 12);
    app.payments.add(usage(cards[i % 4], 300 + (i * 37) % 9000, d, id: 'bulk$i', note: '店舗$i'));
  }
  final w = app.workplaces.first;
  for (var i = 0; i < 400; i++) {
    final d = DateTime(now.year, now.month - (i % 12), 1 + (i % 27), 10);
    addShift(app, shiftAt(w, d, d.add(const Duration(hours: 5))));
  }
  return app;
}

Future<HouseholdHarness> emptyData() => fixedApp(now);

// マイナス残高・大きな金額
Future<HouseholdHarness> negativeData() async {
  final app = await richData();
  app.currentBalance = -1234567;
  app.payments.add(usage('三井OLIVE', 9876543, DateTime(2026, 10, 15, 12), id: 'huge'));
  return app;
}

/// 動作の記録の画面用（2 日分）
Future<HouseholdHarness> _withLog() async {
  final app = await richData();
  LogEntry e(LogKind k, LogResult r, DateTime from, {Duration span = Duration.zero, int times = 1, int count = 0}) =>
      LogEntry(kind: k, result: r, from: from, to: from.add(span), times: times, count: count);
  app.session.eventLog.debugReplace([
    e(LogKind.startup, LogResult.ok, DateTime(2026, 11, 19, 8, 2)),
    e(LogKind.drive, LogResult.ok, DateTime(2026, 11, 19, 8, 2), span: const Duration(hours: 1), times: 28),
    e(LogKind.mail, LogResult.ok, DateTime(2026, 11, 19, 8, 3), count: 3),
    e(LogKind.drive, LogResult.network, DateTime(2026, 11, 19, 9, 10), span: const Duration(minutes: 7), times: 3),
    e(LogKind.startup, LogResult.ok, DateTime(2026, 11, 20, 9, 30)),
    e(LogKind.driveSend, LogResult.ok, DateTime(2026, 11, 20, 9, 41), span: const Duration(minutes: 12), times: 4),
    e(LogKind.mail, LogResult.auth, DateTime(2026, 11, 20, 9, 45)),
  ]);
  return app;
}

typedef Shot = ({String name, Widget Function() screen, Future<HouseholdHarness> Function() data});

final allScreens = <Shot>[
  (name: 'home', screen: () => const HomeScreen(), data: richData),
  (name: 'calendar', screen: () => const CalendarScreen(), data: richData),
  (name: 'todo', screen: () => const TodoScreen(), data: richData),
  (name: 'payment', screen: () => const PaymentScreen(), data: richData),
  (name: 'settings', screen: () => const SettingsScreen(), data: richData),
  (name: 'history', screen: () => const HistoryScreen(), data: richData),
  (name: 'trend', screen: () => const TrendScreen(), data: richData),
  (name: 'budget', screen: () => const BudgetScreen(), data: richData),
  (name: 'balance_history', screen: () => const BalanceHistoryScreen(), data: richData),
  (name: 'workplace_list', screen: () => const WorkplaceListScreen(), data: richData),
  (name: 'workplace_edit', screen: () => const WorkplaceEditScreen(), data: richData),
  (name: 'event_edit', screen: () => EventEditScreen(day: DateTime(2026, 11, 22)), data: richData),
  (name: 'trash', screen: () => const TrashScreen(), data: richData),
  (name: 'card_rates', screen: () => const CardSettingsScreen(), data: richData),
  (name: 'event_log', screen: () => const EventLogScreen(), data: _withLog),
  (name: 'home_layout', screen: () => const HomeLayoutScreen(), data: richData),
  (name: 'spending_simulation', screen: () => const SpendingSimulationScreen(), data: richData),
];

// 主な画面は、幅・文字の大きさ・データの量を変えて撮る
final mainScreens = ['home', 'calendar', 'todo', 'payment', 'settings'];
const sizes = <String, Size>{
  'w320': Size(320, 2400),
  'w390': Size(390, 2400),
  'tablet': Size(820, 1600),
  'pc': Size(1280, 1600),
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final skip = capture.isEmpty ? '撮るときだけ --dart-define=CAPTURE=before などを付ける' : null;

  setUpAll(() async {
    if (capture.isEmpty) return;
    await initializeDateFormatting('ja_JP', null);
    await loadFonts();
  });

  Future<void> shoot(WidgetTester t, String file, Shot s, Size size,
      {double textScale = 1.0, Future<HouseholdHarness> Function()? data, Future<void> Function()? act}) async {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    late HouseholdHarness app;
    await t.runAsync(() async {
      SharedPreferences.setMockInitialValues({});
      app = await (data ?? s.data)();
    });
    await t.pumpWidget(host(app, s.screen(), textScale: textScale));
    await act?.call();
    await t.pump(const Duration(milliseconds: 500));
    await t.pump(const Duration(milliseconds: 500));
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('../../docs/screenshots/$capture/$file.png'));
    // 画面のタイマー（同期の表示など）を止めてから次へ
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 2));
  }

  group('全画面（幅390）', () {
    for (final s in allScreens) {
      testWidgets(s.name, (t) => shoot(t, '${s.name}__w390', s, sizes['w390']!), skip: skip != null);
    }
  });

  group('主な画面（幅・文字の大きさ・データの量）', () {
    for (final name in mainScreens) {
      final s = allScreens.firstWhere((e) => e.name == name);
      for (final e in sizes.entries.where((e) => e.key != 'w390')) {
        testWidgets('$name ${e.key}', (t) => shoot(t, '${name}__${e.key}', s, e.value), skip: skip != null);
      }
      testWidgets('$name 文字1.3倍', (t) => shoot(t, '${name}__w390_text1.3', s, sizes['w390']!, textScale: 1.3),
          skip: skip != null);
      testWidgets('$name 空', (t) => shoot(t, '${name}__w390_empty', s, sizes['w390']!, data: emptyData),
          skip: skip != null);
      testWidgets('$name 大量', (t) => shoot(t, '${name}__w390_big', s, sizes['w390']!, data: bigData),
          skip: skip != null);
    }
    testWidgets('home マイナス残高・大きな金額',
        (t) => shoot(t, 'home__w390_negative', allScreens.first, sizes['w390']!, data: negativeData),
        skip: skip != null);
  });

  group('試算（入力したあと）', () {
    for (final (name, scale) in [('w390', 1.0), ('w320', 1.0), ('w390', 1.3)]) {
      testWidgets('$name $scale', (t) async {
        await shoot(t, 'spending_simulation__${name}_filled${scale == 1 ? '' : '_text$scale'}',
            allScreens.firstWhere((s) => s.name == 'spending_simulation'), sizes[name]!, textScale: scale, act: () async {
          await t.enterText(find.byType(TextField), '60000');
          await t.pump();
          await t.tap(find.text('一括'));
          await t.pumpAndSettle();
          await t.tap(find.text('3回の分割').last);
          await t.pumpAndSettle();
        });
      }, skip: skip != null);
    }
  });

  group('シート', () {
    testWidgets('予想の根拠（今月）', (t) async {
      t.view.physicalSize = sizes['w390']!;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      late HouseholdHarness app;
      await t.runAsync(() async {
        SharedPreferences.setMockInitialValues({});
        app = await richData();
      });
      await t.pumpWidget(host(app, Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: ElevatedButton(onPressed: () => showForecastDetail(context, 0), child: const Text('開く')),
          ),
        ),
      )));
      await t.tap(find.text('開く'));
      await t.pumpAndSettle();
      await expectLater(find.byType(MaterialApp), matchesGoldenFile('../../docs/screenshots/$capture/sheet_forecast_detail__w390.png'));
    }, skip: skip != null);
  });
}
