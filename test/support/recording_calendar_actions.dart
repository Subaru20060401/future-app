// 💡 カレンダーへの書き出しを伴う操作（CalendarLinkedActions）の偽物。呼ばれた操作と渡された値を記録するだけで、
//   家計データもカレンダーも変えない（ViewModel が「何を・どの操作で」渡したかを確かめる）。
import 'package:my_counter_app/app/calendar_linked_actions.dart';
import 'package:my_counter_app/domain/models/models.dart';

class RecordingCalendarActions implements CalendarLinkedActions {
  final calls = <String>[];
  final workplaces = <Workplace>[];
  final events = <EventData>[];

  /// 足した・置き換えたシフト（日のキーと一緒に）
  final shifts = <({String dateKey, ShiftData shift})>[];

  static String _key(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  @override
  void addWorkplace(Workplace w) {
    calls.add('addWorkplace');
    workplaces.add(w);
  }

  @override
  void updateWorkplace(Workplace w) {
    calls.add('updateWorkplace');
    workplaces.add(w);
  }

  @override
  bool removeWorkplace(String id) {
    calls.add('removeWorkplace:$id');
    return true;
  }

  @override
  void upsertEvent(EventData event) {
    calls.add('upsertEvent');
    events.add(event);
  }

  @override
  void removeEvent(String dateKey, int index) => calls.add('removeEvent:$dateKey:$index');

  @override
  void addShift(DateTime date, ShiftData shift) {
    calls.add('addShift');
    shifts.add((dateKey: _key(date), shift: shift));
  }

  @override
  void addShiftsBulk(Iterable<({DateTime date, ShiftData shift})> entries) {
    final list = entries.toList();
    calls.add('addShiftsBulk:${list.length}');
    for (final e in list) {
      shifts.add((dateKey: _key(e.date), shift: e.shift));
    }
  }

  @override
  List<({String dateKey, ShiftData shift})> addShiftsBatch(
    Workplace w,
    Iterable<({DateTime date, DateTime start, DateTime end, int breakMinutes})> items,
  ) {
    final added = [
      for (final it in items)
        (
          dateKey: _key(it.date),
          shift: ShiftData(
            workplace: w.name,
            workplaceId: w.id,
            hourlyWage: 0,
            start: it.start,
            end: it.end,
            breakMinutes: it.breakMinutes,
          ),
        ),
    ];
    calls.add('addShiftsBatch:${added.length}');
    shifts.addAll(added);
    return added;
  }

  @override
  int undoShiftsBatch(List<({String dateKey, ShiftData shift})> added) {
    calls.add('undoShiftsBatch:${added.length}');
    return added.length;
  }

  @override
  void updateShift(String dateKey, int index, ShiftData shift) {
    calls.add('updateShift:$dateKey:$index');
    shifts.add((dateKey: dateKey, shift: shift));
  }

  @override
  void removeShift(String dateKey, int index) => calls.add('removeShift:$dateKey:$index');
}
