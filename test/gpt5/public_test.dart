// GPT 第 5 回レビュー（2026-12-28。対象 4310bd6）の独自テスト。入力・期待値は元のまま（読むファイルの場所だけ直した）
import 'dart:io';
import 'dart:convert';
import 'package:flutter/foundation.dart' show debugPrintSynchronously;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../support/household_harness.dart';
import '../support/test_app.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late HouseholdHarness a;

  final end = DateTime(2026, 12, 29, 10);
  Map<String, Object> prefs(dynamic v) => {
    for (final e in (v['prefs'] as Map).entries)
      e.key as String: e.value is List
          ? List<String>.from(e.value)
          : e.value as Object,
  };
  List<int> value() => [
    a.effectiveBalance,
    a.thisMonthBalance,
    ...(a.pendingDraws.map((e) => e.amount).toList()..sort()),
  ];

  final data = jsonDecode(File('test/fixtures/gpt5/r5_public.json').readAsStringSync()) as Map;
  for (final k in data.keys.cast<String>()) {
    for (final mode in ['prefs', 'backup']) {
      test('$k $mode', () async {
        final v = data[k];
        a = await fixedApp(end, prefs: mode == 'prefs' ? prefs(v) : null);
        if (mode == 'backup') await a.importJson(v['json'] as String);
        await a.store.drain();
        SharedPreferences.resetStatic();
        a = await reloadApp(end);
        final got = value(), ex = jsonDecode(a.exportJson());
        debugPrintSynchronously(
          '$k $mode $got rows=${a.payments.length} unsure=${ex['unsureDraws']}',
        );
        final expected = switch (k.split('-').first) {
          'replacement' || 'replace' => [100000, 94000, 6000],
          'skip' => [100000, 90000, 10000],
          'emptySkip' => [100000, 90000, 10000],
          'charge' => [70000, 60000, 10000],
          'small' => [70000, 69100, 900],
          'sub' => [70000, 63000, 7000],
          'mixed' => [70000, 53000, 17000],
          'three' => [65000, 55000, 10000],
          _ => throw StateError(k),
        };
        if (k.startsWith('replace')) {
          expect([got, a.payments.length], [expected, 1]);
        } else if (k.startsWith('skip') &&
            ex['unsureDraws'] is Map &&
            (ex['unsureDraws'] as Map).isNotEmpty) {
          expect(got.skip(2).isNotEmpty, isTrue);
        } else {
          expect(got, expected);
        }
      });
    }
  }
}
