// 💡 カレンダーへの書き出しの段取り（lib/app/calendar_export.dart。Phase 5-4a で AppState から移した）を、AppState なしで試す。
//   中身の決まり（給料日・残高不足の予定の作り直し・取り込み中の待ち・二重に作らない）は payday_calendar_test・
//   calendar_alerts_test・import_lock_test が AppState を通して確かめている（AppState はここを呼ぶだけになった）。
//   ここは「Store と Repository と計算だけで動く」ことと、画面の Provider と AppState が同じものを使うこと（走っている
//   印を共有する。別々だと同じ給料日の予定を 2 つ作る）を見る。
import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/app/calendar_export.dart';
import 'package:my_counter_app/app/providers.dart';
import 'package:my_counter_app/data/repositories/calendar_item_repository_local.dart';
import 'package:my_counter_app/data/repositories/shift_repository_local.dart';
import 'package:my_counter_app/data/stores/household_store.dart';
import 'package:my_counter_app/domain/household/household_calc.dart';
import 'package:my_counter_app/domain/models/models.dart';
import 'package:my_counter_app/domain/rules/calendar_reminders.dart';

import '../support/failing_prefs.dart';
import '../support/test_app.dart';

final now = DateTime(2026, 10, 15, 12);

class _Hook implements CalendarSyncHook {
  @override
  String? get lastError => null;
  final calls = <String>[];
  int _n = 0;

  @override
  Future<String?> upsertSpecialEvent({
    required String existingCalId,
    required String title,
    required DateTime date,
    required String description,
    bool remind = false,
    List<int>? reminderMinutes,
  }) async {
    calls.add('special:$title:${date.month}/${date.day}');
    await Future<void>.delayed(Duration.zero);
    return existingCalId.isNotEmpty ? existingCalId : 'ev${_n++}';
  }

  @override
  Future<bool> deleteEvent(String calendarEventId) async {
    calls.add('delete:$calendarEventId');
    return true;
  }
  @override
  Future<bool> enableAndSyncAll() async => true;
  @override
  void upsertShift(DateTime date, ShiftData shift) => calls.add('shift:${shift.workplace}');
  @override
  Future<void> syncShiftNow(DateTime date, ShiftData shift) async => calls.add('shiftNow:${shift.start.day}');
  @override
  void upsertEvent(EventData event) => calls.add('event:${event.title}');
}

