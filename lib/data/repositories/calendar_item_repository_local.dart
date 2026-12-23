// 💡 予定とやることの Repository（Phase 4-6b。AppState の同じ名前のメソッドの本文を移した）。
//   家計データは Store の取引（transact）の中でだけ変える。保存するかどうかは以前と同じ（shift_repository_local.dart の冒頭）。
import '../../domain/ids.dart';
import '../../domain/models/models.dart';
import '../../domain/repositories/calendar_item_repository.dart';
import '../../domain/rules/date_keys.dart';
import '../stores/household_store.dart';

class CalendarItemRepositoryLocal implements CalendarItemRepository {
  /// [newId]: ID の数字の部分の採番（HouseholdSession.newId。テストでは省略して Ids.unique）
  CalendarItemRepositoryLocal(this._store, [String Function()? newId]) : _newId = newId ?? Ids.unique;

  final HouseholdStore _store;
  final String Function() _newId;

  @override
  String newEventId() => 'ev-${_newId()}';

  @override
  void upsertEvent(EventData event) => _store.transact('予定を保存', (tx) {
        final events = tx.data.events;
        // 既存idを全バケットから除去
        events.forEach((k, list) => list.removeWhere((x) => x.id == event.id));
        events.removeWhere((k, list) => list.isEmpty);
        final d = event.start ?? _store.clock();
        events.putIfAbsent(dayKey(d), () => []).add(event);
      });

  @override
  EventData? removeEvent(String dateKey, int index) => _store.transact('予定を削除', (tx) {
        final events = tx.data.events;
        final removed = events[dateKey]?.removeAt(index);
        if (events[dateKey]?.isEmpty ?? true) events.remove(dateKey);
        return removed;
      });

  @override
  void addTodo(TodoData todo) => _store.transact('やることを追加', (tx) => _add(tx.data, todo));

  @override
  String newTodoId() => _newId();

  @override
  void toggleTodo(String id) => _store.transact('やることの済みを切り替え', (tx) {
        for (final list in tx.data.todos.values) {
          for (final t in list) {
            if (t.id == id) {
              t.completed = !t.completed;
              return;
            }
          }
        }
        tx.unchanged();
      });

  @override
  void updateTodo(String oldKey, String id, void Function(TodoData todo) edit) => _store.transact('やることを変更', (tx) {
        final todos = tx.data.todos;
        final list = todos[oldKey];
        final i = list?.indexWhere((t) => t.id == id) ?? -1;
        if (i < 0) return tx.unchanged();
        final todo = list!.removeAt(i);
        if (list.isEmpty) todos.remove(oldKey);
        edit(todo);
        _add(tx.data, todo);
      });

  @override
  void removeTodo(String dateKey, String id) => _store.transact('やることを削除', (tx) {
        final todos = tx.data.todos;
        todos[dateKey]?.removeWhere((t) => t.id == id);
        if (todos[dateKey]?.isEmpty ?? true) todos.remove(dateKey);
      });

  static void _add(HouseholdState s, TodoData todo) =>
      s.todos.putIfAbsent(dayKey(todo.deadline), () => []).add(todo);

  @override
  void setCalendarAutoSync(bool on) =>
      _store.transact('カレンダーへの自動書き出し', (tx) => tx.data.calendarAutoSync = on);

  // 💡 そのシフト・予定そのもの（identical）で探す。同じ中身の別のシフトに付けない
  @override
  bool recordShiftCalendarId(ShiftData shift, String calendarId) => _store.transact('シフトの予定の ID', (tx) {
        if (!tx.data.shifts.values.any((l) => l.any((x) => identical(x, shift)))) {
          tx.unchanged();
          return false;
        }
        shift.calendarEventId = calendarId;
        return true;
      });

  @override
  bool recordEventCalendarId(EventData event, String calendarId) => _store.transact('予定の ID', (tx) {
        if (!tx.data.events.values.any((l) => l.any((x) => identical(x, event)))) {
          tx.unchanged();
          return false;
        }
        event.calendarEventId = calendarId;
        return true;
      });

  @override
  void recordSpecialEvent(String key, String calendarId, String? sig) => _store.transact('カレンダーの予定の記録', (tx) {
        tx.data.specialCalendarIds[key] = calendarId;
        if (sig == null) {
          tx.data.specialCalendarSigs.remove(key);
        } else {
          tx.data.specialCalendarSigs[key] = sig;
        }
      });

  @override
  void forgetSpecialEvents(Iterable<String> keys) => _store.transact('カレンダーの予定の記録を消す', (tx) {
        var changed = false;
        for (final key in keys.toList()) {
          if (tx.data.specialCalendarIds.remove(key) != null) changed = true;
          if (tx.data.specialCalendarSigs.remove(key) != null) changed = true;
        }
        if (!changed) tx.unchanged();
      });
}
