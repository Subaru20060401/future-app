// 💡 2 つの家計データの違い（ドライブ同期で「どちらを残すか」を選ぶときに見せる。Phase 6b）。
//   何が違うかが分からないまま選ぶと、残したかった方を消してしまう。違うところだけを、種類ごとに 1 行で出す
import 'dart:convert';

import 'backup_format.dart';
import 'household_codec.dart';
import 'household_data.dart';
import 'household_state.dart';

/// 種類ごとの違い
class HouseholdDiffLine {
  const HouseholdDiffLine(this.label, this.a, this.b, {this.isMoney = false});
  final String label;

  /// 金額（[isMoney]）か件数。件数が同じなら、中身だけが違う
  final int a;
  final int b;
  final bool isMoney;
}

/// 違うところの一覧。[otherDiffers]: 1 行にまとめていないもの（細かい設定・済ませた印など）にも違いがある
typedef HouseholdDiff = ({List<HouseholdDiffLine> lines, bool otherDiffers});

/// この端末の [local] と、ドライブの中身 [remoteJson] の違い。ドライブの中身を読めなければ null（選ぶこと自体はできる）
HouseholdDiff? diffWithBackup(HouseholdData local, String remoteJson) {
  try {
    final backup = parseHouseholdBackup(remoteJson);
    // 💡 以前の版のアプリが捨てた項目は、取り込むときに戻る。違いには数えない
    return diffHouseholds(local, (backup.withFieldsKeptFrom(local) ?? backup).toState(HouseholdState()).view());
  } on FormatException {
    return null;
  }
}

/// [a] と [b] の違うところ
HouseholdDiff diffHouseholds(HouseholdData a, HouseholdData b) {
  final x = HouseholdCodec.toExport(a), y = HouseholdCodec.toExport(b);
  final shown = <String>{};

  bool differs(Iterable<String> keys) {
    shown.addAll(keys);
    return keys.any((k) => jsonEncode(x[k]) != jsonEncode(y[k]));
  }

  int count(Map<String, Object?> m, Iterable<String> keys) => keys.fold(
      0,
      (n, k) => n + switch (m[k]) {
            final List l => l.length,
            // 日ごとの箱（シフト・予定・ToDo）は中の件数
            final Map d => d.values.fold<int>(0, (n, v) => n + (v is List ? v.length : 1)),
            _ => 0,
          });

  final lines = [
    for (final (label, key) in const [('口座の残高', 'currentBalance'), ('財布の現金', 'walletCash')])
      if (differs([key])) HouseholdDiffLine(label, x[key] as int, y[key] as int, isMoney: true),
    for (final (label, keys) in const [
      ('シフト', ['shifts']),
      ('勤務先', ['workplaces']),
      ('カードの明細', ['payments']),
      ('分割払い・ローン', ['installments', 'loans']),
      ('定期支払い', ['subscriptions']),
      ('予定の入金・支出', ['plannedIncomes', 'plannedExpenses']),
      ('入出金の履歴', ['balanceHistory']),
      ('予定・ToDo', ['events', 'todos']),
    ])
      if (differs(keys)) HouseholdDiffLine(label, count(x, keys), count(y, keys)),
  ];
  return (lines: lines, otherDiffers: differs([for (final k in x.keys) if (!shown.contains(k)) k]));
}
