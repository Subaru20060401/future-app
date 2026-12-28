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

  final old = jsonDecode(File('test/fixtures/gpt6/prior6.json').readAsStringSync());
  late HouseholdHarness a;
  Future<void> reboot() async {
    await a.store.drain();
    SharedPreferences.resetStatic();
    a = await reloadApp(now);
  }

  List<int> view() => [
    a.effectiveBalance,
    a.thisMonthBalance,
    ...(a.pendingDraws.map((x) => x.amount).toList()..sort()),
  ];

  for (final n in [25000, 0, -5000, 40000]) {
    test('4310bd6 が作った形式 6 を開く $n', () async {
      a = await fixedApp(now);
      await a.importJson(old[n.toString()] as String);
      await reboot();
      debugPrintSynchronously('import $n ${view()}');
      expect(view(), n == 40000 ? [70000, 60000, 10000] : [70000, 70000]);
    });
  }
}
