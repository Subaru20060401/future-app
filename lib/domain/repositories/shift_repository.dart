// 💡 シフトと勤務先の Repository の抽象（設計 §1・§15 A2。実装は lib/data/repositories）。
//   画面（ViewModel）はこれを通して家計データを変える。保存・取り込み中の断り・通知は Store の取引が行う。
//   ⚠️ カレンダーへの書き出し・給料日の予定の作り直し（外部への副作用）はここでしない。戻り値で、呼び出し側が何をすべきか分かるようにする
//     （lib/app の CalendarExport がする）。
import '../models/models.dart';
import '../shifts/shift_csv.dart';

abstract interface class ShiftRepository {
  /// その日のシフトを 1 件足す
  void addShift(DateTime date, ShiftData shift);

  /// 何日ぶんかのシフトをまとめて足す（保存と通知は 1 回）。足したもの（日付のキーとシフト）を返す（取り消しに使う）。
  /// 空なら何もしない
  List<({String dateKey, ShiftData shift})> addShifts(Iterable<({DateTime date, ShiftData shift})> entries);

  /// まとめて足したものだけを取り消す。⚠️ 位置ではなく、そのシフト自体で探す（元からあったシフトを巻き込まない）。
  /// 消したシフトを返す（カレンダーの予定を消すため）。1 件も無ければ何もしない
  List<ShiftData> removeAddedShifts(List<({String dateKey, ShiftData shift})> added);

  /// その日の [index] 番目のシフトを消す。消したシフトを返す（その日のシフトが無ければ null。そのときも保存する＝以前と同じ。
  /// 位置がもう無ければ、何もしないで null）
  ShiftData? removeShift(String dateKey, int index);

  /// その日の [index] 番目のシフトを置き換える。カレンダーの予定 ID とシフトの ID は前のものを引き継ぐ
  /// （編集しても同じシフト）。保存したシフトを返す（位置が無ければ何もしないで null）
  ShiftData? updateShift(String dateKey, int index, ShiftData newShift);

  /// 新しい勤務先の ID を採る（保存はしない）
  String newWorkplaceId();

  /// 勤務先を足す（給料の区間を日付順に並べてから）
  void addWorkplace(Workplace w);

  /// 同じ ID の勤務先を丸ごと置き換える。置き換えたら true（無ければ何もしないで false）。
  /// 💡 退職済みかどうかは変えない（[retireWorkplace]・[restoreWorkplace] だけで変える。開いたままの編集画面の保存で戻らないように）
  bool updateWorkplace(Workplace w);

  /// 退職済みにする（[on]＝その日）。シフト・実給料・受け取っていない給料・給料日の設定は何も変えない（予想も変わらない）。
  /// もう退職済み・勤務先が無いときは何もしないで false
  bool retireWorkplace(String id, DateTime on);

  /// 勤務中に戻す。退職済みでなければ何もしないで false
  bool restoreWorkplace(String id);

  /// 勤務先を完全に消す。⚠️ 関係するデータ（シフト・実給料・受け取りの記録・履歴。workplaceUsageOf）が 1 件でもあれば消さずに null。
  /// 消したら、カレンダーに残っている給料日の予定の記録（予定 ID と、置いた日付・内容）を返す（呼び出し側がカレンダーから消す）
  List<({String calendarId, String? sig})>? removeWorkplace(String id);

  /// 勤務先がもう無いシフト（[missingId]。IncomeCalc.unlinkedShifts）を、本人が選んだ勤務先 [workplaceId] につなぐ。
  /// シフトの名前・時給・手当は変えない。つないだ件数を返す（勤務先がまだある ID・つなぐ先が無いときは何もしないで 0）
  int linkShifts(String missingId, String workplaceId);

  /// シフトの CSV（書き出した形式）を取り込む（中身は lib/domain/shifts/shift_csv.dart）。[replace] なら今のシフトを全部置き換える。
  /// 同じシフトは足さない。新しい勤務先は給与の列から推定した設定で作る。1 行も読めなければ何もしない（保存しない）
  CsvImportResult importShiftsCsv(String text, {bool replace = false});
}
