// 端末ごとの設定（DeviceSettingsStore）とドライブ同期の記録（DriveSyncRecord）のテスト（Phase 5-7a で AppState から移した）。
// 読み方・保存のキー・既定値・失敗の扱いは以前の AppState と同じであることを確かめる。
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/app/device_settings.dart';
import 'package:my_counter_app/app/drive_link.dart';
import 'package:my_counter_app/app/drive_sync_record.dart';
import '../support/household_harness.dart';
import 'package:my_counter_app/domain/household/household_codec.dart' show StoredValues;

import '../support/test_app.dart';

class _Values implements StoredValues {
  _Values(this.m);
  final Map<String, Object> m;
  @override
  String? getString(String key) => m[key] as String?;
  @override
  int? getInt(String key) => m[key] as int?;
  @override
  bool? getBool(String key) => m[key] as bool?;
  @override
  List<String>? getStringList(String key) => m[key] as List<String>?;
}

void main() {
  final now = DateTime(2026, 12, 18, 10);

  group('DeviceSettingsStore', () {
    test('何も保存していない端末は以前の既定値（財布・翌々月を出す・ピンク・カレンダーの既定・不足の通知・自動バックアップ）', () {
      final s = DeviceSettingsStore((_, _) async {})..load(_Values({}));
      expect(s.value, DeviceSettings.initial);
      expect(
          (s.value.showWalletCash, s.value.showMonthAfterNext, s.value.backgroundTheme, s.value.shiftReminder,
              s.value.shortfallAlerts, s.value.autoBackupEnabled, s.value.lastAutoBackupAt),
          (true, true, 'pink', ShiftReminder.calendarDefault, true, true, null));
    });

    test('保存した値を読む。範囲外の通知の番号・空の時刻は既定に戻す', () {
      final s = DeviceSettingsStore((_, _) async {})
        ..load(_Values({
          'saved_shift_reminder': ShiftReminder.both.index,
          'saved_shortfall_alerts': false,
          'saved_auto_backup_enabled': false,
          'saved_show_month_after_next': false,
          'saved_show_wallet_cash': false,
          'saved_background_theme': 'mint',
          'saved_last_backup_at': '2026-12-17T07:30:00.000',
        }));
      expect(s.value, DeviceSettings(
        showWalletCash: false,
        showMonthAfterNext: false,
        backgroundTheme: 'mint',
        shiftReminder: ShiftReminder.both,
        shortfallAlerts: false,
        autoBackupEnabled: false,
        lastAutoBackupAt: DateTime(2026, 12, 17, 7, 30),
      ));
      s.load(_Values({'saved_shift_reminder': 99, 'saved_last_backup_at': ''}));
      expect((s.value.shiftReminder, s.value.lastAutoBackupAt), (ShiftReminder.calendarDefault, null));
      s.load(_Values({'saved_shift_reminder': -1}));
      expect(s.value.shiftReminder, ShiftReminder.calendarDefault);
    });

    test('変えると以前と同じキー・形で保存し、知らせる', () async {
      final put = <String, Object>{};
      var notified = 0;
      final s = DeviceSettingsStore((k, v) async => put[k] = v)..addListener(() => notified++);
      await s.setShowWalletCash(false);
      await s.setShowMonthAfterNext(false);
      await s.setBackgroundTheme('night');
      await s.setShiftReminder(ShiftReminder.eveningBefore);
      await s.setShortfallAlerts(false);
      await s.setAutoBackupEnabled(false);
      await s.recordAutoBackup(DateTime(2026, 12, 18, 6, 5));
      expect(put, {
        'saved_show_wallet_cash': false,
        'saved_show_month_after_next': false,
        'saved_background_theme': 'night',
        'saved_shift_reminder': ShiftReminder.eveningBefore.index,
        'saved_shortfall_alerts': false,
        'saved_auto_backup_enabled': false,
        'saved_last_backup_at': '2026-12-18T06:05:00.000',
      });
      expect(notified, 7);
      expect(s.value.lastAutoBackupAt, DateTime(2026, 12, 18, 6, 5));
    });

    test('保存に失敗しても値は変えたまま知らせ、例外にしない（続きの処理を止めない）', () async {
      var notified = 0;
      final s = DeviceSettingsStore((_, _) async => throw StateError('保存に失敗（テスト）'))..addListener(() => notified++);
      await s.setShowWalletCash(false);
      expect(s.value.showWalletCash, isFalse);
      expect(notified, 1);
    });

    test('HouseholdHarness を通して変えた設定は、作り直した（再起動した）端末でも同じ', () async {
      final a = await fixedApp(now);
      await a.setShowWalletCash(false);
      await a.setBackgroundTheme('lemon');
      await a.setShiftReminder(ShiftReminder.hourBefore);
      await a.setShortfallAlerts(false);
      final b = await reloadApp(now);
      expect((b.showWalletCash, b.backgroundTheme, b.shiftReminder, b.shortfallAlerts),
          (false, 'lemon', ShiftReminder.hourBefore, false));
    });

    test('Riverpod の端末の設定は持ち主の値を写し、変わったら知らせる', () async {
      final app = await fixedApp(now);
      final c = containerFor(app);
      addTearDown(c.dispose);
      final seen = <bool>[];
      c.listen(deviceSettingsProvider.select((s) => s.showWalletCash), (_, v) => seen.add(v));
      await app.deviceSettings.setShowWalletCash(false);
      expect(c.read(deviceSettingsProvider).showWalletCash, isFalse);
      expect(seen, [false]);
      await c.read(deviceSettingsProvider.notifier).setBackgroundTheme('sky');
      expect(app.deviceSettings.value.backgroundTheme, 'sky');
    });
  });

  group('DriveSyncRecord', () {
    test('読む: 何も無ければ OFF・時刻なし。空の時刻は無いものとして読む', () {
      final r = DriveSyncRecord((_, _) async {})..load(_Values({}));
      expect((r.enabled, r.requireGoogleLogin, r.syncedAt, r.knownRemoteAt), (false, false, null, null));
      r.load(_Values({
        'saved_drive_sync_enabled': true,
        'saved_require_google_login': true,
        'saved_drive_synced_at': '2026-12-18T09:00:00.000',
        'saved_drive_remote_at': '',
      }));
      expect((r.enabled, r.requireGoogleLogin, r.syncedAt, r.knownRemoteAt),
          (true, true, DateTime(2026, 12, 18, 9), null));
    });

    test('変えると 4 つのキーを保存する（以前と同じ形）', () async {
      final put = <String, Object>{};
      final r = DriveSyncRecord((k, v) async => put[k] = v);
      await r.setEnabled(true);
      expect(put, {
        'saved_drive_sync_enabled': true,
        'saved_require_google_login': false,
        'saved_drive_synced_at': '',
        'saved_drive_remote_at': '',
      });
      await r.markSynced(localAt: DateTime(2026, 12, 18, 9), remoteAt: DateTime(2026, 12, 18, 9, 1));
      expect(put['saved_drive_synced_at'], '2026-12-18T09:00:00.000');
      expect(put['saved_drive_remote_at'], '2026-12-18T09:01:00.000');
      await r.setRequireGoogleLogin(true);
      expect(put['saved_require_google_login'], isTrue);
    });

    // ⚠️ 同期済みの記録を残せなかったのに「最新」と見せないため、保存の失敗は例外のまま返す
    test('保存に失敗したら例外。値は変えたまま知らせる（画面とこの起動の間の値をそろえる）', () async {
      var notified = 0;
      final r = DriveSyncRecord((_, _) async => throw StateError('保存に失敗（テスト）'))..addListener(() => notified++);
      await expectLater(r.setEnabled(true), throwsStateError);
      expect((r.enabled, notified), (true, 1));
      await expectLater(r.setRequireGoogleLogin(true), throwsStateError);
      expect((r.requireGoogleLogin, notified), (true, 2));
      await expectLater(
          r.markSynced(localAt: DateTime(2026, 12, 18), remoteAt: DateTime(2026, 12, 18)), throwsStateError);
      expect(r.syncedAt, DateTime(2026, 12, 18));
    });

    // 💡 まだ移していない画面（Provider で AppState を見ている）が古い表示のまま残らないように
    test('記録・端末の設定が変わったら HouseholdHarness の見張りにも知らせる（移行中の画面のため）', () async {
      final a = await fixedApp(now);
      var notified = 0;
      a.addListener(() => notified++);
      await a.setDriveSyncEnabled(true);
      expect(notified, greaterThan(0));
      notified = 0;
      await a.markDriveSynced(localAt: DateTime(2026, 12, 18, 9), remoteAt: DateTime(2026, 12, 18, 9));
      expect(notified, greaterThan(0));
      notified = 0;
      await a.setRequireGoogleLogin(true);
      expect(notified, greaterThan(0));
      notified = 0;
      await a.setBackgroundTheme('mint');
      expect(notified, greaterThan(0));
    });

    test('HouseholdHarness を通して変えた記録は、再起動した端末でも同じ。Riverpod の記録も写す', () async {
      final a = await fixedApp(now);
      await a.setDriveSyncEnabled(true);
      await a.markDriveSynced(localAt: DateTime(2026, 12, 18, 9), remoteAt: DateTime(2026, 12, 18, 9, 1));
      final b = await reloadApp(now);
      expect((b.driveSyncEnabled, b.driveSyncedAt, b.driveKnownRemoteAt),
          (true, DateTime(2026, 12, 18, 9), DateTime(2026, 12, 18, 9, 1)));
      final c = containerFor(b);
      addTearDown(c.dispose);
      c.listen(driveSyncSettingsProvider, (_, _) {});
      expect(c.read(driveSyncSettingsProvider),
          DriveSyncSettings(enabled: true, requireGoogleLogin: false, syncedAt: DateTime(2026, 12, 18, 9)));
      await c.read(driveSyncSettingsProvider.notifier).setRequireGoogleLogin(true);
      expect(b.requireGoogleLogin, isTrue);
      expect(c.read(driveSyncSettingsProvider).requireGoogleLogin, isTrue);
    });
  });
}
