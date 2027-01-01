// GPT 第 7 回レビュー（2026-12-31。対象 2552369）の独自テスト。入力・期待値は元のまま（読むファイルの場所だけ直した）
import 'package:flutter/material.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:my_counter_app/ui/features/balance/widgets/balance_dialogs.dart';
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

  Future<void> reload() async {
    await a.store.drain();
    SharedPreferences.resetStatic();
    a = await reloadApp(now);
  }

  void pay(int n) {
    expect(
      a.applyDraw(a.pendingDraws.firstWhere((p) => p.amount == n).id, n),
      isTrue,
    );
  }

  void undo(int n) {
    a.undoBalanceEntry(a.balanceHistory.firstWhere((e) => e.amount == n).id);
  }

  int getDue() => a.pendingDraws.fold(0, (v, e) => v + e.amount);
  int getBack() =>
      a.session.calc.pending.overpaidDraws.fold(0, (v, e) => v + e.amount);
  void give() {
    expect(
      a.balanceRepository.returnOverpaid(
        a.session.calc.pending.overpaidDraws.first,
      ),
      isTrue,
    );
  }

  void check(String k, int bal, int end, int due, int back) {
    final got = [a.effectiveBalance, a.thisMonthBalance, getDue(), getBack()];
    debugPrintSynchronously('$k $got');
    expect(got, [bal, end, due, back], reason: k);
  }

  setUpAll(() => initializeDateFormatting('ja_JP', null));
  for (final when in ['after', 'during', 'normal']) {
    testWidgets('差額ダイアログ $when', (t) async {
      await t.runAsync(() async {
        await start();
        bank({'x': 14000});
        await reload();
      });
      await t.pumpWidget(
        hostApp(
          a,
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () =>
                      showDrawDialog(context, a.pendingDraws.single),
                  child: const Text('確認'),
                ),
              ),
            ),
          ),
        ),
      );
      Future<void> tap(String label) async {
        await t.tap(find.text(label));
        await t.pumpAndSettle();
      }

      await tap('確認');
      expect(find.text('4000'), findsOneWidget);
      if (when != 'normal') await t.enterText(find.byType(TextField), '3000');
      await tap('残高から引く…');
      if (when != 'after') {
        bank({'x': 15500});
        await t.pump();
      }
      await tap('引く');
      if (when == 'after') {
        expect(a.effectiveBalance, 87000);
        bank({'x': 15500});
      }
      await t.pumpAndSettle();
      await t.runAsync(() async {
        await a.store.drain();
      });
      if (when == 'after') {
        check('反映後の訂正', 87000, 84500, 2500, 0);
      } else {
        check('最終確認中の訂正', 90000, 84500, 5500, 0);
      }
    });
  }
}
