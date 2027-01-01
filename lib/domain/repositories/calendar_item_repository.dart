// 💡 予定とやることの Repository の抽象（設計 §1・§15 A2。実装は lib/data/repositories）。
//   ⚠️ カレンダーへの書き出し（外部への副作用）はここでしない（lib/app の CalendarExport がする）。
//   💡 書き出した予定の ID・置いた日付と内容の記録（家計データ）と、自動書き出しの ON/OFF はここで変える（Phase 4-6f）。
//     作った予定を消すかどうかは戻り値を見て呼び出し側が決める。
import '../models/models.dart';

abstract interface class CalendarItemRepository {
  /// 予定を足す・置き換える（ID で照合。開始日が変わったら入れる日も移す。開始日が無ければ今日）。
  /// 保存した予定を返す（カレンダーの予定の ID は、渡した方に無ければ前のものを引き継ぐ）
  EventData upsertEvent(EventData event);

  /// 新しい予定の ID を採る（保存はしない）
  String newEventId();

  /// その日の [index] 番目の予定を消す。消した予定を返す（その日の予定が無ければ null。そのときも保存する＝以前と同じ。
  /// 位置がもう無ければ、何もしないで null）
  EventData? removeEvent(String dateKey, int index);

  /// やることを期限の日に足す
  void addTodo(TodoData todo);

  /// 新しいやることの ID を採る（保存はしない）
  String newTodoId();

  /// [id] のやることの済み・未済みを切り替える（ID で探す。もう無ければ何もしない＝保存しない）。
  /// くり返しのやることを済みにしたら、次の回を 1 つ足す。取り消したら、手を付けていない次の回を外す（rules/todo_repeat.dart）。
  /// ⚠️ 以前は渡されたやること自体を書き換えていた（画面がモデルを持っている前提。ViewModel はモデルを持たない）
  void toggleTodo(String id);

  /// [oldKey] の日にある [id] のやることに [edit] を当て、（期限が変わったら）新しい期限の日へ移す（保存は 1 回）。
  /// 💡 [edit] は変えた写し（copyWith）を返す。取引の中で呼ぶ（取り込み中なら呼ばずに断る）。
  /// そのやることがもう無ければ（取り込みで置き換わった・消された）何もしない（保存しない）
  void updateTodo(String oldKey, String id, TodoData Function(TodoData todo) edit);

  /// その日の同じ ID のやることを消す
  void removeTodo(String dateKey, String id);

  /// カレンダーへの自動書き出しの ON/OFF（家計データ。全端末で共有）。同じ値でも保存する（以前と同じ）
  void setCalendarAutoSync(bool on);

  /// シフトに書き出した予定の ID を記録する。そのシフトがもうデータに無ければ（取り消し・取り込みで置き換わった）
  /// 何もしないで false（呼び出し側が作った予定を消す）
  bool recordShiftCalendarId(ShiftData shift, String calendarId);

  /// 予定に書き出した予定の ID を記録する。その予定がもうデータに無ければ何もしないで false
  bool recordEventCalendarId(EventData event, String calendarId);

  /// シフト・予定から、書き出した予定の ID を外す（カレンダーから消えたのを確かめたあと。次の書き出しで作り直す）。
  /// 外したものを返す。もうデータに無い・そのあとで変わったなら、何もしないで null
  ShiftData? forgetShiftCalendarId(ShiftData shift);
  EventData? forgetEventCalendarId(EventData event);

  /// 給料日・残高不足などの予定の記録（キー → 予定の ID と、置いた日付・内容）。
  /// [sig] が null なら内容の記録を消す（取り込みで中身が変わった＝やり直しで決め直す）
  void recordSpecialEvent(String key, String calendarId, String? sig);

  /// 給料日・残高不足などの予定の記録を消す（予定そのものを消すかは呼び出し側）。消すものが無ければ何もしない（保存しない）
  void forgetSpecialEvents(Iterable<String> keys);
}
