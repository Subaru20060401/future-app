// 💡 lib/domain へ移した計算を、AppState を通さずに直接試す（Phase 4-3）。
//   期待値はコメントの手計算から書く（差分テストの記録とは別の根拠）。
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:my_counter_app/card_styles.dart';
import 'package:my_counter_app/domain/expense/expense.dart';
import 'package:my_counter_app/domain/forecast/forecast.dart';
import 'package:my_counter_app/domain/household/household_calc.dart';
import 'package:my_counter_app/domain/household/household_data.dart';
import 'package:my_counter_app/domain/models/models.dart';
import 'package:my_counter_app/domain/rules/date_keys.dart';

/// 空の家計データ（必要なところだけ引数で埋める）
HouseholdData household({
  List<Payment>? payments,
  Map<String, int>? cardPaymentDays,
  int currentBalance = 0,
  DateTime? balanceUpdatedAt,
  Set<String>? handledDrawIds,
}) =>
    HouseholdData(
      shifts: {},
      workplaces: [],
      cardPaymentDays: cardPaymentDays ?? {},
      cardClosingDays: {},
      payments: payments ?? [],
      installments: [],
      subscriptions: [],
      loans: [],
      plannedExpenses: [],
      paidPlannedExpenseKeys: {},
      withdrawals: [],
      currentBalance: currentBalance,
      balanceUpdatedAt: balanceUpdatedAt,
      balanceEnteredAt: null,
      foldedDebitKeys: {},
      cardAliases: {},
      bankBillMonths: {},
      plannedIncomes: [],
      receivedPlannedKeys: {},
      paidSalaryKeys: {},
      salaryPaidThroughMonth: null,
      pendingDeposits: [],
      paypayTransfers: [],
      receivedTransfers: {},
      handledDrawIds: handledDrawIds ?? {},
      budgets: {},
      goalAmount: 0,
      goalDate: null,
      actualSalaries: {},
      actualSalariesByWp: {},
    );

Payment usage(String card, int amount, DateTime date) =>
    Payment(id: 'p-$card-$amount', cardName: card, amount: amount, paymentDate: date, source: PaymentSource.usage);

