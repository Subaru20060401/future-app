// 編集している間に、同じものが別のタブで変わったとき（Phase 6d。設計 §15 A8）。
//   「このタブで続ける」は、開いている編集画面を残して中身を読み直す。そのまま保存すると、画面に残っていた古い値で
//   別のタブの変更が黙って戻る。どの編集画面でも、保存の前に確かめて選んでもらう。データは架空。
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:my_counter_app/data/stores/household_store.dart' show HouseholdTx;
import 'package:my_counter_app/domain/household/household_data.dart';
import 'package:my_counter_app/ui/features/budget/widgets/budget_screen.dart';
import 'package:my_counter_app/ui/features/cards/widgets/card_days_sheet.dart';
import 'package:my_counter_app/ui/features/cards/widgets/card_settings_screen.dart';
import 'package:my_counter_app/ui/features/events/widgets/event_edit_screen.dart';
import 'package:my_counter_app/ui/features/home/view_models/home_guides_view_model.dart';
import 'package:my_counter_app/ui/features/home/widgets/home_guides.dart';
import 'package:my_counter_app/ui/features/payments/widgets/payment_screen.dart';
import 'package:my_counter_app/ui/features/planned/widgets/planned_expense_sheet.dart';
import 'package:my_counter_app/ui/features/planned/widgets/planned_income_sheet.dart';
import 'package:my_counter_app/ui/features/shifts/widgets/shift_sheets.dart';
import 'package:my_counter_app/ui/features/todo/widgets/todo_screen.dart';
import 'package:my_counter_app/ui/features/workplaces/widgets/workplace_edit_screen.dart';

import 'support/household_harness.dart';
import 'support/test_app.dart';

