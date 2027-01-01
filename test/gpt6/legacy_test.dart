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

  final old = jsonDecode(File('test/fixtures/gpt6/old6probe.json').readAsStringSync());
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
  Future<void> drive(String text) => a.session.runWithDataLock(
    'ドライブ',
    (lock) => a.session.importFromDrive(text, lock: lock),
  );
  for (final n in [30000, 29900, 27000, 20000, 10000, 5000]) {
    for (final dir in [true, false]) {
      for (final kept in [true, false]) {
        test('A処理→明細削除→統合 B=$n 向き=$dir 控え=$kept', () async {
          a = await fixedApp(now);
          final orig = old['seed-$n-$dir']['json'] as String,
              latest = old['remove-$n-$dir']['json'] as String;
          if (kept) {
            await a.importJson(orig);
            await drive(latest);
          } else {
            await a.importJson(latest);
          }
          await reboot();
          debugPrintSynchronously(
            'remove $n $dir $kept ${view()} unsure=${a.store.state.unsureDraws}',
          );
          expect(view(), [70000, 70000 - n, n]);
        });
      }
    }
  }
  for (final method in ['drive', 'manual']) {
    for (final add in [true, false]) {
      test('同じ家計の旧バックアップへ置換 $method $add', () async {
        final text = old['base']['json'] as String;
        a = await fixedApp(now);
        await a.importJson(text);
        expect(view(), [100000, 94000, 6000]);
        if (add) {
          final d = DateTime(2026, 12, 12);
          a.reconcilePayments(
            [
              (
                cardName: '生活デビット',
                amount: 3900,
                date: d,
                source: PaymentSource.usage,
                sourceId: 'd#0',
                note: '',
              ),
            ],
            since: DateTime(2026, 11),
            mailReceivedAt: {'d': d},
          );
          expect(view(), [96100, 90100, 6000]);
        }
        await reboot();
        if (method == 'drive') {
          await drive(text);
        } else {
          await a.importJson(text);
        }
        await reboot();
        debugPrintSynchronously(
          'return $method $add ${view()} rows=${a.payments.length}',
        );
        expect(view(), [100000, 94000, 6000]);
      });
    }
  }
}
