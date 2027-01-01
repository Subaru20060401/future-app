// GPT 第 7 回レビュー（2026-12-31。対象 2552369）の独自テスト。入力・期待値は元のまま（読むファイルの場所だけ直した）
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

  for (final mode in ['skip', 'reenter', 'normal']) {
    for (final loss in [true, false]) {
      for (final first in [true, false]) {
        test('一部だけ先に届く $mode $loss $first', () async {
          await start(skip: mode == 'skip');
          if (mode == 'reenter') {
            a.updateBalance(82000);
          }
          final all = first ? {'x': 6000, 'y': 4500} : {'y': 4500, 'x': 6000};
          bank({all.keys.first: all.values.first});
          if (loss) bank({});
          bank(all);
          await reload();
          final bal = mode == 'normal'
              ? 90000
              : mode == 'skip'
              ? 100000
              : 82000;
          check('2通', bal, mode == 'normal' ? 89500 : bal, 500, 0);
          final p = a.session.calc.pending;
          expect(p.isUnsureDifference(a.pendingDraws.single), mode != 'normal');
          if (mode != 'normal') {
            expect(a.balanceRepository.skipDraws(a.pendingDraws), 0);
          }
        });
      }
    }
  }
  for (final n in [1000, 3000, 4000, 5000]) {
    for (final changed in [11500, 13000, 15500]) {
      test('差額の手入力 $n 後の訂正 $changed', () async {
        await start();
        bank({'x': 14000});
        expect(a.applyDraw(a.pendingDraws.single.id, n), isTrue);
        await reload();
        bank({'x': changed});
        await reload();
        final gap = changed - 10000 - n;
        check(
          '手入力後',
          90000 - n,
          90000 - n - (gap > 0 ? gap : 0),
          gap > 0 ? gap : 0,
          gap < 0 ? -gap : 0,
        );
      });
    }
  }
  for (final kind in ['rename', 'merge', 'fresh', 'afterReturn', 'afterOnly']) {
    test('返金取消と改名 $kind', () async {
      await start();
      bank({'x': 7200});
      give();
      await reload();
      if (kind == 'merge') {
        a.setCardPaymentDay('B', 12);
      }
      if (kind == 'rename' || kind == 'merge') {
        a.renameOrMergeCard('A', 'B');
      }
      if (kind == 'fresh') {
        bank({});
        bank({'y': 7200});
      }
      if (kind == 'afterReturn') {
        bank({'x': 5200});
        give();
        undo(2800);
        check('二度返金', 92000, 92000, 0, 2800);
        undo(2000);
        check('返金両方取消', 90000, 90000, 0, 4800);
        return;
      }
      if (kind == 'afterOnly') {
        bank({'x': 11500});
        pay(4300);
      }
      undo(2800);
      await reload();
      if (kind == 'afterOnly') {
        check('追加後に取消', 85700, 85700, 0, 2800);
      } else {
        check('取消', 90000, 90000, 0, 2800);
      }
    });
  }
  for (final late in [-1, 0, 1]) {
    test('導入日 $late', () async {
      await start();
      bank({'x': 14000}, received: cut.add(Duration(seconds: late)));
      await reload();
      check('cut', 90000, late < 0 ? 90000 : 86000, late < 0 ? 0 : 4000, 0);
    });
  }
}
