// 💡 まだ直していない問題の再現（2026-12-23 の調査。docs/phase6-risks.md）。
//   ⚠️ どれも、いまの版では落ちる。本人・GPT の判断を待って直すので skip にしている（不具合を隠すためではない）。
//     落ちることの確認: flutter test --run-skipped test/known_risks_test.dart
//   直したら skip を外す。期待値は変えない
import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/drive_sync.dart';
import 'package:my_counter_app/gmail_service.dart' show GoogleAccessState;
import 'package:shared_preferences/shared_preferences.dart';

import 'support/household_harness.dart';
import 'support/test_app.dart';

/// 置いたものをそのまま返すドライブ
class _Drive implements DriveStore {
  DriveSnapshot? remote;

  @override
  Future<GoogleAccessState> ensureAccess() async => GoogleAccessState.ready;
  @override
  Future<T> withFreshToken<T>(Future<T> Function() run) => run();
  @override
  Future<void> invalidateRejectedToken() async {}
  @override
  Future<DriveSnapshot?> read() async => remote;
  @override
  Future<void> write({required DateTime updatedAt, required String device, required String dataJson}) async =>
      remote = DriveSnapshot(updatedAt: updatedAt, device: device, json: dataJson);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.resetStatic());

  /// 空の別の端末
  Future<HouseholdHarness> anotherDevice(DateTime Function() clock) async {
    SharedPreferences.setMockInitialValues({});
    SharedPreferences.resetStatic();
    final app = HouseholdHarness(clock: clock);
    await app.ready;
    return app;
  }

  group('P1. 時計が遅れている端末の変更を、別の端末が「変わっていない」と見て上書きする', () {
    test('B（5 分遅れ）が保存した残高に、A が気づく', () async {
      var now = DateTime(2026, 12, 10, 10);
      final drive = _Drive();
      final sync = DriveSync.withStore(drive);
      final a = await clockApp(() => now);
      a.balanceRepository.updateBalance(1000);
      await sync.pushNow(a.session); // 10:00 の版

      final b = await anotherDevice(() => now.subtract(const Duration(minutes: 5)));
      await sync.pullNow(b.session);
      expect(b.currentBalance, 1000);
      now = now.add(const Duration(minutes: 1));
      b.balanceRepository.updateBalance(2222); // B の時計では 9:56
      expect((await sync.check(b.session)).state, DriveSyncState.localNewer);
      await sync.pushNow(b.session);

      // ドライブの中身は B の 2,222 円に変わっている。A はまだ見ていない
      expect((await sync.check(a.session)).state, DriveSyncState.remoteNewer);
      now = now.add(const Duration(minutes: 1));
      a.balanceRepository.updateBalance(1500);
      // ⚠️ いまは「この端末の方が新しい」になり、自動保存が B の変更を確認なしに上書きする
      expect((await sync.check(a.session)).state, DriveSyncState.conflict);
    });
  }, skip: 'P1: Phase 6 の 1 番目（版の ID での判定）で直す案。判断待ち');

  group('P2. Gmail の作り直しが、何も変わっていなくても「この端末での変更」になる', () {
    test('同じメールをもう一度取り込んでも、中身・変更時刻・ID が変わらない', () async {
      var now = DateTime(2026, 12, 10, 9);
      final app = await clockApp(() => now);
      final mails = [
        (cardName: 'A', amount: 100, date: DateTime(2026, 12, 3), note: '', source: PaymentSource.usage, sourceId: 'm1'),
      ];
      app.cardRepository.reconcilePayments(mails, since: DateTime(2026, 11));
      final before = (app.dataUpdatedAt, app.payments.single.id, app.session.store.revision);
      now = now.add(const Duration(minutes: 5));
      app.cardRepository.reconcilePayments(mails, since: DateTime(2026, 11));
      expect((app.dataUpdatedAt, app.payments.single.id, app.session.store.revision), before);
    });
  }, skip: 'P2: Phase 6 の自動の取得を足す前に直す案。判断待ち');

  group('P4. 2 つのタブで開いていると、後から保存した方の古い中身で、先の変更が消える', () {
    test('タブ 1 で直した残高が、タブ 2 の別の編集のあとも残る', () async {
      final now = DateTime(2026, 12, 10, 9);
      final tab1 = await clockApp(() => now);
      await tab1.store.drain();
      SharedPreferences.resetStatic(); // 別のタブ＝別の読み込み。端末の保存先は同じ
      final tab2 = HouseholdHarness(clock: () => now);
      await tab2.ready;
      tab1.balanceRepository.updateBalance(5000);
      await tab1.store.drain();
      // タブ 2 は 5,000 円を知らないまま、関係のない予定入金を足す（全部の項目を書く）
      try {
        tab2.balanceRepository.addPlannedIncome(title: 'x', amount: 1, date: DateTime(2027));
        await tab2.store.drain();
      } catch (_) {} // 直したあとは、断る（読み直しを促す）
      SharedPreferences.resetStatic();
      final again = HouseholdHarness(clock: () => now);
      await again.ready;
      expect(again.currentBalance, 5000);
    });
  }, skip: 'P4: Phase 6 の複数タブの排他（architecture-plan §15 S2）で直す案。判断待ち');

  // 直した（2026-12-23）: 関係するデータがある勤務先は削除できない。退職済みにする（test/workplace_archive_test.dart）
  group('P3. 勤務先を削除しようとしても、まだ受け取っていない給料と、入力した実給料は消えない', () {
    late DateTime now;
    // 11 月に 5 時間 × 1,000 円 ＝ 5,000 円を、12/15 に受け取る。もう 1 つの勤務先も同じ
    Future<HouseholdHarness> twoJobs() async {
      now = DateTime(2026, 12, 10, 9);
      final app = await clockApp(() => now);
      for (final id in ['w', 'v']) {
        app.shiftRepository.addWorkplace(Workplace(
            id: id, name: id, colorValue: 1, paydayDay: 15, paydayAdjust: PaydayAdjust.none, wagePeriods: [WagePeriod(hourlyWage: 1000)]));
        app.shiftRepository.addShift(
            DateTime(2026, 11, 5), shiftAt(app.workplaces.last, DateTime(2026, 11, 5, 9), DateTime(2026, 11, 5, 14)));
      }
      app.balanceRepository.updateBalance(0);
      expect(app.forecastMonths().first.end, 10000);
      return app;
    }

    test('未払いの給料は予想に残る', () async {
      final app = await twoJobs();
      app.shiftRepository.removeWorkplace('w');
      expect(app.forecastMonths().first.end, 10000);
    });

    test('入力した実給料は残る', () async {
      final app = await twoJobs();
      app.setActualSalaryOfWorkplace(DateTime(2026, 11), 'w', 4321);
      app.shiftRepository.removeWorkplace('w');
      expect(app.actualSalariesByWp['2026-11|w'], 4321);
    });

    test('再起動しても、給料日などの設定が既定値の別の勤務先として勝手に作り直されない', () async {
      final app = await twoJobs();
      app.shiftRepository.removeWorkplace('w');
      await app.store.drain();
      SharedPreferences.resetStatic();
      final again = HouseholdHarness(clock: () => now);
      await again.ready;
      expect([for (final w in again.workplaces) w.id], ['w', 'v']); // 削除を断ったので元のまま
    });
  });
}
