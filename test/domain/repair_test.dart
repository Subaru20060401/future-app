// 💡 自己修復（lib/domain/household/repair.dart）を AppState を通さずに試す（Phase 4-4）。
//   守ること: 何度走らせても同じ・失った情報を推測で作らない・ID と予定の ID を引き継ぐ・手動の明細は消さない。
import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/domain/household/household_data.dart';
import 'package:my_counter_app/domain/household/repair.dart';
import 'package:my_counter_app/domain/models/models.dart';
import 'package:my_counter_app/domain/rules/billing_rules.dart';

const palette = [0xFF000001, 0xFF000002, 0xFF000003];

class Messy {
  final shifts = <String, List<ShiftData>>{};
  final workplaces = <Workplace>[];
  final payments = <Payment>[];
  final installments = <Installment>[];
  final loans = <Loan>[];
  final plannedExpenses = <PlannedExpense>[];
  final handledDrawIds = <String>{};
  final paidPlannedExpenseKeys = <String>{};
  var _n = 0;
  String newId() => 'wp-${_n++}';

  RepairTarget get target => RepairTarget(
      shifts: shifts,
      workplaces: workplaces,
      payments: payments,
      installments: installments,
      loans: loans,
      plannedExpenses: plannedExpenses,
      handledDrawIds: handledDrawIds,
      paidPlannedExpenseKeys: paidPlannedExpenseKeys);

  BillingRules get billing => BillingRules(HouseholdData(
        shifts: shifts,
        events: const {},
        workplaces: workplaces,
        cardPaymentDays: const {},
        cardClosingDays: const {},
        cardInterestRates: const {},
        cardIcons: const {},
        payments: payments,
        trashedPayments: const [],
      todos: const {},
        installments: installments,
        subscriptions: const [],
        loans: loans,
        plannedExpenses: const [],
        paidPlannedExpenseKeys: const {},
        withdrawals: const [],
        currentBalance: 0,
        balanceUpdatedAt: null,
        balanceEnteredAt: null,
        foldedDebitKeys: const {},
        cardAliases: const {},
        bankBillMonths: const {},
        plannedIncomes: const [],
        receivedPlannedKeys: const {},
        paidSalaryKeys: const {},
        salaryPaidThroughMonth: null,
        pendingDeposits: const [],
        paypayTransfers: const [],
        receivedTransfers: const {},
        handledDrawIds: const {},
        balanceHistory: const [],
        budgets: const {},
        goalAmount: 0,
        goalDate: null,
        actualSalaries: const {},
        actualSalariesByWp: const {},
      ));

  bool repair() => repairHousehold(target, billing: billing, workplacePalette: palette, newWorkplaceId: newId);
}

Payment pay(String id, String card, int amount, DateTime d, PaymentSource source) =>
    Payment(id: id, cardName: card, amount: amount, paymentDate: d, source: source);

ShiftData shift(String place, DateTime start, {int wage = 1000, String? id, String? eventId}) => ShiftData(
      id: id,
      workplace: place,
      hourlyWage: wage,
      start: start,
      end: start.add(const Duration(hours: 4)),
      calendarEventId: eventId,
    );