void main() {
  final now = DateTime(2026, 12, 18, 10);

  group('HouseholdCalc（AppState を通さない）', () {
    test('カードの引き落としの予想を手計算どおりに出す（n 月の引き落とし＝n-1 月の利用・休みは翌営業日・ゲート）', () {
      // 残高 100,000 円（12/10 に書いた）。楽天カードは 27 日払い。
      //   11 月の利用 30,000 円 → 12 月の引き落とし。12/27 は日曜 → 12/28（月）。12/28 は 12/10 より後なので予想に入る
      //   12 月の利用 12,000 円 → 1 月の引き落とし。1/27 は水曜
      //   今月末 = 100,000 − 30,000 = 70,000
      //   来月末 = 70,000 − 12,000 = 58,000
      //   翌々月末 = 58,000（2 月に引き落とすぶん＝1 月の利用は無い）
      final calc = HouseholdCalc(
        household(
          payments: [usage('楽天カード', 30000, DateTime(2026, 11, 5)), usage('楽天カード', 12000, DateTime(2026, 12, 3))],
          cardPaymentDays: {'楽天カード': 27},
          currentBalance: 100000,
          balanceUpdatedAt: DateTime(2026, 12, 10, 9),
        ),
        now,
      );
      final months = calc.forecast.forecastMonths();
      expect([for (final m in months) m.end], [70000, 58000, 58000]);
      final dec = months[0].lines.single;
      expect(dec.date, DateTime(2026, 12, 28));
      expect(dec.amount, -30000);
      expect(dec.kind, ForecastKind.draw);
      expect(months[1].lines.single.date, DateTime(2027, 1, 27));
      // 💡 支出（利用月）はゲートを使わない: 11 月の支出は 30,000 円のカード 1 行
      expect(calc.expense.expenseBreakdownOf(DateTime(2026, 11)),
          [(label: '楽天カード', amount: 30000, kind: ExpenseKind.card)]);
    });

    test('残高を書いた日より前の引き落としは予想から外す（二重計上ゲート）。確認待ちには残る', () {
      // 残高を 12/29 に書いた → 12/28 の引き落としは書いた残高に入っている扱い。今月末＝残高のまま 100,000
      //   確認待ち（直近 62 日で日付が過ぎたもの）にはゲートを使わないので、12/28 の楽天（予定）30,000 円が出る
      final calc = HouseholdCalc(
        household(
          payments: [usage('楽天カード', 30000, DateTime(2026, 11, 5))],
          cardPaymentDays: {'楽天カード': 27},
          currentBalance: 100000,
          balanceUpdatedAt: DateTime(2026, 12, 29, 9),
        ),
        DateTime(2026, 12, 30, 10),
      );
      expect(calc.forecast.forecastMonths(count: 1).single.end, 100000);
      final pending = calc.pending.pendingDraws;
      expect(pending.map((d) => '${d.id}|${d.amount}|${d.date}'),
          ['card:楽天カード:2026-12|30000|${DateTime(2026, 12, 28)}']);
    });

    test('処理済みの確認待ちは出さない（handledDrawIds）', () {
      final calc = HouseholdCalc(
        household(
          payments: [usage('楽天カード', 30000, DateTime(2026, 11, 5))],
          cardPaymentDays: {'楽天カード': 27},
          balanceUpdatedAt: DateTime(2026, 12, 29),
          handledDrawIds: {'card:楽天カード:2026-12'},
        ),
        DateTime(2026, 12, 30, 10),
      );
      expect(calc.pending.pendingDraws, isEmpty);
    });

    test('計算に渡す家計データは書き換えられない（読み取り専用の見え方）', () {
      final payments = [usage('楽天カード', 1000, DateTime(2026, 12, 1))];
      final handled = <String>{};
      final data = household(payments: payments, handledDrawIds: handled);
      expect(() => data.payments.add(usage('x', 1, now)), throwsUnsupportedError);
      expect(() => data.handledDrawIds.add('x'), throwsUnsupportedError);
      expect(() => data.cardPaymentDays['x'] = 1, throwsUnsupportedError);
      // 💡 包みは元のコレクションの見え方（写しではない）: 元を変えると見え方も変わる
      payments.add(usage('三井OLIVE', 2000, DateTime(2026, 12, 2)));
      expect(data.payments, hasLength(2));
    });
  });

  group('日付のキー（intl から置き換えた）', () {
    test('monthKey・dayKey は以前の DateFormat と同じ形（保存してある記録のキーと一致する）', () {
      for (var d = DateTime(1999, 12, 25); d.isBefore(DateTime(2031, 1, 10)); d = d.add(const Duration(days: 37))) {
        expect(monthKey(d), DateFormat('yyyy-MM').format(d));
        expect(dayKey(d), DateFormat('yyyy-MM-dd').format(d));
        expect(monthDay(d), DateFormat('M/d').format(d));
      }
    });
  });

  group('支出の内訳の色（lib/domain は種類だけ）', () {
    // 💡 以前の値（Colors.deepOrange・indigo・purple・brown の ARGB）。移す前の出力との一致は差分テスト（xExpense）でも見ている
    test('種類から以前と同じ色にする', () {
      expect(expenseColorValueOf(ExpenseKind.card, '楽天カード'), cardColorOf('楽天カード').toARGB32());
      expect(expenseColorValueOf(ExpenseKind.unassignedInstallment, '分割払い（カード未設定）'), 0xFFFF5722);
      expect(expenseColorValueOf(ExpenseKind.accountLoan, '車のローン'), 0xFF3F51B5);
      expect(expenseColorValueOf(ExpenseKind.subscription, '定期支払い'), 0xFF9C27B0);
      expect(expenseColorValueOf(ExpenseKind.atm, 'ATM'), 0xFF795548);
    });
  });
}
