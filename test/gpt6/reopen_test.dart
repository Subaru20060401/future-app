// GPT 第 6 回レビュー（2026-12-28。対象 1441509）の独自テスト。入力・期待値は元のまま（読むファイルの場所だけ直した）
import 'dart:io';
import 'dart:convert';
import 'package:flutter/foundation.dart' show debugPrintSynchronously;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../support/household_harness.dart';
import '../support/test_app.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final now = DateTime(2026, 12, 29, 10);

  final old = jsonDecode(File('test/fixtures/gpt6/return6.json').readAsStringSync());
  late HouseholdHarness a;
  List<int> view() => [
    a.effectiveBalance,
    a.thisMonthBalance,
    ...(a.pendingDraws.map((x) => x.amount).toList()..sort()),
  ];
  Map<String, Object> prefs(dynamic m) => {
    for (final e in (m['prefs'] as Map).entries)
      e.key as String: e.value is List
          ? List<String>.from(e.value)
          : e.value as Object,
  };

  for (final extra in [true, false]) {
    test('同一家計の古い版への復元後に起動 $extra', () async {
      a = await fixedApp(now, prefs: prefs(old['restored-$extra']));
      await a.store.drain();
      SharedPreferences.resetStatic();
      a = await reloadApp(now);
      debugPrintSynchronously(
        'restored-$extra ${view()} count=${a.payments.length}',
      );
      expect(view(), [100000, 94000, 6000]);
    });
  }
}
