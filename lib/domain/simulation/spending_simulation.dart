// 💡 「買ったらどうなるか」の試算（Phase 7e。設計 §9.5）。
//   いまの家計データに、これからの支払いを 1 つ足した見え方を作り、本物の予想と同じ計算（HouseholdCalc）に渡す。
//   ・試算だけの式を書かない（締め日・休日・分割の金利・確定した請求の扱いが、登録したときの予想と食い違う）
//   ・家計データは読むだけ。保存・同期・バックアップ・カレンダーのどれも動かない（書く先を持っていない）
import '../forecast/forecast.dart';
import '../household/household_calc.dart';
import '../household/household_data.dart';
import '../models/models.dart';
import '../rules/installment_rules.dart';

/// 何で払うか
enum PayWay {
  /// カード（引き落とし日に口座から出る）
  card,

  /// 口座からすぐ（デビット・振り込み）
  account,

  /// 財布の現金
  cash,
}

/// これからの支払い
class SpendingPlan {
  const SpendingPlan({
    required this.amount,
    required this.date,
    required this.way,
    this.card = '',
    this.count = 1,
    this.interestFree = false,
  });

  final int amount;

  /// 使う日（今日かそれより後）
  final DateTime date;
  final PayWay way;

  /// カード払いのとき、どのカードか
  final String card;

  /// カードの支払い回数（1＝一括）
  final int count;

  /// 分割で「手数料なし」（店の無金利など）
  final bool interestFree;

  bool get isInstallment => way == PayWay.card && count > 1;
}

/// 試算の結果（予想の範囲は、きょうから翌々月末まで）
class SpendingImpact {
  const SpendingImpact({
    required this.months,
    required this.free,
    required this.shortfall,
    required this.draws,
    required this.firstDraw,
    required this.later,
    required this.wallet,
    required this.installment,
    required this.billConfirmed,
  });

  /// 月末の残高（[0] が今月）
  final List<({DateTime month, int before, int after})> months;

  /// 自由に使える金額と、いちばん少ない残高
  final ({FreeToSpend before, FreeToSpend after}) free;

  /// 引き落としで残高が足りなくなる最初の日（無ければ null）
  final ({({DateTime date, int balance})? before, ({DateTime date, int balance})? after}) shortfall;

  /// この支払いで、口座から出ていく日と額（予想の範囲のもの。財布の現金なら空）
  final List<({DateTime date, int amount})> draws;

  /// 最初に口座から出ていく日（予想の範囲より後のこともある）。現金なら null
  final DateTime? firstDraw;

  /// 予想の範囲より後に口座から出ていく額
  final int later;

  /// 財布の現金（現金で払うとき）
  final ({int before, int after})? wallet;

  /// 分割の条件（金利・月額・手数料を含む合計・手数料）
  final ({double rate, int monthly, int total, int fee})? installment;

  /// （初回が）引き落とされる月の請求が、もう銀行の確定額になっている。予想は確定額を使うので、その分は足していない
  final bool billConfirmed;
}

/// 試算する。⚠️ [plan] の中身（金額・日付・分割できる額か）は、呼ぶ側で確かめてから渡す
SpendingImpact simulateSpending(HouseholdCalc calc, SpendingPlan plan) {
  final now = calc.now;
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(plan.date.year, plan.date.month, plan.date.day);
  final (supposed, rate, monthly) = _suppose(calc.data, plan, day: day, isToday: !day.isAfter(today));
  final after = HouseholdCalc(supposed, now);

  final was = calc.forecast.forecastMonths(), will = after.forecast.forecastMonths();
  final draws = _newDraws(was, will);
  // 口座からすぐ出るお金は、残高そのものが減る（予想の行にはならない）
  final fromBalance = calc.forecast.forecastStart - after.forecast.forecastStart;
  if (fromBalance != 0) draws.insert(0, (date: today, amount: fromBalance));

  final total = plan.isInstallment ? monthly * plan.count : plan.amount;
  final shown = draws.fold(0, (s, d) => s + d.amount);
  final confirmed = plan.way == PayWay.card && _billConfirmed(calc, plan.card, day);
  final notCounted = !confirmed ? 0 : plan.isInstallment ? monthly : plan.amount;
  return SpendingImpact(
    months: [
      for (var i = 0; i < was.length; i++) (month: was[i].month, before: was[i].end, after: will[i].end),
    ],
    free: (before: calc.forecast.freeToSpendAhead(), after: after.forecast.freeToSpendAhead()),
    shortfall: (before: _firstShortfall(calc), after: _firstShortfall(after)),
    draws: draws,
    firstDraw: switch (plan.way) {
      PayWay.cash => null,
      PayWay.account => day,
      PayWay.card => calc.billing.drawDateOf(plan.card, calc.billing.payMonthOf(plan.card, day)),
    },
    later: plan.way == PayWay.cash ? 0 : total - shown - notCounted,
    wallet: plan.way == PayWay.cash ? (before: calc.data.walletCash, after: supposed.walletCash) : null,
    installment: plan.isInstallment ? (rate: rate, monthly: monthly, total: total, fee: total - plan.amount) : null,
    billConfirmed: confirmed,
  );
}