typedef _Case = ({
  Widget home,
  Future<void> Function(WidgetTester t) open, // 編集を開く
  Future<void> Function(WidgetTester t) change, // 入力を変える
  String submit, // 保存のボタン
  void Function(HouseholdTx tx) other, // 別のタブでの変更
  void Function(HouseholdTx tx) remove, // 別のタブでの削除
  Object? Function(HouseholdData d) read, // 別のタブが変えた値と、この画面で変えた値
  Object? others, // 別のタブの変更だけが入ったとき
  Object? mine, // 上書きしたとき
});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => initializeDateFormatting('ja_JP', null));

  final day = DateTime(2026, 12, 20);
  final cafe = Workplace(id: 'w', name: 'カフェ', location: '駅前', wagePeriods: [WagePeriod(hourlyWage: 1000)]);
  final shift = ShiftData(id: 's', workplace: 'カフェ', workplaceId: 'w', hourlyWage: 1000,
      start: DateTime(2026, 12, 20, 9), end: DateTime(2026, 12, 20, 14));

  Future<HouseholdHarness> data() async {
    final app = await fixedApp(kTestNow);
    app.store.transact('準備', (tx) {
      tx.data
        ..cardPaymentDays['A'] = 26
        ..cardPaymentDays['B'] = 10
        ..workplaces.add(cafe)
        ..shifts['2026-12-20'] = [shift]
        ..events['2026-12-20'] = [EventData(id: 'e', title: '歯医者', start: DateTime(2026, 12, 20, 9), end: DateTime(2026, 12, 20, 10))]
        ..todos['2026-12-20'] = [TodoData(id: 't', title: '振込', deadline: day, reminderDaysBefore: [])]
        ..loans.add(Loan(id: 'l', name: '奨学金', principal: 1200000, totalCount: 240, startMonth: DateTime(2027, 4)))
        ..installments.add(Installment(id: 'i', name: 'カメラ', totalAmount: 60000, installmentCount: 6, monthlyAmount: 10000, remainingMonths: 6, cardName: 'A', startDate: DateTime(2026, 12, 2), interestRate: 0))
        ..subscriptions.add(Subscription(id: 'sub', title: '動画', amount: 1000, payDay: 5, method: 'A'))
        ..plannedExpenses.add(PlannedExpense(id: 'x', title: '旅行', amount: 30000, date: day))
        ..plannedIncomes.add(PlannedIncome(id: 'n', title: 'お祝い', amount: 10000, date: day))
        ..payments.add(Payment(id: 'p', cardName: 'A', amount: 5000, paymentDate: DateTime(2026, 12, 3), source: PaymentSource.manual, note: '店'));
    });
    return app;
  }

  Widget button(void Function(BuildContext context) onPressed) => Scaffold(
        body: Builder(builder: (context) => TextButton(onPressed: () => onPressed(context), child: const Text('開く'))),
      );
  Future<void> tap(WidgetTester t, Finder f) async {
    await t.tap(f);
    await t.pumpAndSettle();
  }

  Future<void> press(WidgetTester t, String text) => tap(t, find.text(text).last);
  Future<void> fill(WidgetTester t, String current, String next) => t.enterText(find.widgetWithText(TextField, current).last, next);
  Future<void> inTab(WidgetTester t, String tab, String row) async {
    await tap(t, find.widgetWithText(Tab, tab));
    await tap(t, find.textContaining(row).first);
  }

  final cases = <String, _Case>{
    '勤務先': (
      home: const WorkplaceEditScreen(workplaceId: 'w'),
      open: (_) async {},
      change: (t) async {
        await fill(t, '駅前', '南口');
      },
      submit: '保存する',
      other: (tx) => tx.data.workplaces.first = cafe.copyWith(paydayDay: 15),
      remove: (tx) => tx.data.workplaces.clear(),
      read: (d) => (d.workplaces.single.paydayDay, d.workplaces.single.location),
      others: (15, '駅前'),
      mine: (25, '南口'),
    ),
    'シフト': (
      home: button((c) => showShiftFormDialog(c, day: day, id: 's')),
      open: (t) => press(t, '開く'),
      change: (t) async {
        await t.enterText(find.byType(TextField).last, '30'); // 休憩
      },
      submit: '保存',
      other: (tx) => tx.data.shifts['2026-12-20']!.first = ShiftData(id: 's', workplace: 'カフェ', workplaceId: 'w', hourlyWage: 1000,
          start: DateTime(2026, 12, 20, 9), end: DateTime(2026, 12, 20, 18)),
      remove: (tx) => tx.data.shifts.clear(),
      read: (d) => (d.shifts['2026-12-20']!.single.end.hour, d.shifts['2026-12-20']!.single.breakMinutes),
      others: (18, 0),
      mine: (14, 30),
    ),
    '予定': (
      home: EventEditScreen(day: day, eventId: 'e'),
      open: (_) async {},
      change: (t) async {
        await fill(t, '歯医者', '歯科');
      },
      submit: '保存する',
      other: (tx) => tx.data.events['2026-12-20']!.first = tx.data.events['2026-12-20']!.first.copyWith(location: '市役所'),
      remove: (tx) => tx.data.events.clear(),
      read: (d) => (d.events['2026-12-20']!.single.location, d.events['2026-12-20']!.single.title),
      others: ('市役所', '歯医者'),
      mine: ('', '歯科'),
    ),
    'やること': (
      home: const TodoScreen(),
      open: (t) => press(t, '振込'),
      change: (t) async {
        await fill(t, '振込', '家賃');
      },
      submit: '保存',
      other: (tx) => tx.data.todos['2026-12-20']!.first = tx.data.todos['2026-12-20']!.first.copyWith(description: '12 月分'),
      remove: (tx) => tx.data.todos.clear(),
      read: (d) => (d.todos['2026-12-20']!.single.description, d.todos['2026-12-20']!.single.title),
      others: ('12 月分', '振込'),
      mine: ('', '家賃'),
    ),
    'ローン': (
      home: const PaymentScreen(),
      open: (t) => inTab(t, 'ローン', '奨学金'),
      change: (t) async {
        await fill(t, '奨学金', '学費');
      },
      submit: '保存',
      other: (tx) => tx.data.loans.first = tx.data.loans.first.copyWith(payDay: 10),
      remove: (tx) => tx.data.loans.clear(),
      read: (d) => (d.loans.single.payDay, d.loans.single.name),
      others: (10, '奨学金'),
      mine: (27, '学費'),
    ),
    '分割払い': (
      home: const PaymentScreen(),
      open: (t) => inTab(t, '分割', 'カメラ'),
      change: (t) async {
        await fill(t, '6', '12');
      },
      submit: '保存',
      other: (tx) => tx.data.installments.first = tx.data.installments.first.copyWith(cardName: 'B'),
      remove: (tx) => tx.data.installments.clear(),
      read: (d) => (d.installments.single.cardName, d.installments.single.installmentCount),
      others: ('B', 6),
      mine: ('A', 12),
    ),
    '定期支払い': (
      home: const PaymentScreen(),
      open: (t) => inTab(t, '定期', '動画'),
      change: (t) async {
        await tap(t, find.widgetWithText(ChoiceChip, 'B'));
      },
      submit: '保存',
      other: (tx) => tx.data.subscriptions.first = tx.data.subscriptions.first.copyWith(startMonth: DateTime(2027, 1)),
      remove: (tx) => tx.data.subscriptions.clear(),
      read: (d) => (d.subscriptions.single.startMonth, d.subscriptions.single.method),
      others: (DateTime(2027, 1), 'A'),
      mine: (null, 'B'),
    ),
    '予定の支出': (
      home: button(showPlannedExpenseSheet),
      open: (t) async {
        await press(t, '開く');
        await press(t, '旅行');
      },
      change: (t) async {
        await fill(t, '旅行', '帰省');
      },
      submit: '保存',
      other: (tx) => tx.data.plannedExpenses.first = tx.data.plannedExpenses.first.copyWith(amount: 50000),
      remove: (tx) => tx.data.plannedExpenses.clear(),
      read: (d) => (d.plannedExpenses.single.amount, d.plannedExpenses.single.title),
      others: (50000, '旅行'),
      mine: (30000, '帰省'),
    ),
    '予定の入金': (
      home: button(showPlannedIncomeSheet),
      open: (t) async {
        await press(t, '開く');
        await press(t, 'お祝い');
      },
      change: (t) async {
        await fill(t, 'お祝い', 'お年玉');
      },
      submit: '保存',
      other: (tx) => tx.data.plannedIncomes.first = tx.data.plannedIncomes.first.copyWith(amount: 20000),
      remove: (tx) => tx.data.plannedIncomes.clear(),
      read: (d) => (d.plannedIncomes.single.amount, d.plannedIncomes.single.title),
      others: (20000, 'お祝い'),
      mine: (10000, 'お年玉'),
    ),
    '明細の利用先': (
      home: const PaymentScreen(),
      open: (t) async {
        await tap(t, find.textContaining('店').first);
        await press(t, '利用先を編集');
      },
      change: (t) async {
        await fill(t, '店', 'カフェ');
      },
      submit: '保存',
      other: (tx) => tx.data.payments.first = tx.data.payments.first.copyWith(note: '本屋'),
      remove: (tx) => tx.data.payments.clear(),
      read: (d) => d.payments.single.note,
      others: '本屋',
      mine: 'カフェ',
    ),
  };

  for (final MapEntry(key: name, value: c) in cases.entries) {
    Future<HouseholdHarness> start(WidgetTester t) async {
      t.view.physicalSize = const Size(430, 1600);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final app = await data();
      await t.pumpWidget(hostApp(app, MaterialApp(home: c.home)));
      await t.pumpAndSettle();
      await c.open(t);
      return app;
    }

    testWidgets('$name: 変わっていたら聞く。やめれば別のタブの変更を残し、入力も残る。上書きも選べる', (t) async {
      final app = await start(t);
      app.store.transact('別のタブ', c.other);
      await t.pumpAndSettle();
      await c.change(t);
      await t.pump();
      await press(t, c.submit);
      expect(find.text('編集している間に変わりました'), findsOneWidget);
      await press(t, 'やめる');
      expect(c.read(app.store.state), c.others);
      // 編集画面は開いたまま（入力も残る）。もう一度保存して、上書きを選ぶ
      await press(t, c.submit);
      await press(t, '上書きする');
      expect(c.read(app.store.state), c.mine);
    });

    testWidgets('$name: 消えていたら、作り直さずに知らせる', (t) async {
      final app = await start(t);
      app.store.transact('別のタブ', c.remove);
      final before = app.exportJson();
      await t.pumpAndSettle();
      await c.change(t);
      await t.pump();
      await press(t, c.submit);
      expect(find.text('もう残っていません'), findsOneWidget);
      await press(t, '閉じる');
      expect(app.exportJson(), before);
    });

    testWidgets('$name: 自動の記録（カレンダーの予定の ID など）が付いただけなら聞かない', (t) async {
      final app = await start(t);
      app.store.transact('自動の記録', (tx) {
        final d = tx.data;
        d.shifts['2026-12-20']!.first = shift.copyWith(calendarEventId: 'cal-1');
        d.workplaces.first = cafe.withRetiredOn(kTestNow); // 編集画面の中の「退職済みにする」。編集の保存では変わらない
        d.events['2026-12-20']!.first = d.events['2026-12-20']!.first.copyWith(calendarEventId: 'cal-2');
        d.payments.first = d.payments.first.copyWith(mailReceivedAt: kTestNow);
      });
      await t.pumpAndSettle();
      await c.change(t);
      await t.pump();
      await press(t, c.submit);
      expect(find.text('編集している間に変わりました'), findsNothing);
      expect(c.read(app.store.state), c.mine);
    });
  }

  // 値を 1 つだけ書き直すダイアログ。開いたまま別のタブで変わり、「このタブで続ける」で読み直した後に、そのまま保存すると古い値に戻る
  final values = <String, ({Widget home, String open, String field, void Function(HouseholdTx tx) other, Object? Function(HouseholdData d) read, Object? others, Object? mine})>{
    '予算': (
      home: const BudgetScreen(),
      open: 'A',
      field: '30000',
      other: (tx) => tx.data.budgets['A'] = 50000,
      read: (d) => d.budgets['A'],
      others: 50000,
      mine: 30000,
    ),
    'カードの金利': (
      home: const CardSettingsScreen(),
      open: 'A',
      field: '12.5',
      other: (tx) => tx.data.cardInterestRates['A'] = 9.0,
      read: (d) => d.cardInterestRates['A'],
      others: 9.0,
      mine: 12.5,
    ),
    '目標貯金': (
      home: Consumer(
          builder: (context, ref, _) => TextButton(
              onPressed: () => showGoalDialog(context, ref.read(goalProvider)), child: const Text('目標'))),
      open: '目標',
      field: '500000',
      other: (tx) => tx.data.goalAmount = 800000,
      read: (d) => d.goalAmount,
      others: 800000,
      mine: 500000,
    ),
    'カードの締め日・引落日': (
      home: Builder(
          builder: (context) => TextButton(onPressed: () => showCardDaysSheet(context), child: const Text('カードの日'))),
      open: 'カードの日',
      field: '26',
      other: (tx) => tx.data.cardPaymentDays['A'] = 4,
      read: (d) => d.cardPaymentDays['A'],
      others: 4,
      mine: 26,
    ),
  };
  for (final MapEntry(key: name, value: c) in values.entries) {
    testWidgets('$name（値 1 つ）: 開いている間に変わっていたら聞く', (t) async {
      final app = await data();
      app.store.transact('準備', (tx) => tx.data
        ..budgets['A'] = 30000
        ..goalAmount = 500000
        ..goalDate = DateTime(2027, 6)
        ..cardInterestRates['A'] = 12.5);
      await t.pumpWidget(hostApp(app, MaterialApp(home: Scaffold(body: c.home))));
      await t.pumpAndSettle();
      await tap(t, find.textContaining(c.open).first);
      if (find.byTooltip('操作').evaluate().isNotEmpty) {
        // カードの一覧からは、メニューを通って開く
        await tap(t, find.descendant(of: find.widgetWithText(ListTile, 'A'), matching: find.byTooltip('操作')));
        await tap(t, find.text('支払い方・締め日・引落日・アイコンを変更'));
      }
      expect(find.widgetWithText(TextField, c.field), findsOneWidget);
      app.store.transact('別のタブ', c.other);
      await t.pumpAndSettle();
      await tap(t, find.byType(FilledButton).last);
      expect(find.text('編集している間に変わりました'), findsOneWidget);
      await press(t, 'やめる');
      expect(c.read(app.store.state), c.others);
      await tap(t, find.byType(FilledButton).last);
      await press(t, '上書きする');
      expect(c.read(app.store.state), c.mine);
      expect(find.byType(TextField), findsNothing);
    });
  }
}
