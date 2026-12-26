// 💡 形式 1 の最後の公開版（58d564a）が書く形を作る。形式を上げて項目を足したら、ここが自動で落とす
//   （1 件ずつの行の項目は kRowFieldsAddedIn から。項目ごと新しいものは下の一覧に足す）。
import 'package:my_counter_app/domain/household/newer_fields.dart';

/// 形式 2 以降で足した、項目ごと新しいもの
const keysAddedAfterVersion1 = [
  'salaryReceipts', 'reserveAmount', 'cardTypes', 'chargeLinks', 'settledAt', 'balanceStartedAt', //
  'rowPayments', 'rowTraces', 'keptRows', //
];

/// 書き出しの表 [m] を、形式 1 の版が読んで書き戻した形にする（知らない項目が無い）。⚠️ [m] を書き換える
Map<String, dynamic> toVersion1(Map<String, dynamic> m) {
  m['version'] = 1;
  keysAddedAfterVersion1.forEach(m.remove);
  for (final lists in kRowFieldsAddedIn.values) {
    for (final MapEntry(key: list, value: fields) in lists.entries) {
      for (final row in m[list] as List? ?? const []) {
        fields.forEach((row as Map).remove);
      }
    }
  }
  return m;
}
