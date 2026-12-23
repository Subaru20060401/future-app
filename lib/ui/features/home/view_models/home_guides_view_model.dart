// 💡 ホームの下の「目安」の ViewModel（Phase 5-6a）: 扶養・社保の壁、目標貯金、固定費の見直し、予算オーバー、年間サマリー。
// ⚠️ 計算しない。収入は IncomeCalc、予想のペースは ForecastEngine、支出は ExpenseCalc から写すだけ。
import 'package:flutter/foundation.dart' show immutable, listEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/providers.dart';

/// 扶養・社保の壁（今年）
@immutable
class IncomeWallState {
  const IncomeWallState({
    required this.year,
    required this.income,
    required this.estimated,
    required this.actual,
    required this.nextWall,
    required this.remaining,
  });

  final int year;

  /// 壁の判定に使う年収（見込み・実績を合わせた今の値）
  final int income;

  /// 年収の見込み（シフトから）
  final int estimated;

  /// 入力した実給料の合計（無ければ null）
  final int? actual;

  /// 次の壁（すべて超えていれば null）
  final ({int amount, String label})? nextWall;

  /// 次の壁まであといくら
  final int remaining;

  /// 次の壁の手前 5 万円以内（注意の色にする）
  bool get near => nextWall != null && remaining <= 50000;

  /// 次の壁に対する進み具合（0〜1。すべて超えていれば 1）
  double get ratio => nextWall == null ? 1.0 : (income / nextWall!.amount).clamp(0.0, 1.0).toDouble();

  @override
  bool operator ==(Object other) =>
      other is IncomeWallState &&
      other.year == year &&
      other.income == income &&
      other.estimated == estimated &&
      other.actual == actual &&
      other.nextWall == nextWall &&
      other.remaining == remaining;

  @override
  int get hashCode => Object.hash(year, income, estimated, actual, nextWall, remaining);
}

/// 目標貯金と達成の見込み
@immutable
class GoalState {
  const GoalState({
    required this.forecast,
    required this.amount,
    required this.date,
    required this.currentBalance,
    required this.today,
  });

  /// 目標が無ければ null
  final ({int goal, DateTime date, int monthsLeft, int pace, int projected, bool achievable, int requiredMonthly})?
      forecast;

  /// 保存してある目標額と年月（ダイアログの初期値。💡 年月の無い古いデータでも、目標額があれば削除できるように別に持つ）
  final int amount;
  final DateTime? date;

  /// 目標が保存されているか（「目標を削除」を出す）
  bool get hasGoal => amount > 0;
  final int currentBalance;

  /// 目標の年月の初期値・選べる範囲に使う
  final DateTime today;

  /// いまの残高が目標のどこまでか（0〜1）
  double get ratio => forecast == null ? 0 : (currentBalance / forecast!.goal).clamp(0.0, 1.0).toDouble();

  @override
  bool operator ==(Object other) =>
      other is GoalState &&
      other.forecast == forecast &&
      other.amount == amount &&
      other.date == date &&
      other.currentBalance == currentBalance &&
      other.today == today;

  @override
  int get hashCode => Object.hash(forecast, amount, date, currentBalance, today);
}

@immutable
class HomeGuidesState {
  const HomeGuidesState({
    required this.wall,
    required this.goal,
    required this.subscriptionMonthly,
    required this.subscriptions,
    required this.overBudget,
    required this.years,
  });

  /// 今年の給料が無ければ null（出さない）
  final IncomeWallState? wall;
  final GoalState goal;

  /// 定期支払いの月額の合計
  final int subscriptionMonthly;

  /// 定期支払い（金額の大きい順）。無ければ固定費の見直しは出さない
  final List<({String title, int amount})> subscriptions;

  /// 今月の予算オーバー
  final List<({String label, int budget, int spent})> overBudget;

  /// 年間サマリー（データのある年。新しい順は IncomeCalc・HouseholdCalc の順のまま）
  final List<({int year, int spending, int fromSettings, int estimatedSalary, int? actualSalary})> years;

  @override
  bool operator ==(Object other) =>
      other is HomeGuidesState &&
      other.wall == wall &&
      other.goal == goal &&
      other.subscriptionMonthly == subscriptionMonthly &&
      listEquals(other.subscriptions, subscriptions) &&
      listEquals(other.overBudget, overBudget) &&
      listEquals(other.years, years);

  @override
  int get hashCode => Object.hash(wall, goal, subscriptionMonthly, Object.hashAll(subscriptions),
      Object.hashAll(overBudget), Object.hashAll(years));
}

final homeGuidesProvider = Provider.autoDispose<HomeGuidesState>((ref) {
  final calc = ref.watch(householdCalcProvider);
  final income = calc.income;
  final year = calc.now.year;
  final st = income.incomeWallStatus(year);
  final subs = [for (final s in calc.expense.currentSubscriptions) (id: s.id, title: s.title, amount: s.amount)]
    // 💡 同じ金額は ID の順（List.sort は安定ではない）
    ..sort((a, b) {
      final c = b.amount.compareTo(a.amount);
      return c != 0 ? c : a.id.compareTo(b.id);
    });
  return HomeGuidesState(
    wall: income.salaryOfYear(year) > 0
        ? IncomeWallState(
            year: year,
            income: st.income,
            estimated: income.estimatedSalaryOfYear(year),
            actual: income.hasActualSalaryInYear(year) ? income.actualSalaryOfYear(year) : null,
            nextWall: st.nextWall,
            remaining: st.remaining,
          )
        : null,
    goal: GoalState(
      forecast: calc.forecast.savingsForecast(),
      amount: calc.goalAmount,
      date: calc.goalDate,
      currentBalance: calc.currentBalance,
      today: DateTime(calc.now.year, calc.now.month, calc.now.day),
    ),
    subscriptionMonthly: calc.expense.subscriptionTotal,
    subscriptions: [for (final s in subs) (title: s.title, amount: s.amount)],
    overBudget: [for (final e in calc.expense.overBudgetThisMonth) (label: e.label, budget: e.budget, spent: e.spent)],
    years: [
      for (final y in calc.dataYears)
        () {
          final spending = calc.expense.expenseSummaryOfYear(y);
          return (
            year: y,
            spending: spending.total,
            fromSettings: spending.fromSettings,
            estimatedSalary: income.estimatedSalaryOfYear(y),
            actualSalary: income.hasActualSalaryInYear(y) ? income.actualSalaryOfYear(y) : null,
          );
        }(),
    ],
  );
});