void main() {
  test('古い形のデータを直し、2 回目は何も変えない（何度走らせても同じ）', () {
    final m = Messy();
    m.payments.add(pay('p1', '三井住友', 1000, DateTime(2026, 11, 3), PaymentSource.usage));
    m.installments.add(Installment(
        id: 'i1', name: 'テレビ (2026-03-11)', cardName: '三井住友', totalAmount: 60000,
        installmentCount: 6, remainingMonths: 3, monthlyAmount: 10000));
    m.shifts['2026-11-02'] = [shift('カフェ', DateTime(2026, 11, 2, 10), id: 'sh-a', eventId: 'ev-a')];
    m.plannedExpenses.add(PlannedExpense(id: 'pe', title: '車検', amount: 80000, date: DateTime(2026, 11, 24)));
    m.handledDrawIds.add('plan:pe:2026-11'); // 以前の「まとめて確認」で処理済みの印だけ付いた

    expect(m.repair(), isTrue);
    expect(m.paidPlannedExpenseKeys, {'pe|2026-11'});
    expect(m.payments.single.cardName, '三井OLIVE');
    expect(m.installments.single.cardName, '三井OLIVE');
    expect(m.installments.single.startDate, DateTime(2026, 3, 11)); // 名前の日付から戻す
    expect(m.workplaces.map((w) => w.name), ['カフェ']);

    final before = (
      m.payments.map((p) => p.toJson()).toList().toString(),
      m.installments.map((i) => i.toJson()).toList().toString(),
      m.workplaces.map((w) => w.toJson()).toList().toString(),
      m.shifts.map((k, v) => MapEntry(k, v.map((s) => s.toJson()).toList())).toString(),
    );
    expect(m.repair(), isFalse);
    expect((
      m.payments.map((p) => p.toJson()).toList().toString(),
      m.installments.map((i) => i.toJson()).toList().toString(),
      m.workplaces.map((w) => w.toJson()).toList().toString(),
      m.shifts.map((k, v) => MapEntry(k, v.map((s) => s.toJson()).toList())).toString(),
    ), before);
  });

  test('名前に日付の無い分割払いは、開始日を推測で作らない', () {
    final m = Messy();
    m.installments.add(Installment(
        id: 'i1', name: 'テレビ', totalAmount: 60000, installmentCount: 6, remainingMonths: 3, monthlyAmount: 10000));
    expect(m.repair(), isFalse);
    expect(m.installments.single.startDate, isNull);
  });

  group('勤務先の紐づけ（migrateWorkplaces）', () {
    test('シフトの ID と予定の ID を引き継ぎ、勤務先の時給は最新のシフトから取る', () {
      final m = Messy();
      m.shifts['2026-10-01'] = [shift('本屋', DateTime(2026, 10, 1, 9), wage: 1000, id: 'sh-old', eventId: 'ev-old')];
      m.shifts['2026-11-01'] = [shift('本屋', DateTime(2026, 11, 1, 9), wage: 1100, id: 'sh-new')];
      expect(migrateWorkplaces(m.shifts, m.workplaces, palette: palette, newId: m.newId), isTrue);
      final w = m.workplaces.single;
      expect(w.id, 'wp-0');
      expect(w.wagePeriods.single.hourlyWage, 1100);
      final old = m.shifts['2026-10-01']!.single;
      expect(old.id, 'sh-old');
      expect(old.calendarEventId, 'ev-old');
      expect(old.workplaceId, 'wp-0');
      expect(old.hourlyWage, 1000); // シフトの時給はそのまま
    });

    test('色は登録済みの勤務先の数で順に選ぶ（既存の勤務先は作り直さない）', () {
      final m = Messy();
      m.workplaces.add(Workplace(id: 'wp-x', name: '既存'));
      m.shifts['2026-11-01'] = [
        shift('既存', DateTime(2026, 11, 1, 9)),
        shift('新しい店', DateTime(2026, 11, 1, 15)),
      ];
      migrateWorkplaces(m.shifts, m.workplaces, palette: palette, newId: m.newId);
      expect(m.workplaces.map((w) => w.name), ['既存', '新しい店']);
      expect(m.workplaces.last.colorValue, palette[1]);
      expect(m.shifts['2026-11-01']!.map((s) => s.workplaceId), ['wp-x', 'wp-0']);
    });
  });

  group('処理済みの予定支出に払い済みの印（markHandledPlannedExpensesPaid）', () {
    test('処理済みの予定支出の回だけ付ける（消した予定支出・ほかの種類の確認待ちには付けない）。2 回目は何も変えない', () {
      final m = Messy();
      m.plannedExpenses.addAll([
        PlannedExpense(id: 'pe', title: '車検', amount: 80000, date: DateTime(2026, 11, 24)),
        PlannedExpense(id: 'club', title: '部費', amount: 3000, date: DateTime(2026, 10, 1), monthly: true),
      ]);
      m.handledDrawIds.addAll([
        'plan:pe:2026-11',
        'plan:club:2026-10',
        'plan:club:2026-11',
        'plan:gone:2026-11', // 消した予定支出（削除で払い済みの記録も消している）
        'sub:s1:2026-11',
        'loan:pc:2026-11',
      ]);
      m.paidPlannedExpenseKeys.add('club|2026-10'); // 1 件ずつ確認した回は既に付いている
      expect(markHandledPlannedExpensesPaid(m.handledDrawIds, m.paidPlannedExpenseKeys, m.plannedExpenses), isTrue);
      expect(m.paidPlannedExpenseKeys, {'pe|2026-11', 'club|2026-10', 'club|2026-11'});
      expect(markHandledPlannedExpensesPaid(m.handledDrawIds, m.paidPlannedExpenseKeys, m.plannedExpenses), isFalse);
    });
  });

  group('分割へ移した明細の掃除（cleanupInstallmentDuplicates）', () {
    test('カード・金額・利用日が分割と同じ自動の明細だけ消す（手動は残す）', () {
      final m = Messy();
      final d = DateTime(2026, 11, 5, 12, 30);
      m.installments.add(Installment(
          id: 'i1', name: '冷蔵庫', cardName: '楽天カード', totalAmount: 90000,
          installmentCount: 3, remainingMonths: 3, monthlyAmount: 30000, startDate: DateTime(2026, 11, 5)));
      m.payments.addAll([
        pay('auto', '楽天カード', 90000, d, PaymentSource.usage),
        pay('manual', '楽天カード', 90000, d, PaymentSource.manual),
        pay('other-day', '楽天カード', 90000, DateTime(2026, 11, 6), PaymentSource.usage),
        pay('other-card', 'イオン', 90000, d, PaymentSource.usage),
      ]);
      expect(cleanupInstallmentDuplicates(m.payments, m.installments), 1);
      expect(m.payments.map((p) => p.id), ['manual', 'other-day', 'other-card']);
      expect(cleanupInstallmentDuplicates(m.payments, m.installments), 0);
    });
  });
}
