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
  void dump(String id) =>
      debugPrintSynchronously('$id view=${view()} rows=${a.payments.length}');
  // 💡 v5・old: GPT が作った見本（いまの版＝e826ef9 → 公開中の版）。v6・old6: 同じ操作を、控え（kept_records.dart）を入れる版で作り直した見本
  for (final (v, o) in [('v5', 'old'), ('v6', 'old6')]) {
  final input = jsonDecode(File('test/fixtures/gpt4/$v.json').readAsStringSync());
  final old = jsonDecode(File('test/fixtures/gpt4/$o.json').readAsStringSync());

  for (final mode in ['new', 'public', 'broken']) {
    test('$v Z1 部分反映後のファイル $mode', () async {
      a = await fixedApp(now);
      final original = jsonDecode(input['partial']['json'] as String);
      if (mode == 'broken') original['rowPayments'] = {'bank:s': '{'};
      final file = mode == 'public'
          ? old['partial-file']['json'] as String
          : jsonEncode(original);
      try {
        await a.importJson(file);
      } catch (e) {
        if (mode == 'broken') {
          debugPrintSynchronously('不正な記録を拒否 $e');
          return;
        }
        rethrow;
      }
      await a.store.drain();
      SharedPreferences.resetStatic();
      a = await reloadApp(now);
      dump(mode);
      expect(view(), [70000, 60000, 60000, 10000]);
    });
  }
  for (final id in ['kept', 'folded', 'paid', 'partial', 'merged', 'lost']) {
    test('$v Z2 空の端末が公開版経由のファイルを読む $id', () async {
      final file = old['$id-sync']['json'] as String;
      a = await fixedApp(now);
      await a.importJson(file);
      await a.store.drain();
      SharedPreferences.resetStatic();
      a = await reloadApp(now);
      dump(id);
      // ⚠️ v5 の kept は、消えた明細の額がどこにも残っていない（控えの無い版が書いた）ので、戻せない。公開したことの無い版どうしの見本
      expect(view(), v == 'v5' && id == 'kept' ? [100000, 100000, 100000] : input[id]['view']);
    });
  }
  }
}
