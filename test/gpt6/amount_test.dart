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
  final now = DateTime(2026, 12, 29, 10), day = DateTime(2026, 12, 10);
  final file = jsonDecode(File('test/fixtures/gpt6/case6.json').readAsStringSync());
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
  void mail(int amt) {
    a.reconcilePayments(
      [
        (
          cardName: '三井OLIVE',
          amount: amt,
          date: day,
          source: PaymentSource.bank,
          sourceId: 's',
          note: '',
        ),
      ],
      since: DateTime(2026, 11),
      mailReceivedAt: {'s': day},
    );
  }

  void dump(String name) {
    debugPrintSynchronously(
      '$name ${view()} allocations=${a.store.state.rowPayments} bank=${a.payments.where((p) => p.sourceId == "s").map((p) => p.amount)}',
    );
  }

  for (final low in [35000, 30000, 25000, 1, 0, -5000]) {
    for (final again in [true, false]) {
      test('確定 40000→$low→40000 再起動=$again', () async {
        a = await fixedApp(now);
        await a.importJson(file['partial']['json'] as String);
        expect(view(), [70000, 60000, 10000]);
        mail(low);
        dump('low $low');
        if (again) {
          await reboot();
          await a.importJson(a.exportJson());
        }
        mail(40000);
        await reboot();
        dump('back $low $again');
        expect(view(), [70000, 60000, 10000]);
      });
    }
  }
  for (final n in [25000, 0, -3000, 35000, 40000]) {
    test('再読込可能 $n', () async {
      a = await fixedApp(now);
      await a.importJson(file['partial']['json'] as String);
      mail(n);
      dump('changed $n');
      final v = view();
      await a.importJson(a.exportJson());
      await reboot();
      expect(view(), v);
    });
  }
}
