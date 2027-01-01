// GPT 第 7 回レビュー（2026-12-31。対象 2552369）の独自テスト。入力・期待値は元のまま（読むファイルの場所だけ直した）
import 'package:flutter/foundation.dart' show debugPrintSynchronously;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../support/household_harness.dart';
import '../support/test_app.dart';

// GPT 自身が、成り立たない仮定として外した 3 件: 済んだ確定のメールが見えなくなっただけで、別のメールがその代わりだと決めている（本人が消して、
// 別の確定が届いたときは 'remove'）
const _invalid = 'GPT のレビュー本文で、不具合に数えないとされた仮定';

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

  for (final n in [3000, 4000, 5000]) {
    for (final mode in ['new', 'both', 'paid', 'remove', 'round']) {
      test('別の確定 $n $mode', () async {
        await start();
        bank({'x': 14000});
        expect(a.applyDraw(a.pendingDraws.single.id, n), isTrue);
        await reload();
        if (mode == 'new') bank({});
        if (mode == 'remove') {
          a.removePayment(a.payments.singleWhere((p) => p.sourceId == 'x').id);
        }
        if (mode == 'round') {
          await a.importJson(a.exportJson());
        }
        if (mode == 'paid') {
          bank({'x': 12000});
          if (getBack() > 0) {
            give();
            check('返金', 88000, 88000, 0, 0);
          }
        }
        if (mode == 'both') {
          bank({'x': 14000, 'z': 1500});
        } else {
          bank({mode == 'round' || mode == 'paid' ? 'x' : 'z': 15500});
        }
        await reload();
        debugPrintSynchronously('alloc=${a.store.state.rowPayments}');
        final b = mode == 'paid' ? 88000 : 90000 - n;
        check('訂正', b, 84500, b - 84500, 0);
      }, skip: mode == 'new' ? _invalid : null);
    }
  }
  for (final skip in [false, true]) {
    for (final lim in [0, 299, 300]) {
      test('境目 $skip $lim', () async {
        await start(skip: skip);
        final m = {'x': 6000, 'y': 8000};
        bank(m);
        for (var i = 0; i < lim; i++) {
          a.subtractFromBalance(1);
        }
        bank({});
        bank(m);
        await reload();
        check(
          '2通',
          (skip ? 100000 : 90000) - lim,
          (skip ? 100000 : 86000) - lim,
          4000,
          0,
        );
      });
    }
  }
  for (final y in [false, true]) {
    test('別のIDの訂正 $y', () async {
      await start();
      bank({'x': 12000});
      pay(2000);
      a.removePayment(a.payments.singleWhere((p) => p.sourceId == 'x').id);
      bank({'z': 6000});
      expect(a.payments.any((p) => p.sourceId == 'z'), isTrue);
      bank({'z': 12000, if (y) 'y': 3200});
      await reload();
      debugPrintSynchronously('ids=${a.payments.map((p) => p.sourceId)}');
      check('zの訂正', 88000, y ? 84800 : 88000, y ? 3200 : 0, 0);
      expect(a.payments.any((p) => p.sourceId == 'z'), isTrue);
    });
  }
}
