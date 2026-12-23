// 💡 カレンダーへの書き出しを伴う操作の窓口（Phase 5-3）。ViewModel は家計データを Repository で変えるが、
//   「変えたらカレンダー（外部）にも書く」操作だけはここを通す。Repository は外部への副作用をしない決まりなので
//   （戻り値を見て呼び出し側が書き出す）、その段取りを持つ場所が要る。
//   実装は lib/app/calendar_export.dart の CalendarExport（5-4a で AppState から移した段取り。中身は変えていない）
import '../domain/models/calendar_items.dart';
import '../domain/models/shift.dart';
import '../domain/models/workplace.dart';

abstract interface class CalendarLinkedActions {
  /// 勤務先を足す（給料日の予定を書き出す）
  void addWorkplace(Workplace w);

  /// 勤務先を置き換える（まだ来ていない給料日の予定を新しい日へ移す）
  void updateWorkplace(Workplace w);

  /// 勤務先を完全に消す（まだ来ていない給料日の予定をカレンダーから消す）。関係するデータが残っていれば消さずに false
  bool removeWorkplace(String id);

  /// 予定を足す・置き換える（カレンダーにも書く）
  void upsertEvent(EventData event);

  /// 予定を消す（日のキーとその日の何番目か。カレンダーの予定も消す）
  void removeEvent(String dateKey, int index);

  /// シフトを足す（カレンダーにも書く）
  void addShift(DateTime date, ShiftData shift);

  /// 複数日のシフトをまとめて足す（繰り返しの入力。保存は 1 回）
  void addShiftsBulk(Iterable<({DateTime date, ShiftData shift})> entries);

  /// 画像から読み取ったシフトをまとめて足す（給与は勤務先の設定でスナップショット）。戻り値は「元に戻す」に使う
  List<({String dateKey, ShiftData shift})> addShiftsBatch(
    Workplace w,
    Iterable<({DateTime date, DateTime start, DateTime end, int breakMinutes})> items,
  );

  /// まとめて足したものだけを取り消す（元からあったシフトは巻き込まない）。消した件数を返す
  int undoShiftsBatch(List<({String dateKey, ShiftData shift})> added);

  /// シフトを置き換える（ID・書き出した予定の ID は引き継ぐ）
  void updateShift(String dateKey, int index, ShiftData shift);

  /// シフトを消す（カレンダーの予定も消す）
  void removeShift(String dateKey, int index);
}