void main() {
  late HouseholdStore store;
  late CalendarExport export;
  late _Hook hook;
  var reminder = ShiftReminder.calendarDefault;

  setUp(() async {
    await useCountingStore({});
    store = HouseholdStore(clock: () => now, onChanged: () {})..markLoaded();
    final items = CalendarItemRepositoryLocal(store, () => 'id');
    export = CalendarExport(
      store: store,
      shifts: ShiftRepositoryLocal(store, newWorkplaceId: () => 'wp', workplacePalette: const [0xFF112233]),
      items: items,
      calc: () => HouseholdCalc(store.state, now),
      clock: () => now,
      shiftReminder: () => reminder,
      shortfallAlerts: () => true,
    );
    hook = _Hook();
    export.hook = hook;
    items.setCalendarAutoSync(true);
  });

  // 始めた書き出しが [count] 件を記録し終えるまで待つ（決まった時間だけ待つと、混んでいるときに間に合わない）。
  // 余分に作っていないかも見えるように、そのあとで少し待つ
  Future<void> exported(int count) async {
    for (var i = 0; i < 500 && store.state.specialCalendarIds.length < count; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    await settle();
  }

  test('勤務先を足すと給料日の予定を書き出し、ID を記録する（HouseholdHarness なしで動く）', () async {
    final w = Workplace(id: 'w1', name: 'カフェ', paydayDay: 25, paydayMonthOffset: 1, paydayAdjust: PaydayAdjust.none);
    store.debugMutableState.shifts['2026-10-05'] = [
      ShiftData(workplace: 'カフェ', workplaceId: 'w1', hourlyWage: 1100, start: DateTime(2026, 10, 5, 9), end: DateTime(2026, 10, 5, 17)),
    ];
    export.addWorkplace(w); // 給料日の書き出しを始める（待たない。以前と同じ）
    // 💡 走っている間にもう一度頼んでも、すぐ戻る（終わってからもう一度だけ回す）。書き出しが終わるまで待つ
    await export.syncPaydays();
    await exported(1);
    expect(hook.calls, ['special:💰 給料日（カフェ）:11/25']);
    expect(store.state.specialCalendarIds['payday_w1_202610'], 'ev0');
  });

  // now は 2026/10/15。翌々月払い・25 日だと、10/23（25 日は日曜 → 前営業日）に入るのは 8 月分（先月より前の勤務月）
  test('翌々月払い: まだ来ていない給料日なら、2 か月以上前の勤務月の分も書き出す。来た給料日は足さない', () async {
    void shift(int month) => store.debugMutableState.shifts['2026-${'$month'.padLeft(2, '0')}-05'] = [
          ShiftData(workplace: 'カフェ', workplaceId: 'w1', hourlyWage: 1000, start: DateTime(2026, month, 5, 9), end: DateTime(2026, month, 5, 14)),
        ];
    [7, 8, 9].forEach(shift); // 7 月分は 9/25（済み）、8 月分は 10/23、9 月分は 11/25
    export.addWorkplace(Workplace(id: 'w1', name: 'カフェ', paydayDay: 25, paydayMonthOffset: 2, paydayAdjust: PaydayAdjust.before));
    await export.syncPaydays();
    await exported(2);
    expect(hook.calls, unorderedEquals(['special:💰 給料日（カフェ）:11/25', 'special:💰 給料日（カフェ）:10/23']));
    expect(store.state.specialCalendarIds.keys, unorderedEquals(['payday_w1_202609', 'payday_w1_202608']), reason: 'キーは勤務月のまま');
    hook.calls.clear();
    await export.syncPaydays();
    expect(hook.calls, isEmpty, reason: '2 回目は同じ予定を作らない');
  });

  test('シフト・予定の操作はデータを変え、自動連携が ON のときだけ書き出す', () {
    final s = ShiftData(workplace: 'カフェ', hourlyWage: 1000, start: DateTime(2026, 10, 20, 9), end: DateTime(2026, 10, 20, 12), calendarEventId: 'c1');
    export.addShift(DateTime(2026, 10, 20), s);
    expect(store.state.shifts['2026-10-20'], hasLength(1));
    export.removeShift('2026-10-20', 0);
    expect(store.state.shifts['2026-10-20'] ?? const [], isEmpty);
    expect(hook.calls, ['shift:カフェ', 'delete:c1']);

    CalendarItemRepositoryLocal(store).setCalendarAutoSync(false);
    export.upsertEvent(EventData(id: 'e1', title: '歯医者', start: DateTime(2026, 10, 21, 10)));
    expect(store.state.events.values.expand((l) => l).single.title, '歯医者');
    expect(hook.calls, hasLength(2)); // OFF なので書き出さない
  });

  test('シフトの通知を変えたら、まだ始まっていないシフトだけ書き直す。通知の分は設定から', () async {
    store.debugMutableState.shifts['2026-10-14'] = [
      ShiftData(workplace: 'A', hourlyWage: 1000, start: DateTime(2026, 10, 14, 9), end: DateTime(2026, 10, 14, 12)),
    ];
    store.debugMutableState.shifts['2026-10-16'] = [
      ShiftData(workplace: 'A', hourlyWage: 1000, start: DateTime(2026, 10, 16, 9), end: DateTime(2026, 10, 16, 12)),
    ];
    reminder = ShiftReminder.hourBefore;
    await export.rewriteUpcomingShifts();
    expect(hook.calls, ['shiftNow:16']); // 14 日（今より前）は触らない
    expect(export.reminderFor(store.state.shifts['2026-10-16']!.single), [60]);
    reminder = ShiftReminder.calendarDefault;
  });

  test('画面の Provider と HouseholdHarness は同じ段取りを使う（走っている印を共有する）', () async {
    final app = await fixedApp(kTestNow);
    final c = containerFor(app);
    addTearDown(c.dispose);
    expect(identical(c.read(calendarExportProvider), app.calendarExport), isTrue);
    expect(identical(c.read(calendarLinkedActionsProvider), app.calendarExport), isTrue);
    final fake = _Hook();
    app.calendarSync = fake;
    expect(identical(app.calendarExport.hook, fake), isTrue);
  });
}
