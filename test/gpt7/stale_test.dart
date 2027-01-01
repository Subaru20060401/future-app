// GPT 第 7 回レビュー（2026-12-31。対象 2552369）の独自テスト。入力・期待値は元のまま（読むファイルの場所だけ直した）
// ignore_for_file: unused_local_variable, unused_element, unused_import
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
  final billDate = DateTime(2027, 1, 12), cut = DateTime(2026, 12, 29);
  Future<void> start({bool skip = false, int amount = 10000}) async {
    now = DateTime(2026, 12, 3);
    a = await clockApp(() => now);
    a.updateBalance(100000);
    now = DateTime(2027, 1, 18, 12);
    a.setCardPaymentDay('A', 12);
    a.addPayment(cardName: 'A', amount: 10000, date: DateTime(2026, 12, 7));
    final seen = a.pendingDraws.single;

    now = now.add(const Duration(hours: 1));
  }

  void bank(Map<String, int> rows, {String card = 'A', DateTime? received}) {
    a.reconcilePayments(
      [
        for (final e in rows.entries)
          (
            cardName: card,
            amount: e.value,
            date: billDate,
            source: PaymentSource.bank,
            sourceId: e.key,
            note: '',
          ),
      ],
      since: DateTime(2026, 12),
      mailReceivedAt: {for (final id in rows.keys) id: received ?? now},
    );
  }

  for (final n in [10000, 9000]) {
    test('通常の見込み 最終確認中に追加 $n', () async {
      await start();
      final seen = a.pendingDraws.single;
      final ref = a.session.calc.pending.reflectionOf(seen);
      a.addPayment(cardName: 'A', amount: 3000, date: DateTime(2026, 12, 8));
      expect(a.pendingDraws.single.amount, 13000);
      final ok = a.balanceRepository.applyDraw(
        seen,
        reflection: ref,
        actual: n == seen.amount ? null : n,
      );
      debugPrintSynchronously(
        'accepted=$ok balance=${a.effectiveBalance} forecast=${a.thisMonthBalance} pending=${a.pendingDraws.map((e) => e.amount)}',
      );
      expect(ok, isFalse);
    });
  }
}
