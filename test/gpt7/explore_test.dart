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

  for (final reverse in [true, false]) {
    for (final paid in [false, true]) {
      for (final rename in [true, false]) {
        for (final mode in ['one', 'both', 'loss', 'change']) {
          test('分配 $reverse $paid $rename $mode', () async {
            await start();
            final first = reverse ? 'z' : 'x', second = reverse ? 'x' : 'z';
            final one = {first: 6500}, both = {...one, second: 7800};
            if (mode == 'one') bank(one);
            if (mode == 'loss') {
              bank(one);
              bank({});
              bank({second: 7800});
            }
            if (mode == 'change') {
              bank({first: 8000, second: 2700});
              bank({});
            }
            bank(both);
            await reload();
            check('合流', 90000, 85700, 4300, 0);
            if (paid) pay(4300);
            if (rename) a.renameOrMergeCard('A', '生活');
            bank({second: 7800});
            await reload();
            bank(both);
            await reload();
            check('復帰', paid ? 85700 : 90000, 85700, paid ? 0 : 4300, 0);
            if (paid) {
              undo(4300);
              await reload();
              check('差額取消', 90000, 85700, 4300, 0);
            }
            undo(10000);
            await reload();
            check('見込取消', 100000, 85700, 14300, 0);
          });
        }
      }
    }
  }
  for (final n in [1, 499, 500, 2000]) {
    for (final way in [
      'skip',
      'rewrite',
      'normal',
      'forceUnknown',
      'skipAll',
    ]) {
      test('不明 $way $n', () async {
        await start(skip: way != 'rewrite' && way != 'normal');
        if (way == 'rewrite') a.updateBalance(81300);
        bank({'x': 10000 + n});
        await reload();
        final b = way == 'rewrite'
            ? 81300
            : way == 'normal'
            ? 90000
            : 100000;
        check('判定', b, way == 'normal' ? b - n : b, n, 0);
        if (way == 'skipAll') {
          expect(a.balanceRepository.skipDraws(a.pendingDraws), 0);
        } else {
          final total = a.balanceRepository.applyDraws(
            a.pendingDraws,
            reflection: way == 'forceUnknown'
                ? DrawReflection.unknown
                : DrawReflection.likelyNotIncluded,
          );
          expect(total.amount, way == 'normal' ? n : 0);
        }
      });
    }
  }
  for (final way in ['restore', 'undo', 'replace', 'double', 'raise', 'drop']) {
    test('返した後 $way', () async {
      await start();
      bank({'x': 8000});
      check('候補', 90000, 90000, 0, 2000);
      give();
      await reload();
      check('戻し', 92000, 92000, 0, 0);
      if (way == 'restore') await a.importJson(a.exportJson());
      if (way == 'undo') {
        undo(10000);
        check('取り消し禁止', 92000, 92000, 0, 0);
      }
      if (way == 'double') {
        bank({'x': 7000});
        give();
        undo(1000);
        bank({'x': 8000});
      }
      if (way == 'replace') {
        bank({});
        bank({'z': 8000});
      }
      if (way == 'raise') {
        bank({'x': 14000});
        bank({'x': 8000});
      }
      if (way == 'drop') {
        bank({'x': 2100});
        bank({'x': 8000});
      }
      await reload();
      undo(2000);
      await reload();
      check('返金取消', 90000, 90000, 0, 2000);
    });
  }
}
