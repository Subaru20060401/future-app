// 💡 予定とやることの Repository（Phase 4-6b。AppState の同じ名前のメソッドの本文を移した）。
//   家計データは Store の取引（transact）の中でだけ変える。保存するかどうかは以前と同じ（shift_repository_local.dart の冒頭）。
import '../../domain/models/models.dart';
import '../../domain/repositories/calendar_item_repository.dart';
import '../../domain/rules/date_keys.dart';
import '../stores/household_store.dart';

class CalendarItemRepositoryLocal implements CalendarItemRepository {
  CalendarItemRepositoryLocal(this._store);

  final HouseholdStore _store;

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
  void toggleTodo(TodoData todo) => _store.transact('やることの済みを切り替え', (tx) {
        todo.completed = !todo.completed;
      });

  @override
  void updateTodo(String oldKey, TodoData todo) => _store.transact('やることを変更', (tx) {
        final todos = tx.data.todos;
        todos[oldKey]?.removeWhere((t) => t.id == todo.id);
        if (todos[oldKey]?.isEmpty ?? false) todos.remove(oldKey);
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
}
