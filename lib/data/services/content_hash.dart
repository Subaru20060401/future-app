// 💡 家計データの中身のハッシュ（Phase 6b。設計 docs/architecture-plan.md §15 S3 の 8）。
//   ドライブとそろえたときの中身と、今の中身が同じかを、時刻を使わずに決めるため。
//   ・書き出した日時と形式の番号は中身ではないので見ない
//   ・表のキーの並び順は見ない（読み込み直すと並びが変わることがある）。一覧の並び順は中身のうち
import 'dart:convert';

import 'package:crypto/crypto.dart';

/// 書き出しの表 [export]（JSON にできる形）の中身のハッシュ
String contentHashOf(Map<String, dynamic> export) => sha256
    .convert(utf8.encode(jsonEncode(_sorted({...export}
      ..remove('exportedAt')
      ..remove('version')))))
    .toString();

Object? _sorted(Object? v) => switch (v) {
      Map() => {for (final k in v.keys.map((k) => '$k').toList()..sort()) k: _sorted(v[k])},
      List() => [for (final e in v) _sorted(e)],
      _ => v,
    };
