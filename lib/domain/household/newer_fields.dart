// 💡 後の版で足した項目を、以前の版のアプリが保存し直しても失わないようにする（Phase 6b。設計 docs/architecture-plan.md §15 A7）。
//   以前の版は知らない項目を読まずに捨て、ドライブ・端末の保存へ書き戻す（例: 退職済みの日が消え、勤務中に戻る）。
//   以前の版には**その項目を変える手段が無い**ので、同じ ID の行があれば、控えの値をそのまま戻してよい（推測ではない）。
//   ・行が無くなっていれば戻さない（以前の版で削除した）
//   ・行にその項目があれば触らない（この版以降が書いた）
//   ⚠️ 1 件ずつの行に項目を足したら、[kRowFieldsAddedIn] に形式の番号と一緒に足す（足し忘れは test/domain/newer_fields_test.dart が見つける）

/// 形式の番号 → 一覧の名前（書き出しの項目名）→ その番号で行に足した項目。行は `id` で見分ける
const Map<int, Map<String, List<String>>> kRowFieldsAddedIn = {
  2: {
    'workplaces': ['retiredOn'],
    'balanceHistory': ['paidSalaryKey', 'receivedPlannedKey', 'recordOnly', 'salaryBefore', 'salaryPayMonth'],
  },
  3: {
    'subscriptions': ['endMonth'],
    'installments': ['sourceIds'],
  },
};

// 控えを戻すと、行のほかの項目と食い違うか。
// 💡 以前の版は、終了月を知らないまま開始月を変えられる。終了月より後に開始し直したのなら、前の終了月はもう当てはまらない
//   （戻すと、どの月にも載らない定期になり、予想から黙って消える）
bool _contradicts(String field, Object? value, Map row) {
  final start = row['startMonth'];
  return field == 'endMonth' && value is String && start is String && value.compareTo(start) < 0;
}

/// 控え: 一覧の名前 → 行の ID → 項目 → 値
typedef RowFields = Map<String, Map<String, Map<String, Object?>>>;

/// 書き出しの表 [export] から、形式 [olderThan] より前の版が捨てる項目だけを抜き出す（あるものだけ）
RowFields rowFieldsUnknownTo(int olderThan, Map<String, Object?> export) {
  final out = <String, Map<String, Map<String, Object?>>>{};
  for (final MapEntry(key: added, value: lists) in kRowFieldsAddedIn.entries) {
    if (added <= olderThan) continue;
    for (final MapEntry(key: list, value: fields) in lists.entries) {
      for (final row in export[list] as List? ?? const []) {
        final id = (row as Map)['id'];
        final found = {for (final f in fields) if (row[f] != null) f: row[f] as Object?};
        if (id is String && found.isNotEmpty) (out[list] ??= {}).putIfAbsent(id, () => {}).addAll(found);
      }
    }
  }
  return out;
}

/// 控え [kept] のうち、形式 [version] の版が知らない項目だけ（知っている版が書いた「無い」は、本人が消したもの）
RowFields rowFieldsAddedAfter(int version, RowFields kept) {
  bool isAfter(String list, String field) => kRowFieldsAddedIn.entries.any((e) => e.key > version && (e.value[list]?.contains(field) ?? false));
  return {
    for (final MapEntry(key: list, value: rows) in kept.entries)
      list: {
        for (final MapEntry(key: id, value: fields) in rows.entries)
          id: {for (final e in fields.entries) if (isAfter(list, e.key)) e.key: e.value},
      },
  };
}

/// 一覧 [list] の行 [rows]（JSON の形）に、控えの項目を戻す。何か戻したら true。⚠️ 行の中身を書き換える
bool restoreRowFields(String list, List<dynamic> rows, RowFields kept) {
  final fields = kept[list];
  if (fields == null) return false;
  var changed = false;
  for (final row in rows) {
    if (row is! Map) continue;
    for (final MapEntry(:key, :value) in (fields[row['id']] ?? const <String, Object?>{}).entries) {
      if (row[key] != null || _contradicts(key, value, row)) continue;
      row[key] = value;
      changed = true;
    }
  }
  return changed;
}

/// 端末に保存した控えを読む（無い・読めなければ空。⚠️ 例外にしない。控えが壊れていても家計データは読む）
RowFields readRowFields(Object? json) {
  try {
    return {
      for (final MapEntry(key: list, value: rows) in (json as Map).entries)
        '$list': {
          for (final MapEntry(key: id, value: fields) in (rows as Map).entries) '$id': Map<String, Object?>.from(fields as Map),
        },
    };
  } catch (_) {
    return const {};
  }
}
