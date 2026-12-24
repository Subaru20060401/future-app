// 💡 予想・集計の出力を、比べやすい形（JSON にできる Map）にまとめる。
//   回帰の記録（forecast_regression_test）と差分テスト（parity_test）で使う。
//   ⚠️ 項目を変えると記録が変わる。変えたら記録し直し、理由をコミットに書く。
import 'package:my_counter_app/domain/income/paydays.dart';
import 'household_harness.dart';

String d10(DateTime d) => d.toIso8601String().substring(0, 10);

Map<String, Object?> snapshotOf(HouseholdHarness app) {
  final now = app.clockNow();
  final months = [for (var i = -2; i <= 2; i++) DateTime(now.year, now.month + i)];
  String ym(DateTime m) => '${m.year}-${m.month.toString().padLeft(2, '0')}';
  final lowest = app.lowestBalanceAhead();
  return {
    'balances': {
      'this': app.thisMonthBalance,
      'next': app.nextMonthBalance,
      'after': app.monthAfterNextBalance,
      'effective': app.effectiveBalance,
    },
    'breakdowns': {
      'this': app.thisMonthBreakdown,
      'next': app.nextMonthBreakdown,
      'after': app.monthAfterNextBreakdown,
    },
    'cashEvents': [
      for (final e in app.cashEventsAhead()) '${d10(e.date)} ${e.label} ${e.amount}',
    ],
    'lowest': lowest == null ? null : '${d10(lowest.date)} ${lowest.balance}',
    'shortfalls': [
      for (final s in app.shortfallDaysAhead()) '${d10(s.date)} ${s.balance} ${s.labels.join('/')}',
    ],
    'pendingDraws': [
      for (final d in app.pendingDraws) '${d.id} ${d.label} ${d.amount} ${d10(d.date)}',
    ],
    'months': {
      for (final m in months)
        ym(m): {
          'expense': {for (final e in app.expenseBreakdownOf(m)) e.label: e.amount},
          'expenseDetail': {
            for (final e in app.expenseBreakdownOf(m))
              e.label: [
                for (final x in app.expenseDetailOf(m, e.label)) '${x.title}|${x.subtitle}|${x.amount}',
              ],
          },
          'draw': {for (final e in app.drawBreakdownOf(m)) e.label: e.amount},
          'drawDates': {
            // 💡 口座払いのローンの日付は、名前ではなくローンごとに決まる
            for (final e in app.session.calc.forecast.drawBreakdownOf(m))
              e.label: d10(e.kind == ExpenseKind.accountLoan
                  ? app.session.calc.forecast.accountLoanDrawsIn(m).firstWhere((d) => d.loan.name == e.label).date
                  : app.drawDateOf(e.label, m)),
          },
          'income': {for (final e in app.incomeBreakdownOf(m)) e.label: e.amount},
          'incomeForecast': app.incomeForecastIn(m),
          'oneTime': [
            for (final e in app.oneTimeExpensesIn(m)) '${d10(e.date)} ${e.label} ${e.amount}',
          ],
        },
    },
    'years': {
      for (final y in [2026, 2027])
        '$y': {
          'salary': app.salaryOfYear(y),
          'expense': app.expenseOfYear(y),
        },
    },
  };
}


