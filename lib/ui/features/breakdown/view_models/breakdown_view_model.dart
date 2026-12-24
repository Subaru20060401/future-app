// 💡 月ごとの収入・支出の内訳（円グラフ＋凡例）の ViewModel（Phase 5-3b）。
//   以前は画面が AppState を受け取る関数（builder）を引数に持っていた。収入・支出のどちらかを kind で選ぶ形にした。
//   ・支出は利用月の支出（expenseBreakdownOf。残高の予想のゲートは使わない）、収入はシフトからの給与の見込み
//   ・選んでいる月はこの ViewModel が持つ（家計データが変わっても選んだ月のまま）
//   ・色: 収入は勤務先の色（データにある）、支出は内訳の種類から View が決める（ViewModel は色を持たない）
import 'package:flutter/foundation.dart' show immutable, listEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/providers.dart';
import '../../../../domain/expense/expense.dart' show ExpenseKind;
import '../../../../domain/household/household_calc.dart';

enum BreakdownKind { income, expense }

typedef BreakdownDetail = ({String title, String subtitle, int amount});

@immutable
class BreakdownRow {
  const BreakdownRow({
    required this.label,
    required this.amount,
    this.colorValue,
    this.expenseKind,
    this.workHours,
    this.installmentPart,
  });

  final String label;
  final int amount;

  /// 収入: 勤務先の色（ARGB）。支出は null（View が expenseKind から決める）
  final int? colorValue;
  final ExpenseKind? expenseKind;

  /// 収入: その勤務先のその月の勤務時間（0 なら出さない）
  final double? workHours;

  /// 支出: そのカードの請求に含まれる分割払い（無ければ null）
  final int? installmentPart;

  @override
  bool operator ==(Object other) =>
      other is BreakdownRow &&
      other.label == label &&
      other.amount == amount &&
      other.colorValue == colorValue &&
      other.expenseKind == expenseKind &&
      other.workHours == workHours &&
      other.installmentPart == installmentPart;

  @override
  int get hashCode => Object.hash(label, amount, colorValue, expenseKind, workHours, installmentPart);
}

/// 収入の月の勤務先ごとの見込みと実給料
typedef WorkplaceIncome = ({String key, String name, int colorValue, int estimated, int? actual, double hours});

@immutable
class IncomeSummary {
  const IncomeSummary({required this.totalHours, required this.totalEstimated, required this.workplaces});

  final double totalHours;
  final int totalEstimated; // 給料見込みの合計
  final List<WorkplaceIncome> workplaces;

  /// 実給料の合計（入力した勤務先は実給料、まだの勤務先は見込みで補う）
  int get totalActual => workplaces.fold(0, (s, w) => s + (w.actual ?? w.estimated));

  /// どこか 1 つでも実給料を入力したか（無ければ「未入力」と出す）
  bool get anyActual => workplaces.any((w) => w.actual != null);

  @override
  bool operator ==(Object other) =>
      other is IncomeSummary &&
      other.totalHours == totalHours &&
      other.totalEstimated == totalEstimated &&
      listEquals(other.workplaces, workplaces);

  @override
  int get hashCode => Object.hash(totalHours, totalEstimated, Object.hashAll(workplaces));
}

@immutable
class BreakdownViewState {
  const BreakdownViewState({
    required this.kind,
    required this.month,
    required this.rows,
    required this.yearValue,
    required this.income,
  });

  final BreakdownKind kind;

  /// 選んでいる月（1 日）
  final DateTime month;

  /// 内訳（計算が返す順のまま。並べ替えない）
  final List<BreakdownRow> rows;

  /// 選んでいる月の年の年収（収入）・年間支出（支出）
  final int yearValue;

  /// 収入のときだけ: 勤務時間・見込み・実給料
  final IncomeSummary? income;

  int get total => rows.fold(0, (s, e) => s + e.amount);

  @override
  bool operator ==(Object other) =>
      other is BreakdownViewState &&
      other.kind == kind &&
      other.month == month &&
      listEquals(other.rows, rows) &&
      other.yearValue == yearValue &&
      other.income == income;

  @override
  int get hashCode => Object.hash(kind, month, Object.hashAll(rows), yearValue, income);
}

/// 画面を閉じたら捨てる（autoDispose。選んだ月も一緒に捨てる＝次に開くと今月から）
final breakdownViewModelProvider = NotifierProvider.autoDispose
    .family<BreakdownViewModel, BreakdownViewState, BreakdownKind>(BreakdownViewModel.new);

class BreakdownViewModel extends Notifier<BreakdownViewState> {
  BreakdownViewModel(this.kind);

  final BreakdownKind kind;
  DateTime? _month;

  @override
  BreakdownViewState build() {
    final calc = ref.watch(householdCalcProvider);
    final month = _month ??= DateTime(calc.now.year, calc.now.month);
    return _stateOf(calc, month);
  }

  /// 月を前後に動かす（-1 で前の月）
  void shiftMonth(int delta) {
    final m = state.month;
    _month = DateTime(m.year, m.month + delta);
    state = _stateOf(ref.read(householdCalcProvider), _month!);
  }

  /// その内訳（ラベル）の個々の明細（タップしたときに出す）
  List<BreakdownDetail> detailsOf(String label) {
    final calc = ref.read(householdCalcProvider);
    return switch (kind) {
      BreakdownKind.income => calc.income.incomeDetailOf(state.month, label),
      BreakdownKind.expense => calc.expense.expenseDetailOf(state.month, label),
    };
  }

  /// 勤務先の実給料を入力する（収入のときだけ。0 以下で消す）
  void setActualSalary(String workplaceKey, int amount) =>
      ref.read(balanceRepositoryProvider).setActualSalaryOfWorkplace(state.month, workplaceKey, amount);

  BreakdownViewState _stateOf(HouseholdCalc calc, DateTime month) {
    switch (kind) {
      case BreakdownKind.income:
        final byWp = calc.income.incomeByWorkplaceOf(month);
        return BreakdownViewState(
          kind: kind,
          month: month,
          rows: [
            for (final e in calc.income.incomeBreakdownOf(month))
              BreakdownRow(
                label: e.label,
                amount: e.amount,
                colorValue: e.colorValue,
                workHours: calc.income.workHoursOfWorkplace(month, e.label),
              ),
          ],
          yearValue: calc.income.salaryOfYear(month.year),
          income: IncomeSummary(
            totalHours: calc.income.workHoursOf(month),
            totalEstimated: calc.income.salaryOf(month),
            workplaces: [
              for (final w in byWp)
                (key: w.key, name: w.name, colorValue: w.colorValue, estimated: w.estimated, actual: w.actual, hours: w.hours),
            ],
          ),
        );
      case BreakdownKind.expense:
        final installments = calc.expense.installmentTotalByCardOf(month);
        return BreakdownViewState(
          kind: kind,
          month: month,
          rows: [
            for (final e in calc.expense.expenseBreakdownOf(month))
              BreakdownRow(
                label: e.label,
                amount: e.amount,
                expenseKind: e.kind,
                installmentPart: installments[e.label],
              ),
          ],
          yearValue: calc.expense.expenseOfYear(month.year),
          income: null,
        );
    }
  }
}
