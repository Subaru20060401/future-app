// 💡 家計データの中身のハッシュ（Phase 6b）。同じ中身なら同じ、1 円でも違えば違う
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/data/services/content_hash.dart';
import 'package:my_counter_app/domain/household/household_codec.dart';
import 'package:my_counter_app/domain/household/household_state.dart';

import '../domain/household_codec_test.dart' show fullState;

void main() {
  test('書き出した日時・形式の番号・表のキーの並び順は見ない。値・一覧の並び順は見る', () {
    final a = {
      'version': 1,
      'exportedAt': '2026-12-24',
      'm': {'x': 1, 'y': [1, 2]},
      'n': null,
    };
    final same = {
      'n': null,
      'm': {'y': [1, 2], 'x': 1},
      'exportedAt': '2027-01-01',
      'version': 2,
    };
    expect(contentHashOf(same), contentHashOf(a));
    for (final other in [
      {...a, 'n': 0},
      {...a, 'm': {'x': 2, 'y': [1, 2]}},
      {...a, 'm': {'x': 1, 'y': [2, 1]}},
      {...a}..remove('n'),
    ]) {
      expect(contentHashOf(other), isNot(contentHashOf(a)));
    }
    expect(a.containsKey('version'), isTrue, reason: '渡した表は変えない');
  });

  test('全項目の入った家計データを書き出して読み直しても同じ', () {
    final export = HouseholdCodec.toExport(fullState().view());
    final back = jsonDecode(jsonEncode(export)) as Map<String, dynamic>;
    expect(contentHashOf(back), contentHashOf(export));
    final s = HouseholdState();
    HouseholdCodec.readExport(s, back);
    expect(contentHashOf(HouseholdCodec.toExport(s.view())), contentHashOf(export));
  });
}
