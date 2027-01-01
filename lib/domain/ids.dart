// 💡 ID の採番（Domain は時計を読まないので、時刻ではなく乱数＋連番で一意にする）。
//   形は以前と同じ「接頭辞-数字-連番」（例: sh-123456789012345-0）。ID の中身を読むコードは無い（文字列として比べるだけ）。
//   ⚠️ 以前は DateTime.now() のマイクロ秒を使っていた。Domain の決まり（DateTime.now() を読まない）に合わせて変えた。
//     起動ごとに 48 ビットの乱数を 1 つ選び、その起動の中では連番で区別する（別の起動・別の端末と重なる確率は無視できる）。
import 'dart:math';

abstract final class Ids {
  static final int _session = _newSession();
  static int _seq = 0;

  static int _newSession() {
    final r = Random.secure();
    // 48 ビット（Web の数値でも正確に表せる範囲）
    return r.nextInt(1 << 24) * (1 << 24) + r.nextInt(1 << 24);
  }

  /// 一意な数字の部分（例: 123456789012345-0）
  static String unique() => '$_session-${_seq++}';

  /// 接頭辞つきの ID（例: sh-123456789012345-0）
  static String next(String prefix) => '$prefix-${unique()}';
}
