// 💡 予算の設定の ViewModel（Phase 5-2）。今月の支出（利用月の支出。予想のゲートは使わない）と予算を並べる。
//   画面は計算しない: 超過・棒の割合もここで決める
import 'package:flutter/foundation.dart' show immutable, listEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/providers.dart';

@immutable
class BudgetRow {
  const BudgetRow({required this.label, required this.spent, required this.budget});

  final String label; // 支出の内訳の名前（カード名・「定期支払い」など）
  final int spent; // 今月の支出
  final int budget; // 月の予算（0＝未設定）

  bool get hasBudget => budget > 0;
  bool get over => hasBudget && spent > budget;

  /// 棒の長さ（0〜1。予算が無ければ 0）
  double get ratio => hasBudget ? (spent / budget).clamp(0.0, 1.0).toDouble() : 0.0;

  @override
  bool operator ==(Object other) =>
      other is BudgetRow && other.label == label && other.spent == spent && other.budget == budget;

  @override
  int get hashCode => Object.hash(label, spent, budget);
}

@immutable
class BudgetViewState {
  const BudgetViewState(this.rows);

  /// 今月の支出がある内訳と、予算を決めた内訳（名前順）
  final List<BudgetRow> rows;

  @override
  bool operator ==(Object other) => other is BudgetViewState && listEquals(other.rows, rows);

  @override
  int get hashCode => Object.hashAll(rows);
}

final budgetViewModelProvider = NotifierProvider<BudgetViewModel, BudgetViewState>(BudgetViewModel.new);

class BudgetViewModel extends Notifier<BudgetViewState> {
  @override
  BudgetViewState build() {
    final calc = ref.watch(householdCalcProvider);
    final spentByLabel = {for (final e in calc.expense.expenseBreakdownOf(calc.now)) e.label: e.amount};
    // 予算の対象＝今月の支出の内訳＋予算を決めた内訳
    final labels = {...spentByLabel.keys, ...calc.budgets.keys}.toList()..sort();
    return BudgetViewState([
      for (final label in labels)
        BudgetRow(label: label, spent: spentByLabel[label] ?? 0, budget: calc.budgets[label] ?? 0),
    ]);
  }

  /// 予算を決める（0 以下で未設定に戻す）
  void setBudget(String label, int amount) => ref.read(budgetRepositoryProvider).setBudget(label, amount);
}
