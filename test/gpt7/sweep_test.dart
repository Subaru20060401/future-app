// GPT 第 7 回レビュー（2026-12-31。対象 2552369）の独自テスト。入力・期待値は元のまま（読むファイルの場所だけ直した）
// ignore_for_file: unused_local_variable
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

  for (final n in [5000, 8000, 12000, 14000]) {
    for (final op in ['wait', 'process', 'twice', 'discard', 'undo']) {
      test('確定の訂正 $n $op', () async {
        await start();
        bank({'x': n});
        void process() {
          if (getBack() > 0) {
            give();
          } else if (getDue() > 0) {
            pay(a.pendingDraws.first.amount);
          }
        }

        if (op != 'wait') {
          process();
        }
        if (op == 'twice' || op == 'undo') {
          bank({'x': n + 1300});
          process();
          if (op == 'undo') undo(1300);
        }
        if (op == 'discard') {
          a.removePayment(a.payments.singleWhere((p) => p.sourceId == 'x').id);
        }
        await reload();
        final key = op == 'discard' ? 'z' : 'x';
        final bal = a.effectiveBalance;
        final failures = <String>[];
        void look(Map<String, int> m) {
          bank(m);
          final sum = m.values.fold(0, (x, y) => x + y);
          final trueEnd = 100000 - sum;
          if (a.effectiveBalance != bal ||
              bal - getDue() + getBack() != trueEnd ||
              a.thisMonthBalance != bal - getDue()) {
            failures.add(
              '$m bal=$bal forecast=${a.thisMonthBalance} due=${getDue()} over=${getBack()} expected=$trueEnd',
            );
          }
        }

        for (final b in [6000, 14500, 12000, 8000]) {
          look({key: b});
          look({key: b, 'y': 3200});
          look({key: b, 'y': 3200, 'r': -1100});
          look({key: b, 'y': 3200});
          look({key: b, 'r': -2000});
          look({key: b});
        }
        if (failures.isNotEmpty)
          debugPrintSynchronously(
            'ERR $n $op ${failures.length} ${failures.first}',
          );
        expect(failures, isEmpty);
      });
    }
  }
  for (final n in [6000, 10000, 14000]) {
    for (final m in [4500, 12000]) {
      test('二通目が先に消える $n $m', () async {
        await start();
        bank({'x': n, 'y': m});
        await reload();
        for (final d in a.pendingDraws.toList()) {
          pay(d.amount);
        }
        for (final o in a.session.calc.pending.overpaidDraws.toList()) {
          give();
        }
        final end = 100000 - n - m;
        check('精算', end, end, 0, 0);
        bank({'x': n});
        bank({});
        await reload();
        bank({'y': m});
        bank({'x': n, 'y': m});
        await reload();
        check('再出現', end, end, 0, 0);
      });
    }
  }
}
