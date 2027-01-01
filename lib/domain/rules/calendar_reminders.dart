// 💡 カレンダーへ書き出す予定の通知の決まり（Phase 5-4a で app_state.dart から移した。中身は以前のまま）。
//   ⚠️ lib/domain なので dart:* と lib/domain だけを import する

// 💡 シフトの通知をいつ出すか（Googleカレンダーの通知として書き出す）
enum ShiftReminder {
  calendarDefault, // カレンダーの既定のまま（以前の動き）
  none, // 通知しない
  hourBefore, // 1時間前
  eveningBefore, // 前日の21時
  both, // 前日の21時と1時間前
}

// 💡 シフトの開始時刻から、カレンダーの通知（開始の何分前か）を決める。
//   null＝カレンダーの既定に任せる、空＝通知しない。
List<int>? shiftReminderMinutes(ShiftReminder mode, DateTime start) {
  int evening() => start
      .difference(DateTime(start.year, start.month, start.day - 1, 21))
      .inMinutes;
  switch (mode) {
    case ShiftReminder.calendarDefault:
      return null;
    case ShiftReminder.none:
      return const [];
    case ShiftReminder.hourBefore:
      return const [60];
    case ShiftReminder.eveningBefore:
      return [evening()];
    case ShiftReminder.both:
      return [evening(), 60];
  }
}

// 💡 残高不足の通知の時刻（終日の予定なので「その日の0時から何分前か」）。
//   3日前の9時と前日の9時。ずらす・入金するなどの手を打てる余裕を持たせる。
const List<int> kShortfallReminderMinutes = [3 * 1440 - 9 * 60, 1440 - 9 * 60];
