// バックアップの案内（Phase 7h）: ドライブと同期していない・入力が貯まっている人にだけ出す。閉じる・書き出すと 30 日出さない。
// データは架空（rich_fixture）
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/app/device_settings.dart';
import 'package:my_counter_app/domain/household/backup_hint.dart';
import 'package:my_counter_app/domain/household/household_state.dart';
import 'package:my_counter_app/domain/models/models.dart';
import 'package:my_counter_app/ui/features/backup/view_models/backup_view_model.dart';
import 'package:my_counter_app/ui/features/backup/widgets/backup_sheets.dart';
import 'package:my_counter_app/ui/features/home/view_models/backup_hint_view_model.dart';
import 'package:my_counter_app/ui/features/home/widgets/backup_hint_card.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/household_harness.dart';
import '../../support/rich_fixture.dart';
import '../../support/test_app.dart';

final _today = DateTime(2026, 11, 19, 10);

ShiftData _shift() => shiftAt(Workplace(id: 'w', name: '架空カフェ'), DateTime(2026, 11, 19, 9), DateTime(2026, 11, 19, 12), wage: 1000);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('入力が 10 件貯まるまでは出さない（明細・残高の履歴・シフトを数える）', () {
    final s = HouseholdState();
    expect(worthBackingUp(s.view()), false);
    s.payments.addAll([for (var i = 0; i < 4; i++) usage('架空カード', 100, _today)]);
    s.balanceHistory.addAll([
      for (var i = 0; i < 3; i++) 
        BalanceEntry(id: '$i', kind: BalanceEntryKind.deposit, label: '入金', amount: 1, at: _today, balanceAfter: 1),
    ]);
    s.shifts['2026-11-19'] = [_shift(), _shift()];
    expect(worthBackingUp(s.view()), false);
    s.shifts['2026-11-20'] = [_shift()];
    expect(worthBackingUp(s.view()), true);
  });

  group('出すか', () {
    late HouseholdHarness app;
    setUp(() async => app = await richApp(_today));
    bool shown() {
      final c = containerFor(app);
      final sub = c.listen(backupHintProvider, (_, _) {});
      addTearDown(sub.close);
      return sub.read();
    }

    test('同期していなければ出す。同期していれば出さない。止めたら、また出す', () async {
      expect(shown(), true);
      await app.driveSyncRecord.setEnabled(true);
      expect(shown(), false);
      await app.driveSyncRecord.setEnabled(false);
      expect(shown(), true);
    });

    test('「あとで」で 30 日出さない（端末に残る）。バックアップには入れない', () async {
      final c = containerFor(app);
      final sub = c.listen(backupHintProvider, (_, _) {});
      addTearDown(sub.close);
      await c.read(backupHintActionsProvider).later();
      await c.pump();
      expect(sub.read(), false);
      expect(app.deviceSettings.value.backupHintHiddenUntil, DateTime(2026, 12, 19));
      final stored = (await SharedPreferences.getInstance()).getString(DeviceSettingsStore.kBackupHintHiddenUntil);
      expect(stored, '2026-12-19T00:00:00.000');
      expect(app.exportJson(), isNot(contains('ackupHint')));
      app.deviceSettings.debugReplace(app.deviceSettings.value.copyWith(backupHintHiddenUntil: DateTime(2026, 11, 20)));
      expect(shown(), false);
      app.deviceSettings.debugReplace(app.deviceSettings.value.copyWith(backupHintHiddenUntil: DateTime(2026, 11, 19)));
      expect(shown(), true, reason: '期限が来たら、また出す');
    });

    test('ファイルに書き出せたら、30 日出さない', () async {
      final c = containerFor(app);
      c.read(backupActionsProvider).backedUp();
      await pumpEventQueue();
      expect(shown(), false);
    });
  });

  testWidgets('案内から、あとで・ファイルに書き出す。書き出せなければ、案内は消さない', (t) async {
    final app = (await t.runAsync(() => richApp(_today)))!;
    t.view.physicalSize = const Size(320, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    // 端末アプリの書き出しは、一時フォルダが取れなければ失敗する
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'), (_) async => throw PlatformException(code: 'x'));
    await t.pumpWidget(hostApp(
      app,
      MaterialApp(
        builder: (c, child) => MediaQuery(
            data: MediaQuery.of(c).copyWith(textScaler: const TextScaler.linear(2)), child: child!),
        home: const Scaffold(body: SingleChildScrollView(child: BackupHintCard())),
      ),
    ));
    expect(find.text('Google ドライブと同期する'), findsOneWidget);
    await t.tap(find.text('ファイルに書き出す'));
    await t.pumpAndSettle();
    expect(find.textContaining('書き出し失敗'), findsOneWidget);
    expect(find.text('データの控えを残しませんか？'), findsOneWidget);
    await t.tap(find.text('あとで'));
    await t.pumpAndSettle();
    expect(find.text('データの控えを残しませんか？'), findsNothing);
  });

  testWidgets('書き出しを取り消したら、控えができたことにしない', (t) async {
    final app = (await t.runAsync(() => richApp(_today)))!;
    late BuildContext context;
    await t.pumpWidget(hostApp(app, MaterialApp(home: Scaffold(body: Builder(builder: (c) {
      context = c;
      return const SizedBox();
    })))));
    final messenger = t.binding.defaultBinaryMessenger;
    // ⚠️ '/tmp' と決め打ちにしない（Windows には無いので書き出しが失敗し、確かめたいことの前で終わる）
    final dir = Directory.systemTemp.createTempSync('pocket_maid_export');
    addTearDown(() => dir.deleteSync(recursive: true));
    messenger.setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/path_provider'), (_) async => dir.path);
    var answer = 'dev.fluttercommunity.plus/share/dismissed';
    messenger.setMockMethodCallHandler(const MethodChannel('dev.fluttercommunity.plus/share'),
        (_) async => answer == 'done' ? 'com.example.save' : '');
    await t.runAsync(() => exportBackupFile(context));
    expect(app.deviceSettings.value.backupHintHiddenUntil, isNull);
    answer = 'done';
    await t.runAsync(() => exportBackupFile(context));
    expect(app.deviceSettings.value.backupHintHiddenUntil, DateTime(2026, 12, 19));
  });
}
