import 'package:flutter/foundation.dart' show debugPrintSynchronously;
import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'support/household_harness.dart';
import 'support/test_app.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final now = DateTime(2026, 12, 29, 10);
  final data =
      jsonDecode(File('test/legacy_mock.json').readAsStringSync()) as Map;
  for (final entry in data.entries) {
    final key = entry.key as String;
    for (final local in [true, false]) {
      test('公開版からの移行 $key ${local ? "端末" : "ファイル"}', () async {
        final pref = <String, Object>{
          for (final e in (entry.value['prefs'] as Map).entries)
            e.key as String: e.value is List
                ? List<String>.from(e.value)
                : e.value as Object,
        };
        final a = await fixedApp(now, prefs: local ? pref : null);
        if (!local) await a.importJson(entry.value['json'] as String);
        List<int> view(HouseholdHarness s) => [
          s.effectiveBalance,
          s.thisMonthBalance,
          s.nextMonthBalance,
          ...s.pendingDraws.map((x) => x.amount),
        ];
        final before = view(a);
        await a.store.drain();
        SharedPreferences.resetStatic();
        final b = await reloadApp(now);
        final after = view(b);
        debugPrintSynchronously('Case $key local=$local $before -> $after');
        expect(after, before);
        expect(before, switch (key) {
          'rename' => [95000, 95000, 92000],
          'pre' => [100000, 100000, 100000],
          'partial' => [97000, 90000, 90000, 7000],
          'paidbank' || 'gonebank' => [97000, 97000, 97000],
          'same' => [89000, 89000, 89000],
          'mixed' => [91000, 91000, 91000],
          _ => [92000, 92000, 92000],
        });
      });
    }
  }
}
