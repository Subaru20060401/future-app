// 設定の画面の ViewModel（settings_view_model）・窓口（drive_link・gmail_link）と画面のテスト（Phase 5-6c）。
// ネットワークには出ない（Gmail・ドライブ・端末の通知・Gemini は偽物）。データは架空。
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override, ProviderListenable;
import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/app/sync/sync_providers.dart';
import 'package:my_counter_app/app/device_notifications.dart';
import 'package:my_counter_app/app/drive_link.dart';
import 'package:my_counter_app/app/providers.dart';
import '../../support/fake_sync_status.dart';
import '../../support/household_harness.dart';
import 'package:my_counter_app/app/sync/drive_sync.dart';
import 'package:my_counter_app/ui/features/settings/view_models/settings_view_model.dart';
import 'package:my_counter_app/ui/features/settings/widgets/settings_screen.dart';
import 'package:my_counter_app/widgets/drive_sync_dialog.dart';

import '../../support/failing_prefs.dart';
import '../../support/fake_drive.dart';
import '../../support/fake_gmail_link.dart';
import '../../support/fake_shift_image_reader.dart';
import '../../support/test_app.dart';

/// 偽物のドライブの窓口（DriveSync.withStore に渡す）。読む・書くを Google の認証の拒否で失敗させられる
class _FakeDrive implements DriveLink {
  DriveActionOutcome replace = (ok: true, message: 'ドライブの内容にしました');
  DriveActionOutcome overwrite = (ok: true, message: 'ドライブへ保存しました');
  final calls = <String>[];

  @override
  Future<String> diagnose() async {
    calls.add('diagnose');
    return '診断の結果';
  }

  @override
  Future<DriveActionOutcome> replaceWithDrive() async {
    calls.add('replace');
    return replace;
  }

  @override
  Future<DriveActionOutcome> overwriteDrive() async {
    calls.add('overwrite');
    return overwrite;
  }
}

class _FakeNotifications implements DeviceNotifications {
  bool granted = true;
  final calls = <String>[];

  @override
  Future<bool> requestPermission() async {
    calls.add('permission');
    return granted;
  }

  @override
  Future<void> notifyShortage(int balance) async => calls.add('shortage:$balance');
}

class _Calendar implements CalendarSyncHook {
  _Calendar({this.ok = true, this.error});
  final bool ok;
  final String? error;
  int enables = 0;

  @override
  String? get lastError => error;
  @override
  Future<bool> enableAndSyncAll() async {
    enables++;
    return ok;
  }

  @override
  void upsertEvent(EventData event) {}
  @override
  Future<bool> deleteEvent(String calendarEventId) async => true;
  @override
  void upsertShift(DateTime date, ShiftData shift) {}
  @override
  Future<void> syncShiftNow(DateTime date, ShiftData shift) async {}
  @override
  Future<String?> upsertSpecialEvent({
    required String existingCalId,
    required String title,
    required DateTime date,
    required String description,
    bool remind = false,
    List<int>? reminderMinutes,
  }) async =>
      null;
}

