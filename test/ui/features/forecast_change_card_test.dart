// ホームの「見込みが変わった理由」（Phase 7c）。計算は test/forecast_change_test.dart、記録を取る時は test/app/forecast_baseline_test.dart。
//   今日は 2026-11-10（火）。口座 100,000円（11/5 に入力）、予定支出「旅行」30,000円・12/5。データは架空
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/app/providers.dart';
import 'package:my_counter_app/ui/features/home/view_models/forecast_change_view_model.dart';
import 'package:my_counter_app/ui/features/home/widgets/home_sections.dart';

import '../../support/household_harness.dart';
import '../../support/test_app.dart';

void main() {
  final trip = PlannedExpense(id: 'trip', title: '旅行', amount: 30000, date: DateTime(2026, 12, 5));

  Future<HouseholdHarness> data() async {
    final a = await fixedApp(DateTime(2026, 11, 10, 10));
    a.currentBalance = 100000;
    a.balanceUpdatedAt = DateTime(2026, 11, 5, 9);
    a.plannedExpenses.add(trip);
    await a.session.forecastBaseline.confirm(a.forecastRecord());
    return a;
  }

  Future<void> pump(WidgetTester t, HouseholdHarness a) async {
    await t.pumpWidget(hostApp(
      a,
      MaterialApp(home: Scaffold(body: SingleChildScrollView(child: ForecastCard(onShowLowPoint: () {})))),
    ));
    await t.pumpAndSettle();
  }

  testWidgets('変わっていなければ何も出さない。変わったら、月ごとの差と理由。「確認した」で消える', (t) async {
    final a = (await t.runAsync(data))!;
    await pump(t, a);
    expect(find.textContaining('前回の確認'), findsNothing);

    // 旅行を 35,000円に・「ライブ」8,000円 11/20 を足す → 11 月末 −8,000、12・1 月末 −13,000
    a.commitmentRepository.addPlannedExpense(title: 'ライブ', amount: 8000, date: DateTime(2026, 11, 20), monthly: false);
    a.commitmentRepository.updatePlannedExpense('trip', title: '旅行', amount: 35000, date: DateTime(2026, 12, 5), monthly: false);
    await t.pumpAndSettle();
    expect(find.text('前回の確認（11月10日）から変わりました'), findsOneWidget);
    expect(find.textContaining('11月末 −¥8,000 ・ 12月末 −¥13,000'), findsOneWidget);

    await t.tap(find.text('前回の確認（11月10日）から変わりました'));
    await t.pumpAndSettle();
    expect(find.text('前回 ¥100,000 → いま ¥92,000'), findsOneWidget);
    expect(find.text('前回 ¥70,000 → いま ¥57,000'), findsWidgets);
    expect(find.text('11/20 ・ 増えた'), findsWidgets);
    expect(find.text('12/5 ・ −¥30,000 → −¥35,000'), findsWidgets);

    await t.ensureVisible(find.text('確認した'));
    await t.tap(find.text('確認した'));
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await t.pumpAndSettle();
    expect(find.textContaining('前回の確認'), findsNothing);
    expect(a.session.forecastBaseline.record!.endOf(DateTime(2026, 11)), 92000);
  });

  test('理由の言葉: 店の名前と請求・なくなった・日付が動いた・確定・残高', () async {
    final a = await data();
    a.cardPaymentDays['楽天カード'] = 27;
    a.payments.add(usage('楽天カード', 3000, DateTime(2026, 10, 5, 12), note: 'Amazon'));
    a.plannedIncomes.add(PlannedIncome(id: 'o', title: 'お祝い', amount: 10000, date: DateTime(2026, 11, 30)));
    await a.session.forecastBaseline.confirm(a.forecastRecord());
    final c = containerFor(a);
    addTearDown(c.dispose);
    List<(String, String, int)> rows(int month) {
      c.invalidate(householdCalcProvider); // ⚠️ 下で取引を通さずに書き換えているので、取引のあとと同じように計算を作り直す
      final s = c.read(forecastChangeProvider)!;
      return [for (final r in s.months[month].rows) (r.title, r.detail, r.amount)];
    }

    a.payments.add(usage('楽天カード', 700, DateTime(2026, 10, 6, 12), note: 'カフェ'));
    a.plannedIncomes[0] = a.plannedIncomes.single.copyWith(date: DateTime(2026, 12, 1));
    a.plannedExpenses.clear();
    a.balanceRepository.updateBalance(99000);
    expect(rows(0), [
      ('お祝い', '日付が 11/30 → 12/1 に変わった', -10000),
      ('残高の修正・予想に無かった出入り', '予想していた入出金のほかに、口座の残高が減った分', -1000),
      ('カフェ', '楽天カード（11/27 引き落とし） ・ 増えた', -700),
    ]);
    expect(rows(1), contains(('旅行', '12/5 ・ なくなった', 30000)));
    a.payments.add(Payment(
        id: 'b', sourceId: 'b', cardName: '楽天カード', amount: 4000, paymentDate: DateTime(2026, 11, 27), source: PaymentSource.bank));
    expect(rows(0), contains(('楽天カード', '11/27 ・ 請求額が確定 −¥3,000 → −¥4,000', -1000)));
  });
}
