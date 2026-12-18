// 💡 家計データ（HouseholdData）と「今」から、計算のクラスを組み立てる入口。
//   AppState（Phase 5 からは ViewModel）はこれを通して計算を呼ぶ。中の計算は必要になったときに 1 回だけ作る。
import '../expense/expense.dart';
import '../forecast/forecast_engine.dart';
import '../income/income.dart';
import '../pending/pending.dart';
import '../rules/billing_rules.dart';
import 'household_data.dart';

class HouseholdCalc with HouseholdView {
  HouseholdCalc(this.data, this.now);

  @override
  final HouseholdData data;
  final DateTime now;

  late final BillingRules billing = BillingRules(data);
  late final IncomeCalc income = IncomeCalc(data);
  late final ExpenseCalc expense = ExpenseCalc(data, now, billing);
  late final ForecastEngine forecast =
      ForecastEngine(data, now, billing: billing, income: income, expense: expense);
  late final PendingQueue pending =
      PendingQueue(data, now, billing: billing, income: income, expense: expense, forecast: forecast);

  // ───── 年間集計（過去データの振り返り・年収計算用）─────
  // データが存在する年の一覧（新しい順）
  List<int> get dataYears {
    final years = <int>{};
    for (final k in shifts.keys) {
      final y = int.tryParse(k.split('-').first);
      if (y != null) years.add(y);
    }
    for (final p in payments) {
      years.add(p.paymentDate.year);
    }
    final list = years.toList()..sort((a, b) => b.compareTo(a));
    return list;
  }

  // 直近 months か月の月次推移（収入＝給料見込み・支出＝支出内訳合計）。古い順。
  List<({DateTime month, int income, int expense})> monthlyTrend(int months) {
    final out = <({DateTime month, int income, int expense})>[];
    for (var i = months - 1; i >= 0; i--) {
      final m = DateTime(now.year, now.month - i);
      final salary = income.salaryOf(m);
      final spent = expense.expenseBreakdownOf(m).fold(0, (s, e) => s + e.amount);
      out.add((month: m, income: salary, expense: spent));
    }
    return out;
  }
}
