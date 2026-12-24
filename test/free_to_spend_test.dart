// 💡 自由に使える金額（Phase 7b。設計 §9.2・§15 A5）。期待値はコメントの手計算から書いた（実装の出力を写したものではない）。
//   式: max(0, 今日から翌々月末までで、いちばん少なくなる残高 − 確保しておきたい金額)。同じ日は出金が先
//   今日は 2026-11-19（木）。使う暦は forecast_hand_calc_test.dart と同じ（11/25 水・11/26 木・12/26 土 → 12/28 月）
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/domain/forecast/forecast.dart';

import 'support/household_harness.dart';
import 'support/test_app.dart';

void main() {
  final today = DateTime(2026, 11, 19, 10);

  // 口座 100,000円（11/16 に入力）。カードA は 26日払いで 10/10 に 10,000円 → 11/26 に落ちる
  // 給料（見込み）5,000円を 11/25 に受け取る。旅行 20,000円・12/05
  Future<HouseholdHarness> build() async {
    final app = await fixedApp(today);
    app.currentBalance = 100000;
    app.balanceUpdatedAt = DateTime(2026, 11, 16, 9);
    app.cardPaymentDays['カードA'] = 26;
    app.payments.add(usage('カードA', 10000, DateTime(2026, 10, 10, 12)));
    final w = Workplace(id: 'wp-cafe', name: 'カフェ', paydayDay: 25, paydayMonthOffset: 1);
    app.workplaces.add(w);
    addShift(app, shiftAt(w, DateTime(2026, 10, 6, 10), DateTime(2026, 10, 6, 15)));
    app.plannedExpenses.add(PlannedExpense(id: 'pe1', title: '旅行', amount: 20000, date: DateTime(2026, 12, 5)));
    return app;
  }

  FreeToSpend free(HouseholdHarness app) => app.freeToSpendAhead();

  test('いちばん少なくなる残高から、確保額を引く。足りなければ 0 円と不足の額', () async {
    final app = await build();
    // 100,000 + 5,000(11/25) − 10,000(11/26) − 20,000(12/5) = 75,000（12/5 が最低）
    expect(free(app).low, (date: DateTime(2026, 12, 5), balance: 75000));
    expect((free(app).reserve, free(app).free, free(app).shortage), (0, 75000, 0));
    app.budgetRepository.setReserve(50000);
    expect((free(app).free, free(app).shortage), (25000, 0));
    app.budgetRepository.setReserve(75000);
    expect((free(app).free, free(app).shortage), (0, 0));
    app.budgetRepository.setReserve(80000);
    expect((free(app).free, free(app).shortage), (0, 5000));
  });

  test('確かでない入金を除いた額も出す。実際の給料を入れたら、除かない', () async {
    final app = await build();
    app.budgetRepository.setReserve(50000);
    // 給料 5,000円が入らないとき: 100,000 − 10,000 − 20,000 = 70,000 → 自由に使えるのは 20,000円
    expect((free(app).lowWithoutExpectedIncome, free(app).freeWithoutExpectedIncome, free(app).hasExpected), (70000, 20000, true));
    app.setActualSalaryOfWorkplace(DateTime(2026, 10), 'wp-cafe', 6000); // 給料が 6,000円に決まった（確定）
    expect((free(app).free, free(app).freeWithoutExpectedIncome), (26000, 26000));
  });

  test('月末は足りていても、途中で少なくなるなら、その日で数える', () async {
    final app = await build();
    app.currentBalance = 12000;
    app.plannedExpenses.clear();
    app.plannedIncomes.add(PlannedIncome(id: 'pi', title: '返金', amount: 50000, date: DateTime(2026, 11, 27)));
    // 12,000 + 5,000(11/25) − 10,000(11/26) = 7,000 → 11/27 に +50,000 で、月末は 57,000
    expect(app.thisMonthBalance, 57000);
    expect((free(app).low.date, free(app).free), (DateTime(2026, 11, 26), 7000));
  });

  test('給料日と引き落としが同じ日なら、引き落としが先', () async {
    final app = await build();
    app.currentBalance = 8000;
    app.plannedExpenses.clear();
    app.cardPaymentDays['カードA'] = 25;
    // 11/25: 8,000 − 10,000(カードA) = −2,000 → +5,000(給料) = 3,000
    expect((free(app).low, free(app).free, free(app).shortage), ((date: DateTime(2026, 11, 25), balance: -2000), 0, 2000));
    expect(app.shortfallDaysAhead().single.labels, ['カードA']);
    expect(app.thisMonthBalance, 3000);
  });

  test('入出金の予定が何も無ければ、いまの残高から数える。財布の現金は入れない', () async {
    final app = await fixedApp(today);
    app.currentBalance = 30000;
    app.walletCash = 9999;
    app.budgetRepository.setReserve(10000);
    expect((free(app).low, free(app).free), ((date: DateTime(2026, 11, 19), balance: 30000), 20000));
    expect((free(app).hasExpected, free(app).needsReview), (false, false));
  });

  test('日付が過ぎても反映していない引き落としは、いまの残高から引いてある', () async {
    final app = await build();
    app.plannedExpenses.add(PlannedExpense(id: 'pe2', title: '会費', amount: 3000, date: DateTime(2026, 11, 18)));
    // 100,000 − 3,000(11/18) + 5,000 − 10,000 − 20,000 = 72,000
    expect(free(app).low.balance, 72000);
  });

  test('乱数の入出金でも: 自由に使える額を今日使うと、途中のいちばん少ない日にちょうど確保額が残る', () {
    final r = Random(7);
    for (var n = 0; n < 500; n++) {
      final lines = [
        for (var i = r.nextInt(12); i > 0; i--)
          ForecastLine(
            key: '$i',
            kind: ForecastKind.oneTime,
            label: '$i',
            group: 'g',
            amount: (r.nextInt(41) - 20) * 1000,
            date: DateTime(2026, 11, 14 + r.nextInt(30)),
            certainty: r.nextBool() ? Certainty.confirmed : Certainty.estimated,
          ),
      ];
      final start = r.nextInt(60) * 1000, reserve = r.nextInt(30) * 1000;
      final events = linesByDate([MonthForecast(month: DateTime(2026, 11), start: start, lines: lines)]);
      FreeToSpend of(int start) => freeToSpend(start: start, events: events, today: today, reserve: reserve);
      // 別の求め方: 今日以降のどの時点（1 行ずつ。同じ日は出金が先）でも、残高は最低より少なくならない
      var running = start, lowest = 1 << 40;
      var opened = false;
      for (final l in events) {
        if (!opened && !l.date.isBefore(DateTime(2026, 11, 19))) {
          opened = true;
          lowest = running;
        }
        running += l.amount;
        if (opened && running < lowest) lowest = running;
      }
      if (!opened) lowest = running;
      final f = of(start);
      expect(f.low.balance, lowest, reason: '$n');
      expect(f.lowWithoutExpectedIncome, lessThanOrEqualTo(lowest));
      expect(f.free - f.shortage, lowest - reserve);
      if (f.free > 0) expect(of(start - f.free).low.balance, reserve);
      expect(of(start - f.free).free, 0);
    }
  });
}
