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
bool isStoredDate(String s) {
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
