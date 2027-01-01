// 💡 日付から作る文字列のキー（保存のキー・確認待ちの ID に使う）。
//   ⚠️ 形を変えると、保存してある処理済みの記録（handledDrawIds・paidSalaryKeys など）と一致しなくなる。
//     以前の intl の DateFormat('yyyy-MM') と同じ形（年は 4 桁・月は 2 桁で 0 埋め）。

/// 「2026-03」
String monthKey(DateTime d) => '${_pad(d.year, 4)}-${_pad(d.month, 2)}';

/// 「2026-03-05」
String dayKey(DateTime d) => '${monthKey(d)}-${_pad(d.day, 2)}';

/// 「3/5」（明細の表示用。0 埋めしない）
String monthDay(DateTime d) => '${d.month}/${d.day}';

// ════════════ 保存してある文字列を読む ════════════
// 💡 「無い（null）」と「正しい形ではない」を分ける。以前は開始月の「2027-13」を null にしていて、開始前の月にも載る
//   「開始月なし」の定期として黙って取り込んでいた（GPT 再レビュー R3）。年月・日付を読むところは必ずここを使う
//   （開始月・これから足す終了月・請求の月・受け取り済みの月など）。
//   ⚠️ DateTime.parse は「2026-13-45」や「2026-02-30」も繰り上げて読む。正しい日付かの確認には使えない

/// [since] の月まで、今月から何か月さかのぼるか（長くても 1 年。null は 0）
int monthsBackTo(DateTime? since, DateTime now) =>
    since == null ? 0 : ((now.year - since.year) * 12 + now.month - since.month).clamp(0, 12);

/// 「2026-03」を 3/1 に。この形の正しい年月でなければ null
/// ⚠️ null を「無い」として扱わない（保存の値を読むときは [readMonthKey]）
DateTime? parseMonthKey(String s) {
  final m = _month.firstMatch(s);
  if (m == null) return null;
  final month = int.parse(m.group(2)!);
  return month < 1 || month > 12 ? null : DateTime(int.parse(m.group(1)!), month);
}

/// 保存してある年月（無いこともある項目）。無い（null）は null、「2026-03」は 3/1、それ以外は [FormatException]
DateTime? readMonthKey(Object? v) => v == null
    ? null
    : (v is String ? parseMonthKey(v) : null) ?? (throw const FormatException('年月（yyyy-MM）として読めません'));

/// 「2026-03-05」の形の、実際にある日か
bool isDayKey(String s) => s.length == 10 && isStoredDate(s);

/// 保存してある日付・日時（[DateTime.toIso8601String] の形。時刻は無くてもよい）で、実際にある日時か
bool isStoredDate(String s) => _isPlainDate(s) || _isWrittenDate(s);

// いつもの書き方（2026-12-23 ／ 2026-12-23T09:30:00.000 ／ …000000）だけを、文字を直接見て確かめる。違えば false（下で詳しく見る）。
// 💡 保存のたびに全部の明細の日付を見る（unrestorableAt）。正規表現と DateTime.tryParse だけだと、明細 3,000 件で確認の 8 割以上を占めていた
bool _isPlainDate(String s) {
  final n = s.length;
  if (n != 10 && n != 23 && n != 26) return false;
  final year = _digits(s, 0, 4), month = _digits(s, 5, 7), day = _digits(s, 8, 10);
  if (year < 0 || month < 1 || month > 12 || day < 1 || s[4] != '-' || s[7] != '-') return false;
  if (day > 28 && day > DateTime(year, month + 1, 0).day) return false;
  if (n == 10) return true;
  final hour = _digits(s, 11, 13), minute = _digits(s, 14, 16), second = _digits(s, 17, 19);
  return s[10] == 'T' && s[13] == ':' && s[16] == ':' && s[19] == '.' &&
      hour >= 0 && hour < 24 && minute >= 0 && minute < 60 && second >= 0 && second < 60 && _digits(s, 20, n) >= 0;
}

int _digits(String s, int from, int to) {
  var v = 0;
  for (var i = from; i < to; i++) {
    final c = s.codeUnitAt(i) - 0x30;
    if (c < 0 || c > 9) return -1;
    v = v * 10 + c;
  }
  return v;
}

bool _isWrittenDate(String s) {
  final m = _dateTime.firstMatch(s);
  if (m == null) return false;
  int at(int i) => int.parse(m.group(i) ?? '0');
  final month = at(2), day = at(3);
  if (month < 1 || month > 12 || day < 1 || day > DateTime(at(1), month + 1, 0).day) return false;
  return at(4) < 24 && at(5) < 60 && at(6) < 60 && DateTime.tryParse(s) != null;
}

final RegExp _month = RegExp(r'^(\d{4})-(\d{2})$');
final RegExp _dateTime =
    RegExp(r'^(\d{4})-(\d{2})-(\d{2})(?:[T ](\d{2}):(\d{2})(?::(\d{2})(?:\.\d+)?)?(?:Z|[+-]\d{2}:?\d{2})?)?$');

String _pad(int v, int width) => v.toString().padLeft(width, '0');

/// 2 つの日が何日離れているか（時刻は見ない）
int daysApart(DateTime a, DateTime b) =>
    DateTime.utc(a.year, a.month, a.day).difference(DateTime.utc(b.year, b.month, b.day)).inDays.abs();
