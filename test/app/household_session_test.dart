// 家計の部品をまとめる側（HouseholdSession。Phase 5-7b で AppState から移した）のテスト。
// 💡 読込・取り込み・鍵・保存の手順の中身は以前から多くのテスト（import_lock_test・storage_recovery_test・startup_writes_test など）が
//   AppState を通して確かめている（AppState は同じ名前でここを呼ぶ）。ここでは新しく分けたところを確かめる:
//   ・自動バックアップ（以前は path_provider を直接呼んでいてテストが無かった。書く場所を外から渡せるようにした）
//   ・Riverpod の Provider と AppState が同じ部品を共有する（別々に作ると保存の列・鍵・「走っている」の記録が分かれる）
//   ・外への処理を伴う端末の設定（Riverpod から変えても、カレンダーの書き直しが走る）
//   ・書き出し・取り込みの窓口（DataTransfer）がまとめる側を通る
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/app/auto_backup.dart';
import 'package:my_counter_app/app/data_transfer.dart';
import 'package:my_counter_app/app/device_settings.dart';
import 'package:my_counter_app/app/drive_link.dart';
import 'package:my_counter_app/app/household_session.dart';
import 'package:my_counter_app/app/providers.dart';
import 'package:my_counter_app/domain/household/backup_format.dart' show kBackupVersion;
import '../support/fake_calendar.dart';
import '../support/household_harness.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/test_app.dart';

/// カレンダーの偽物（書いた・消した予定を記録する）
class _Calendar implements CalendarSyncHook {
  final upserts = <String>[];
  final deleted = <String>[];
  final shiftSyncs = <ShiftData>[];
  int _n = 0;

  @override
  String? get lastError => null;
  @override
  Future<String?> upsertSpecialEvent({
    required String existingCalId,
    required String title,
    required DateTime date,
    required String description,
    bool remind = false,
    List<int>? reminderMinutes,
  }) async {
    upserts.add(title);
    return existingCalId.isNotEmpty ? existingCalId : 'ev${_n++}';
  }

