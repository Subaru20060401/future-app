// GPT 第 7 回レビュー（2026-12-31。対象 2552369）の独自テスト。入力・期待値は元のまま（読むファイルの場所だけ直した）
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart' show debugPrintSynchronously;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../support/household_harness.dart';
import '../support/test_app.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final now = DateTime(2027, 1, 18, 15);
  late HouseholdHarness a;
  Future<void> reload() async {
    await a.store.drain();
    SharedPreferences.resetStatic();
    a = await reloadApp(now);
  }

  int getDue() => a.pendingDraws.fold(0, (v, e) => v + e.amount);
  int getBack() =>
      a.session.calc.pending.overpaidDraws.fold(0, (v, e) => v + e.amount);

  final input = jsonDecode(File('test/fixtures/gpt7/r7_old.json').readAsStringSync()) as Map;
  for (final id in input.keys.cast<String>()) {
    for (final local in [true, false]) {
      test('往復 $id local=$local', () async {
        final row = input[id], p = row['prefs'] as Map;
        a = await fixedApp(
          now,
          prefs: local
              ? {
                  for (final e in p.entries)
                    e.key as String: e.value is List
                        ? List<String>.from(e.value)
                        : e.value as Object,
                }
              : null,
        );
        if (!local) await a.importJson(row['json'] as String);
        await reload();
        final expectView = switch (id.split('-').first) {
          'owe' => [90000, 86000, 4000, 0],
          'paid' => [86000, 86000, 0, 0],
          'returned' =>
            id.endsWith('undoReturn')
                ? [90000, 90000, 0, 2000]
                : id.endsWith('undoOriginal')
                ? [102000, 92000, 10000, 0]
                : [92000, 92000, 0, 0],
          'unknown' => [100000, 100000, 4000, 0],
          'over' => [90000, 90000, 0, 2000],
          'split' => [90000, 85700, 4300, 0],
          'splitPaid' => [85700, 85700, 0, 0],
          'edited' => [87000, 87000, 0, 0],
          'keep' => [90000, 90000, 0, 0],
          'partial' => [96000, 86000, 10000, 0],
          _ => throw StateError(id),
        };
        final v = [a.effectiveBalance, a.thisMonthBalance, getDue(), getBack()];
        debugPrintSynchronously('$id $local $v');
        expect(v, expectView);
      });
    }
  }
}
