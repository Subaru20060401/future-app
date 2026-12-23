// 💡 給料の操作に渡す「画面が見せた給料」を、入金日から作る（テスト用）。
//   本番の画面は一覧から選んだもの（支払月つき）を渡す。テストは「11/25 の給料」と日付で書きたいので、ここで支払月に直す
import 'package:my_counter_app/domain/household/household_calc.dart';
import 'package:my_counter_app/domain/income/paydays.dart';
import 'package:my_counter_app/domain/models/models.dart';
import 'package:my_counter_app/domain/repositories/balance_repository.dart';
import 'package:my_counter_app/ui/features/balance/view_models/balance_actions_view_model.dart';

/// 入金日が [date] の給料。その日が給料日でなければ、その月が支払月の給料を [date] のまま（受け取れない組み合わせになる）
SeenPayday paydayOn(HouseholdCalc calc, String workplaceId, DateTime date) =>
    (workplaceId: workplaceId, payMonth: _find(calc, workplaceId, date)?.payMonth ?? DateTime(date.year, date.month), payDate: date);

/// 確認待ちの給料として（額はいまの見込み）
SeenSalary salaryOn(HouseholdCalc calc, String workplaceId, DateTime date) =>
    (workplaceId: workplaceId, payMonth: paydayOn(calc, workplaceId, date).payMonth, payDate: date, amount: _amountOf(calc, workplaceId, date));

/// 画面の確認待ちの行として
SalaryDue salaryDueOn(HouseholdCalc calc, String workplaceId, DateTime date) => (
      workplaceId: workplaceId,
      workplaceName: calc.income.workplaceById(workplaceId)?.name ?? '',
      payMonth: paydayOn(calc, workplaceId, date).payMonth,
      payDate: date,
      amount: _amountOf(calc, workplaceId, date),
    );

Payday? _find(HouseholdCalc calc, String workplaceId, DateTime date) => switch (calc.income.workplaceById(workplaceId)) {
      null => null,
      final w => paydaysBetween(w, date, date).firstOrNull,
    };

int _amountOf(HouseholdCalc calc, String workplaceId, DateTime date) => switch (_find(calc, workplaceId, date)) {
      null => 0,
      final p => calc.income.amountOf(p),
    };

/// 確認待ちの給料を短く書く
extension DueSalary on ({Payday payday, int amount}) {
  Workplace get workplace => payday.workplace;
  DateTime get payDate => payday.date;
}

/// 入金のダイアログで選んだもの（[setup] の一覧から、勤務先の初めに選ばれる給料を取る）
SalaryDeposit suggestedSalary(DepositSetup setup, String workplaceId) => SalaryDeposit(
    workplaceId: workplaceId, choice: setup.workplaces.singleWhere((w) => w.id == workplaceId).suggested);
