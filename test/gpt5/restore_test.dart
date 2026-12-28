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

  final old = jsonDecode(File('test/fixtures/gpt5/r5_public.json').readAsStringSync());
  final seed = jsonDecode(File('test/fixtures/gpt5/case6.json').readAsStringSync());
  Future<void> reboot() async {
    await a.store.drain();
    SharedPreferences.resetStatic();
    a = await reloadApp(end);
  }

  for (final id in ['kept', 'folded', 'paid', 'partial']) {
    for (final drive in [true, false]) {
      test('K1 旧版で元と違うバックアップを復元後に選択 $id drive=$drive', () async {
        a = await fixedApp(end, prefs: prefs(seed[id]));
        final text = old['replace-$id']['json'] as String;
        if (drive) {
          await a.session.runWithDataLock(
            'ドライブ',
            (key) => a.session.importFromDrive(text, lock: key),
          );
        } else {
          await a.importJson(text);
        }
        await reboot();
        debugPrintSynchronously(
          'K1 $id $drive ${value()} rows=${a.payments.length}',
        );
        expect(
          [value(), a.payments.length],
          [
            [100000, 94000, 6000],
            1,
          ],
        );
      });
    }
  }
  for (final text in [
    'ok',
    '{',
    '{}',
    '{"bank:s":-3000}',
    '{"bank:s":90000}',
    '{"bank:s":30000}',
  ]) {
    test('K2 形式6、部分反映の復元 $text', () async {
      final source = jsonDecode(seed['partial']['json'] as String);
      if (text != 'ok') source['rowPayments'] = {'bank:s': text};
      a = await fixedApp(end);
      a.updateBalance(123456);
      await a.store.drain();
      try {
        await a.importJson(jsonEncode(source));
      } catch (e) {
        debugPrintSynchronously('K2 $text rejected=$e');
        expect(value().first, 123456);
        expect(['ok', '{"bank:s":30000}'].contains(text), isFalse);
        return;
      }
      await reboot();
      debugPrintSynchronously('K2 $text ${value()}');
      expect(value(), [70000, 60000, 10000]);
    });
  }
}
