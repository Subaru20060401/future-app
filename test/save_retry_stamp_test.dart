// 💡 保存のやり直しと変更時刻（GPT 第 2 回レビュー S4）。
//   以前は「変更時刻を新しくしない保存」（やり直し）で、変更時刻そのものを書いていなかった。やり直しは成功するのに
//   変更時刻だけが端末に残らず、再起動すると、その変更が「同期済み」に見えた（別の端末の内容で黙って置き換わる）。
//   ここで確かめること: 新しくしないことと、書かないことは別／再起動しても localNewer・conflict と判定される
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/app/household_session.dart';
import 'package:my_counter_app/drive_sync.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'drive_push_pull_test.dart' show FakeDriveStore;
import 'save_paths_test.dart' show ProbeStore, install;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late DateTime t;
  setUp(() {
    t = DateTime(2026, 12, 23, 10);
    SharedPreferences.setMockInitialValues({});
  });

  Future<HouseholdSession> boot() async {
    SharedPreferences.resetStatic();
    final s = HouseholdSession(clock: () => t);
    await s.load();
    return s;
  }

  Future<String?> storedStamp() async =>
      (await SharedPreferences.getInstance()).getString('saved_data_updated_at');

  /// [edit] の保存に失敗し、やり直して成功したところまで
  Future<ProbeStore> failThenRetry(HouseholdSession s, void Function() edit) async {
    final disk = await install();
    disk.crashed = true;
    edit();
    await s.store.drain();
    expect(s.store.storageIssue, isNotNull);
    disk.heal();
    final at = s.store.state.dataUpdatedAt, revision = s.store.revision;
    t = t.add(const Duration(minutes: 5)); // やり直すまでに時間がたっても
    expect(await s.retryStorage(), isTrue);
    expect(s.store.state.dataUpdatedAt, at, reason: 'やり直しでは新しい時刻を出さない');
    expect(s.store.revision, revision, reason: '中身は変わっていない');
    return disk;
  }

  test('変更時刻がまだ無いところから: やり直した変更の時刻が端末に残る', () async {
    final s = await boot();
    expect(await storedStamp(), isNull, reason: '初回の起動は、この端末での変更に数えない');
    await failThenRetry(s, () => s.balanceRepository.updateBalance(9000));
    final again = await boot();
    expect(again.store.state.currentBalance, 9000);
    expect(again.store.state.dataUpdatedAt, DateTime(2026, 12, 23, 10));
  });

  test('保存に失敗する前に変更時刻があるとき: 前の時刻のままにならず、失敗した変更の時刻になる', () async {
    final s = await boot();
    s.balanceRepository.updateBalance(1000);
    await s.store.drain();
    final first = await storedStamp();
    t = DateTime(2026, 12, 23, 11);
    await failThenRetry(s, () => s.balanceRepository.updateBalance(9000));
    expect(await storedStamp(), isNot(first));
    expect((await boot()).store.state.dataUpdatedAt, DateTime(2026, 12, 23, 11));
  });

  test('やり直しも失敗し、次のやり直しで成功しても残る', () async {
    final s = await boot();
    final disk = await install();
    disk.crashed = true;
    s.balanceRepository.updateBalance(9000);
    await s.store.drain();
    expect(await s.retryStorage(), isFalse);
    disk.heal();
    expect(await s.retryStorage(), isTrue);
    expect((await boot()).store.state.dataUpdatedAt, s.store.state.dataUpdatedAt);
  });

  // ── 同期済みの状態から編集 → 保存に失敗 → やり直し → 再起動 ──
  Future<({DriveSync sync, FakeDriveStore drive, HouseholdSession s})> synced() async {
    final s = await boot();
    s.balanceRepository.updateBalance(1000);
    await s.store.drain();
    final drive = FakeDriveStore();
    final sync = DriveSync.withStore(drive);
    t = t.add(const Duration(minutes: 1));
    expect((await sync.pushNow(s)).state, DriveSyncState.upToDate);
    expect((await sync.check(await boot())).state, DriveSyncState.upToDate, reason: '前提: 再起動しても同期済み');
    t = t.add(const Duration(minutes: 1));
    return (sync: sync, drive: drive, s: s);
  }

  test('同期済みから編集: 再起動のあと「この端末の方が新しい」と判定し、送れる', () async {
    final x = await synced();
    await failThenRetry(x.s, () => x.s.balanceRepository.updateBalance(9000));
    final again = await boot();
    expect((await x.sync.check(again)).state, DriveSyncState.localNewer);
    expect((await x.sync.pushNow(again)).state, DriveSyncState.upToDate);
    expect(x.drive.remote!.json, contains('"currentBalance": 9000'));
  });

  test('同期済みから編集し、別の端末も書いていた: 再起動のあと「両方変わった」と判定する（黙って置き換えない）', () async {
    final x = await synced();
    await failThenRetry(x.s, () => x.s.balanceRepository.updateBalance(9000));
    x.drive.remote = DriveSnapshot(
        updatedAt: t.add(const Duration(minutes: 5)), device: '別の端末', json: x.drive.remote!.json);
    expect((await x.sync.check(await boot())).state, DriveSyncState.conflict);
  });

  test('同期済みのまま（変更なし）で保存をやり直しても、「変わった」ことにはならない', () async {
    final x = await synced();
    expect(await x.s.retryStorage(), isTrue);
    expect((await x.sync.check(await boot())).state, DriveSyncState.upToDate);
  });

  test('端末の時計が前回の同期より前に戻っていても、再起動後の変更は「この端末の方が新しい」', () async {
    final x = await synced();
    t = DateTime(2026, 12, 20); // 時計が 3 日戻った
    final again = await boot();
    again.balanceRepository.updateBalance(9000);
    await again.store.drain();
    expect((await x.sync.check(again)).state, DriveSyncState.localNewer);
    expect((await x.sync.check(await boot())).state, DriveSyncState.localNewer);
  });

  // 💡 取り込みのあとは「同期した時刻」が「最後に変更した時刻」より後になる。変更した時刻だけを覚えていると足りない
  test('ドライブから取り込んだあとに時計が戻っても、再起動後の変更は「この端末の方が新しい」', () async {
    final x = await synced();
    x.drive.remote = DriveSnapshot(updatedAt: t, device: '別の端末', json: x.drive.remote!.json);
    t = t.add(const Duration(hours: 1));
    expect((await x.sync.pullNow(x.s)).state, DriveSyncState.upToDate);
    t = t.subtract(const Duration(minutes: 30)); // 取り込みより前・最後の変更より後の時刻に戻った
    final again = await boot();
    again.balanceRepository.updateBalance(9000);
    await again.store.drain();
    expect((await x.sync.check(await boot())).state, DriveSyncState.localNewer);
  });

  // 💡 以前は「取り込み（同期・復元）の保存では、変更時刻は変わらない」の 1 件だった。GPT 再レビュー R1 で仕様を分けた:
  //   ・ドライブからの取り込み = 変更時刻は変えない（ドライブと同じ中身になっただけ。変えると取り込むたびに上げ直す）
  //   ・利用者の復元・取り込み = 中身が変わったら、この端末での変更（変えないと、復元した内容が「同期済み」に見えて消える）
  test('ドライブからの取り込みの保存では、変更時刻は変わらず、そのまま端末に残る（最新と判定）', () async {
    final x = await synced();
    final at = x.s.store.state.dataUpdatedAt;
    final other = jsonDecode(x.drive.remote!.json) as Map<String, dynamic>..['currentBalance'] = 2000;
    x.drive.remote = DriveSnapshot(updatedAt: t, device: '別の端末', json: jsonEncode(other));
    t = t.add(const Duration(minutes: 1));
    expect((await x.sync.pullNow(x.s)).state, DriveSyncState.upToDate);
    expect(x.s.store.state.currentBalance, 2000);
    expect(x.s.store.state.dataUpdatedAt, at);
    final again = await boot();
    expect(again.store.state.dataUpdatedAt, at);
    expect((await x.sync.check(again)).state, DriveSyncState.upToDate);
  });

  test('利用者の復元・取り込みは、中身が変わったら新しい変更時刻で端末に残る。同じ中身なら変えない', () async {
    final x = await synced();
    final at = x.s.store.state.dataUpdatedAt!;
    await x.s.importJson(x.drive.remote!.json); // いまと同じ中身
    expect(x.s.store.state.dataUpdatedAt, at);
    final other = jsonDecode(x.drive.remote!.json) as Map<String, dynamic>..['currentBalance'] = 2000;
    await x.s.importJson(jsonEncode(other));
    final restoredAt = x.s.store.state.dataUpdatedAt!;
    expect(restoredAt.isAfter(at), isTrue);
    expect((await boot()).store.state.dataUpdatedAt, restoredAt);
  });
}
