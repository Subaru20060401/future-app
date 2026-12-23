// 💡 読み取り専用の見え方（HouseholdData）に、家計データ（HouseholdState）の全項目を出しているか。
//   2026-12-23（GPT 第 2 回レビュー A2）から、Store の外に出るのは見え方だけ（保存・書き出しもここから作る）。
//   ⚠️ HouseholdState に項目を足して見え方に足し忘れると、その項目が保存されない
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('家計データの全項目が見え方に出ている', () {
    final state = File('lib/domain/household/household_state.dart').readAsStringSync().split('class HouseholdState')[1];
    final stateFields = {
      for (final m in RegExp(r'^  (?:final |late )?[\w<>, ?]+ (\w+)(?: =|;)', multiLine: true).allMatches(state)) m.group(1)!,
    };
    final data = File('lib/domain/household/household_data.dart').readAsStringSync();
    final viewFields = {
      for (final m in RegExp(r'^  final [\w<>, ?]+ ([a-z]\w+);', multiLine: true).allMatches(data)) m.group(1)!,
    };
    expect(viewFields.difference(stateFields), isEmpty, reason: '見え方にだけある項目');
    expect(stateFields.difference(viewFields), isEmpty, reason: '見え方に出していない項目');
    expect(stateFields.length, 50);
  });
}
