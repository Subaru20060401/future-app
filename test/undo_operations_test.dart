// 💡 「元に戻す」の結合テスト（Phase 7d）。画面の操作（ViewModel）ごとに、
//   ①案内（何をしたか・いくら動いたか）が出る ②元に戻すと、家計データの全項目と予想が操作の前と同じになる
//   ③変えた所がそのあとで変わっていれば戻さない、を確かめる。
//   ⚠️ 元に戻せる操作を足したら、この表にも足す
import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderListenable;
import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/app/calendar_export.dart';
import 'package:my_counter_app/app/undo.dart';
import 'package:my_counter_app/domain/household/household_codec.dart';
import 'package:my_counter_app/money_format.dart';
import 'package:my_counter_app/ui/features/balance/view_models/balance_actions_view_model.dart';
import 'package:my_counter_app/ui/features/calendar/view_models/calendar_view_model.dart';
import 'package:my_counter_app/ui/features/events/view_models/event_edit_view_model.dart';
import 'package:my_counter_app/ui/features/home/view_models/home_view_model.dart';
import 'package:my_counter_app/ui/features/payments/view_models/card_payments_view_model.dart';
import 'package:my_counter_app/ui/features/payments/view_models/installments_view_model.dart';
import 'package:my_counter_app/ui/features/payments/view_models/loans_view_model.dart';
import 'package:my_counter_app/ui/features/payments/view_models/subscriptions_view_model.dart';
import 'package:my_counter_app/ui/features/payments/view_models/withdrawals_view_model.dart';
import 'package:my_counter_app/ui/features/planned/view_models/planned_expenses_view_model.dart';
import 'package:my_counter_app/ui/features/planned/view_models/planned_incomes_view_model.dart';
import 'package:my_counter_app/ui/features/shifts/view_models/recurring_shift_view_model.dart';
import 'package:my_counter_app/ui/features/shifts/view_models/shift_form_view_model.dart';
import 'package:my_counter_app/ui/features/shifts/view_models/shift_templates_view_model.dart';
import 'package:my_counter_app/ui/features/todo/view_models/todo_view_model.dart';
import 'package:my_counter_app/ui/features/trash/view_models/trash_view_model.dart';

import 'support/difference_household.dart';
import 'support/household_harness.dart';
import 'support/salary_targets.dart';
import 'support/test_app.dart';

final _now = DateTime(2026, 12, 28, 10);
final _payday = DateTime(2026, 12, 25);
final _shiftDay = DateTime(2026, 12, 30);

ShiftData _shift(DateTime day, int hours, {String? calendarId}) => ShiftData(
    workplace: 'カフェ', workplaceId: 'w1', hourlyWage: 1000,
    start: day.add(const Duration(hours: 9)), end: day.add(Duration(hours: 9 + hours)), calendarEventId: calendarId);

