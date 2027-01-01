// 💡 予定とやることの Repository（Phase 4-6b。AppState の同じ名前のメソッドの本文を移した）。
//   家計データは Store の取引（transact）の中でだけ変える。保存するかどうかは以前と同じ（shift_repository_local.dart の冒頭）。
import '../../domain/ids.dart';
import '../../domain/models/models.dart';
import '../../domain/repositories/calendar_item_repository.dart';
import '../../domain/rules/date_keys.dart';
import '../../domain/rules/todo_repeat.dart';
import '../stores/household_store.dart';

class CalendarItemRepositoryLocal implements CalendarItemRepository {
  /// [newId]: ID の数字の部分の採番（HouseholdSession.newId。テストでは省略して Ids.unique）
  CalendarItemRepositoryLocal(this._store, [String Function()? newId]) : _newId = newId ?? Ids.unique;

  final HouseholdStore _store;
  final String Function() _newId;

  @override
  String newEventId() => 'ev-${_newId()}';

  @override
  EventData upsertEvent(EventData event) => _store.transact('予定を保存', (tx) {
        final events = tx.data.events;
        // 💡 編集を開いてから保存するまでの間にカレンダーの予定の ID が付いていたら、引き継ぐ
        //   （画面が持っているのは開いたときの中身。失うと、カレンダーに同じ予定がもう 1 つできる）
        final placedId = [
          for (final list in events.values)
            for (final x in list)
              if (x.id == event.id) x.calendarEventId,
        ].nonNulls.firstOrNull;
        final saved = event.calendarEventId == null && placedId != null ? event.copyWith(calendarEventId: placedId) : event;
        // 既存idを全バケットから除去
        events.forEach((k, list) => list.removeWhere((x) => x.id == event.id));
        events.removeWhere((k, list) => list.isEmpty);
        final d = event.start ?? _store.clock();
        events.putIfAbsent(dayKey(d), () => []).add(saved);
        return saved;
      });

  @override
  EventData? removeEvent(String dateKey, int index) => _store.transact('予定を削除', (tx) {
        final events = tx.data.events;
        final list = events[dateKey];
        if (list == null) return null;
        if (index < 0 || index >= list.length) {
          tx.unchanged(); // 開いたままの画面から（もう消えている）。何もしない
          return null;
        }
        final removed = list.removeAt(index);
        if (list.isEmpty) events.remove(dateKey);
        return removed;
      });

  @override
  void addTodo(TodoData todo) => _store.transact('やることを追加', (tx) => _add(tx.data, todo));

  @override
  String newTodoId() => _newId();

  @override
  void toggleTodo(String id) => _store.transact('やることの済みを切り替え', (tx) {
        final todos = tx.data.todos;
        for (final list in todos.values) {
          final i = list.indexWhere((t) => t.id == id);
          if (i < 0) continue;
          final t = list[i];
          list[i] = t.copyWith(completed: !t.completed);
          final all = [for (final l in todos.values) ...l];
          if (t.completed) {
            // 済みを取り消した: 足した次の回を、手を付けていなければ外す
            if (untouchedNextOf(t, all) case final next?) _remove(tx.data, dayKey(next.deadline), next.id);
          } else if (nextOccurrenceOf(t, _store.clock()) case final next? when !all.any((x) => x.id == next.id)) {
            _add(tx.data, next);
          }
          return;
        }
        tx.unchanged();
      });

  @override
  void updateTodo(String oldKey, String id, TodoData Function(TodoData todo) edit) => _store.transact('やることを変更', (tx) {
        final todos = tx.data.todos;
        final list = todos[oldKey];
        final i = list?.indexWhere((t) => t.id == id) ?? -1;
        if (i < 0) return tx.unchanged();
        final edited = edit(list![i]);
        list.removeAt(i);
        if (list.isEmpty) todos.remove(oldKey);
        _add(tx.data, edited);
      });

  @override
  void removeTodo(String dateKey, String id) => _store.transact('やることを削除', (tx) => _remove(tx.data, dateKey, id));

  static void _remove(HouseholdState s, String dateKey, String id) {
    s.todos[dateKey]?.removeWhere((t) => t.id == id);
    if (s.todos[dateKey]?.isEmpty ?? true) s.todos.remove(dateKey);
  }

  static void _add(HouseholdState s, TodoData todo) =>
      s.todos.putIfAbsent(dayKey(todo.deadline), () => []).add(todo);

  @override
  void setCalendarAutoSync(bool on) =>
      _store.transact('カレンダーへの自動書き出し', (tx) => tx.data.calendarAutoSync = on);

  // 💡 そのシフト・予定そのもの（identical）で探す。同じ中身の別のシフトに付けない。
  //   1 件は不変なので、identical なら「書き出しを始めてから変わっていない」も分かる（変わっていたら false＝書き出し直す）
  @override
  bool recordShiftCalendarId(ShiftData shift, String calendarId) => _store.transact('シフトの予定の ID',
      (tx) => _replaceIdentical(tx, tx.data.shifts, shift, () => shift.copyWith(calendarEventId: calendarId)));

  @override
  bool recordEventCalendarId(EventData event, String calendarId) => _store.transact('予定の ID',
      (tx) => _replaceIdentical(tx, tx.data.events, event, () => event.copyWith(calendarEventId: calendarId)));

  @override
  ShiftData? forgetShiftCalendarId(ShiftData shift) {
    final next = shift.copyWith(calendarEventId: null);
    return _store.transact('シフトの予定の ID を外す', (tx) => _replaceIdentical(tx, tx.data.shifts, shift, () => next)) ? next : null;
  }

  @override
  EventData? forgetEventCalendarId(EventData event) {
    final next = event.copyWith(calendarEventId: null);
    return _store.transact('予定の ID を外す', (tx) => _replaceIdentical(tx, tx.data.events, event, () => next)) ? next : null;
  }

  static bool _replaceIdentical<T>(HouseholdTx tx, Map<String, List<T>> boxes, T item, T Function() next) {
    for (final list in boxes.values) {
      final i = list.indexWhere((x) => identical(x, item));
      if (i >= 0) {
        list[i] = next();
        return true;
      }
    }
    tx.unchanged();
    return false;
  }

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
