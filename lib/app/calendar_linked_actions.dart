// 💡 カレンダーへの書き出しを伴う操作の窓口（Phase 5-3）。ViewModel は家計データを Repository で変えるが、
//   「変えたらカレンダー（外部）にも書く」操作だけはここを通す。Repository は外部への副作用をしない決まりなので
//   （戻り値を見て呼び出し側が書き出す）、その段取りを持つ場所が要る。
//   ⚠️ 移行中: 段取りの中身（取り込み中は待つ・世代を比べてやり直す・給料日の予定の作り直し）はまだ AppState にある。
//     ここではその同じメソッドを呼ぶだけ（中身は変えない）。5-4 で段取りを AppState の外へ移し、この実装を差し替える
import '../app_state.dart';

abstract interface class CalendarLinkedActions {
  /// 勤務先を足す（給料日の予定を書き出す）
  void addWorkplace(Workplace w);

  /// 勤務先を置き換える（まだ来ていない給料日の予定を新しい日へ移す）
  void updateWorkplace(Workplace w);

  /// 勤務先を消す（まだ来ていない給料日の予定をカレンダーから消す）
  void removeWorkplace(String id);

  /// 予定を足す・置き換える（カレンダーにも書く）
  void upsertEvent(EventData event);
}

/// 移行中の実装（AppState の同じ名前のメソッドを呼ぶ）
class AppStateCalendarLinkedActions implements CalendarLinkedActions {
  AppStateCalendarLinkedActions(this._app);

  final AppState _app;

  @override
  void addWorkplace(Workplace w) => _app.addWorkplace(w);

  @override
  void updateWorkplace(Workplace w) => _app.updateWorkplace(w);

  @override
  void removeWorkplace(String id) => _app.removeWorkplace(id);

  @override
  void upsertEvent(EventData event) => _app.upsertEvent(event);
}
