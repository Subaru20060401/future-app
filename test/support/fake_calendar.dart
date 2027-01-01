import 'package:my_counter_app/app/calendar_export.dart';
import 'package:my_counter_app/domain/models/models.dart';

/// Google カレンダーの偽物。呼ばれた操作だけを残す
class FakeCalendar implements CalendarSyncHook {
  final calls = <String>[];
  int _ids = 0;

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
    calls.add('予定: $title');
    return existingCalId.isNotEmpty ? existingCalId : 'ev${_ids++}';
  }

  @override
  Future<bool> deleteEvent(String calendarEventId) async {
    calls.add('消す: $calendarEventId');
    return true;
  }
  @override
  Future<bool> enableAndSyncAll() async => true;
  @override
  void upsertShift(DateTime date, ShiftData shift) => calls.add('シフト');
  @override
  Future<void> syncShiftNow(DateTime date, ShiftData shift) async => calls.add('シフト');
  @override
  void upsertEvent(EventData event) => calls.add('予定');
}
