// シフトCSVの取り込み（交通費・割増の逆算を含む）のテスト。
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'support/household_harness.dart';
import 'support/test_app.dart' show testClock;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  const header = '日付,勤務先,開始,終了,休憩(分),時給,給与';

  group('importShiftsCsv', () {
    test('交通費のみの勤務先を逆算して給与を再現する', () {
      final app = HouseholdHarness(clock: testClock);
      // 時給1000・4時間 → 4000 + 交通費500 = 4500
      final csv = [
        header,
        '2026-06-01,テスト,2026-06-01T09:00:00.000,2026-06-01T13:00:00.000,0,1000,4500',
        '2026-06-02,テスト,2026-06-02T09:00:00.000,2026-06-02T12:00:00.000,0,1000,3500',
      ].join('\n');

      final r = app.importShiftsCsv(csv);
      expect(r.imported, 2);
      expect(r.mismatched, 0);
      expect(app.shifts['2026-06-01']!.single.earnings, 4500);
      expect(app.shifts['2026-06-01']!.single.transportPerDay, 500);
    });

    test('深夜割増を含む勤務先も再現する', () {
      final app = HouseholdHarness(clock: testClock);
      // 17:30-22:30（5h）時給1030、深夜0.5h×1.25、交通費500 → 5779
      final csv = [
        header,
        '2026-06-01,夜勤,2026-06-01T15:30:00.000,2026-06-01T20:00:00.000,0,1030,5135',
        '2026-06-03,夜勤,2026-06-03T17:30:00.000,2026-06-03T22:30:00.000,0,1030,5779',
        '2026-06-04,夜勤,2026-06-04T20:00:00.000,2026-06-04T22:30:00.000,0,1030,3204',
      ].join('\n');

      final r = app.importShiftsCsv(csv);
      expect(r.imported, 3);
      expect(r.mismatched, 0);
      expect(app.shifts['2026-06-03']!.single.earnings, 5779);
      expect(app.shifts['2026-06-03']!.single.nightMultiplier, closeTo(1.25, 0.001));
    });

    test('勤務先マスタが作られ workplaceId が紐づく', () {
      final app = HouseholdHarness(clock: testClock);
      final csv = [
        header,
        '2026-06-01,新規バイト,2026-06-01T09:00:00.000,2026-06-01T13:00:00.000,0,1200,5300',
      ].join('\n');

      app.importShiftsCsv(csv);
      final wp = app.workplaces.firstWhere((w) => w.name == '新規バイト');
      expect(wp.wagePeriods.single.hourlyWage, 1200);
      expect(wp.wagePeriods.single.transportPerDay, 500);
      expect(app.shifts['2026-06-01']!.single.workplaceId, wp.id);
    });

    test('同じシフトの再取り込みはスキップされる', () {
      final app = HouseholdHarness(clock: testClock);
      final csv = [
        header,
        '2026-06-01,テスト,2026-06-01T09:00:00.000,2026-06-01T13:00:00.000,0,1000,4000',
      ].join('\n');

      expect(app.importShiftsCsv(csv).imported, 1);
      final second = app.importShiftsCsv(csv);
      expect(second.imported, 0);
      expect(second.skipped, 1);
      expect(app.shifts['2026-06-01']!.length, 1);
    });

    test('replace:true は既存シフトを置き換える', () {
      final app = HouseholdHarness(clock: testClock);
      app.importShiftsCsv([
        header,
        '2026-05-01,旧,2026-05-01T09:00:00.000,2026-05-01T13:00:00.000,0,1000,4000',
      ].join('\n'));
      expect(app.shifts.containsKey('2026-05-01'), isTrue);

      app.importShiftsCsv([
        header,
        '2026-06-01,新,2026-06-01T09:00:00.000,2026-06-01T13:00:00.000,0,1000,4000',
      ].join('\n'), replace: true);
      expect(app.shifts.containsKey('2026-05-01'), isFalse);
      expect(app.shifts.containsKey('2026-06-01'), isTrue);
    });

    test('壊れた行は failed に数え、他の行は取り込む', () {
      final app = HouseholdHarness(clock: testClock);
      final csv = [
        header,
        'ぐちゃぐちゃ',
        '2026-06-01,テスト,2026-06-01T09:00:00.000,2026-06-01T13:00:00.000,0,1000,4000',
      ].join('\n');

      final r = app.importShiftsCsv(csv);
      expect(r.failed, 1);
      expect(r.imported, 1);
    });

    // ⚠️ 「+12026-…」も DateTime.parse は読む。保存のキー（yyyy-MM-dd）の形にならず、書き出しが取り込めなくなる
    test('年が 4 桁でない行は failed に数え、他の行は取り込む（GPT 再々レビュー R5）', () {
      final app = HouseholdHarness(clock: testClock);
      final r = app.importShiftsCsv([
        header,
        '2026-06-01,A,+12026-06-01T09:00:00.000,+12026-06-01T13:00:00.000,0,1000,4000',
        '2026-06-02,A,2026-06-02T09:00:00.000,+12026-06-02T13:00:00.000,0,1000,4000',
        '2026-06-03,A,2026-06-03T09:00:00.000,2026-06-03T13:00:00.000,0,1000,4000',
      ].join('\n'));
      expect((r.imported, r.failed, app.shifts.keys.single), (1, 2, '2026-06-03'));
    });

    test('置き換えで同じシフトは、ID・カレンダーの予定・CSV に載らない設定を引き継ぐ', () {
      final app = HouseholdHarness(clock: testClock);
      ShiftData shift(int day, String id) => ShiftData(
            id: id,
            workplace: 'カフェ',
            workplaceId: 'w',
            hourlyWage: 1000,
            start: DateTime(2026, 6, day, 9),
            end: DateTime(2026, 6, day, 13),
            transportPerDay: 500,
            transportMonthlyCap: 3000,
            calendarEventId: 'ev-$id',
          );
      app.addWorkplace(Workplace(id: 'w', name: 'カフェ'));
      for (final (day, id) in [(1, 'a'), (2, 'b'), (3, 'c')]) {
        app.addShift(DateTime(2026, 6, day), shift(day, id));
      }
      // a はそのまま・b は時給を 1,100 円に直し（4 時間 4,400 ＋ 交通費 500）・c は消した
      final lines = app.exportShiftsCsv().split('\n');
      app.importShiftsCsv([lines[0], lines[1], lines[2].replaceAll('1000,4500', '1100,4900')].join('\n'), replace: true);
      expect(
        [
          for (final list in app.shifts.values)
            for (final s in list) (s.id, s.calendarEventId, s.earnings, s.transportMonthlyCap),
        ],
        [('a', 'ev-a', 4500, 3000), ('b', 'ev-b', 4900, 0)],
      );
    });

    test('勤務先の名前に区切り・引用符があっても、書き出した CSV を読み直せる', () {
      final src = HouseholdHarness(clock: testClock);
      src.addShift(
          DateTime(2026, 6, 1),
          ShiftData(
              workplace: 'カフェ, "本店"', hourlyWage: 1000, start: DateTime(2026, 6, 1, 9), end: DateTime(2026, 6, 1, 13)));
      final dst = HouseholdHarness(clock: testClock);
      final r = dst.importShiftsCsv(src.exportShiftsCsv());
      expect((r.imported, r.failed), (1, 0));
      expect((dst.shifts['2026-06-01']!.single.workplace, dst.shifts['2026-06-01']!.single.earnings), ('カフェ, "本店"', 4000));
    });

    test('書き出したCSVを読み直すと給与が一致する（往復）', () {
      final src = HouseholdHarness(clock: testClock);
      src.importShiftsCsv([
        header,
        '2026-06-01,往復,2026-06-01T15:30:00.000,2026-06-01T20:00:00.000,0,1030,5135',
        '2026-06-03,往復,2026-06-03T17:30:00.000,2026-06-03T22:30:00.000,0,1030,5779',
        '2026-06-05,往復,2026-06-05T20:00:00.000,2026-06-05T22:30:00.000,0,1030,3204',
      ].join('\n'));

      final dst = HouseholdHarness(clock: testClock);
      final r = dst.importShiftsCsv(src.exportShiftsCsv());
      expect(r.mismatched, 0);
      expect(dst.exportShiftsCsv(), src.exportShiftsCsv());
    });
  });
}
