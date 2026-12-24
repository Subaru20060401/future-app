// 💡 2 回目の独立レビュー（2026-12-24）で見つかったものを、手計算の値で固定する。
//   どれも画面は壊れず、金額が静かに間違う・選んだものが黙って捨てられる形だった（docs/migration-progress.md 10-5）。
import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/app/providers.dart';
import 'package:my_counter_app/domain/gmail/reconcile.dart';
import 'package:my_counter_app/domain/repositories/card_repository.dart' show UnsettledBill;
import 'package:my_counter_app/ui/core/unsettled_bill_text.dart';
import 'package:my_counter_app/ui/features/balance_history/view_models/balance_history_view_model.dart';
import 'package:my_counter_app/ui/features/payments/view_models/card_payments_view_model.dart';
import 'package:my_counter_app/ui/features/payments/view_models/loans_view_model.dart';
import 'package:my_counter_app/ui/features/shifts/view_models/recurring_shift_view_model.dart';
import 'package:my_counter_app/ui/features/shifts/view_models/shift_form_view_model.dart';

import 'support/household_harness.dart';
import 'support/test_app.dart';

final _now = DateTime(2026, 12, 18, 10);

MailPayment _mail(String card, int amount, DateTime date, String sourceId, {PaymentSource source = PaymentSource.usage}) =>
    (cardName: card, amount: amount, date: date, source: source, sourceId: sourceId, note: '');

