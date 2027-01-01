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
  DateTime nov(int d) => DateTime(2026, 11, d);
  DateTime dec(int d, [int h = 0]) => DateTime(2026, 12, d, h);
  now = dec(29, 10);
  const ids = [
    'kept',
    'folded',
    'paid',
    'partial',
    'lost',
    'normal',
    'merged',
    'undo',
  ];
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
  // 💡 v5・old: GPT が作った見本（いまの版＝e826ef9 → 公開中の版）。v6・old6: 同じ操作を、控え（kept_records.dart）を入れる版で作り直した見本
  for (final (v, o) in [('v5', 'old'), ('v6', 'old6')]) {
  final input = jsonDecode(File('test/fixtures/gpt4/$v.json').readAsStringSync());
  final old = jsonDecode(File('test/fixtures/gpt4/$o.json').readAsStringSync());
  for (final id in ids) {
    for (final mode in ['save', 'sync', 'file']) {
      test('$v 往復 $id $mode', () async {
        final entry = old['$id-$mode'];
        a = await fixedApp(
          now,
          prefs: prefs(mode == 'file' ? input[id] : entry),
        );
        if (mode == 'file') {
          await a.session.runWithDataLock(
            'ドライブ',
            (lock) =>
                a.session.importFromDrive(entry['json'] as String, lock: lock),
          );
        }
        await a.store.drain();
        SharedPreferences.resetStatic();
        a = await reloadApp(now);
        dump('$id-$mode');
        final wanted = <String, List<int>>{
          // ⚠️ v5 の kept は、消えた明細の額がどこにも残っていない（控えの無い版が書いた）ので、戻せない。公開したことの無い版どうしの見本
          'kept': v == 'v5' && mode == 'sync' ? [100000, 100000, 100000] : [97000, 97000, 97000],
          'folded': [92000, 92000, 92000],
          'paid': [97000, 97000, 97000],
          'normal': [100000, 97000, 97000, 3000],
          'lost': [100000, 96000, 95000, 1000, 3000],
          'partial': [70000, 60000, 60000, 10000],
          'merged': [70000, 60000, 60000, 10000],
          'undo': mode == 'sync'
              ? [70000, 60000, 60000, 10000]
              : [60000, 60000, 60000],
        };
        if (id == 'lost') {
          final before = view();
          a.reconcilePayments(
            [
              (
                cardName: 'A',
                amount: 4000,
                date: dec(10),
                source: PaymentSource.bank,
                sourceId: 'a',
                note: '',
              ),
            ],
            since: nov(1),
            mailReceivedAt: {'a': dec(10)},
          );
          dump('再取得');
          expect(view(), [100000, 96000, 95000, 4000]);
          expect(before, wanted[id]);
        } else {
          expect(view(), wanted[id]);
        }
      });
    }
  }
  }
}
