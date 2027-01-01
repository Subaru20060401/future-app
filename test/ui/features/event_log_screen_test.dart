// 動作の記録の画面（Phase 7g）: 新しい日・新しいものから出す・コピー・消す・空の状態・狭い画面
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:my_counter_app/app/event_log.dart';
import 'package:my_counter_app/ui/features/sync/widgets/event_log_screen.dart';
import 'package:my_counter_app/ui/features/sync/widgets/sync_widgets.dart';

import '../../support/household_harness.dart';
import '../../support/rich_fixture.dart';
import '../../support/test_app.dart';

void main() {
  late DateTime now;

  Future<HouseholdHarness> pump(WidgetTester t, Widget home, {double scale = 1}) async {
    await initializeDateFormatting('ja');
    final app = (await t.runAsync(() => richApp(DateTime(2026, 11, 19, 10))))!;
    t.view.physicalSize = const Size(320, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(hostApp(
      app,
      MaterialApp(
        builder: (c, child) => MediaQuery(
            data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(scale)), child: child!),
        home: home,
      ),
    ));
    return app;
  }

  // 2 日分の記録（きのうの失敗・きょうの確認）
  void fill(HouseholdHarness app) {
    final log = app.session.eventLog..clear();
    now = DateTime(2026, 11, 18, 21, 5);
    final made = EventLog((_, _) async {}, clock: () => now)
      ..add(LogKind.drive, LogResult.network)
      ..add(LogKind.mail, LogResult.incomplete, count: 2);
    now = DateTime(2026, 11, 19, 9);
    made.add(LogKind.drive, LogResult.ok);
    now = DateTime(2026, 11, 19, 9, 40);
    made.add(LogKind.drive, LogResult.ok);
    log.debugReplace(made.entries);
  }

  testWidgets('日ごとに、新しいものから出す', (t) async {
    final app = await pump(t, const EventLogScreen(), scale: 2);
    fill(app);
    await t.pump();
    double y(String text) => t.getTopLeft(find.text(text)).dy;
    expect(find.text('9:00〜9:40（2回）'), findsOneWidget);
    expect(y('11月19日(木)'), lessThan(y('9:00〜9:40（2回）')));
    await t.scrollUntilVisible(find.text('通信できませんでした'), 200);
    expect(find.text('一部を取得できませんでした（2件）'), findsOneWidget);
    expect(find.text('11月18日(水)'), findsOneWidget);
  });

  testWidgets('コピーする・消す（消すのは確かめてから）', (t) async {
    final app = await pump(t, const EventLogScreen());
    fill(app);
    await t.pump();
    String? copied;
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (c) async {
      if (c.method == 'Clipboard.setData') copied = (c.arguments as Map)['text'] as String;
      return null;
    });
    await t.tap(find.byTooltip('記録をコピー'));
    expect(copied, '2026-11-19 09:00〜09:40（2回） ドライブの確認: うまくいきました\n'
        '2026-11-18 21:05 メールの確認: 一部を取得できませんでした（2件）\n'
        '2026-11-18 21:05 ドライブの確認: 通信できませんでした\n');
    await t.tap(find.byTooltip('記録を消す'));
    await t.pumpAndSettle();
    await t.tap(find.text('キャンセル'));
    await t.pumpAndSettle();
    expect(app.session.eventLog.entries, hasLength(3));
    await t.tap(find.byTooltip('記録を消す'));
    await t.pumpAndSettle();
    await t.tap(find.text('消す'));
    await t.pumpAndSettle();
    expect(app.session.eventLog.entries, isEmpty);
    expect(find.text('まだ記録がありません'), findsOneWidget);
    expect(t.widget<IconButton>(find.widgetWithIcon(IconButton, Icons.delete_outline)).onPressed, isNull);
  });

  testWidgets('同期の状態のシートから開ける', (t) async {
    await pump(t, Scaffold(body: Builder(builder: (c) => TextButton(onPressed: () => showSyncDetails(c), child: const Text('開く')))));
    await t.tap(find.text('開く'));
    await t.pumpAndSettle();
    await t.tap(find.text('これまでの記録を見る'));
    await t.pumpAndSettle();
    expect(find.byType(EventLogScreen), findsOneWidget);
    expect(find.text('同期の状態'), findsNothing, reason: 'シートは閉じる');
  });
}
