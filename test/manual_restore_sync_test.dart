// 💡 利用者の復元・取り込みと、ドライブからの取り込みの区別（GPT 再レビュー R1）。
//   以前はどちらも「この端末での編集に数えない」としていて、同期のあとにバックアップから復元すると、中身が違うのに
//   「最新」と判定し、別の端末がドライブを変えると復元した内容が黙って上書きされた。
//   ここで確かめること: 復元はこの端末での変更（localNewer・conflict）／ドライブからの取り込みは同期済み／
//   失敗・途中の終了では中身と変更時刻と同期の記録がそろって元に戻る／やり直しで時刻を変えない／復元の前に影響を見せる
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/app/household_session.dart';
import 'package:my_counter_app/app/providers.dart';
import 'package:my_counter_app/data/stores/household_store.dart';
import 'package:my_counter_app/domain/household/backup_format.dart';
import 'package:my_counter_app/domain/household/household_codec.dart';
import 'package:my_counter_app/domain/household/household_state.dart';
import 'package:my_counter_app/drive_sync.dart';
import 'package:my_counter_app/ui/features/backup/view_models/backup_view_model.dart';
import 'package:my_counter_app/ui/features/backup/widgets/backup_sheets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'drive_push_pull_test.dart' show FakeDriveStore;
import 'save_paths_test.dart' show install;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late DateTime t;
  void tick() => t = t.add(const Duration(minutes: 1));
  setUp(() {
    t = DateTime(2026, 12, 20, 10);
    SharedPreferences.setMockInitialValues({});
  });

  Future<HouseholdSession> boot() async {
    SharedPreferences.resetStatic();
    final s = HouseholdSession(clock: () => t);
    await s.load();
    return s;
  }

  /// 残高 9,000 円のバックアップを取り、1,000 円に変えて同期したところまで
  Future<({HouseholdSession s, DriveSync sync, FakeDriveStore drive, String backup})> synced() async {
    final s = await boot();
    s.balanceRepository.updateBalance(9000);
    final backup = s.exportJson();
    tick();
    s.balanceRepository.updateBalance(1000);
    await s.store.drain();
    final drive = FakeDriveStore();
    final sync = DriveSync.withStore(drive);
    tick();
    expect((await sync.pushNow(s)).state, DriveSyncState.upToDate);
    tick();
    return (s: s, sync: sync, drive: drive, backup: backup);
  }

  void otherDeviceWrites(FakeDriveStore drive, int balance) {
    final j = jsonDecode(drive.remote!.json) as Map<String, dynamic>..['currentBalance'] = balance;
    drive.remote = DriveSnapshot(updatedAt: t, device: '別の端末', json: jsonEncode(j));
    tick();
  }

  int balanceOn(FakeDriveStore drive) => (jsonDecode(drive.remote!.json) as Map)['currentBalance'] as int;

  group('復元はこの端末での変更', () {
    test('復元の直後も再起動のあとも「この端末の方が新しい」。上げればドライブも復元した内容になり、もう一度は上げない', () async {
      final x = await synced();
      await x.s.importJson(x.backup);
      expect((await x.sync.check(x.s)).state, DriveSyncState.localNewer);
      final again = await boot();
      expect((await x.sync.check(again)).state, DriveSyncState.localNewer);
      tick();
      expect((await x.sync.pushNow(again)).state, DriveSyncState.upToDate);
      expect(balanceOn(x.drive), 9000);
      expect((await x.sync.check(again)).state, DriveSyncState.upToDate);
      expect((await x.sync.check(await boot())).state, DriveSyncState.upToDate);
    });

    test('復元したあと、別の端末もドライブを変えていたら競合。どちらを残しても、選んだ方の内容になる', () async {
      for (final keepLocal in [true, false]) {
        SharedPreferences.setMockInitialValues({});
        final x = await synced();
        await x.s.importJson(x.backup);
        tick();
        otherDeviceWrites(x.drive, 2000);
        final again = await boot();
        final r = await x.sync.check(again);
        expect(r.state, DriveSyncState.conflict);
        expect(again.store.state.currentBalance, 9000, reason: '判定だけでは何も変えない');
        final done = keepLocal ? await x.sync.pushNow(again) : await x.sync.pullNow(again, snapshot: r.remote);
        expect(done.state, DriveSyncState.upToDate);
        final want = keepLocal ? 9000 : 2000;
        final last = await boot();
        expect((last.store.state.currentBalance, balanceOn(x.drive)), (want, want));
        expect((await x.sync.check(last)).state, DriveSyncState.upToDate);
      }
    });

    test('別の端末が先にドライブを変えていて、気づかずに復元したときも競合', () async {
      final x = await synced();
      otherDeviceWrites(x.drive, 2000);
      await x.s.importJson(x.backup);
      expect((await x.sync.check(await boot())).state, DriveSyncState.conflict);
    });

    test('一度も同期していない端末で復元したときも、ドライブの内容で黙って置き換えない（競合）', () async {
      final x = await synced();
      SharedPreferences.setMockInitialValues({}); // 別の新しい端末
      final fresh = await boot();
      expect((await x.sync.check(fresh)).state, DriveSyncState.remoteNewer, reason: '何もしていない端末は取り込むだけ');
      await fresh.importJson(x.backup);
      expect((await x.sync.check(await boot())).state, DriveSyncState.conflict);
    });

    test('いまと同じ中身の復元は、変更に数えない（同期済みのまま）', () async {
      final x = await synced();
      await x.s.importJson(x.s.exportJson());
      expect((await x.sync.check(await boot())).state, DriveSyncState.upToDate);
    });

    test('自動バックアップのファイルからの復元も同じ', () async {
      final x = await synced();
      final dir = Directory.systemTemp.createTempSync('restore_test');
      addTearDown(() => dir.deleteSync(recursive: true));
      final f = File('${dir.path}/pocket_maid_20261220_100000.json')..writeAsStringSync(x.backup);
      await x.s.restoreFromBackup(f);
      expect((await x.sync.check(await boot())).state, DriveSyncState.localNewer);
    });

    test('読めなかった端末: ファイルからの復元はこの端末での変更、ドライブからの復元は同期済み', () async {
      // 空の家計データのバックアップは、読めなかった端末の（空の）メモリと同じ中身。それでも端末の中身は置き換わるので変更に数える
      final empty = jsonEncode({
        'version': kBackupVersion,
        'exportedAt': '2026-12-20T09:00:00.000',
        ...HouseholdCodec.toExport(HouseholdState().view()),
      });
      for (final (fromDrive, file) in [(true, null), (false, null), (false, empty)]) {
        SharedPreferences.setMockInitialValues({});
        final x = await synced();
        SharedPreferences.resetStatic();
        await (await SharedPreferences.getInstance()).setString('saved_payments', '[');
        SharedPreferences.resetStatic();
        final broken = HouseholdSession(clock: () => t);
        await expectLater(broken.load(), throwsA(anything));
        if (fromDrive) {
          expect((await x.sync.pullNow(broken)).state, DriveSyncState.upToDate);
        } else {
          await broken.importJson(file ?? x.drive.remote!.json);
        }
        expect((await x.sync.check(await boot())).state,
            fromDrive ? DriveSyncState.upToDate : DriveSyncState.localNewer);
      }
    });
  });

  group('ドライブからの取り込みは同期済み（無限に同期しない）', () {
    test('取り込み → 判定は最新 → 上げない。何度くり返しても変わらない', () async {
      final x = await synced();
      for (final b in [2000, 3000, 4000]) {
        otherDeviceWrites(x.drive, b);
        final r = await x.sync.check(x.s);
        expect(r.state, DriveSyncState.remoteNewer);
        expect((await x.sync.pullNow(x.s, snapshot: r.remote, basedOn: r)).state, DriveSyncState.upToDate);
        expect((await x.sync.check(x.s)).state, DriveSyncState.upToDate);
        final again = await boot();
        expect((again.store.state.currentBalance, (await x.sync.check(again)).state), (b, DriveSyncState.upToDate));
        tick();
      }
    });
  });

  group('失敗したら、中身・変更時刻・同期の記録がそろって元に戻る', () {
    Future<void> expectUnchanged(HouseholdSession s, DriveSync sync, DateTime? at, DateTime? syncedAt) async {
      expect((s.store.state.currentBalance, s.store.state.dataUpdatedAt), (1000, at));
      expect(s.driveSyncRecord.syncedAt, syncedAt);
      final again = await boot();
      expect((again.store.state.currentBalance, again.store.state.dataUpdatedAt), (1000, at));
      expect((await sync.check(again)).state, DriveSyncState.upToDate);
    }

    // saved_restore_point: 復旧点を書けない（上書きを始めない）。saved_balance・saved_shifts: 全キーの途中で失敗
    for (final key in ['saved_restore_point', 'saved_pending_write', 'saved_balance', 'saved_shifts', 'saved_data_updated_at']) {
      test('$key を書けない', () async {
        final x = await synced();
        final at = x.s.store.state.dataUpdatedAt, syncedAt = x.s.driveSyncRecord.syncedAt;
        final disk = await install();
        disk.falseOnSet = {'flutter.$key'};
        await expectLater(x.s.importJson(x.backup), throwsA(isA<StorageWriteFailure>()));
        disk.heal();
        await x.s.retryStorage(); // 元に戻す書き込みも失敗していたとき（回復待ち）は、やり直しで整う
        await expectUnchanged(x.s, x.sync, at, syncedAt);
      });
    }

    test('途中で終了し、元に戻す書き込みもできなかった: 次の起動で、時刻も含めて取り込む前に戻る', () async {
      final x = await synced();
      final at = x.s.store.state.dataUpdatedAt;
      final disk = await install();
      disk.crashOnSet = 'flutter.saved_shifts';
      await expectLater(x.s.importJson(x.backup), throwsA(anything));
      disk.heal();
      final again = await boot();
      expect((again.store.state.currentBalance, again.store.state.dataUpdatedAt), (1000, at));
      expect((await x.sync.check(again)).state, DriveSyncState.upToDate);
    });

    test('まだ何も変えていない端末（変更時刻が無い）で失敗したら、変更時刻は無いまま', () async {
      final backup = (await synced()).backup;
      SharedPreferences.setMockInitialValues({});
      final fresh = await boot();
      final disk = await install();
      disk.falseOnSet = {'flutter.saved_shifts'};
      await expectLater(fresh.importJson(backup), throwsA(isA<StorageWriteFailure>()));
      disk.heal();
      await fresh.retryStorage();
      final again = await boot();
      expect((again.store.state.currentBalance, again.store.state.dataUpdatedAt), (0, null));
    });

    test('ドライブからの取り込みが失敗したら、同期済みにもしない（前の記録のまま）', () async {
      final x = await synced();
      final at = x.s.store.state.dataUpdatedAt, syncedAt = x.s.driveSyncRecord.syncedAt;
      otherDeviceWrites(x.drive, 2000);
      final disk = await install();
      disk.falseOnSet = {'flutter.saved_shifts'};
      expect((await x.sync.pullNow(x.s)).state, DriveSyncState.error);
      disk.heal();
      await x.s.retryStorage();
      expect((x.s.store.state.currentBalance, x.s.store.state.dataUpdatedAt), (1000, at));
      expect(x.s.driveSyncRecord.syncedAt, syncedAt);
      expect((await x.sync.check(await boot())).state, DriveSyncState.remoteNewer);
    });
  });

  test('復元のあとの保存をやり直しても、復元した変更の時刻のまま（この端末の方が新しい）', () async {
    final x = await synced();
    await x.s.importJson(x.backup);
    final at = x.s.store.state.dataUpdatedAt;
    tick();
    expect(await x.s.retryStorage(), isTrue);
    final again = await boot();
    expect(again.store.state.dataUpdatedAt, at);
    expect((await x.sync.check(again)).state, DriveSyncState.localNewer);
  });

  group('復元の前に、ドライブとほかの端末への影響を見せる', () {
    test('同期がオンなら、ドライブの内容も置き換わること・競合のときは選ぶことを書く。オフなら変わらないと書く', () {
      final on = replaceImpactOf(driveSyncOn: true), off = replaceImpactOf(driveSyncOn: false);
      expect(on, allOf(contains('この端末のいまのデータは、すべて'), contains('ドライブの内容'), contains('自動で'), contains('どちらを残すか')));
      expect(off, allOf(contains('この端末のいまのデータは、すべて'), contains('同期はオフ'), contains('変わりません')));
    });

    testWidgets('貼り付けの取り込みの画面に、いまの設定での影響が出る', (tester) async {
      late HouseholdSession s;
      await tester.runAsync(() async => s = await boot());
      await tester.pumpWidget(ProviderScope(
        overrides: [householdSessionProvider.overrideWithValue(s)],
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (c) => TextButton(onPressed: () => showPasteImportDialog(c), child: const Text('開く')),
            ),
          ),
        ),
      ));
      for (final on in [false, true]) {
        s.driveSyncRecord.debugSet(enabled: on);
        await tester.tap(find.text('開く'));
        await tester.pumpAndSettle();
        expect(find.text(replaceImpactOf(driveSyncOn: on)), findsOneWidget);
        await tester.tap(find.text('キャンセル'));
        await tester.pumpAndSettle();
      }
    });
  });
}