/// 残高 100,000 円（12/12 に入力）・財布 3,000 円・カフェ（11 月に 5 時間＝5,000 円 → 12/25）・
/// 予定入金 500 円（12/20）・予定支出 車検 30,000 円（12/15）と保険 8,000 円（12/18）・
/// カード A（12 日払い）の 11 月の明細 12,000 円・Amazon の明細・定期・分割・ローン・引き出し・PayPay の出金・入金のお知らせ・
/// 12/30 のシフトと予定（カレンダーに書き出し済み）・やること
Future<HouseholdHarness> _start() async {
  final a = await fixedApp(_now);
  a.session.shiftRepository
    ..addWorkplace(Workplace(id: 'w1', name: 'カフェ', closingDay: 31, paydayMonthOffset: 1, paydayDay: 25,
        wagePeriods: [WagePeriod(hourlyWage: 1000)]))
    ..addShift(DateTime(2026, 11, 2), _shift(DateTime(2026, 11, 2), 5))
    ..addShift(_shiftDay, _shift(_shiftDay, 3))
    ..addShift(_shiftDay, _shift(_shiftDay, 4, calendarId: 'cal-s'));
  a.session.commitmentRepository
    ..addPlannedExpense(title: '車検', amount: 30000, date: DateTime(2026, 12, 15))
    ..addPlannedExpense(title: '保険', amount: 8000, date: DateTime(2026, 12, 18))
    ..addPlannedExpense(title: '会費', amount: 1000, date: DateTime(2026, 12, 20), monthly: true)
    ..addSubscription(title: '動画', amount: 990, payDay: 5, method: '口座', startMonth: DateTime(2026, 11))
    ..addInstallment(name: '冷蔵庫', totalAmount: 60000, count: 6, startDate: DateTime(2026, 11, 1), cardName: 'A')
    ..addLoan(name: '車', principal: 500000, totalCount: 24, startMonth: DateTime(2026, 6), interestRate: 3);
  a.session.cardRepository
    ..setCardPaymentDay('A', 12)
    ..setCardPaymentDay('Amazonマスター', 26)
    ..addPayment(cardName: 'A', amount: 12000, date: DateTime(2026, 11, 5));
  a.session.balanceRepository
    ..updateBalance(100000)
    ..updateWalletCash(3000)
    ..addPlannedIncome(title: '返金', amount: 500, date: DateTime(2026, 12, 20))
    ..addDepositNotices([(sourceId: 'mail1', date: _payday), (sourceId: 'mail2', date: DateTime(2026, 12, 8))])
    ..addPayPayTransfers([
      PayPayTransfer(
          id: 'pp1', amount: 3000, acceptedAt: DateTime(2026, 12, 5), scheduledDate: DateTime(2026, 12, 8), bank: '三井住友銀行'),
    ])
    ..addWithdrawal(date: DateTime(2026, 12, 19), amount: 5000, memo: '買い物');
  a.session.calendarItemRepository
    ..upsertEvent(EventData(id: 'e1', title: '歯医者', start: DateTime(2026, 12, 30, 14), calendarEventId: 'cal-e'))
    ..addTodo(TodoData(id: 't1', title: '振込', deadline: DateTime(2026, 12, 30)));
  a.store.transact('12/12 に入力した', (tx) {
    tx.data.balanceUpdatedAt = tx.data.balanceEnteredAt = DateTime(2026, 12, 12, 9);
    tx.data.payments.add(Payment(
        id: 'az', cardName: 'Amazonマスター', amount: 2000, paymentDate: DateTime(2026, 12, 3),
        source: PaymentSource.usage, sourceId: 'amazon#1'));
    tx.data.trashedPayments.add(Payment(
        id: 'tr', cardName: 'B', amount: 700, paymentDate: DateTime(2026, 12, 1),
        source: PaymentSource.usage, sourceId: 'mail#tr'));
  });
  await a.store.drain();
  return a;
}

/// 保存する全項目（変更時刻のほか）と、予想の行・確認待ち
Map<String, Object?> _contents(HouseholdHarness a) => {
      ...HouseholdCodec.toStorage(a.store.state)..remove('saved_data_updated_at'),
      'forecast': jsonEncode([
        for (final m in a.session.calc.forecast.forecastMonths(count: 6))
          [for (final l in m.lines) '${l.key} ${l.date} ${l.amount} ${l.label}'],
      ]),
      'draws': [for (final d in a.session.calc.pending.pendingDraws) '${d.id} ${d.amount} ${d.date}'],
      'salaries': '${a.session.calc.pending.dueSalaries.map((s) => (s.payday.payMonth, s.amount)).toList()}',
      'incomes': '${a.session.calc.pending.duePlannedIncomes.map((e) => (e.income.id, e.date)).toList()}',
    };

typedef _Op = ({String message, void Function(ProviderContainer c, HouseholdHarness a) run});

BalanceActions _balance(ProviderContainer c) => c.read(balanceActionsProvider);
PendingDraw _draw(ProviderContainer c, String label) => _balance(c).pendingDraws().singleWhere((d) => d.label.startsWith(label));
PlannedExpenseLine _expense(ProviderContainer c, String title) =>
    c.read(plannedExpensesViewModelProvider).lines.singleWhere((l) => l.title == title);
PlannedIncomeLine _income(ProviderContainer c) => c.read(plannedIncomesViewModelProvider).lines.first;