/// 差分テスト用: 回帰の記録の項目に、予想の行・確認待ち・ホームの通知・カレンダーの引き落とし・履歴などを足したもの
Map<String, Object?> paritySnapshotOf(HouseholdHarness app) {
  final now = app.clockNow();
  final today = DateTime(now.year, now.month, now.day);
  String dt(DateTime d) => d.toIso8601String();
  return {
    ...snapshotOf(app),
    'forecastMonths': [
      for (final m in app.forecastMonths())
        {
          'month': d10(m.month),
          'start': m.start,
          'end': m.end,
          'lines': [
            for (final l in m.lines)
              '${d10(l.date)}|${l.kind.name}|${l.label}|${l.group}|${l.amount}|${l.certainty.name}|${l.needsReview}',
          ],
        },
    ],
    'dueSalaries': [
      for (final s in app.dueSalaries) '${s.workplace.id}|${d10(s.payDate)}|${s.amount}',
    ],
    'duePlannedIncomes': [
      for (final e in app.duePlannedIncomes) '${e.income.id}|${d10(e.date)}|${e.income.amount}',
    ],
    'homeNotices': [
      for (final n in app.homeNotices) '${n.kind.name}|${n.title}|${n.detail}|${n.amount}',
    ],
    'billMonths': [
      for (final p in app.payments.where((p) => p.source == PaymentSource.bank))
        '${p.id}|${d10(app.billMonthOf(p).month)}|${app.billMonthOf(p).status.name}',
    ],
    'drawReflection': [
      for (final d in app.pendingDraws) '${d.id}|${app.drawReflectionOf(d.date).name}',
    ],
    'calendarDraws': {
      for (var i = -5; i <= 70; i++)
        if (app.cardPaymentSummaryOnDay(today.add(Duration(days: i))).isNotEmpty)
          d10(today.add(Duration(days: i))): [
            for (final c in app.cardPaymentSummaryOnDay(today.add(Duration(days: i))))
              '${c.cardName}|${c.amount}|${c.isConfirmed}',
          ],
    },
    'ledger': [
      for (final r in app.balanceLedger()) '${dt(r.at)}|${r.label}|${r.amount}|${r.isDeposit}|${r.balanceAfter}',
    ],
    'state': {
      'currentBalance': app.currentBalance,
      'walletCash': app.walletCash,
      'balanceUpdatedAt': app.balanceUpdatedAt?.toIso8601String(),
      'handledDrawIds': (app.handledDrawIds.toList()..sort()),
      'paidSalaryKeys': (app.paidSalaryKeys.toList()..sort()),
    },
    ...extraSnapshotOf(app),
    'incomeWall': {
      for (final y in [now.year - 1, now.year, now.year + 1])
        '$y': () {
          final w = app.incomeWallStatus(y);
          return '${w.income}|${w.nextWall?.amount}|${w.nextWall?.label}|${w.remaining}';
        }(),
    },
  };
}