const _id = 'simulation';

(HouseholdData, double rate, int monthly) _suppose(HouseholdData data, SpendingPlan plan,
    {required DateTime day, required bool isToday}) {
  switch (plan.way) {
    case PayWay.cash:
      return (_Supposed(data, walletCash: data.walletCash - plan.amount), 0, 0);
    case PayWay.account when isToday:
      // ⚠️ 「今日の予定支出」にしない: 残高を今日書いていると、もう残高に入っているものとして予想から外れる
      return (_Supposed(data, currentBalance: data.currentBalance - plan.amount), 0, 0);
    case PayWay.account:
      return (_Supposed(data, plannedExpense: PlannedExpense(id: _id, title: _id, amount: plan.amount, date: day)), 0, 0);
    case PayWay.card when plan.isInstallment:
      final i = newInstallment(
        id: _id,
        name: _id,
        cardName: plan.card,
        totalAmount: plan.amount,
        count: plan.count,
        interestRate: plan.interestFree ? 0 : effectiveInstallmentRate(data.cardInterestRates, plan.card, plan.count),
        start: day,
      );
      return (_Supposed(data, installment: i), i.interestRate, i.monthlyAmount);
    case PayWay.card:
      return (_Supposed(data, payment: Payment(id: _id, cardName: plan.card, amount: plan.amount, paymentDate: day)), 0, 0);
  }
}

// 口座から出る日と額（予想の行の差。同じ請求に合算されるので、増えた分だけを見る）
List<({DateTime date, int amount})> _newDraws(List<MonthForecast> before, List<MonthForecast> after) {
  final was = <String, int>{};
  for (final m in before) {
    for (final l in m.lines) {
      was[l.key] = (was[l.key] ?? 0) + l.amount;
    }
  }
  final will = <String, ({DateTime date, int amount})>{};
  for (final m in after) {
    for (final l in m.lines) {
      will[l.key] = (date: l.date, amount: (will[l.key]?.amount ?? 0) + l.amount);
    }
  }
  final out = [
    for (final MapEntry(:key, :value) in will.entries)
      if ((was[key] ?? 0) - value.amount case final more when more != 0) (date: value.date, amount: more),
  ];
  return out..sort((a, b) => a.date.compareTo(b.date));
}

({DateTime date, int balance})? _firstShortfall(HouseholdCalc calc) {
  final d = calc.forecast.shortfallDaysAhead().firstOrNull;
  return d == null ? null : (date: d.date, balance: d.balance);
}

bool _billConfirmed(HouseholdCalc calc, String card, DateTime usageDate) {
  final payMonth = calc.billing.payMonthOf(card, usageDate);
  return calc.expense.isCardConfirmedByBank(card, DateTime(payMonth.year, payMonth.month - 1));
}

/// 支払いを 1 つ足した見え方。ほかの項目は元のまま（項目を足し忘れると、implements なのでコンパイルが通らない）
class _Supposed with HouseholdView implements HouseholdData {
  _Supposed(
    this.data, {
    int? currentBalance,
    int? walletCash,
    Payment? payment,
    Installment? installment,
    PlannedExpense? plannedExpense,
  })  : currentBalance = currentBalance ?? data.currentBalance,
        walletCash = walletCash ?? data.walletCash,
        payments = payment == null ? data.payments : List.unmodifiable([...data.payments, payment]),
        installments = installment == null ? data.installments : List.unmodifiable([...data.installments, installment]),
        plannedExpenses =
            plannedExpense == null ? data.plannedExpenses : List.unmodifiable([...data.plannedExpenses, plannedExpense]);

  @override
  final HouseholdData data;
  @override
  final int currentBalance;
  @override
  final int walletCash;
  @override
  final List<Payment> payments;
  @override
  final List<Installment> installments;
  @override
  final List<PlannedExpense> plannedExpenses;

  // 計算では使わないもの（見え方をそろえるため）
  @override
  DateTime? get dataUpdatedAt => data.dataUpdatedAt;
  @override
  bool get calendarAutoSync => data.calendarAutoSync;
  @override
  bool get gmailFirstSyncDone => data.gmailFirstSyncDone;
  @override
  Map<String, String> get specialCalendarIds => data.specialCalendarIds;
  @override
  Map<String, String> get specialCalendarSigs => data.specialCalendarSigs;
  @override
  Map<String, String> get paymentNotes => data.paymentNotes;
  @override
  Map<String, String> get amazonCardOverrides => data.amazonCardOverrides;
  @override
  Set<String> get convertedPaymentKeys => data.convertedPaymentKeys;
  @override
  Set<String> get convertedSourceIds => data.convertedSourceIds;
  @override
  Set<String> get deletedSourceIds => data.deletedSourceIds;
  @override
  Set<String> get deletedDupKeys => data.deletedDupKeys;
  @override
  Set<String> get handledDepositIds => data.handledDepositIds;
  @override
  Set<String> get paidSalaryKeys => data.paidSalaryKeys;
}