void main() {
  final now = DateTime(2026, 12, 18, 10);

  /// 偽物の窓口（Gmail・ドライブ・通知・Gemini）
  late FakeGmailLink gmail;
  late _FakeDrive drive;
  late _FakeNotifications notifications;
  late FakeShiftImageReader reader;
  late FakeDriveStore driveStore; // 競合を選ばせる同期（runDriveSyncFrom）が使うドライブ

  setUp(() {
    gmail = FakeGmailLink()
      ..usable = true
      ..fetchResult = (ok: true, needsPermission: false, message: '3件を取り込みました', shortMessage: '', items: const []);
    drive = _FakeDrive();
    notifications = _FakeNotifications();
    reader = FakeShiftImageReader(hasKey: false);
    driveStore = FakeDriveStore();
  });

  List<Override> fakes() => [
        gmailLinkProvider.overrideWithValue(gmail),
        driveLinkProvider.overrideWithValue(drive),
        deviceNotificationsProvider.overrideWithValue(notifications),
        shiftImageReaderProvider.overrideWithValue(reader),
        driveSyncProvider.overrideWithValue(DriveSync.withStore(driveStore)),
      ];

  Future<(HouseholdHarness, ProviderContainer)> setup({void Function(HouseholdHarness a)? seed}) async {
    final app = await fixedApp(now);
    seed?.call(app);
    final c = ProviderContainer(retry: noAutomaticRetry, overrides: [householdSessionProvider.overrideWithValue(app.session), ...fakes()]);
    addTearDown(c.dispose);
    return (app, c);
  }

  /// autoDispose の Provider を読む（読み終えても捨てられないように聞いておく）
  T watch<T>(ProviderContainer c, ProviderListenable<T> p) {
    c.listen<T>(p, (_, _) {});
    return c.read(p);
  }

  group('状態', () {
    test('端末の設定・ドライブ同期の記録・カレンダーの連携を写す。変えると描き直す', () async {
      final (app, c) = await setup();
      var s = watch(c, settingsProvider);
      expect(
          (s.showWalletCash, s.showMonthAfterNext, s.backgroundTheme, s.shiftReminder, s.shortfallAlerts),
          (true, true, 'pink', ShiftReminder.calendarDefault, true));
      expect((s.driveSyncEnabled, s.requireGoogleLogin, s.calendarAutoSync, s.autoBackupEnabled),
          (false, false, false, true));

      final a = c.read(settingsActionsProvider);
      await a.setShowWalletCash(false);
      await a.setShowMonthAfterNext(false);
      await a.setBackgroundTheme('mint');
      await a.setShiftReminder(ShiftReminder.hourBefore);
      await a.setShortfallAlerts(false);
      await a.setAutoBackupEnabled(false);
      expect(await a.setDriveSyncEnabled(true), isNull);
      expect(await a.setRequireGoogleLogin(true), isNull);
      s = c.read(settingsProvider);
      expect(
          (s.showWalletCash, s.showMonthAfterNext, s.backgroundTheme, s.shiftReminder, s.shortfallAlerts),
          (false, false, 'mint', ShiftReminder.hourBefore, false));
      expect((s.driveSyncEnabled, s.requireGoogleLogin, s.autoBackupEnabled), (true, true, false));
      // 端末の設定として AppState（保存の窓口）に渡っている
      expect((app.showWalletCash, app.backgroundTheme, app.shiftReminder, app.driveSyncEnabled),
          (false, 'mint', ShiftReminder.hourBefore, true));

      // 家計の設定（カレンダーへの自動連携）はリビジョンで読み直す
      expect(await a.setCalendarAutoSync(false), isNull);
      expect(c.read(settingsProvider).calendarAutoSync, isFalse);
    });

    test('ドライブ同期・自動バックアップの行の説明', () {
      SettingsState of({bool enabled = false, DateTime? syncedAt, DateTime? backupAt}) => SettingsState(
            requireGoogleLogin: false,
            driveSyncEnabled: enabled,
            driveSyncedAt: syncedAt,
            calendarAutoSync: false,
            shiftReminder: ShiftReminder.calendarDefault,
            shortfallAlerts: true,
            showMonthAfterNext: true,
            showWalletCash: true,
            backgroundTheme: 'pink',
            autoBackupEnabled: true,
            lastAutoBackupAt: backupAt,
          );
      expect(of().driveSyncLabel, 'iPhone・iPad・Macで同じデータを使う');
      expect(of(enabled: true).driveSyncLabel, '最終同期: まだ');
      expect(of(enabled: true, syncedAt: DateTime(2026, 12, 3, 9, 5)).driveSyncLabel, '最終同期: 12/3 09:05');
      expect(of().autoBackupLabel, '1日1回、アプリ内に自動保存');
      expect(of(backupAt: DateTime(2026, 12, 18, 7, 30)).autoBackupLabel, '最終: 12/18 07:30');
    });

    test('シフトの通知の言葉は選択肢ごとに違う', () {
      final labels = ShiftReminder.values.map(shiftReminderLabel).toList();
      expect(labels, ['カレンダーの既定のまま', '通知しない', '開始の1時間前', '前日の21時', '前日の21時と、開始の1時間前']);
    });

    test('Gemini の行: キーが無ければ設定を促し、あればモデルを出す', () async {
      final (_, c) = await setup();
      c.listen(geminiSummaryProvider, (_, _) {});
      expect(await c.read(geminiSummaryProvider.future), 'APIキーとモデルの設定');
      reader
        ..hasKey = true
        ..model = 'gemini-test-model';
      c.invalidate(geminiSummaryProvider);
      expect(await c.read(geminiSummaryProvider.future), 'APIキー設定済み・モデル: gemini-test-model');
    });
  });

  group('ドライブ同期の記録', () {
    // ⚠️ 以前は保存の失敗が例外のまま画面に届かず、ON にした直後の同期も黙って走らなかった。
    //   画面も OFF のままなのに、この起動の間は ON として動いていた
    test('端末に保存できなければ理由を返す。画面の値はこの起動の間の値（ON）にそろえる', () async {
      final (app, c) = await setup();
      watch(c, settingsProvider);
      final store = await useFailingStore();
      store.failAfter = store.writes;
      final error = await c.read(settingsActionsProvider).setDriveSyncEnabled(true);
      expect(error, SettingsActions.saveFailedMessage);
      expect(app.driveSyncEnabled, isTrue);
      expect(c.read(settingsProvider).driveSyncEnabled, isTrue);
      expect(await c.read(settingsActionsProvider).setRequireGoogleLogin(true), SettingsActions.saveFailedMessage);
      expect(c.read(settingsProvider).requireGoogleLogin, isTrue);
    });
  });

  group('ドライブの明示の操作（SessionDriveLink）', () {
    Future<DriveSnapshot> remoteWith(int balance) async {
      final other = await fixedApp(now);
      other.currentBalance = balance;
      return DriveSnapshot(updatedAt: DateTime(2026, 12, 18, 9, 30), device: '別の端末', json: other.exportJson());
    }

    Future<HouseholdHarness> local() async {
      final a = await fixedApp(now);
      a.currentBalance = 1000;
      await a.saveData();
      return a;
    }

    test('置き換え: できたときだけ「ドライブの内容にしました」', () async {
      final remote = await remoteWith(9999);
      final a = await local();
      final r = await SessionDriveLink(a.session, DriveSync.withStore(FakeDriveStore()..remote = remote)).replaceWithDrive();
      expect(r, (ok: true, message: 'ドライブの内容にしました'));
      expect(a.currentBalance, 9999);
    });

    // ⚠️ 以前は「失敗（error）以外」をできたとしていたので、ドライブにまだ何も無いときも
    //   「ドライブの内容にしました」と出て、何も変わっていなかった
    test('置き換え: ドライブにまだ無ければ、そう知らせて何も変えない', () async {
      final a = await local();
      final r = await SessionDriveLink(a.session, DriveSync.withStore(FakeDriveStore())).replaceWithDrive();
      expect(r, (ok: false, message: 'ドライブにまだバックアップがありません'));
      expect(a.currentBalance, 1000);
    });

    test('置き換え: 連携が切れていたら、連携の更新を案内する', () async {
      final a = await local();
      final r = await SessionDriveLink(a.session, DriveSync.withStore(FakeDriveStore()..rejectReads = true)).replaceWithDrive();
      expect(r.ok, isFalse);
      expect(r.message, const DriveSyncResult(DriveSyncState.notSignedIn).message);
      expect(a.currentBalance, 1000);
    });

    test('上書き: できたときだけ「ドライブへ保存しました」。連携が切れていたら上がっていないと知らせる', () async {
      final a = await local();
      final ok = FakeDriveStore();
      expect(await SessionDriveLink(a.session, DriveSync.withStore(ok)).overwriteDrive(), (ok: true, message: 'ドライブへ保存しました'));
      expect(ok.writes, 1);

      final rejected = FakeDriveStore()..rejectWrites = true;
      final r = await SessionDriveLink(a.session, DriveSync.withStore(rejected)).overwriteDrive();
      expect(r.ok, isFalse);
      expect(r.message, const DriveSyncResult(DriveSyncState.notSignedIn).message);
      expect(rejected.remote, isNull);
    });
  });

  group('競合を選ばせる同期（runDriveSync）', () {
    Future<bool?> run(WidgetTester tester, HouseholdHarness a, FakeDriveStore store) async {
      bool? result;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async => result = await runDriveSync(context, a.session, sync: DriveSync.withStore(store)),
              child: const Text('同期'),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('同期'));
      await tester.pumpAndSettle();
      return result;
    }

    Future<HouseholdHarness> local() async {
      final a = await fixedApp(now);
      a.currentBalance = 1000;
      await a.saveData();
      return a;
    }

    // ⚠️ 以前は保存の途中で連携が切れても「ドライブへ保存しました」と出て、同期できたこと（true）にしていた
    testWidgets('ドライブにまだ無く、上げるときに連携が切れていたら、上がっていないと知らせる', (tester) async {
      late HouseholdHarness a;
      await tester.runAsync(() async => a = await local());
      final store = FakeDriveStore()..rejectWrites = true;
      final result = await run(tester, a, store);
      expect(result, isFalse);
      expect(find.text(const DriveSyncResult(DriveSyncState.notSignedIn).message), findsOneWidget);
      expect(find.text('ドライブへ保存しました'), findsNothing);
    });

    testWidgets('両方変わっていて「この端末を残す」を選び、上げるときに連携が切れていたら、そう知らせる', (tester) async {
      late HouseholdHarness a;
      late DriveSnapshot remote;
      await tester.runAsync(() async {
        final other = await fixedApp(now);
        other.currentBalance = 9999;
        remote = DriveSnapshot(updatedAt: DateTime(2026, 12, 18, 9, 30), device: '別の端末', json: other.exportJson());
        a = await local();
      });
      final store = FakeDriveStore()
        ..remote = remote
        ..rejectWrites = true;
      bool? result;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async => result = await runDriveSync(context, a.session, sync: DriveSync.withStore(store)),
              child: const Text('同期'),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('同期'));
      await tester.pumpAndSettle();
      expect(find.text('どちらの内容を残しますか？'), findsOneWidget);
      await tester.tap(find.text('この端末を残す'));
      await tester.pumpAndSettle();
      expect(result, isFalse);
      expect(find.text(const DriveSyncResult(DriveSyncState.notSignedIn).message), findsOneWidget);
      expect(find.text('この端末の内容で上書きしました'), findsNothing);
    });

    testWidgets('両方変わっていて「ドライブを残す」を選んだら、ドライブの内容にする', (tester) async {
      late HouseholdHarness a;
      late DriveSnapshot remote;
      await tester.runAsync(() async {
        final other = await fixedApp(now);
        other.currentBalance = 9999;
        remote = DriveSnapshot(updatedAt: DateTime(2026, 12, 18, 9, 30), device: '別の端末', json: other.exportJson());
        a = await local();
      });
      bool? result;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async =>
                  result = await runDriveSync(context, a.session, sync: DriveSync.withStore(FakeDriveStore()..remote = remote)),
              child: const Text('同期'),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('同期'));
      await tester.pumpAndSettle();
      // 何が違うかを見て選べる
      expect(find.text('口座の残高'), findsOneWidget);
      expect(find.text('この端末 ¥1,000 ／ ドライブ ¥9,999'), findsOneWidget);
      await tester.tap(find.text('ドライブを残す'));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pumpAndSettle();
      expect(result, isTrue);
      expect(a.currentBalance, 9999);
      expect(find.text('ドライブの内容で置き換えました'), findsOneWidget);
    });
  });

  group('Gmail・Google 連携', () {
    test('今すぐ取得は先月からの差分、全期間は過去 2 年分。どちらも結果の言葉を返す', () async {
      final (_, c) = await setup();
      final a = c.read(settingsActionsProvider);
      expect(await a.fetchMails(), '3件を取り込みました');
      expect(await a.fetchMails(full: true), '3件を取り込みました');
      expect(gmail.calls, ['fetchRecent', 'fetchAll']);
    });

    test('連携: 使えればそのまま。使えなければ求める。ページ移動の途中は失敗として知らせない', () async {
      final (_, c) = await setup();
      final a = c.read(settingsActionsProvider);
      expect(await a.ensureGoogle(), GoogleConnectResult.connected);
      expect(gmail.calls, isEmpty);

      gmail
        ..usable = false
        ..connectRequestResult = (ok: false, redirecting: false);
      expect(await a.ensureGoogle(), GoogleConnectResult.failed);
      gmail.connectRequestResult = (ok: false, redirecting: true);
      expect(await a.ensureGoogle(), GoogleConnectResult.redirecting);
      gmail.connectRequestResult = (ok: true, redirecting: false);
      expect(await a.ensureGoogle(), GoogleConnectResult.connected);
      expect(gmail.calls, ['requestAccess', 'requestAccess', 'requestAccess']);
    });

    test('アプリ内の Amazon の明細: 新しい順（同じ日は ID の順）に 60 件まで', () async {
      final (_, c) = await setup(seed: (a) {
        a.payments.addAll([
          usage('テストカード', 500, DateTime(2026, 12, 10), note: '別のカード'),
          usage('Amazonマスター', 1200, DateTime(2026, 12, 1), note: '本', id: 'b'),
          usage('Amazonマスター', 800, DateTime(2026, 12, 1), note: '文具', id: 'a'),
          usage('Amazonマスター', 3000, DateTime(2026, 12, 5), note: '靴'),
          for (var i = 0; i < 60; i++) usage('Amazonマスター', 100, DateTime(2026, 10, 1), id: 'old$i'),
        ]);
      });
      final lines = c.read(settingsActionsProvider).amazonInAppReport().trimRight().split('\n');
      expect(lines.take(3), ['全支払い: 64件', 'Amazonマスター: 63件', '────────────']);
      expect(lines.length, 3 + 60);
      expect(lines.sublist(3, 6), [
        '2026-12-05  ¥3,000  靴',
        '2026-12-01  ¥800  文具',
        '2026-12-01  ¥1,200  本',
      ]);
    });
  });

  group('通知・カレンダー', () {
    test('残高不足チェック: 今月末がマイナスなら通知し、そうでなければ見込みを出す（通知しない）', () async {
      // 12/18 に残高 −5,000（入力）。今月の残りに入出金は無い → 今月末 −5,000
      final (_, c) = await setup(seed: (a) {
        a.currentBalance = -5000;
        a.balanceUpdatedAt = DateTime(2026, 12, 18, 9);
        a.balanceEnteredAt = DateTime(2026, 12, 18, 9);
      });
      expect(await c.read(settingsActionsProvider).checkShortage(), '残高不足の通知を送りました ⚠');
      expect(notifications.calls, ['shortage:-5000']);

      // 残高 85,000 → 今月末 85,000
      final (_, c2) = await setup(seed: (a) {
        a.currentBalance = 85000;
        a.balanceUpdatedAt = DateTime(2026, 12, 18, 9);
        a.balanceEnteredAt = DateTime(2026, 12, 18, 9);
      });
      expect(await c2.read(settingsActionsProvider).checkShortage(), '今月末の予想残高は ¥85,000 です 👍');
      expect(notifications.calls, ['shortage:-5000']);
    });

    test('通知の許可の結果を言葉で返す', () async {
      final (_, c) = await setup();
      expect(await c.read(settingsActionsProvider).requestNotificationPermission(), '通知を許可しました 🔔');
      notifications.granted = false;
      expect(await c.read(settingsActionsProvider).requestNotificationPermission(), '通知が許可されませんでした');
    });

    test('カレンダーへの自動連携: できたら知らせる。できなければ OFF に戻して理由を出す。OFF は何も出さない', () async {
      final (app, c) = await setup();
      watch(c, settingsProvider);
      final a = c.read(settingsActionsProvider);

      app.calendarSync = _Calendar();
      expect(await a.setCalendarAutoSync(true), (ok: true, message: 'Googleカレンダーに連携しました'));
      expect(c.read(settingsProvider).calendarAutoSync, isTrue);

      expect(await a.setCalendarAutoSync(false), isNull);
      expect(c.read(settingsProvider).calendarAutoSync, isFalse);

      app.calendarSync = _Calendar(ok: false, error: 'カレンダーを作れませんでした');
      expect(await a.setCalendarAutoSync(true), (ok: false, message: 'カレンダーを作れませんでした'));
      expect(c.read(settingsProvider).calendarAutoSync, isFalse);

      app.calendarSync = _Calendar(ok: false);
      expect(await a.setCalendarAutoSync(true), (ok: false, message: 'カレンダーに連携できませんでした'));
    });

    test('カレンダーへの自動連携: 取り込み中なら変えずに理由を返す（例外を画面に投げない）', () async {
      final (app, c) = await setup();
      watch(c, settingsProvider);
      final lock = app.store.gate.acquire('ドライブから取り込んでいます');
      addTearDown(() => app.store.gate.release(lock));
      final r = await c.read(settingsActionsProvider).setCalendarAutoSync(true);
      expect(r?.ok, isFalse);
      expect(r?.message, contains('ドライブから取り込んでいます'));
      expect(app.calendarAutoSync, isFalse);
    });
  });

  group('画面', () {
    Future<HouseholdHarness> pump(WidgetTester tester, {void Function(HouseholdHarness a)? seed}) async {
      late HouseholdHarness app;
      await tester.runAsync(() async => app = await fixedApp(now));
      seed?.call(app);
      await tester.pumpWidget(hostApp(app, const MaterialApp(home: SettingsScreen()), overrides: fakes()));
      await tester.pumpAndSettle();
      return app;
    }

    /// 一覧の中の行を出す（まだ作られていなければ下へ送り、作られていれば画面の中へ寄せる）
    Future<void> show(WidgetTester tester, String text) async {
      final f = find.text(text);
      if (f.evaluate().isEmpty) {
        await tester.scrollUntilVisible(f, 200, scrollable: find.byType(Scrollable).first);
      }
      await tester.ensureVisible(f);
      await tester.pumpAndSettle();
    }

    Future<void> tapText(WidgetTester tester, String text) async {
      await show(tester, text);
      await tester.tap(find.text(text));
      await tester.pumpAndSettle();
    }

    testWidgets('表示の切り替えは端末の設定に渡る', (tester) async {
      final app = await pump(tester);
      expect(find.text('最終同期: まだ'), findsNothing);
      // 💡 一覧の上から順に押す（下へ送って探すので）
      await tapText(tester, '翌々月の残高の見込みを出す');
      expect(app.showMonthAfterNext, isFalse);
      await tapText(tester, '財布の現金を使う');
      expect(app.showWalletCash, isFalse);
    });

    testWidgets('背景色を選ぶと変わり、説明も変わる', (tester) async {
      final app = await pump(tester);
      await show(tester, '現在: ピンク');
      await tapText(tester, 'アプリの背景色');
      // 今の背景（ピンク）にだけ印を付ける
      expect(find.descendant(of: find.byType(GridView), matching: find.byIcon(Icons.check)), findsOneWidget);
      await tester.tap(find.text('ミント'));
      await tester.pumpAndSettle();
      expect(app.backgroundTheme, 'mint');
      expect(find.text('現在: ミント'), findsOneWidget);
    });

    testWidgets('ドライブの内容で置き換える: キャンセルなら何もしない。実行したら結果の言葉を出す', (tester) async {
      await pump(tester, seed: (a) => a.driveSyncEnabled = true);
      drive.replace = (ok: false, message: 'ドライブにまだバックアップがありません');
      await tapText(tester, '手動の更新と診断');
      await tapText(tester, 'ドライブの内容で置き換える');
      expect(find.text('この端末のデータはすべて消えて、ドライブの内容になります。'), findsOneWidget);
      await tester.tap(find.text('キャンセル'));
      await tester.pumpAndSettle();
      expect(drive.calls, isEmpty);

      await tapText(tester, 'ドライブの内容で置き換える');
      await tester.tap(find.text('実行する'));
      await tester.pumpAndSettle();
      expect(drive.calls, ['replace']);
      expect(find.text('ドライブにまだバックアップがありません'), findsOneWidget);
    });

    testWidgets('この端末の内容で上書きする: 確認してから上書きし、結果の言葉を出す', (tester) async {
      await pump(tester, seed: (a) => a.driveSyncEnabled = true);
      await tapText(tester, '手動の更新と診断');
      await tapText(tester, 'この端末の内容で上書きする');
      await tester.tap(find.text('キャンセル'));
      await tester.pumpAndSettle();
      expect(drive.calls, isEmpty);
      await tapText(tester, 'この端末の内容で上書きする');
      await tester.tap(find.text('実行する'));
      await tester.pumpAndSettle();
      expect(drive.calls, ['overwrite']);
      expect(find.text('ドライブへ保存しました'), findsOneWidget);
    });

    testWidgets('更新と同期の状態: 使っていれば 1 行で出し、押すと詳細と「今すぐ確認」。使っていなければ出さない', (tester) async {
      await pump(tester);
      expect(find.text('更新と同期の状態'), findsNothing);
      final app = await fixedApp(kTestNow);
      app.driveSyncEnabled = true;
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(hostApp(app, const MaterialApp(home: SettingsScreen()), overrides: [
        ...fakes(),
        syncStatusProvider.overrideWith(() => FakeSyncStatus(SyncStatus(
            drive: ChannelStatus(enabled: true, succeededAt: DateTime(2026, 12, 18, 9, 5))))),
      ]));
      await tester.pumpAndSettle();
      expect(find.text('最新（9:05）'), findsOneWidget);
      await tapText(tester, '更新と同期の状態');
      expect(find.text('ドライブ: 9:05 に確認しました'), findsOneWidget);
      expect(find.text('今すぐ確認'), findsOneWidget);
    });

    testWidgets('同期の診断: 診断の結果を出す', (tester) async {
      await pump(tester, seed: (a) => a.driveSyncEnabled = true);
      await tapText(tester, '手動の更新と診断');
      await tapText(tester, '同期の診断');
      expect(find.text('診断の結果'), findsOneWidget);
    });

    testWidgets('連携できなければ、ドライブ同期を ON にしない（理由を出す）', (tester) async {
      final app = await pump(tester);
      gmail
        ..usable = false
        ..connectRequestResult = (ok: false, redirecting: false);
      await tapText(tester, 'Googleドライブと同期');
      expect(find.text('Googleとの連携が必要です。ポップアップがブロックされていないか確認してください。'), findsOneWidget);
      expect(app.driveSyncEnabled, isFalse);
      expect(gmail.calls, ['requestAccess']);
    });

    // ⚠️ 以前は保存の失敗が例外のまま届かず、何も出なかった。保存できなかったら同期も始めない
    testWidgets('ドライブ同期を ON にして端末に保存できなければ、理由を出して同期を始めない', (tester) async {
      final app = await pump(tester);
      late FailingPrefsStore store;
      await tester.runAsync(() async => store = await useFailingStore());
      store.failAfter = store.writes;
      await tapText(tester, 'Googleドライブと同期');
      expect(find.text(SettingsActions.saveFailedMessage), findsOneWidget);
      expect(app.driveSyncEnabled, isTrue); // この起動の間の値（画面も ON）
      expect(driveStore.reads, 0); // 同期（判定）を始めていない
    });

    testWidgets('ドライブ同期を ON にしたら、そのまま 1 回同期する（ドライブに無ければ上げる）', (tester) async {
      final app = await pump(tester);
      await tapText(tester, 'Googleドライブと同期');
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pumpAndSettle();
      expect(app.driveSyncEnabled, isTrue);
      expect((driveStore.reads, driveStore.writes), (0, 1)); // 無ければ中身は読まない（版だけ見る）
      expect(find.text('ドライブへ保存しました'), findsOneWidget);
      expect(find.textContaining('最終同期: '), findsOneWidget);
      expect(find.text('最終同期: まだ'), findsNothing);
    });

    testWidgets('Gemini のシートを閉じたら、キー・モデルの説明を読み直す', (tester) async {
      await pump(tester);
      await show(tester, 'シフト画像の読み取り（Gemini）');
      expect(find.text('APIキーとモデルの設定'), findsOneWidget);
      reader
        ..hasKey = true
        ..model = 'gemini-test-model';
      await tester.runAsync(() async {
        await tester.tap(find.text('シフト画像の読み取り（Gemini）'));
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      await tester.pumpAndSettle();
      expect(find.text('Gemini（シフト画像の読み取り）'), findsOneWidget);
      await tester.tapAt(const Offset(10, 10)); // シートの外を押して閉じる
      await tester.pumpAndSettle();
      // 💡 シートを開く操作は runAsync の中で始めたので、閉じたあとの続き（読み直し）も実時間で進める
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pumpAndSettle();
      expect(find.text('APIキー設定済み・モデル: gemini-test-model'), findsOneWidget);
    });

    testWidgets('カード利用メールを今すぐ取得: 差分を取り込み、結果の言葉を出す', (tester) async {
      await pump(tester);
      await tapText(tester, '手動の更新と診断');
      await tapText(tester, 'カード利用メールを今すぐ取得');
      expect(gmail.calls, ['fetchRecent']);
      expect(find.text('3件を取り込みました'), findsOneWidget);
    });

    testWidgets('カレンダーに連携したらシフトの通知を出し、選ぶと変わる', (tester) async {
      final app = await pump(tester);
      await show(tester, 'Googleカレンダーに自動連携');
      expect(find.text('シフトの通知'), findsNothing);
      expect(find.text('残高不足の通知'), findsNothing);
      await tapText(tester, 'Googleカレンダーに自動連携');
      expect(app.calendarAutoSync, isTrue);
      expect(find.text('Googleカレンダーに連携しました'), findsOneWidget);
      expect(find.text('カレンダーの既定のまま'), findsOneWidget);
      await tapText(tester, 'シフトの通知');
      await tester.tap(find.text('開始の1時間前'));
      await tester.pumpAndSettle();
      expect(app.shiftReminder, ShiftReminder.hourBefore);
      expect(find.text('開始の1時間前'), findsOneWidget);
    });

    testWidgets('残高不足チェック（端末アプリ版）: 見込みを出す', (tester) async {
      await pump(tester, seed: (a) {
        a.currentBalance = 85000;
        a.balanceUpdatedAt = DateTime(2026, 12, 18, 9);
        a.balanceEnteredAt = DateTime(2026, 12, 18, 9);
      });
      await tapText(tester, '残高不足チェック');
      expect(find.text('今月末の予想残高は ¥85,000 です 👍'), findsOneWidget);
      expect(notifications.calls, isEmpty);
    });

    testWidgets('Gemini の行はキーとモデルを出す', (tester) async {
      reader
        ..hasKey = true
        ..model = 'gemini-test-model';
      await pump(tester);
      await tester.scrollUntilVisible(find.text('APIキー設定済み・モデル: gemini-test-model'), 200,
          scrollable: find.byType(Scrollable).first);
      expect(find.text('APIキー設定済み・モデル: gemini-test-model'), findsOneWidget);
    });

    testWidgets('メールの取り込み直し: アプリ内の Amazon の明細を出す', (tester) async {
      await pump(tester, seed: (a) => a.payments.add(usage('Amazonマスター', 1200, DateTime(2026, 12, 1), note: '本')));
      await tapText(tester, 'メールの取り込み直し');
      await tapText(tester, 'アプリ内のAmazon登録状況');
      expect(find.textContaining('2026-12-01  ¥1,200  本'), findsOneWidget);
    });
  });
}