void main() {
  group('分割払いにできる明細', () {
    int spent(HouseholdHarness a, DateTime from, int months) => [
          for (var m = 0; m < months; m++)
            for (final e in a.expenseBreakdownOf(DateTime(from.year, from.month + m))) e.amount,
        ].fold(0, (s, v) => s + v);

    test('記録のみの行（ほかのカードで計上済み）は、分割にしない（二重に数える）', () async {
      final a = await fixedApp(_now);
      a.cardPaymentDays.addAll({'Amazonマスター': 26, '三井OLIVE': 26});
      a.reconcilePayments([
        _mail('Amazonマスター', 30000, DateTime(2026, 12, 5, 9), 'amazon#m1'),
        _mail('三井OLIVE', 30000, DateTime(2026, 12, 5, 9, 1), 'm2#0'),
      ]);
      a.moveAmazonPaymentTo(a.payments.firstWhere((p) => p.sourceId == 'amazon#m1').id, '三井OLIVE');
      final c = containerFor(a);
      addTearDown(c.dispose);
      final info = c.read(cardPaymentsViewModelProvider).rows.singleWhere((r) => r.infoOnly);
      expect(info.canInstallment, isFalse);
      // 画面を開いたあとで記録のみになっても、取引の中で断る
      a.convertPaymentToInstallment(info.id, 3);
      expect((a.installments.length, a.payments.length, spent(a, _now, 3)), (0, 2, 30000)); // 買い物は 1 つ
    });

    test('銀行の引落確定は、分割にしない（その月の利用がもう一度数えられる）', () async {
      final a = await fixedApp(_now);
      a.cardPaymentDays['A'] = 10;
      a.cardClosingDays['A'] = 31;
      a.reconcilePayments([
        _mail('A', 50000, DateTime(2026, 11, 5, 9), 'u#0'),
        _mail('A', 50000, DateTime(2026, 12, 10, 9), 'b#0', source: PaymentSource.bank),
      ]);
      final c = containerFor(a);
      addTearDown(c.dispose);
      c.read(cardPaymentsViewModelProvider.notifier).setShowBank(true);
      final bankRow = c.read(cardPaymentsViewModelProvider).rows.singleWhere((r) => r.source == PaymentSource.bank);
      expect(bankRow.canInstallment, isFalse);
      a.convertPaymentToInstallment(bankRow.id, 3);
      expect((a.installments.length, spent(a, DateTime(2026, 11), 6)), (0, 50000));
    });

    test('利用の通知・手で足した明細は、これまでどおり分割にできる', () async {
      final a = await fixedApp(_now);
      a.cardPaymentDays['A'] = 10;
      a.reconcilePayments([_mail('A', 30000, DateTime(2026, 12, 5, 9), 'u#0')]);
      a.addPayment(cardName: 'A', amount: 9000, date: DateTime(2026, 12, 6));
      for (final id in [for (final p in a.payments) p.id]) {
        a.convertPaymentToInstallment(id, 3);
      }
      expect(a.installments.map((i) => i.totalAmount).toList()..sort(), [9000, 30000]);
      expect(a.payments, isEmpty);
    });

    // 💡 メールの ID を記録していなかった頃の明細は「カード・額・時刻」で控える。同じメールが ID つきで届いても、その買い物
    test('ID の無い以前の明細をもとの買い物として控えたあと、同じメールが ID つきで届いても足さない', () async {
      final a = await fixedApp(_now);
      a.cardPaymentDays['A'] = 10;
      a.installments.add(Installment(
          id: 'old', name: 'A', cardName: 'A', totalAmount: 30000,
          installmentCount: 3, remainingMonths: 3, monthlyAmount: 10000, startDate: DateTime(2026, 12, 5, 9)));
      a.payments.add(Payment(
          id: 'x', cardName: 'A', amount: 30000, paymentDate: DateTime(2026, 12, 5, 9), source: PaymentSource.usage));
      a.repairData();
      expect(a.payments, isEmpty);
      a.reconcilePayments([
        _mail('A', 30000, DateTime(2026, 12, 5, 9), 'm1#0'),
        _mail('A', 30000, DateTime(2026, 12, 5, 18), 'm2#0'), // 同じ日・同じ額の、別の買い物
      ]);
      expect([for (final p in a.payments) p.sourceId], ['m2#0']);
    });
  });

  group('ローンの頭金', () {
    LoanInput input({DateTime? downDate, String down = '500000'}) => LoanInput(
        name: '車', principalText: '1000000', countText: '10', payDayText: '5',
        downText: down, downDate: downDate, startMonth: DateTime(2027, 2));

    test('頭金の額だけで支払日が無ければ、黙って捨てずに理由を返す（追加も編集も）', () async {
      final a = await fixedApp(_now);
      final c = containerFor(a);
      addTearDown(c.dispose);
      c.listen(loansViewModelProvider, (_, _) {});
      final vm = c.read(loansViewModelProvider.notifier);
      expect(vm.save(null, input()), '頭金の支払日を選んでください');
      expect(a.loans, isEmpty);

      expect(vm.save(null, input(downDate: DateTime(2027, 1, 20))), isNull);
      expect((a.loans.single.downPayment, a.loans.single.downPaymentDate), (500000, DateTime(2027, 1, 20)));

      expect(vm.save(a.loans.single.id, input()), '頭金の支払日を選んでください');
      expect(a.loans.single.downPaymentDate, DateTime(2027, 1, 20));
      expect(vm.save(a.loans.single.id, input(down: '')), isNull); // 頭金をやめる
      expect(a.loans.single.hasDownPayment, isFalse);
    });
  });

  group('シフト', () {
    Workplace wp({List<WagePeriod>? periods}) =>
        Workplace(id: 'w1', name: 'カフェ', closingDay: 31, paydayDay: 25, wagePeriods: periods ?? [WagePeriod(hourlyWage: 1000)]);

    // 12/22（火）から 1 か月の毎週火曜。1/1 に 1,000 円 → 1,200 円
    Future<(HouseholdHarness, RecurringShiftViewModel, RecurringShiftState)> recurring() async {
      final a = await fixedApp(_now);
      a.addWorkplace(wp(periods: [
        WagePeriod(hourlyWage: 1000),
        WagePeriod(hourlyWage: 1200, effectiveFrom: DateTime(2027, 1, 1)),
      ]));
      final c = containerFor(a);
      addTearDown(c.dispose);
      final p = recurringShiftViewModelProvider(DateTime(2026, 12, 22));
      c.listen(p, (_, _) {});
      return (a, c.read(p.notifier), c.read(p));
    }

    ShiftDraft draft(int wage) => ShiftDraft(
        workplaceId: 'w1', manualName: '', hourlyWage: wage, breakMinutes: 0,
        start: (hour: 9, minute: 0), end: (hour: 17, minute: 0));

    Map<String, int> wages(HouseholdHarness a) => {
          for (final MapEntry(:key, :value) in a.shifts.entries)
            for (final s in value) key: s.hourlyWage,
        };

    test('繰り返しシフトは、時給の変わる日をまたいだら、その日の時給で足す', () async {
      final (a, vm, s) = await recurring();
      expect(vm.wageChangesWithin('w1', s.rangeStart, s.rangeEnd), isTrue);
      expect(vm.wageChangesWithin('w1', s.rangeStart, DateTime(2026, 12, 31)), isFalse);
      expect(vm.add(draft(s.initial.hourlyWage), weekdays: s.weekdays, rangeStart: s.rangeStart, rangeEnd: s.rangeEnd), isNull);
      expect(wages(a),
          {'2026-12-22': 1000, '2026-12-29': 1000, '2027-01-05': 1200, '2027-01-12': 1200, '2027-01-19': 1200});
    });

    test('時給を打ち直していたら、全部その時給', () async {
      final (a, vm, s) = await recurring();
      vm.add(draft(1100), weekdays: s.weekdays, rangeStart: s.rangeStart, rangeEnd: s.rangeEnd);
      expect(wages(a).values.toSet(), {1100});
    });

    test('期間に選んだ曜日が 1 日も無ければ、黙って閉じずに理由を返す', () async {
      final (a, vm, s) = await recurring();
      expect(
          vm.add(s.initial, weekdays: {DateTime.monday}, rangeStart: DateTime(2026, 12, 22), rangeEnd: DateTime(2026, 12, 25)),
          'この期間に、選んだ曜日の日がありません');
      expect(a.shifts, isEmpty);
    });

    // 12/20（日）18〜23 時・時給 1,000 円・深夜 1.25 倍・交通費 500 円: 5,000 + 1 時間 × 250 + 500 = 5,750
    test('勤務先が見つからないシフトを開いてそのまま保存しても、手当と勤務先の記録は変わらない', () async {
      final a = await fixedApp(_now);
      a.addWorkplace(wp());
      a.shifts['2026-12-20'] = [
        ShiftData(
            workplace: '前の店', workplaceId: 'gone', hourlyWage: 1000, transportPerDay: 500, nightMultiplier: 1.25,
            start: DateTime(2026, 12, 20, 18), end: DateTime(2026, 12, 20, 23)),
      ];
      ShiftData shift() => a.shifts['2026-12-20']!.single;
      expect(shift().earnings, 5750);
      final c = containerFor(a);
      addTearDown(c.dispose);
      final p = shiftFormViewModelProvider((day: DateTime(2026, 12, 20), id: shift().id));
      c.listen(p, (_, _) {});
      final d = c.read(p).initial;
      expect(d.workplaceId, isNull);
      expect(c.read(p.notifier).save(d), isNull);
      expect((shift().earnings, shift().workplaceId, c.read(householdCalcProvider).income.unlinkedShifts.length), (5750, 'gone', 1));

      // 時刻だけ直す: 19〜23 時なら 4,000 + 250 + 500
      c.read(p.notifier).save(ShiftDraft(
          workplaceId: null, manualName: '前の店', hourlyWage: 1000, breakMinutes: 0, start: (hour: 19, minute: 0), end: d.end));
      expect((shift().earnings, shift().workplaceId), (4750, 'gone'));

      // 勤務先を選び直したら、その勤務先の設定になる
      c.read(p.notifier).save(ShiftDraft(
          workplaceId: 'w1', manualName: '', hourlyWage: 1000, breakMinutes: 0, start: d.start, end: d.end));
      expect((shift().earnings, shift().workplaceId, shift().workplace), (5000, 'w1', 'カフェ'));
    });

    test('名前を変えた勤務先のシフトは、いまの名前で書き出す。読み直しても増えない・勤務先もできない', () async {
      final a = await fixedApp(_now);
      a.addWorkplace(wp());
      a.addShift(DateTime(2026, 12, 20), ShiftData(
          workplace: 'カフェ', workplaceId: 'w1', hourlyWage: 1000,
          start: DateTime(2026, 12, 20, 9), end: DateTime(2026, 12, 20, 17)));
      final before = a.exportShiftsCsv(); // 名前を変える前に書き出したもの
      a.updateWorkplace(a.workplaces.single.copyWith(name: 'カフェ新宿店'));
      final after = a.exportShiftsCsv();
      expect(after, contains('カフェ新宿店'));

      for (final csv in [before, after]) {
        for (final replace in [false, true]) {
          final r = a.importShiftsCsv(csv, replace: replace);
          expect((r.imported, r.skipped), replace ? (1, 0) : (0, 1), reason: csv);
          expect([for (final w in a.workplaces) w.name], ['カフェ新宿店'], reason: '勤務先が増えていない');
          expect([for (final l in a.shifts.values) for (final s in l) s.workplaceId], ['w1']);
        }
      }
    });
  });

  group('収入の内訳の明細', () {
    // 12/3・12/10 の 9〜13 時（4 時間 × 1,000 円）、交通費 1 回 500 円・月 700 円まで: 8,000 + 700 = 8,700
    test('日付の順に並び、交通費の月の上限の行まで足すと内訳の額になる', () async {
      final a = await fixedApp(_now);
      a.addWorkplace(Workplace(id: 'w1', name: 'カフェ', closingDay: 31, paydayDay: 25,
          wagePeriods: [WagePeriod(hourlyWage: 1000, transportPerDay: 500, transportMonthlyCap: 700)]));
      for (final day in [10, 3]) {
        final d = DateTime(2026, 12, day);
        a.addShift(d, a.buildShiftFromWorkplace(a.workplaces.single, d,
            DateTime(2026, 12, day, 9), DateTime(2026, 12, day, 13), breakMinutes: 0));
      }
      final rows = a.incomeDetailOf(DateTime(2026, 12), 'カフェ');
      expect([for (final r in rows) (r.title, r.amount)], [('12/3（4.0h）', 4500), ('12/10（4.0h）', 4500), ('交通費の上限を超えた分', -300)]);
      expect(a.incomeBreakdownOf(DateTime(2026, 12)).single.amount, 8700);
    });
  });

  test('入出金を取り消したあとの残高の案内は、デビットの利用を引いた額（ホームの残高と同じ）', () async {
    var t = DateTime(2026, 12, 1, 9);
    final a = await clockApp(() => t);
    a.updateBalance(100000);
    t = DateTime(2026, 12, 2, 9);
    a.subtractFromBalance(10000);
    t = DateTime(2026, 12, 6, 9);
    a.payments.add(usage('三菱UFJデビット', 3000, DateTime(2026, 12, 5, 12))); // 残高にはまだ入っていない
    final c = containerFor(a);
    addTearDown(c.dispose);
    c.listen(balanceHistoryViewModelProvider, (_, _) {});
    final row = c.read(balanceHistoryViewModelProvider).rows.singleWhere((e) => e.signedAmount == -10000);
    expect(c.read(balanceHistoryViewModelProvider.notifier).balanceAfterUndo(row), 97000); // 100,000 − 3,000
    a.undoBalanceEntry(a.balanceHistory.singleWhere((e) => e.amount == 10000).id);
    expect(c.read(householdCalcProvider).forecast.effectiveBalance, 97000);
  });

  // 銀行の表記「A銀行」と自分の「A」に割れていて、12/28 の請求が「A」だけ処理済み
  test('まとめられない理由は、確認待ちに出ているか・これから出るかで変える', () {
    UnsettledBill bill(bool waiting) =>
        (card: 'A銀行', handled: 'A', date: DateTime(2026, 12, 28), amount: 5000, waiting: waiting);
    expect(unsettledBillText(bill(true)), endsWith('確認待ちで処理してから、もう一度まとめてください'));
    expect(unsettledBillText(bill(false)), endsWith('12/28 を過ぎると確認待ちに出るので、処理してから、もう一度まとめてください'));
  });
}
