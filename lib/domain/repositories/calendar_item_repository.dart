// 💡 予定とやることの Repository の抽象（設計 §1・§15 A2。実装は lib/data/repositories）。
//   ⚠️ カレンダーへの書き出し（外部への副作用）はここでしない（今は AppState。Phase 6 でカレンダーの同期の Repository へ）。
import '../models/models.dart';

abstract interface class CalendarItemRepository {
  /// 予定を足す・置き換える（ID で照合。開始日が変わったら入れる日も移す。開始日が無ければ今日）
  void upsertEvent(EventData event);

  /// その日の [index] 番目の予定を消す。消した予定を返す（その日の予定が無ければ null。そのときも保存する＝以前と同じ）
  EventData? removeEvent(String dateKey, int index);

  /// やることを期限の日に足す
  void addTodo(TodoData todo);

  /// 済み・未済みを切り替える
  void toggleTodo(TodoData todo);

  /// [oldKey] の日にあった同じ ID のやることを、新しい期限の日へ置き換える（保存は 1 回）
  void updateTodo(String oldKey, TodoData todo);

  /// その日の同じ ID のやることを消す
  void removeTodo(String dateKey, String id);
}
