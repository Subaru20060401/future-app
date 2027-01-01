// 💡 Google カレンダーへの書き出し（通信は差し替え）。書き出しは通信を待つので、その間に家計データが変わることがある。
//   どの順で終わっても「カレンダーにある予定」と「データが覚えている予定の ID」が一致することを確かめる
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/data/services/google/calendar_api.dart';
import 'package:my_counter_app/domain/models/models.dart';
import 'package:my_counter_app/google_calendar_sync.dart';

import 'support/household_harness.dart';
import 'support/test_app.dart';

/// カレンダー側（予定の ID → 題名）。作るときは [hold] が終わるまで待つ
class _FakeApi extends GoogleCalendarApi {
  final Map<String, String> calendar = {};
  Completer<void>? hold;
  var _next = 0;

  @override
  Future<bool> ensureCalendar() async => true;

  @override
  Future<String?> createOrUpdate({
    String? existingId,
    required String title,
    required DateTime start,
    required DateTime end,
    bool allDay = false,
    String location = '',
    String description = '',
    List<int>? reminderMinutes,
  }) async {
    final id = existingId ?? 'cal${_next++}';
    await hold?.future;
    calendar[id] = title;
    return id;
  }

  @override
  Future<bool> deleteEvent(String calendarEventId) async {
    calendar.remove(calendarEventId);
    return true;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late HouseholdHarness app;
  late _FakeApi api;
  final start = DateTime(2026, 11, 25, 10);

  setUp(() async {
    app = await fixedApp(DateTime(2026, 11, 20, 10));
    api = _FakeApi();
    app.session.calendarExport.hook = GoogleCalendarSync(app.session.calendarExport, api: api);
    app.session.calendarItemRepository.setCalendarAutoSync(true);
  });

  void add({String title = '歯医者'}) =>
      app.session.calendarExport.upsertEvent(EventData(id: 'e', title: title, start: start));

  Map<String, String> remembered() => {
        for (final list in app.events.values)
          for (final e in list)
            if (e.calendarEventId != null) e.calendarEventId!: e.title,
      };

  test('予定を追加すると、作った予定の ID を覚える', () async {
    add();
    await settle();
    expect(api.calendar.values, ['歯医者']);
    expect(remembered(), api.calendar);
  });

  test('書き出している間に消した（追加してすぐ「元に戻す」）なら、作った予定も消す', () async {
    final wait = api.hold = Completer<void>();
    add();
    await settle();
    app.removeEvent('2026-11-25', 0);
    wait.complete();
    await settle();
    expect(app.events.values.expand((l) => l), isEmpty);
    expect(api.calendar, isEmpty, reason: 'どこからも消せない予定が Google カレンダーに残らない');
  });

  test('書き出している間に直したなら、直した予定だけが残る', () async {
    final wait = api.hold = Completer<void>();
    add();
    await settle();
    add(title: '歯医者（変更）'); // 同じ予定（ID が同じ）を保存し直す
    wait.complete();
    await settle();
    expect(api.calendar.values, ['歯医者（変更）']);
    expect(remembered(), api.calendar);
  });

  test('書き出している間に取り込みで置き換わったなら、作った予定を消す', () async {
    final backup = app.exportJson();
    final wait = api.hold = Completer<void>();
    add();
    await settle();
    await app.importJson(backup);
    wait.complete();
    await settle();
    expect(api.calendar, isEmpty);
  });
}
