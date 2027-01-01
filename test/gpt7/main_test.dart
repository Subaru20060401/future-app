// GPT 第 7 回レビュー（2026-12-31。対象 2552369）の独自テスト。入力・期待値は元のまま（読むファイルの場所だけ直した）
// ignore_for_file: unused_element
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

  // 💡 check の順は残高、月末見込み、確認待ち合計、戻す候補の合計。
  for (final mode in ['one', 'all', 'pay', 'limit299']) {
    test('G1 履歴上限後の再取得 $mode', () async {
      await start();
      final both = {'x': 6000, 'y': 8000};
      bank(both);
      final paid = mode == 'pay';
      if (paid) pay(4000);
      final count = mode == 'limit299' ? 299 : 300;
      for (var i = 0; i < count; i++) {
        a.subtractFromBalance(1);
      }
      await reload();
      void verify(String label) => check(
        label,
        (paid ? 86000 : 90000) - count,
        86000 - count,
        paid ? 0 : 4000,
        0,
      );
      verify('取得前');
      bank(mode == 'one' ? {'y': 8000} : {});
      await reload();
      bank(both);
      await reload();
      verify('取得後');
    });
  }
  for (final n in [3000, 4000, 5000]) {
    for (final z in [12000, 15500]) {
      test('G2 差額4000を$nで引き確定が$zに変化', () async {
        await start();
        bank({'x': 14000});
        expect(a.applyDraw(a.pendingDraws.single.id, n), isTrue);
        await reload();
        check('訂正前', 90000 - n, 90000 - n, 0, 0);
        bank({'x': z});
        await reload();
        final left = z - 10000 - n;
        check(
          '訂正後',
          90000 - n,
          90000 - n - (left > 0 ? left : 0),
          left > 0 ? left : 0,
          left < 0 ? -left : 0,
        );
      });
    }
  }
  for (final z in [11999, 12000, 12001]) {
    test('G3 削除したxとは別のzを$zに訂正', () async {
      await start();
      bank({'x': 12000, 'z': 6000});
      expect(a.payments.where((p) => p.source == PaymentSource.bank).length, 2);
      a.removePayment(a.payments.singleWhere((p) => p.sourceId == 'x').id);
      await reload();
      bank({'x': 12000, 'z': z, 'y': 3200});
      await reload();
      final ids = a.payments
          .where((p) => p.source == PaymentSource.bank)
          .map((p) => p.sourceId)
          .toSet();
      debugPrintSynchronously('ID=$ids');
      check('訂正後', 90000, 100000 - z - 3200, z + 3200 - 10000, 0);
      expect(ids, {'z', 'y'});
    });
  }
  test('G4 不明を渡しても一括対象外', () async {
    await start(skip: true);
    bank({'x': 14000});
    await reload();
    check('不明', 100000, 100000, 4000, 0);
    final result = a.balanceRepository.applyDraws(
      a.pendingDraws,
      reflection: DrawReflection.unknown,
    );
    await reload();
    debugPrintSynchronously('result=$result');
    check('一括後', 100000, 100000, 4000, 0);
    expect(result.count, 0);
  });
}
