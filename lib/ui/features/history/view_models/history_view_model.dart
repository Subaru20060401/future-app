// 💡 収支の履歴（過去 24 か月の棒グラフと年間の合計）の ViewModel（Phase 5-2）。
//   支出は「利用月の支出」（予想と同じ規則・残高のゲートは無し）。年間支出も同じ規則で、
//   定期・分割・ローンは今の設定から計算したもの（明細の記録ではない）を別に出す
import 'package:flutter/foundation.dart' show immutable, listEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/providers.dart';
import '../../../../domain/expense/expense.dart' show ExpenseKind;
import '../../../../domain/household/household_calc.dart';

/// 支出の内訳 1 つ（色は画面が種類と名前から決める）
typedef HistoryExpenseItem = ({String label, int amount, ExpenseKind kind});

@immutable
class HistoryMonth {
  const HistoryMonth({required this.month, required this.income, required this.items});

  final DateTime month; // その月の 1 日
  final int income; // 給与の見込み
  final List<HistoryExpenseItem> items; // 支出の内訳（積み上げの順）

  int get expense => items.fold(0, (s, e) => s + e.amount);

  @override
  bool operator ==(Object other) =>
      other is HistoryMonth && other.month == month && other.income == income && listEquals(other.items, items);

  @override
  int get hashCode => Object.hash(month, income, Object.hashAll(items));
}

typedef HistoryYear = ({int year, int salary, int expenseTotal, int expenseFromSettings});

@immutable
class HistoryViewState {
  const HistoryViewState({required this.months, required this.legend, required this.years});

  /// 古い順（24 か月。最後が今月）
  final List<HistoryMonth> months;

  /// 期間内に出てくる内訳（出てきた順。名前ごとに 1 つ）
  final List<({String label, ExpenseKind kind})> legend;

  /// データのある年（新しい順）
  final List<HistoryYear> years;

  @override
  bool operator ==(Object other) =>
      other is HistoryViewState &&
      listEquals(other.months, months) &&
      listEquals(other.legend, legend) &&
      listEquals(other.years, years);

  @override
  int get hashCode => Object.hash(Object.hashAll(months), Object.hashAll(legend), Object.hashAll(years));
}

final historyViewModelProvider = NotifierProvider<HistoryViewModel, HistoryViewState>(HistoryViewModel.new);

class HistoryViewModel extends Notifier<HistoryViewState> {
  static const int monthCount = 24;

  @override
  HistoryViewState build() {
    final calc = ref.watch(householdCalcProvider);
    final now = DateTime(calc.now.year, calc.now.month);
    final months = [
      for (var i = 0; i < monthCount; i++) _monthOf(calc, DateTime(now.year, now.month - (monthCount - 1) + i)),
    ];
    final seen = <String>{};
    final legend = <({String label, ExpenseKind kind})>[
      for (final m in months)
        for (final e in m.items)
          if (seen.add(e.label)) (label: e.label, kind: e.kind),
    ];
    final years = [for (final y in calc.dataYears) _yearOf(calc, y)];
    return HistoryViewState(months: months, legend: legend, years: years);
  }

  static HistoryMonth _monthOf(HouseholdCalc calc, DateTime m) =>
      HistoryMonth(month: m, income: calc.income.salaryOf(m), items: calc.expense.expenseBreakdownOf(m));

  static HistoryYear _yearOf(HouseholdCalc calc, int y) {
    final ex = calc.expense.expenseSummaryOfYear(y);
    return (year: y, salary: calc.income.salaryOfYear(y), expenseTotal: ex.total, expenseFromSettings: ex.fromSettings);
  }
}