T _open<T>(ProviderContainer c, ProviderListenable<T> p) {
  addTearDown(c.listen(p, (_, _) {}).close);
  return c.read(p);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final ops = <String, _Op>{
    // ───── 残高・確認待ち ─────
    '口座の残高を書き直す': (message: '口座の残高を ¥88,000 にしました', run: (c, _) => expect(c.read(homeActionsProvider).updateBalance('88,000'), isNull)),
    '財布の現金を書き直す': (message: '財布の現金を ¥1,000 にしました', run: (c, _) => expect(c.read(homeActionsProvider).updateWalletCash('1000'), isNull)),
    '確認待ちを引く（カード・実際の額）': (
      message: '「A（予定）」¥12,345 を残高から引きました',
      run: (c, _) => expect(_balance(c).applyDraw(_draw(c, 'A'), 12345, reflection: DrawReflection.likelyNotIncluded), isTrue),
    ),
    '確認待ちを引く（予定支出）': (
      message: '「車検（予定支出）」¥30,000 を残高から引きました',
      run: (c, _) => expect(_balance(c).applyDraw(_draw(c, '車検'), 30000, reflection: DrawReflection.likelyNotIncluded), isTrue),
    ),
    '確認待ちを確認済みにする': (message: '「車検（予定支出）」を確認済みにしました（残高はそのまま）', run: (c, _) => expect(_balance(c).skipDraw(_draw(c, '車検')), isTrue)),
    'まだ入っていないものをまとめて引く': (
      message: '', // 件数と額は下で、残高の動きと突き合わせる
      run: (c, _) => expect(_balance(c).applyNotIncluded(c.read(drawSheetProvider).notIncluded), isNull),
    ),
    '全部を確認済みにする': (message: '', run: (c, _) => expect(_balance(c).skipAll(_balance(c).pendingDraws()), isNull)),
    '手入力で引く': (message: '¥700 を残高から引きました', run: (c, _) => expect(_balance(c).subtract('700'), isNull)),
    '入金のお知らせをスキップ': (message: '入金のお知らせをスキップしました', run: (c, _) => _balance(c).skipDeposit('mail2')),
    '入金のお知らせ（給料）': (
      message: '¥5,200 を残高に足しました',
      run: (c, a) {
        final setup = _balance(c).depositSetupOf(a.store.state.pendingDeposits.singleWhere((n) => n.sourceId == 'mail1'));
        expect(_balance(c).applyDeposit('mail1', '5200', target: suggestedSalary(setup, 'w1')), isNull);
      },
    ),
    '入金のお知らせ（PayPay の出金）': (
      message: '¥3,000 を残高に足しました',
      run: (c, _) => expect(_balance(c).applyDeposit('mail2', '3000', target: const TransferDeposit('pp1')), isNull),
    ),
    '手入力の入金（給料）': (
      message: '¥5,000 を残高に足しました',
      run: (c, _) => expect(_balance(c).addDeposit('5000', target: suggestedSalary(_balance(c).manualDepositSetup(), 'w1')), isNull),
    ),
    '給料を受け取る': (
      message: '「カフェ」の給料 ¥5,100 を残高に足しました',
      run: (c, a) => expect(_balance(c).receiveSalary(salaryDueOn(a.session.calc, 'w1', _payday), 5100), isTrue),
    ),
    '給料はもう残高に入っている': (
      message: '「カフェ」の給料を受け取り済みにしました（残高はそのまま）',
      run: (c, a) => expect(_balance(c).markSalaryIncluded(salaryDueOn(a.session.calc, 'w1', _payday)), isTrue),
    ),
    // ───── 予定支出・予定入金 ─────
    '予定支出を変える': (
      message: '「車検（見積）」を変更しました',
      run: (c, _) => expect(
          c.read(plannedExpensesViewModelProvider.notifier).save(_expense(c, '車検').id,
              title: '車検（見積）', amountText: '35000', date: DateTime(2027, 1, 10), monthly: false),
          isNull),
    ),
    '予定支出を消す': (message: '「会費」を削除しました', run: (c, _) => c.read(plannedExpensesViewModelProvider.notifier).remove(_expense(c, '会費'))),
    '予定支出を払った（引く）': (
      message: '「保険」¥8,000 を残高から引きました',
      run: (c, _) => expect(
          c.read(plannedExpensesViewModelProvider.notifier).pay(_expense(c, '保険'), DateTime(2026, 12, 18), subtract: true), isTrue),
    ),
    '予定支出を払った（残高に入っている）': (
      message: '「保険」を払い済みにしました',
      run: (c, _) => expect(
          c.read(plannedExpensesViewModelProvider.notifier).pay(_expense(c, '保険'), DateTime(2026, 12, 18), subtract: false), isTrue),
    ),
    '予定入金を変える': (
      message: '「返金」を変更しました',
      run: (c, _) => expect(
          c.read(plannedIncomesViewModelProvider.notifier).save(_income(c).id,
              title: '返金', amountText: '800', date: DateTime(2026, 12, 29), monthly: false),
          isNull),
    ),
    '予定入金を消す': (message: '「返金」を削除しました', run: (c, _) => c.read(plannedIncomesViewModelProvider.notifier).remove(_income(c))),
    '予定入金を受け取った': (
      message: '「返金」¥500 を残高に足しました',
      run: (c, _) => expect(c.read(plannedIncomesViewModelProvider.notifier).receive(_income(c)), isTrue),
    ),
    '予定入金は無かった': (
      message: '「返金」を今回は無しにしました',
      run: (c, _) => expect(c.read(plannedIncomesViewModelProvider.notifier).skip(_income(c)), isTrue),
    ),
    // ───── 支払い ─────
    '明細をゴミ箱へ': (
      message: '明細をゴミ箱に移しました',
      run: (c, a) => c.read(cardPaymentsViewModelProvider.notifier).remove(a.payments.firstWhere((p) => p.cardName == 'A').id),
    ),
    '明細をゴミ箱から完全に消す': (
      message: '明細を完全に削除しました',
      run: (c, _) => c.read(trashViewModelProvider.notifier).deleteForever('tr'),
    ),
    'Amazon の明細を付け替える': (
      message: 'A の支出に計上しました',
      run: (c, _) => expect(c.read(cardPaymentsViewModelProvider.notifier).moveAmazon('az', 'A'), isTrue),
    ),
    '明細を分割にする': (
      message: '明細を3回の分割払いに変えました',
      run: (c, a) => c.read(cardPaymentsViewModelProvider.notifier).convertToInstallment(a.payments.firstWhere((p) => p.cardName == 'A').id, 3),
    ),
    '分割を変える': (
      message: '「冷蔵庫」を変更しました',
      run: (c, a) => expect(
          c.read(installmentsViewModelProvider.notifier).edit(a.installments.single.id, count: 12, card: 'A', interestFree: true), isNull),
    ),
    '分割を消す': (
      message: '「冷蔵庫」を削除しました',
      run: (c, _) => c.read(installmentsViewModelProvider.notifier).remove(c.read(installmentsViewModelProvider).lines.single),
    ),
    '定期を変える（終了）': (
      message: '「動画」を変更しました',
      run: (c, _) => expect(
          c.read(subscriptionsViewModelProvider.notifier).edit(c.read(subscriptionsViewModelProvider).lines.single,
              method: '口座', startMonth: DateTime(2026, 11), endMonth: DateTime(2026, 12)),
          isNull),
    ),
    '定期を消す': (
      message: '「動画」を削除しました',
      run: (c, _) => c.read(subscriptionsViewModelProvider.notifier).remove(c.read(subscriptionsViewModelProvider).lines.single),
    ),
    'ローンを変える': (
      message: '「車（新）」を変更しました',
      run: (c, _) => expect(
          c.read(loansViewModelProvider.notifier).save(c.read(loansViewModelProvider).lines.single.id,
              LoanInput(name: '車（新）', principalText: '400000', countText: '20', payDayText: '10', startMonth: DateTime(2026, 6))),
          isNull),
    ),
    'ローンを消す': (
      message: '「車」を削除しました',
      run: (c, _) => c.read(loansViewModelProvider.notifier).remove(c.read(loansViewModelProvider).lines.single),
    ),
    '引き出しを消す': (
      message: '¥5,000 の引き出しを削除しました',
      run: (c, _) => c.read(withdrawalsViewModelProvider.notifier).remove(c.read(withdrawalsViewModelProvider).lines.single),
    ),
    // ───── シフト・予定・やること ─────
    'シフトを変える': (
      message: '「カフェ」のシフトを変更しました',
      run: (c, a) {
        final p = shiftFormViewModelProvider((day: _shiftDay, id: a.shifts['2026-12-30']!.last.id));
        final d = _open(c, p).initial;
        expect(
            c.read(p.notifier).save(ShiftDraft(
                  workplaceId: d.workplaceId, manualName: d.manualName, hourlyWage: 1500, breakMinutes: 30, start: d.start, end: (hour: 20, minute: 0))),
            isNull);
      },
    ),
    'シフトを消す': (
      message: '「カフェ」のシフトを削除しました',
      run: (c, a) {
        _open(c, calendarViewModelProvider);
        c.read(calendarViewModelProvider.notifier)
          ..select(_shiftDay)
          ..removeShift(a.shifts['2026-12-30']!.first.id);
      },
    ),
    '繰り返しのシフトを足す': (
      message: '4件のシフトを追加しました',
      run: (c, _) {
        final p = recurringShiftViewModelProvider(DateTime(2027, 1, 1));
        final s = _open(c, p);
        // 1/1〜1/14 の月・水: 1/4・1/6・1/11・1/13
        expect(
            c.read(p.notifier).add(s.initial,
                weekdays: {DateTime.monday, DateTime.wednesday}, rangeStart: DateTime(2027, 1, 1), rangeEnd: DateTime(2027, 1, 14)),
            isNull);
      },
    ),
    '履歴からシフトを足す': (
      message: '「カフェ」のシフトを追加しました',
      run: (c, _) => c
          .read(shiftTemplatesViewModelProvider.notifier)
          .addFrom(_open(c, shiftTemplatesViewModelProvider).first, DateTime(2027, 1, 5)),
    ),
    '予定を変える': (
      message: '「歯医者（変更）」を変更しました',
      run: (c, a) {
        final p = eventEditViewModelProvider((day: _shiftDay, eventId: 'e1'));
        final d = _open(c, p).initial;
        expect(
            c.read(p.notifier).save(EventDraft(
                  title: '歯医者（変更）', location: d.location, url: d.url, memo: d.memo, colorValue: d.colorValue, allDay: d.allDay,
                  start: DateTime(2027, 1, 8, 10), end: DateTime(2027, 1, 8, 11), notifyMinutesBefore: d.notifyMinutesBefore)),
            isNull);
      },
    ),
    '予定を消す': (
      message: '「歯医者」を削除しました',
      run: (c, _) {
        _open(c, calendarViewModelProvider);
        c.read(calendarViewModelProvider.notifier)
          ..select(_shiftDay)
          ..removeEvent('e1');
      },
    ),
    'やることを変える': (
      message: '「振込（家賃）」を変更しました',
      run: (c, _) {
        final row = c.read(todoViewModelProvider).todos.single, d = row.draft;
        c.read(todoViewModelProvider.notifier).save(
            row,
            TodoDraft(title: '振込（家賃）', description: d.description, deadline: DateTime(2027, 1, 5), hasTime: d.hasTime,
                priority: d.priority, repeatType: d.repeatType, label: d.label, reminderDaysBefore: d.reminderDaysBefore));
      },
    ),
    'やることを消す': (
      message: '「振込」を削除しました',
      run: (c, _) => c.read(todoViewModelProvider.notifier).remove(c.read(todoViewModelProvider).todos.single),
    ),
  };

  // 確定との差額（support/difference_household.dart の家計で）
  final differenceOps = <String, _Op>{
    '差額を引く': (
      message: '「カードA（確定との差額）」¥4,000 を残高から引きました',
      run: (c, _) => expect(_balance(c).applyDraw(_draw(c, 'カードA'), 4000, reflection: DrawReflection.likelyNotIncluded), isTrue),
    ),
    '差額は残高に入っている': (message: '「カードE（確定との差額）」を確認済みにしました（残高はそのまま）', run: (c, _) => expect(_balance(c).skipDraw(_draw(c, 'カードE')), isTrue)),
    '多く引いた分を戻す': (
      message: '「カードB（多く引いた分）」¥2,000 を残高に戻しました',
      run: (c, _) => expect(_balance(c).returnOverpaid(_balance(c).overpaidDraws().single), isTrue),
    ),
    '多く引いた分はそのまま': (
      message: '「カードB（多く引いた分）」¥2,000 をそのままにしました',
      run: (c, _) => expect(_balance(c).keepOverpaid(_balance(c).overpaidDraws().single), isTrue),
    ),
  };

  for (final (MapEntry(key: name, value: op), start, now) in [
    for (final op in ops.entries) (op, _start, _now),
    for (final op in differenceOps.entries) (op, differenceHousehold, kDifferenceNow),
  ]) {
    test('$name: 元に戻すと、家計データも予想も操作の前と同じ', () async {
      final a = await start();
      final c = containerFor(a);
      addTearDown(c.dispose);
      final before = _contents(a);
      expect(c.read(undoProvider), isNull);

      op.run(c, a);
      final offer = c.read(undoProvider);
      expect(offer, isNotNull);
      if (op.message.isNotEmpty) expect(offer!.message, op.message);
      final after = _contents(a);
      expect(jsonEncode(after), isNot(jsonEncode(before)), reason: '操作で何かが変わっている');

      expect(c.read(undoProvider.notifier).undo(offer!), isNull);
      expect(_contents(a), before);
      expect(c.read(undoProvider), isNull, reason: '案内は消える');

      // 2 回押しても、何も変わらない
      expect(c.read(undoProvider.notifier).undo(offer), UndoNotifier.changedSince);
      expect(_contents(a), before);

      // 保存も戻っている（開き直しても操作の前の中身）
      await a.store.drain();
      final reopened = await reloadApp(now);
      expect(_contents(reopened), before);
    });
  }

  Future<(HouseholdHarness, ProviderContainer, UndoNotifier)> start() async {
    final a = await _start();
    final c = containerFor(a);
    addTearDown(c.dispose);
    return (a, c, c.read(undoProvider.notifier));
  }

  test('まとめて引いたときの案内の額は、残高が減った額と同じ', () async {
    final (a, c, _) = await start();
    final list = c.read(drawSheetProvider).notIncluded;
    expect(list.length, greaterThan(2));
    final before = a.currentBalance;
    _balance(c).applyNotIncluded(list);
    expect(c.read(undoProvider)!.message, '${list.length}件（¥${yenNum(before - a.currentBalance)}）を残高から引きました');
    final rest = _balance(c).pendingDraws();
    _balance(c).skipAll(rest);
    expect(c.read(undoProvider)!.message, '${rest.length}件を確認済みにしました（残高はそのまま）');
  });

  group('戻さない（家計データは 1 つも変えない）', () {
    Future<void> refuses(void Function(HouseholdHarness a, ProviderContainer c) later, {String reason = UndoNotifier.changedSince}) async {
      final (a, c, undo) = await start();
      ops['確認待ちを引く（予定支出）']!.run(c, a);
      final offer = c.read(undoProvider)!;
      later(a, c);
      final now = _contents(a);
      expect(undo.undo(offer), contains(reason));
      expect(_contents(a), now);
      await a.store.drain();
    }

    // ⚠️ 残高だけ・印だけを戻すと、次に確認待ちが出たときに二重に引く。全部戻せないなら何も戻さない
    test('そのあとで残高が動いた', () => refuses((a, _) => a.session.balanceRepository.addDeposit(100)));
    test('そのあとで残高を書き直した', () => refuses((a, _) => a.session.balanceRepository.updateBalance(5)));
    test('履歴からも取り消した', () => refuses((a, _) => a.session.balanceRepository.undoBalanceEntry(a.store.state.balanceHistory.last.id)));
    test('取り込み中', () => refuses((a, _) {
          a.store.gate.acquire('ドライブから取り込み中です');
        }, reason: 'ドライブから取り込み中です'));

    test('取り込みで中身が置き換わった（同じ中身でも）', () async {
      final (a, c, undo) = await start();
      ops['シフトを消す']!.run(c, a);
      final offer = c.read(undoProvider)!;
      await a.session.importJson(a.exportJson());
      final now = _contents(a);
      expect(undo.undo(offer), UndoNotifier.changedSince);
      expect(_contents(a), now);
    });
  });

  test('何も変わらなかった操作は案内を出さず、前の案内を残す。次の操作をすると、案内は最後の 1 つになる', () async {
    final (a, c, undo) = await start();
    final car = _draw(c, '車検');
    _balance(c).skipDraw(car);
    final first = c.read(undoProvider)!;
    expect(_balance(c).skipDraw(car), isFalse, reason: 'もう確認済み');
    expect(identical(c.read(undoProvider), first), isTrue);
    _balance(c).subtract('300');
    final second = c.read(undoProvider)!;
    expect(second.message, '¥300 を残高から引きました');
    undo.close(first); // 前の案内の時間切れが、次の案内を消さない
    expect(identical(c.read(undoProvider), second), isTrue);
    expect(undo.undo(second), isNull);
    expect((a.currentBalance, _balance(c).isPending(car.id)), (100000 - 5000, false), reason: '戻すのは最後の操作だけ');
  });

  group('カレンダーへの書き出し', () {
    Future<(HouseholdHarness, ProviderContainer, _Calendar)> linked({bool autoSync = true}) async {
      final (a, c, _) = await start();
      final cal = _Calendar();
      a.session.calendarExport.hook = cal;
      a.session.calendarItemRepository.setCalendarAutoSync(autoSync);
      return (a, c, cal);
    }

    void undo(ProviderContainer c) => expect(c.read(undoProvider.notifier).undo(c.read(undoProvider)!), isNull);
    void removeLast(ProviderContainer c, HouseholdHarness a) {
      _open(c, calendarViewModelProvider);
      c.read(calendarViewModelProvider.notifier)
        ..select(_shiftDay)
        ..removeShift(a.shifts['2026-12-30']!.last.id);
    }

    test('消したシフト: カレンダーから消えたのを確かめてから、新しい予定として作り直す', () async {
      final (a, c, cal) = await linked();
      cal.deleting = Completer();
      removeLast(c, a);
      undo(c);
      await pumpEventQueue();
      expect(cal.calls, ['消す cal-s'], reason: '消えたかが分かるまで書かない');
      cal.deleting!.complete(true);
      await pumpEventQueue();
      expect(cal.calls, ['消す cal-s', 'シフト 30日 13時まで null'], reason: '消えた予定の ID は使わない');
      expect(a.shifts['2026-12-30']!.last.calendarEventId, isNull);
      await a.store.drain();
    });

    test('消したシフト: カレンダーから消せていなければ、残っている予定を書き直す（2 つにしない）', () async {
      final (a, c, cal) = await linked();
      cal.deleteResult = false;
      removeLast(c, a);
      undo(c);
      await pumpEventQueue();
      expect(cal.calls, ['消す cal-s', 'シフト 30日 13時まで cal-s']);
      expect(a.shifts['2026-12-30']!.last.calendarEventId, 'cal-s');
      await a.store.drain();
    });

    test('消えたか分かる前に、そのシフトをまた消したら書かない', () async {
      final (a, c, cal) = await linked();
      cal.deleting = Completer();
      removeLast(c, a);
      undo(c);
      removeLast(c, a);
      cal.deleting!.complete(true);
      await pumpEventQueue();
      expect(cal.calls, ['消す cal-s', '消す cal-s']);
      expect(a.shifts['2026-12-30'], hasLength(1));
      await a.store.drain();
    });

    test('変えたシフト・予定: 元の中身で同じ予定を書き直す', () async {
      final (a, c, cal) = await linked();
      ops['シフトを変える']!.run(c, a);
      undo(c);
      await pumpEventQueue();
      ops['予定を変える']!.run(c, a);
      undo(c);
      await pumpEventQueue();
      expect(cal.calls, [
        'シフト 30日 20時まで cal-s', 'シフト 30日 13時まで cal-s', //
        '予定 歯医者（変更） 1/8 cal-e', '予定 歯医者 12/30 cal-e',
      ]);
      await a.store.drain();
    });

    test('消した予定: 作り直す', () async {
      final (a, c, cal) = await linked();
      ops['予定を消す']!.run(c, a);
      undo(c);
      await pumpEventQueue();
      expect(cal.calls, ['消す cal-e', '予定 歯医者 12/30 null']);
      await a.store.drain();
    });

    test('足したシフト: 書き出した予定を消す', () async {
      final (a, c, cal) = await linked();
      ops['履歴からシフトを足す']!.run(c, a);
      expect(a.session.calendarExport.recordShiftCalendarId(a.shifts['2027-01-05']!.single, 'new-1'), isTrue);
      cal.calls.clear();
      undo(c);
      await pumpEventQueue();
      expect(cal.calls, ['消す new-1']);
      expect(a.shifts.containsKey('2027-01-05'), isFalse);
      await a.store.drain();
    });

    test('自動連携が OFF なら、カレンダーに触らない', () async {
      final (a, c, cal) = await linked(autoSync: false);
      removeLast(c, a);
      undo(c);
      await pumpEventQueue();
      expect(cal.calls, isEmpty);
      await a.store.drain();
    });
  });
}

class _Calendar extends Fake implements CalendarSyncHook {
  final calls = <String>[];
  bool deleteResult = true;
  Completer<bool>? deleting;

  @override
  Future<bool> deleteEvent(String calendarEventId) async {
    calls.add('消す $calendarEventId');
    return deleting?.future ?? deleteResult;
  }

  @override
  void upsertShift(DateTime date, ShiftData s) => calls.add('シフト ${date.day}日 ${s.end.hour}時まで ${s.calendarEventId}');
  @override
  void upsertEvent(EventData e) => calls.add('予定 ${e.title} ${e.start?.month}/${e.start?.day} ${e.calendarEventId}');
}
