// 💡 予想・集計の出力を、比べやすい形（JSON にできる Map）にまとめる。
//   回帰の記録（forecast_regression_test）と差分テスト（parity_test）で使う。
//   ⚠️ 項目を変えると記録が変わる。変えたら記録し直し、理由をコミットに書く。
import 'package:my_counter_app/app_state.dart';

String d10(DateTime d) => d.toIso8601String().substring(0, 10);

Map<String, Object?> snapshotOf(AppState app) {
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
            for (final e in app.drawBreakdownOf(m)) e.label: d10(app.drawDateOf(e.label, m)),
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
Map<String, Object?> paritySnapshotOf(AppState app) {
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
    'incomeWall': {
      for (final y in [now.year - 1, now.year, now.year + 1])
        '$y': () {
          final w = app.incomeWallStatus(y);
          return '${w.income}|${w.nextWall?.amount}|${w.nextWall?.label}|${w.remaining}';
        }(),
    },
  };
}
