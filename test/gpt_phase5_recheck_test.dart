// 💡 GPT 第 2 回・再レビュー（対象 1e94db2）の再現テスト 5 件。
//   ⚠️ 添付の test/gpt_phase5_recheck_test.dart は届かなかったので、レビューに書かれた手順からそのまま書き起こした
//     （R1 の再現 1・2、R2 のケース 1・2、R3）。直す前の 1e94db2 で 5 件とも失敗することを確かめてから直した。
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/app/household_session.dart';
import 'package:my_counter_app/drive_sync.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'drive_push_pull_test.dart' show FakeDriveStore;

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

  // R1 の手順 1〜5: 9,000 円のバックアップ → 1,000 円に変えて同期 → 9,000 円を手動で復元 → 再起動
  Future<({DriveSync sync, FakeDriveStore drive, HouseholdSession s})> restoredAfterSync() async {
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
    await s.importJson(backup);
    tick();
    final again = await boot();
    expect(again.store.state.currentBalance, 9000, reason: '前提: 復元できている');
    return (sync: sync, drive: drive, s: again);
  }

  test('R1-1 手動で復元したら、ドライブ（1,000 円）と同じ（最新）とは判定しない', () async {
    final x = await restoredAfterSync();
    expect((await x.sync.check(x.s)).state, isNot(DriveSyncState.upToDate));
  });

  test('R1-2 手動で復元したあと別の端末がドライブを変えても、復元した 9,000 円が黙って上書きされない', () async {
    final x = await restoredAfterSync();
    final other = jsonDecode(x.drive.remote!.json) as Map<String, dynamic>;
    other['currentBalance'] = 2000;
    x.drive.remote = DriveSnapshot(updatedAt: t, device: '別の端末', json: jsonEncode(other));
    tick();
    final r = await x.sync.check(x.s);
    if (r.state == DriveSyncState.remoteNewer) await x.sync.pullNow(x.s, snapshot: r.remote, basedOn: r);
    expect((await boot()).store.state.currentBalance, 9000);
  });

  test('R2-1 500 円 → 900 円に変えた予定入金を、変える前の 500 円の情報では受け取れない', () async {
    final day = DateTime(2026, 12, 20);
    final s = await boot();
    s.balanceRepository.addPlannedIncome(title: 'test', amount: 500, date: day);
    final id = s.store.state.plannedIncomes.single.id;
    s.balanceRepository.updatePlannedIncome(id, amount: 900);
    s.balanceRepository.receivePlannedIncome(id, 500, day);
    await s.store.drain();
    expect((await boot()).store.state.currentBalance, 0);
  });

  test('R2-2 12/12 → 12/30 に変えた予定入金を、変える前の 12/12 の情報では受け取れない（同じ月でも）', () async {
    final s = await boot();
    s.balanceRepository.addPlannedIncome(title: 'test', amount: 500, date: DateTime(2026, 12, 12));
    final id = s.store.state.plannedIncomes.single.id;
    s.balanceRepository.updatePlannedIncome(id, date: DateTime(2026, 12, 30));
    s.balanceRepository.receivePlannedIncome(id, 500, DateTime(2026, 12, 12));
    await s.store.drain();
    final again = await boot();
    expect(again.store.state.currentBalance, 0);
    expect(again.store.state.receivedPlannedKeys, isEmpty, reason: '30 日の入金が予想から消えない');
  });

  test('R3 定期支払いの開始月が 2027-13 のバックアップを、開始月なしとして取り込まない', () async {
    final s = await boot();
    s.commitmentRepository.addSubscription(
        title: '動画', amount: 990, payDay: 10, method: '', startMonth: DateTime(2027, 1));
    await s.store.drain();
    final map = jsonDecode(s.exportJson()) as Map<String, dynamic>;
    (map['subscriptions'] as List).single['startMonth'] = '2027-13';
    await expectLater(s.importJson(jsonEncode(map)), throwsA(isA<BackupFormatException>()));
    expect((await boot()).store.state.subscriptions.single.startMonth, DateTime(2027, 1));
  });
}