/// 差分テスト用（Phase 4-3 で足した項目）: 予想・確認待ち以外の読み取りの窓口（色・設定から計算したぶん・予算・勤務先ごとの収入・
/// 給料日・カードの請求・締め期間・目標貯金など）。計算を lib/domain へ移すときに、移す前の出力と比べるため。
/// 💡 項目は移す先ごとに分けてある（食い違ったとき、どこを移したときに変わったか分かるように）。
Map<String, Object?> extraSnapshotOf(HouseholdHarness app) {
  final now = app.clockNow();
  final today = DateTime(now.year, now.month, now.day);
  final months = [for (var i = -2; i <= 2; i++) DateTime(now.year, now.month + i)];
  String ym(DateTime m) => '${m.year}-${m.month.toString().padLeft(2, '0')}';
  String? d(DateTime? x) => x == null ? null : d10(x);
  final cards = app.cardChoices;
  final bankPayments = app.payments.where((p) => p.source == PaymentSource.bank).toList();
  return {
    'xExpense': {
      for (final m in months)
        ym(m): {
          'items': [
            for (final e in app.expenseBreakdownOf(m)) '${e.label}|${e.amount}|${e.colorValue}',
          ],
          'summary': () {
            final s = app.expenseSummaryOf(m);
            return '${s.total}|${s.fromSettings}';
          }(),
          'byCard': app.paymentTotalsByCardOf(m),
          'installment': app.installmentTotalOf(m),
          'installmentByCard': app.installmentTotalByCardOf(m),
          'installmentFolded': app.installmentFoldedInto(m),
          'unassigned': app.unassignedInstallmentTotalOf(m),
          'loanByCard': app.loanTotalByCardOf(m),
          'downByCard': app.downPaymentByCardOf(m),
          'subs': [for (final s in app.subscriptionsUsedIn(m)) s.id],
          'subTotal': app.subscriptionTotalOf(m),
          'atm': app.withdrawalsOf(m),
          'activeLoans': [for (final l in app.activeLoansIn(m)) l.id],
          'confirmed': app.isExpenseConfirmedByBank(m),
          'cards': {
            for (final c in cards)
              c: '${app.isCardConfirmedByBank(c, m)}|${app.cardFoldedExtrasOf(c, m)}',
          },
          'listTotals': [
            for (final c in [null, ...cards])
              for (final searching in [false, true])
                () {
                  final shown = app.payments.where((p) =>
                      p.paymentDate.year == m.year && p.paymentDate.month == m.month && (c == null || p.cardName == c));
                  final t = app.paymentListTotals(month: m, shown: shown, card: c, searching: searching);
                  return '$c|$searching|${t.shownTotal}|${t.installmentPart}';
                }(),
          ],
          'budget': [
            for (final b in app.budgetStatus(m)) '${b.label}|${b.budget}|${b.spent}|${b.over}',
          ],
          'planned': [for (final e in app.plannedExpensesIn(m)) '${e.expense.id}|${d10(e.date)}'],
          'oneTimeForecast': app.oneTimeExpenseForecastIn(m),
        },
      'years': {
        for (final y in [now.year - 1, now.year, now.year + 1])
          '$y': () {
            final s = app.expenseSummaryOfYear(y);
            return '${s.total}|${s.fromSettings}';
          }(),
      },
      'overBudget': [for (final b in app.overBudgetThisMonth) b.label],
      'withoutCard': [for (final i in app.installmentsWithoutCard) i.id],
      'remaining': {for (final i in app.installments) i.id: app.remainingMonthsOf(i)},
      'nextUnpaid': {
        for (final e in app.plannedExpenses) e.id: d(app.nextUnpaidPlannedExpenseDate(e)),
      },
    },
    'xIncome': {
      for (final m in months)
        ym(m): {
          'salary': app.salaryOf(m),
          'actual': app.actualSalaryOf(m),
          'takeHome': app.takeHomeOf(m),
          'arriving': app.incomeArrivingIn(m),
          'hours': app.workHoursOf(m).toStringAsFixed(4),
          'byWorkplace': [
            for (final w in app.incomeByWorkplaceOf(m))
              '${w.key}|${w.name}|${w.colorValue}|${w.estimated}|${w.actual}|${w.hours.toStringAsFixed(4)}'
                  '|${app.workHoursOfWorkplace(m, w.name).toStringAsFixed(4)}'
                  '|${app.takeHomeOfWorkplace(m, w.key)}|${app.estimatedSalaryOfWorkplace(m, w.key)}',
          ],
          'breakdownColors': [
            for (final e in app.incomeBreakdownOf(m)) '${e.label}|${e.colorValue}',
          ],
          'detail': {
            for (final e in app.incomeBreakdownOf(m))
              e.label: [for (final x in app.incomeDetailOf(m, e.label)) '${x.title}|${x.subtitle}|${x.amount}'],
          },
          'paydays': [
            for (final p in app.paydaysInMonth(m)) '${d10(p.date)}|${p.workplace.id}|${p.amount}',
          ],
          'plannedIncomes': [for (final e in app.plannedIncomesIn(m)) '${e.income.id}|${d10(e.date)}'],
          'plannedForecast': app.plannedIncomeForecastIn(m),
          'transfers': [for (final t in app.transfersForecastIn(m)) t.id],
          'transferForecast': app.transferForecastIn(m),
        },
      'offset': app.paydayOffsetMonths,
      'years': {
        for (final y in [now.year - 1, now.year, now.year + 1])
          '$y': '${app.actualSalaryOfYear(y)}|${app.hasActualSalaryInYear(y)}|${app.estimatedSalaryOfYear(y)}',
      },
      'dataYears': app.dataYears,
      'trend': [for (final t in app.monthlyTrend(6)) '${d10(t.month)}|${t.income}|${t.expense}'],
      'wage': {
        for (final w in app.workplaces)
          w.id: [
            for (var i = -60; i <= 60; i += 15)
              app.wagePeriodFor(w, today.add(Duration(days: i)))?.hourlyWage,
          ],
      },
      'near': [
        for (var i = -10; i <= 40; i += 3)
          _workplacesNear(app, today.add(Duration(days: i))).join(','),
      ],
      'awaiting': [for (final w in app.workplaces) if (!app.isReceived(paydayOf(w, DateTime(now.year, now.month)))) w.id],
      'paid': {
        for (final w in app.workplaces)
          w.id: [for (var b = -3; b <= 1; b++) app.isReceived(paydayOf(w, DateTime(now.year, now.month + b)))],
      },
      'days': {
        for (var i = -5; i <= 40; i++)
          if (app.paydaysOnDay(today.add(Duration(days: i))).isNotEmpty ||
              app.plannedIncomesOnDay(today.add(Duration(days: i))).isNotEmpty)
            d10(today.add(Duration(days: i))): [
              for (final p in app.paydaysOnDay(today.add(Duration(days: i)))) '${p.workplace.id}|${p.amount}',
              for (final p in app.plannedIncomesOnDay(today.add(Duration(days: i)))) 'plan:${p.id}',
            ],
      },
    },
    'xForecast': {
      for (final m in months)
        ym(m): {
          'drawItems': [
            for (final e in app.drawBreakdownOf(m)) '${e.label}|${e.amount}|${e.colorValue}',
          ],
          'drawn': app.drawnInMonth(m),
          'installmentPart': app.installmentPartOfDraw(m),
          'subDraws': [for (final s in app.subscriptionDrawsIn(m)) '${s.title}|${s.amount}|${d10(s.date)}'],
          'loanDraws': [for (final l in app.accountLoanDrawsIn(m)) '${l.loan.id}|${l.amount}|${d10(l.date)}'],
        },
      'start': app.forecastStart,
      'debits': app.debitsAfterSnapshot(),
      'wallet': app.effectiveWalletCash,
      'days': app.daysSinceBalanceUpdate,
      'outflows': [
        for (final l in app.upcomingOutflows()) '${d10(l.date)}|${l.label}|${l.amount}|${l.certainty.name}',
      ],
      'linesAhead': app.forecastLinesAhead().length,
      'pace': app.monthlyNetPace,
      'savings': () {
        final s = app.savingsForecast();
        return s == null
            ? null
            : '${s.goal}|${d10(s.date)}|${s.monthsLeft}|${s.pace}|${s.projected}|${s.achievable}|${s.requiredMonthly}';
      }(),
    },
    'xCards': {
      for (final c in cards)
        c: {
          'closing': '${app.closingDayOf(c)}|${app.isMonthEndClosing(c)}|${app.closingLabelOf(c)}',
          'interest': app.interestRateOf(c),
          'months': {
            for (final m in months)
              ym(m): '${app.cardBillAmountOf(c, m)}|${app.cardUsageInClosingPeriod(c, m)}|${app.drawLabelOf(c, m)}'
                  '|${d10(app.cardDrawDateOf(c, m))}|${d10(app.drawDateOf(c, m))}'
                  '|${d10(app.cardClosingPeriodOf(c, m).start)}-${d10(app.cardClosingPeriodOf(c, m).end)}',
          },
          'usage': [
            for (var i = -40; i <= 10; i += 5) d(app.drawDateForUsage(c, today.add(Duration(days: i)))),
          ],
        },
      'choices': cards,
    },
    'xPending': {
      'unresolved': [for (final p in app.unresolvedBankBills) p.id],
      'candidates': [
        for (final p in bankPayments)
          [for (final c in app.billMonthCandidatesOf(p)) '${d10(c.month)}>${d10(c.expectedDate)}'].join(','),
      ],
      'loanOf': [for (final p in bankPayments) app.loanForBankBillingName(p.cardName)?.id],
      'atRisk': [for (final x in app.drawsAtRiskOnSnapshotAdvance) x.id],
      'transferFor': [
        for (var i = -8; i <= 6; i += 2)
          app.transferForDeposit(DepositNotice(sourceId: 'x$i', date: today.add(Duration(days: i))))?.id,
      ],
      'reflection': [
        for (var i = -45; i <= 5; i += 5) app.drawReflectionOf(today.add(Duration(days: i))).name,
      ],
      'schedule': [
        for (final e in app.upcomingSchedule(days: 5))
          '${e.start.toIso8601String()}|${e.end?.toIso8601String()}|${e.title}|${e.isShift}|${e.allDay}',
      ],
    },
  };
}

// 給料日が [date] の前後 3 日の勤務先（近い順）。以前の IncomeCalc.workplacesWithPaydayNear と同じ並び
List<String> _workplacesNear(HouseholdHarness app, DateTime date) => [
      for (final w in app.workplaces)
        for (final p in paydaysBetween(w, DateTime(date.year, date.month, date.day - 3), DateTime(date.year, date.month, date.day + 3)))
          (id: w.id, days: daysApart(p.date, date)),
    ].sorted((a, b) => a.days.compareTo(b.days)).map((e) => e.id).toList();

extension<T> on List<T> {
  List<T> sorted(int Function(T, T) compare) => [...this]..sort(compare);
}
