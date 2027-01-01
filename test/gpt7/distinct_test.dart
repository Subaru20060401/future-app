// GPT 第 7 回レビュー（2026-12-31。対象 2552369）の独自テスト。入力・期待値は元のまま（読むファイルの場所だけ直した）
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
    if (skip) {
      a.skipDraw(seen.id);
    } else {
      expect(a.applyDraw(seen.id, amount), isTrue);
    }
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

  final out = <String, String>{};
  for (final op in ['A', 'B', 'C', 'D']) {
    test('比較 $op', () async {
      await start();
      void trace(String stage) {
        debugPrintSynchronously(
          '$op $stage ${[a.effectiveBalance, a.thisMonthBalance, a.pendingDraws.map((p) => p.amount).toList(), a.payments.where((p) => p.source == PaymentSource.bank).map((e) => "${e.sourceId}=${e.amount}").toList()]}',
        );
      }

      bank({'x': 12000, 'z': 6000});
      trace('異なる2件');
      if (op == 'C' || op == 'D') {
        for (final d in a.pendingDraws.toList()) {
          a.applyDraw(d.id, d.amount);
        }
        trace('処理後');
      }
      a.removePayment(a.payments.singleWhere((p) => p.sourceId == 'x').id);
      trace('xを削除');
      bank({'x': 12000, 'z': 12000, if (op == 'B' || op == 'D') 'y': 3200});
      trace('z訂正');
      debugPrintSynchronously(
        'over=${a.session.calc.pending.overpaidDraws.map((p) => p.amount)}',
      );
      expect(a.payments.where((p) => p.sourceId == 'z').length, 1);
    });
  }
}
