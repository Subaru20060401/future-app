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

  final seed = jsonDecode(File('test/fixtures/gpt5/made6.json').readAsStringSync());
  final data = jsonDecode(File('test/fixtures/gpt5/through.json').readAsStringSync()) as Map;
  for (final id in data.keys.cast<String>().where((s) => s != 'new')) {
    final kind = id.split('-').first;
    for (final mode in ['direct', 'drive', 'backup']) {
      test('$id $mode', () async {
        final e = data[id];
        if (mode == 'direct') {
          a = await fixedApp(end, prefs: prefs(e));
        } else if (mode == 'backup') {
          a = await fixedApp(end);
          await a.importJson(e['json'] as String);
        } else {
          a = await fixedApp(end, prefs: prefs(seed[kind]));
          await a.session.runWithDataLock(
            'ドライブ',
            (key) => a.session.importFromDrive(e['json'] as String, lock: key),
          );
        }
        await a.store.drain();
        SharedPreferences.resetStatic();
        a = await reloadApp(end);
        final got = value(), u = jsonDecode(a.exportJson())['unsureDraws'];
        debugPrintSynchronously(
          '$id $mode $got rows=${a.payments.length} unsure=$u',
        );
        if (kind == 'skip' && u is Map && u.isNotEmpty) {
          expect(got.skip(2).isNotEmpty, isTrue);
          return;
        }
        expect(got, switch (kind) {
          'control' => [70000, 60000, 10000],
          'skip' => [100000, 90000, 10000],
          'sub' => [70000, 63000, 7000],
          _ => [100000, 94000, 6000],
        });
        if (kind == 'paid' || kind == 'debit') expect(a.payments.length, 1);
      });
    }
  }
}
