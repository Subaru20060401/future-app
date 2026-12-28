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

  for (final restore in [true, false]) {
    test('定期のない旧版を受信。確保額=$restore', () async {
      final text = old['base']['json'] as String;
      a = await fixedApp(now);
      await a.importJson(text);
      if (restore) {
        a.budgetRepository.setReserve(30000);
      }
      a.addSubscription(
        title: '動画',
        amount: 7000,
        payDay: 7,
        method: 'B',
        startMonth: DateTime(2026, 11),
      );
      await reboot();
      expect(a.store.state.reserveAmount, restore ? 30000 : 0);
      expect(view().first, 100000);
      await drive(text);
      await reboot();
      final offered = a.session.setAside.records;
      debugPrintSynchronously(
        'reserve $restore amount=${a.store.state.reserveAmount} offered=${offered != null}',
      );
      if (restore) {
        expect(a.store.state.reserveAmount == 30000 || offered != null, isTrue);
      }
    });
  }
}
