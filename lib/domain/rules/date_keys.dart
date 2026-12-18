// 💡 日付から作る文字列のキー（保存のキー・確認待ちの ID に使う）。
//   ⚠️ 形を変えると、保存してある処理済みの記録（handledDrawIds・paidSalaryKeys など）と一致しなくなる。
//     以前の intl の DateFormat('yyyy-MM') と同じ形（年は 4 桁・月は 2 桁で 0 埋め）。

/// 「2026-03」
String monthKey(DateTime d) => '${_pad(d.year, 4)}-${_pad(d.month, 2)}';

/// 「2026-03-05」
String dayKey(DateTime d) => '${monthKey(d)}-${_pad(d.day, 2)}';

/// 「3/5」（明細の表示用。0 埋めしない）
String monthDay(DateTime d) => '${d.month}/${d.day}';

String _pad(int v, int width) => v.toString().padLeft(width, '0');
