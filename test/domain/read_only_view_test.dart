// 💡 読み取り側から家計データの正本を変えられない（GPT 第 2 回レビュー A2）。
//   以前は「モデルは書き換えられるまま、リストだけ変更不能」で、`calc.plannedIncomes.single.amount = 900` のように
//   中の 1 件を書き換えると、正本が変わり、次の別の操作の保存で端末に入った。
//   今は、見え方の全部のコレクション（日ごとの箱の中・モデルの中のリストも）と、全部のモデルが変えられない。
//   ⚠️ モデルの項目への代入はコンパイルできないので、型を外して（dynamic）実行時に断られることを確かめる。
//     型で防げていること（final だけ・setter なし）は architecture_test がソースから確かめる。
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/domain/household/household_calc.dart';
import 'package:my_counter_app/domain/household/household_codec.dart';
import 'package:my_counter_app/domain/household/household_data.dart';
import 'package:my_counter_app/domain/household/household_state.dart';
import 'package:my_counter_app/domain/models/models.dart';

import 'household_codec_test.dart' show fullState;

/// 見え方の全部のコレクション（名前 → 値）
Map<String, Object> _collections(HouseholdData d) => {
      'shifts': d.shifts, 'events': d.events, 'todos': d.todos, 'workplaces': d.workplaces,
      'cardPaymentDays': d.cardPaymentDays, 'cardClosingDays': d.cardClosingDays,
      'cardInterestRates': d.cardInterestRates, 'cardIcons': d.cardIcons, 'payments': d.payments,
      'trashedPayments': d.trashedPayments, 'installments': d.installments, 'subscriptions': d.subscriptions,
      'loans': d.loans, 'plannedExpenses': d.plannedExpenses, 'paidPlannedExpenseKeys': d.paidPlannedExpenseKeys,
      'withdrawals': d.withdrawals, 'foldedDebitKeys': d.foldedDebitKeys, 'cardAliases': d.cardAliases,
      'cardTypes': d.cardTypes, 'chargeLinks': d.chargeLinks, 'settledAt': d.settledAt,
      'rowPayments': d.rowPayments, 'rowTraces': d.rowTraces, 'keptRows': d.keptRows,
      'bankBillMonths': d.bankBillMonths, 'plannedIncomes': d.plannedIncomes,
      'receivedPlannedKeys': d.receivedPlannedKeys, 'paidSalaryKeys': d.paidSalaryKeys, 'salaryReceipts': d.salaryReceipts,
      'pendingDeposits': d.pendingDeposits, 'paypayTransfers': d.paypayTransfers,
      'receivedTransfers': d.receivedTransfers, 'handledDrawIds': d.handledDrawIds,
      'balanceHistory': d.balanceHistory, 'budgets': d.budgets, 'actualSalaries': d.actualSalaries,
      'actualSalariesByWp': d.actualSalariesByWp, 'specialCalendarIds': d.specialCalendarIds,
      'specialCalendarSigs': d.specialCalendarSigs, 'paymentNotes': d.paymentNotes,
      'amazonCardOverrides': d.amazonCardOverrides, 'convertedPaymentKeys': d.convertedPaymentKeys,
      'convertedSourceIds': d.convertedSourceIds, 'deletedSourceIds': d.deletedSourceIds,
      'deletedDupKeys': d.deletedDupKeys, 'handledDepositIds': d.handledDepositIds, //
    };

String _dump(HouseholdState s) => jsonEncode(HouseholdCodec.toStorage(s.view()));

void _expectFixedList(List<dynamic> list, String name) {
  expect(list, isNotEmpty, reason: '$name: 中身の無いものは確かめたことにならない');
  final tries = <void Function()>[
    () => list.clear(),
    () => list.removeAt(0),
    () => list.removeLast(),
    () => list[0] = list[0],
    () => list.add(list[0]),
    () => list.insert(0, list[0]),
    () => list.sort((_, _) => 0),
    () => list.removeWhere((_) => true),
    () => list.length = 0,
  ];
  for (final (i, t) in tries.indexed) {
    expect(t, throwsUnsupportedError, reason: '$name の $i 番目の変え方');
  }
}

