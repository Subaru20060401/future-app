// GPT 第 4 回レビュー（2026-12-26。対象 e826ef9）の独自テスト。入力は元のまま（読むファイルの場所だけ直した）。期待値を変えた所には理由を書いてある
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart' show debugPrintSynchronously;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../support/household_harness.dart';
import '../support/test_app.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late DateTime now;
  late HouseholdHarness a;
  DateTime dec(int d, [int h = 0]) => DateTime(2026, 12, d, h);
  now = dec(29, 10);
  List<int> view() => [
    a.effectiveBalance,
    a.thisMonthBalance,
    a.nextMonthBalance,
    ...(a.pendingDraws.map((x) => x.amount).toList()..sort()),
  ];
  Map<String, Object> prefs(dynamic e) => {
    for (final k in (e['prefs'] as Map).entries)
      k.key as String: k.value is List
          ? List<String>.from(k.value)
          : k.value as Object,
  };
  void dump(String id) =>
      debugPrintSynchronously('$id view=${view()} rows=${a.payments.length}');
  final input = jsonDecode(File('test/fixtures/gpt4/rename_case.json').readAsStringSync());

  for (final n in ['rename', 'mergeA', 'mergeB']) {
    for (final local in [true, false]) {
      test('Z4 純粋な公開版の1件処理と改名 $n local=$local', () async {
        final item = input[n];
        a = await fixedApp(now, prefs: local ? prefs(item) : null);
        if (!local) await a.importJson(item['json'] as String);
        await a.store.drain();
        SharedPreferences.resetStatic();
        a = await reloadApp(now);
        dump('Z4 $n local=$local');
        expect(
          view(),
          n == 'mergeB'
              ? [90000, 60000, 60000, 30000]
              : [70000, 60000, 60000, 10000],
        );
      });
    }
  }
}