  @override
  Future<bool> deleteEvent(String calendarEventId) async {
    deleted.add(calendarEventId);
    return true;
  }
  @override
  Future<bool> enableAndSyncAll() async => true;
  @override
  void upsertShift(DateTime date, ShiftData shift) {}
  @override
  Future<void> syncShiftNow(DateTime date, ShiftData shift) async => shiftSyncs.add(shift);
  @override
  void upsertEvent(EventData event) {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final now = DateTime(2026, 12, 18, 10, 30);
  late Directory tmp;
  late Directory backups;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('pocket_maid_backup_test');
    backups = Directory('${tmp.path}/backups');
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  /// 書く場所をテスト用のフォルダにした、読み終えたまとめる側（[prefs] は端末の保存データ）
  Future<HouseholdSession> session({Map<String, Object>? prefs, bool supported = true, DateTime Function()? clock}) async {
    SharedPreferences.setMockInitialValues(prefs ?? {});
    final s = HouseholdSession(
      clock: clock ?? () => now,
      backupDirectory: () async => backups,
      backupSupported: supported,
    );
    await s.load();
    return s;
  }

  List<String> names() => backups.existsSync()
      ? (backups.listSync().whereType<File>().map((f) => f.uri.pathSegments.last).toList()..sort())
      : [];

  // 💡 ファイルを書き終える（JSON として読める）まで待つ。回数で待つと、混んでいるときに書き終わる前に確かめて落ちた。最長 5 秒
  Future<void> written() async {
    final limit = Stopwatch()..start();
    while (limit.elapsed < const Duration(seconds: 5)) {
      try {
        if (names().isNotEmpty) {
          jsonDecode(File('${backups.path}/${names().first}').readAsStringSync());
          break;
        }
      } on FormatException catch (_) {} // 書いている途中
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    await pumpEventQueue(); // 書いたあとの記録まで
  }

  group('自動バックアップ', () {
    test('書く: フォルダを作り、時刻の名前で全データの JSON を書き、書いた時刻を残す', () async {
      final s = await session();
      s.store.debugMutableState.currentBalance = 85000;
      await s.autoBackup.run();
      expect(names(), ['pocket_maid_20261218_103000.json']);
      final json = jsonDecode(File('${backups.path}/pocket_maid_20261218_103000.json').readAsStringSync()) as Map;
      expect((json['version'], json['currentBalance']), (kBackupVersion, 85000));
      expect(s.deviceSettings.value.lastAutoBackupAt, now);
    });

    test('新しい 7 件を残し、それより古いものを消す（名前の時刻の順）', () async {
      final s = await session();
      backups.createSync(recursive: true);
      for (var d = 1; d <= 8; d++) {
        File('${backups.path}/pocket_maid_202612${d.toString().padLeft(2, '0')}_090000.json').writeAsStringSync('{}');
      }
      File('${backups.path}/memo.txt').writeAsStringSync('json ではないので数えない・消さない');
      await s.autoBackup.run();
      expect(names(), [
        for (var d = 3; d <= 8; d++) 'pocket_maid_202612${d.toString().padLeft(2, '0')}_090000.json',
        'memo.txt',
        'pocket_maid_20261218_103000.json',
      ]..sort());
      expect(AutoBackup.keep, 7);
    });

    test('書かない: OFF・書けない端末（Web）・取り込み中・保存が整っていない間', () async {
      final off = await session(prefs: {'saved_auto_backup_enabled': false});
      await off.autoBackup.run();
      expect(names(), isEmpty);

      final web = await session(supported: false);
      await web.autoBackup.run();
      expect(names(), isEmpty);
      expect(await web.autoBackup.list(), isEmpty);

      final locked = await session();
      final lock = locked.acquireDataLock('取り込み中（テスト）');
      await locked.autoBackup.run();
      expect(names(), isEmpty);
      locked.releaseDataLock(lock);

      // 💡 整っていない＝回復待ち・回復不能（直近の保存の失敗だけなら、端末には整った状態があるので書く）
      final broken = await session();
      broken.store.storageIssue = StorageIssue.recoveryPending;
      await broken.autoBackup.run();
      expect(names(), isEmpty);
      expect(broken.deviceSettings.value.lastAutoBackupAt, isNull);

      // 書けない端末は一覧も出さない（フォルダに何かあっても）
      backups.createSync(recursive: true);
      File('${backups.path}/pocket_maid_20261201_090000.json').writeAsStringSync('{}');
      expect(await web.autoBackup.list(), isEmpty);
    });

    test('1 日 1 回: 今日もう書いていれば書かない。前の日なら書く', () async {
      final today = await session(prefs: {'saved_last_backup_at': DateTime(2026, 12, 18, 6).toIso8601String()});
      today.autoBackup.runIfDue();
      await pumpEventQueue();
      expect(names(), isEmpty);

      final yesterday = await session(prefs: {'saved_last_backup_at': DateTime(2026, 12, 17, 23).toIso8601String()});
      yesterday.autoBackup.runIfDue();
      await written();
      expect(names(), ['pocket_maid_20261218_103000.json']);
    });

    test('保存が成功したら（その日まだなら）書く。初回起動の書き込みでは書かない（空のデータで 1 日を使い切らない）', () async {
      final s = await session();
      expect(names(), isEmpty, reason: '初回起動の既定のカードの書き込みは予約しない');
      s.balanceRepository.updateBalance(120000);
      await s.store.drain();
      await written();
      expect(names(), ['pocket_maid_20261218_103000.json']);
    });

    test('取り込みが保存まで成功したら、鍵を外したあとに書く（鍵を持っている間は見送る）', () async {
      final source = await session(prefs: {'saved_auto_backup_enabled': false});
      source.store.debugMutableState.currentBalance = 42000;
      final text = source.exportJson();
      final s = await session(prefs: {'saved_last_backup_at': DateTime(2026, 12, 17).toIso8601String()});
      await s.importJson(text);
      await written();
      expect(names(), ['pocket_maid_20261218_103000.json']);
      final json = jsonDecode(File('${backups.path}/${names().single}').readAsStringSync()) as Map;
      expect(json['currentBalance'], 42000, reason: '取り込んだ中身で書く');
    });

    test('ON にしたらその場で書く。一覧は新しい順で、そこから復元できる', () async {
      var t = now;
      final s = await session(prefs: {'saved_auto_backup_enabled': false}, clock: () => t);
      s.store.debugMutableState.currentBalance = 1000;
      await s.setAutoBackupEnabled(true);
      await written();
      t = DateTime(2026, 12, 19, 8);
      s.store.debugMutableState.currentBalance = 2000;
      await s.autoBackup.run();
      final files = await s.autoBackup.list();
      expect([for (final f in files) f.uri.pathSegments.last],
          ['pocket_maid_20261219_080000.json', 'pocket_maid_20261218_103000.json']);
      await s.restoreFromBackup(files.last);
      expect(s.store.state.currentBalance, 1000);
    });
  });

  group('部品の共有（Riverpod・HouseholdHarness）', () {
    test('Provider は HouseholdHarness と同じ部品を返す（保存の列・鍵・カレンダーの「走っている」の記録を分けない）', () async {
      final app = await fixedApp(now);
      final c = containerFor(app);
      addTearDown(c.dispose);
      final s = app.session;
      expect(c.read(householdSessionProvider), same(s));
      expect(c.read(householdStoreProvider), same(s.store));
      expect(c.read(shiftRepositoryProvider), same(s.shiftRepository));
      expect(c.read(calendarItemRepositoryProvider), same(s.calendarItemRepository));
      expect(c.read(cardRepositoryProvider), same(s.cardRepository));
      expect(c.read(commitmentRepositoryProvider), same(s.commitmentRepository));
      expect(c.read(balanceRepositoryProvider), same(s.balanceRepository));
      expect(c.read(budgetRepositoryProvider), same(s.budgetRepository));
      expect(c.read(calendarExportProvider), same(s.calendarExport));
      expect(c.read(deviceSettingsStoreProvider), same(s.deviceSettings));
      expect(c.read(driveSyncRecordProvider), same(s.driveSyncRecord));
      expect(c.read(clockProvider)(), now);
      expect(app.store, same(s.store));
      expect(app.deviceSettings, same(s.deviceSettings));
      expect(app.calendarExport, same(s.calendarExport));
    });

    test('読み終えたかは、まとめる側を写す', () async {
      SharedPreferences.setMockInitialValues({});
      final app = HouseholdHarness(clock: () => now, startsLoading: true);
      final c = containerFor(app);
      addTearDown(c.dispose);
      final seen = <bool>[];
      c.listen(householdLoadedProvider, (_, v) => seen.add(v), fireImmediately: true);
      expect(seen, [false]);
      await app.ready;
      expect(app.session.isLoaded, isTrue);
      expect(seen, [false, true]);
    });

    test('まとめる側の変化は HouseholdHarness の見張りにも届く（まだ移していない画面のため）', () async {
      final app = await fixedApp(now);
      var notified = 0;
      app.addListener(() => notified++);
      final lock = app.session.acquireDataLock('テスト');
      expect(notified, 1);
      app.session.releaseDataLock(lock);
      expect(notified, 2);
      app.session.balanceRepository.updateBalance(5000);
      expect(notified, greaterThan(2));
    });

    test('Riverpod からシフトの通知を変えても、まだ始まっていないシフトのカレンダー予定を書き直す', () async {
      final app = await fixedApp(now);
      final cal = _Calendar();
      app.calendarSync = cal;
      app.calendarAutoSync = true;
      final start = now.add(const Duration(days: 2));
      final future = ShiftData(workplace: 'カフェ', hourlyWage: 1100, start: start, end: start.add(const Duration(hours: 4)));
      app.shifts[dateKey(start)] = [future];
      final c = containerFor(app);
      addTearDown(c.dispose);
      await c.read(deviceSettingsProvider.notifier).setShiftReminder(ShiftReminder.hourBefore);
      expect(cal.shiftSyncs, [future]);
      expect(app.shiftReminder, ShiftReminder.hourBefore);
    });

    test('Riverpod から自動バックアップを ON にしても、その場で書く', () async {
      final s = await session(prefs: {'saved_auto_backup_enabled': false});
      final c = ProviderContainer(retry: noAutomaticRetry, overrides: [householdSessionProvider.overrideWithValue(s)]);
      addTearDown(c.dispose);
      await c.read(deviceSettingsProvider.notifier).setAutoBackupEnabled(true);
      await written();
      expect(names(), ['pocket_maid_20261218_103000.json']);
      expect(c.read(deviceSettingsProvider).autoBackupEnabled, isTrue);
    });

    test('Riverpod から残高不足の通知を OFF にしたら、置いた予定を消す', () async {
      final app = await fixedApp(now);
      final cal = _Calendar();
      app.calendarSync = cal;
      app.calendarAutoSync = true;
      app.currentBalance = 0;
      app.cardPaymentDays['三菱カード'] = 10;
      app.payments.add(usage('三菱カード', 60000, DateTime(2026, 12, 1)));
      await app.syncShortfallsToCalendar();
      expect(cal.upserts, hasLength(1));
      final c = containerFor(app);
      addTearDown(c.dispose);
      await c.read(deviceSettingsProvider.notifier).setShortfallAlerts(false);
      expect(cal.deleted, ['ev0']);
    });
  });

  group('書き出し・取り込みの窓口（DataTransfer）', () {
    test('まとめる側を通す: JSON の書き出しと置き換え・シフトの CSV・自動バックアップの一覧と復元', () async {
      final s = await session();
      final c = ProviderContainer(
        retry: noAutomaticRetry,
        overrides: [householdSessionProvider.overrideWithValue(s)],
      );
      addTearDown(c.dispose);
      final t = c.read(dataTransferProvider);
      expect(t, isA<SessionDataTransfer>());

      s.store.debugMutableState.currentBalance = 30000;
      final text = t.exportJson();
      expect(text, s.exportJson());
      s.store.debugMutableState.currentBalance = 1;
      await t.importJson(text);
      expect(s.store.state.currentBalance, 30000);

      final w = Workplace(id: 'wp1', name: 'カフェ');
      s.store.debugMutableState.workplaces.add(w);
      final start = DateTime(2026, 12, 10, 9);
      s.store.debugMutableState.shifts[dateKey(start)] = [shiftAt(w, start, DateTime(2026, 12, 10, 13))];
      final csv = t.exportShiftsCsv();
      expect(csv, contains('カフェ'));
      final kept = t.importShiftsCsv(csv, replace: false);
      expect((kept.imported, kept.skipped), (0, 1), reason: '足すときは同じシフトを飛ばす');
      final replaced = t.importShiftsCsv(csv, replace: true);
      expect((replaced.imported, replaced.skipped), (1, 0), reason: '置き換えるときは全部入れ直す');
      expect(s.store.state.shifts[dateKey(start)], hasLength(1));

      // カレンダーに書いてある予定: 置き換えで無くなったシフトのものは消し、時給が変わったものは書き直す。
      //   新しく入ったシフトは書かない（別の端末が同じカレンダーに書いているかもしれない）
      final calendar = s.calendarExport.hook = FakeCalendar();
      s.store.debugMutableState.calendarAutoSync = true;
      s.store.debugMutableState.shifts
        ..clear()
        ..addAll({
          for (final day in [10, 11, 12])
            '2026-12-$day': [
              shiftAt(w, DateTime(2026, 12, day, 9), DateTime(2026, 12, day, 13)).copyWith(calendarEventId: 'ev$day'),
            ],
        });
      final lines = t.exportShiftsCsv().split('\n');
      t.importShiftsCsv(
          [lines[0], lines[1], lines[2].replaceAll('0,1000,4000', '0,1100,4400'), lines[1].replaceAll('2026-12-10', '2026-12-20')]
              .join('\n'),
          replace: true);
      expect(calendar.calls, ['シフト', '消す: ev12']);
      expect([for (final e in s.store.state.shifts.values) e.single.calendarEventId], ['ev10', 'ev11', null]);
      s.calendarExport.hook = null;
      s.store.debugMutableState.calendarAutoSync = false;

      await s.autoBackup.run();
      final list = await t.listBackups();
      // パスの区切りは OS で違うので、名前と、そのファイルが開けることを見る
      expect(list.single.name, 'pocket_maid_20261218_103000.json');
      expect(File(list.single.path).existsSync(), isTrue);
      s.store.debugMutableState.currentBalance = 7;
      await t.restoreBackup(list.single);
      expect(s.store.state.currentBalance, 30000);
    });
  });
}