/// [model] の、JSON に書く全部の項目への代入が断られる
void _expectImmutable(Object model, Map<String, dynamic> json, String name) {
  final dynamic m = model;
  // 💡 名前を文字で指定した代入は Dart ではできないので、金額・題名・日付などよく書き換える項目を並べて試す
  final tries = <void Function()>[
    () => m.id = 'x',
    () => m.amount = 1,
    () => m.title = 'x',
    () => m.name = 'x',
    () => m.paid = true,
    () => m.completed = true,
    () => m.calendarEventId = 'x',
    () => m.date = DateTime(2020),
    () => m.start = DateTime(2020),
    () => m.deadline = DateTime(2020),
    () => m.cardName = 'x',
    () => m.monthlyAmount = 1,
    () => m.principal = 1,
    () => m.hourlyWage = 1,
    () => m.wagePeriods = <WagePeriod>[],
    () => m.bankBillingNames = <String>[],
  ];
  for (final (i, t) in tries.indexed) {
    expect(t, throwsNoSuchMethodError, reason: '$name の $i 番目の代入');
  }
  expect(json, isNotEmpty);
}

void main() {
  test('見え方のコレクションは全部、足す・消す・入れ替えるを断る', () {
    final s = fullState();
    final before = _dump(s);
    final all = _collections(s.view());
    expect(all.length, 46, reason: '項目を足したら、ここにも足す');
    for (final e in all.entries) {
      switch (e.value) {
        case final List<dynamic> list:
          _expectFixedList(list, e.key);
        case final Set<dynamic> set:
          expect(set, isNotEmpty, reason: e.key);
          expect(() => set.add(set.first), throwsUnsupportedError, reason: e.key);
          expect(() => set.remove(set.first), throwsUnsupportedError, reason: e.key);
          expect(() => set.clear(), throwsUnsupportedError, reason: e.key);
          expect(() => set.removeWhere((_) => true), throwsUnsupportedError, reason: e.key);
        case final Map<dynamic, dynamic> map:
          expect(map, isNotEmpty, reason: e.key);
          final k = map.keys.first;
          expect(() => map[k] = map[k], throwsUnsupportedError, reason: e.key);
          expect(() => map.remove(k), throwsUnsupportedError, reason: e.key);
          expect(() => map.clear(), throwsUnsupportedError, reason: e.key);
          expect(() => map.removeWhere((_, _) => true), throwsUnsupportedError, reason: e.key);
          if (map[k] case final List<dynamic> box) {
            _expectFixedList(box, '${e.key} の箱（[]）');
            _expectFixedList(map.values.first as List, '${e.key} の箱（values）');
            _expectFixedList(map.entries.first.value as List, '${e.key} の箱（entries）');
            map.forEach((_, v) => _expectFixedList(v as List, '${e.key} の箱（forEach）'));
          }
        default:
          fail('${e.key} の型');
      }
    }
    expect(_dump(s), before);
  });

  test('家計データの 1 件ずつの型は全部、代入を断る', () {
    final d = fullState().view();
    final models = <String, (Object, Map<String, dynamic>)>{
      'シフト': (d.shifts.values.first.first, d.shifts.values.first.first.toJson()),
      '予定': (d.events.values.first.first, d.events.values.first.first.toJson()),
      'やること': (d.todos.values.first.first, d.todos.values.first.first.toJson()),
      '勤務先': (d.workplaces.first, d.workplaces.first.toJson()),
      '明細': (d.payments.first, d.payments.first.toJson()),
      '分割': (d.installments.first, d.installments.first.toJson()),
      '定期': (d.subscriptions.first, d.subscriptions.first.toJson()),
      'ローン': (d.loans.first, d.loans.first.toJson()),
      '予定支出': (d.plannedExpenses.first, d.plannedExpenses.first.toJson()),
      '予定入金': (d.plannedIncomes.first, d.plannedIncomes.first.toJson()),
      '引き出し': (d.withdrawals.first, d.withdrawals.first.toJson()),
      '入金通知': (d.pendingDeposits.first, d.pendingDeposits.first.toJson()),
      'PayPay の出金': (d.paypayTransfers.first, d.paypayTransfers.first.toJson()),
      '入出金の履歴': (d.balanceHistory.first, d.balanceHistory.first.toJson()),
      '給料の受け取り': (d.salaryReceipts.first, d.salaryReceipts.first.toJson()),
      '給料の受け取り（決められない）': (d.salaryReceipts.last, d.salaryReceipts.last.toJson()),
    };
    for (final e in models.entries) {
      _expectImmutable(e.value.$1, e.value.$2, e.key);
    }
  });

  test('モデルの中のリスト（勤務先の時給・ローンの請求名・やることの通知）も変えられず、渡した側のリストとも切れている', () {
    final periods = [WagePeriod(hourlyWage: 1000), WagePeriod(hourlyWage: 1100, effectiveFrom: DateTime(2026, 6))];
    final names = ['カ）テスト'], days = [1, 3];
    final w = Workplace(id: 'w', name: 'A', wagePeriods: periods);
    final loan = Loan(id: 'l', name: 'A', principal: 1000, totalCount: 2, startMonth: DateTime(2026), bankBillingNames: names);
    final todo = TodoData(id: 't', title: 'A', deadline: DateTime(2026), reminderDaysBefore: days);
    for (final (w, loan, todo) in [
      (w, loan, todo),
      (w.copyWith(wagePeriods: periods), loan.copyWith(bankBillingNames: names), todo.copyWith(reminderDaysBefore: days)),
      (Workplace.fromJson(w.toJson()), Loan.fromJson(loan.toJson()), TodoData.fromJson(todo.toJson())),
    ]) {
      _expectFixedList(w.wagePeriods, '時給');
      _expectFixedList(loan.bankBillingNames, '請求名');
      _expectFixedList(todo.reminderDaysBefore, '通知');
    }
    periods.clear();
    names.clear();
    days.clear();
    expect((w.wagePeriods.length, loan.bankBillingNames.length, todo.reminderDaysBefore.length), (2, 1, 2));
  });

  test('計算（HouseholdCalc）から受け取るコレクションでも、正本は変えられない', () {
    final s = fullState();
    final before = _dump(s);
    final calc = HouseholdCalc(s.view(), DateTime(2026, 12, 1));
    expect(() => calc.plannedIncomes.clear(), throwsUnsupportedError);
    expect(() => calc.shifts.values.first.clear(), throwsUnsupportedError);
    // 計算が新しく作って返すリストは、変えられても正本とは別
    calc.forecast.forecastMonths().clear();
    expect(_dump(s), before);
  });

  test('写し（copy）は全項目を持ち、写しを変えても元は変わらない（取引・取り込みの土台）', () {
    final s = fullState();
    final before = _dump(s);
    final c = s.copy();
    expect(_dump(c), before, reason: '写し忘れた項目があると、取引のたびにその項目が消える');
    // 写しの全部のコレクションを空にする
    for (final m in <Map<String, List<Object>>>[c.shifts, c.events, c.todos]) {
      for (final box in m.values) {
        box.clear();
      }
    }
    for (final Object x in [
      c.shifts, c.events, c.todos, c.workplaces, c.cardPaymentDays, c.cardClosingDays, c.cardInterestRates, c.cardIcons,
      c.payments, c.trashedPayments, c.installments, c.subscriptions, c.loans, c.plannedExpenses,
      c.paidPlannedExpenseKeys, c.withdrawals, c.foldedDebitKeys, c.cardAliases, c.bankBillMonths, c.plannedIncomes,
      c.cardTypes, c.chargeLinks, c.settledAt, c.rowPayments, c.rowTraces, c.keptRows, //
      c.receivedPlannedKeys, c.paidSalaryKeys, c.salaryReceipts, c.pendingDeposits, c.paypayTransfers, c.receivedTransfers,
      c.handledDrawIds, c.balanceHistory, c.budgets, c.actualSalaries, c.actualSalariesByWp, c.specialCalendarIds,
      c.specialCalendarSigs, c.paymentNotes, c.amazonCardOverrides, c.convertedPaymentKeys, c.convertedSourceIds,
      c.deletedSourceIds, c.deletedDupKeys, c.handledDepositIds, //
    ]) {
      (x as dynamic).clear();
    }
    c
      ..currentBalance = 0
      ..walletCash = 0
      ..goalDate = null;
    expect(_dump(s), before);
  });
}
