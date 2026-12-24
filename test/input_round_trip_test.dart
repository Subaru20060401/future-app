// 💡 画面で登録できた値は、必ずバックアップから戻せる（GPT 再々レビュー R5）。
//   以前は、金利 1,000,001% のローンが登録・保存・書き出しはできるのに、取り込みだけ失敗した。
//   ここで確かめること:
//   ① 入力の上限の値: 登録 → 保存 → 書き出し → 別の端末で取り込み → 再起動 で同じ中身
//   ② 上限を超える・読めない入力: 理由を返し、何も変えない（黙って 0 円・既定の値で保存しない）
//   ③ 以前の版で登録できた桁違いの値: 読み込める・戻せる・画面で直せる（直すまで関係ない編集もできる）
//   ④ 画面を通らない値の漏れ: Store の取引が断る
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/ui/components.dart';
import 'package:my_counter_app/app/providers.dart';
import 'package:my_counter_app/data/stores/household_store.dart';
import 'package:my_counter_app/domain/household/backup_format.dart';
import 'package:my_counter_app/domain/models/models.dart';
import 'package:my_counter_app/domain/rules/value_limits.dart';
import 'package:my_counter_app/ui/features/balance/view_models/balance_actions_view_model.dart';
import 'package:my_counter_app/ui/features/balance_history/view_models/balance_history_view_model.dart';
import 'package:my_counter_app/ui/features/breakdown/view_models/breakdown_view_model.dart';
import 'package:my_counter_app/ui/features/budget/view_models/budget_view_model.dart';
import 'package:my_counter_app/ui/features/cards/view_models/card_rates_view_model.dart';
import 'package:my_counter_app/ui/features/cards/widgets/card_settings_screen.dart';
import 'package:my_counter_app/ui/features/home/view_models/home_view_model.dart';
import 'package:my_counter_app/ui/features/payments/view_models/card_usage_form_view_model.dart';
import 'package:my_counter_app/ui/features/payments/view_models/installments_view_model.dart';
import 'package:my_counter_app/ui/features/payments/view_models/loans_view_model.dart';
import 'package:my_counter_app/ui/features/payments/view_models/subscriptions_view_model.dart';
import 'package:my_counter_app/ui/features/payments/view_models/withdrawals_view_model.dart';
import 'package:my_counter_app/ui/features/planned/view_models/planned_expenses_view_model.dart';
import 'package:my_counter_app/ui/features/planned/view_models/planned_incomes_view_model.dart';
import 'package:my_counter_app/ui/features/shifts/view_models/shift_form_view_model.dart';
import 'package:my_counter_app/ui/features/workplaces/widgets/wage_period_edit_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/household_harness.dart';
import 'support/test_app.dart';

const String _max = '999,999,999,999', _over = '1000000000000';

/// 書き出し → 空の端末で取り込み → 再起動 のどこでも同じ中身か
Future<void> _expectRoundTrip(HouseholdHarness app) async {
  await app.session.store.drain();
  final json = app.exportJson(), content = exportWithoutStamp(app);

  final restarted = await reloadApp(kTestNow);
  expect(restarted.session.store.phase, StartupPhase.ready);
  expect(exportWithoutStamp(restarted), content, reason: '再起動');

  SharedPreferences.setMockInitialValues({});
  SharedPreferences.resetStatic();
  final other = await reloadApp(kTestNow);
  await other.importJson(json);
  expect(exportWithoutStamp(other), content, reason: '別の端末で取り込み');
  await other.session.store.drain();
  SharedPreferences.resetStatic();
  final again = await reloadApp(kTestNow);
  expect((again.session.store.phase, exportWithoutStamp(again)), (StartupPhase.ready, content), reason: '取り込んで再起動');
  // 開いたときの計算も例外にならない
  final c = containerFor(again);
  c.read(loansViewModelProvider);
  c.read(installmentsViewModelProvider);
  c.read(householdCalcProvider).forecast.forecastMonths();
  c.dispose();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late HouseholdHarness app;
  late ProviderContainer c;
  setUp(() async {
    SharedPreferences.resetStatic();
    app = await fixedApp(kTestNow);
    app.cardRepository.setCardPaymentDay('A', 26);
    app.shiftRepository.addWorkplace(Workplace(
        id: 'w', name: 'カフェ', colorValue: 1, wagePeriods: [WagePeriod(hourlyWage: 1000)]));
    c = containerFor(app);
  });
  tearDown(() => c.dispose());

  LoanInput loan({
    String name = '奨学金',
    String principal = '10000',
    String count = '2',
    String rate = '',
    String payDay = '27',
    String monthly = '',
    String first = '',
    String down = '',
  }) =>
      LoanInput(
          name: name,
          principalText: principal,
          countText: count,
          rateText: rate,
          payDayText: payDay,
          monthlyText: monthly,
          firstText: first,
          startMonth: DateTime(2026, 4),
          method: '',
          downText: down,
          downDate: DateTime(2026, 4, 1),
          downMethod: '');

  // 欄ごとの登録。戻り値は断った理由（登録したら null）
  final forms = <String, String? Function(String text)>{
    'ローンの借入総額': (t) => c.read(loansViewModelProvider.notifier).save(null, loan(principal: t)),
    'ローンの初回の金額': (t) => c.read(loansViewModelProvider.notifier).save(null, loan(first: t)),
    'ローンの2回目以降': (t) => c.read(loansViewModelProvider.notifier).save(null, loan(monthly: t)),
    'ローンの頭金': (t) => c.read(loansViewModelProvider.notifier).save(null, loan(down: t)),
    '分割の総額': (t) => c
        .read(installmentsViewModelProvider.notifier)
        .add(name: 'PC', totalText: t, countText: '1200', card: 'A'),
    '定期支払い': (t) => c.read(subscriptionsViewModelProvider.notifier).add(
        title: '音楽', amountText: t, payDayText: '31', method: 'A', startMonth: DateTime(2026, 12)),
    '予定支出': (t) => c
        .read(plannedExpensesViewModelProvider.notifier)
        .save(null, title: '旅行', amountText: t, date: DateTime(2026, 12, 28), monthly: false),
    '予定入金': (t) => c
        .read(plannedIncomesViewModelProvider.notifier)
        .save(null, title: 'お年玉', amountText: t, date: DateTime(2027, 1, 2), monthly: true),
    'ATM の引き出し': (t) => c
        .read(withdrawalsViewModelProvider.notifier)
        .add(date: DateTime(2026, 12, 18), amountText: t, memo: ''),
    'カードの利用': (t) => c
        .read(cardUsageFormViewModelProvider.notifier)
        .add(card: 'A', amountText: t, date: DateTime(2026, 12, 3), note: ''),
    '口座の残高': (t) => c.read(homeActionsProvider).updateBalance(t),
    '財布の現金': (t) => c.read(homeActionsProvider).updateWalletCash(t),
    '目標貯金': (t) => c.read(homeActionsProvider).setGoal(t, DateTime(2027, 12)),
    '手入力の入金': (t) => c.read(balanceActionsProvider).addDeposit(t),
    '手入力の引き落とし': (t) => c.read(balanceActionsProvider).subtract(t),
    '入出金の履歴': (t) => c.read(balanceHistoryViewModelProvider.notifier).addPastEntry(
        kind: BalanceEntryKind.deposit, label: '以前の入金', amountText: t, at: DateTime(2026, 12, 1)),
    '時給': (t) {
      final r = readShiftNumbers(t, '60');
      return r.problem ??
          c.read(shiftFormViewModelProvider((day: DateTime(2026, 12, 20), id: null)).notifier).save(ShiftDraft(
              workplaceId: 'w',
              manualName: '',
              hourlyWage: r.hourlyWage,
              breakMinutes: r.breakMinutes,
              start: (hour: 9, minute: 0),
              end: (hour: 23, minute: 0)));
    },
  };

  group('① 上限の値の往復', () {
    for (final e in forms.entries) {
      test('${e.key}: $_max 円を登録 → 保存 → 書き出し → 取り込み → 再起動', () async {
        final before = app.exportJson();
        expect(e.value(_max), isNull);
        expect(app.exportJson(), isNot(before), reason: '登録された');
        await _expectRoundTrip(app);
      });
    }

    test('ローン: 金利 100%・1200 回・返済日 31 日・全部の金額が上限', () async {
      final vm = c.read(loansViewModelProvider.notifier);
      expect(vm.save(null, loan(principal: _max, count: '1200', rate: '100', payDay: '31', monthly: _max, first: _max, down: _max)), isNull);
      expect(vm.save(null, loan(principal: _max, count: '1200', rate: '100')), isNull);
      await _expectRoundTrip(app);
    });

    test('カードの金利 100% → 分割の月額・手数料にも掛かる → 往復', () async {
      expect(c.read(cardRatesViewModelProvider.notifier).setRate('A', '100'), isNull);
      expect(forms['分割の総額']!(_max), isNull);
      expect(app.installments.single.interestRate, 100);
      await _expectRoundTrip(app);
    });
  });

  group('② 範囲の外・読めない入力は、理由を返して何も変えない', () {
    for (final e in forms.entries) {
      test(e.key, () {
        final revision = app.session.store.revision;
        // ⚠️ 残高・財布・明細はマイナスも入力できる（返金・マイナスの残高）
        final signed = const ['口座の残高', '財布の現金', 'カードの利用'].contains(e.key);
        for (final bad in [_over, 'abc', '12.5', 'NaN', '1e3', signed ? '-$_over' : '-1']) {
          expect(e.value(bad), isNotNull, reason: '「$bad」');
        }
        expect(app.session.store.revision, revision);
      });
    }

    test('ローン: 金利（指摘の 1,000,001%）・回数・返済日', () {
      final vm = c.read(loansViewModelProvider.notifier);
      expect(vm.save(null, loan(rate: '1000001')), '年利は0〜100の数字で入力してください');
      for (final bad in ['100.1', '-1', 'NaN', 'Infinity', '1e999', '3%']) {
        expect(vm.save(null, loan(rate: bad)), isNotNull, reason: '金利「$bad」');
      }
      expect(vm.save(null, loan(count: '1201')), '返済回数は1200回までで入力してください');
      expect(vm.save(null, loan(count: '0')), isNotNull);
      expect(vm.save(null, loan(payDay: '32')), '返済日は1〜31の日にちを入力してください');
      expect(app.loans, isEmpty);
      // ⚠️ 桁違いの回数を打っている途中の見込みでも、画面は例外にならない（以前は日付の計算で例外になった）
      expect(vm.preview(loan(count: '9999999999999')).valid, isTrue);
      expect(vm.preview(loan(rate: '1e300')).monthly, 5000);
    });

    test('桁区切りの入力: 1,000,000 円のローンは 100 万円（以前は黙って 0 円で保存された）', () {
      expect(c.read(loansViewModelProvider.notifier).save(null, loan(principal: '1,000,000', count: '10')), isNull);
      expect((app.loans.single.principal, app.loans.single.monthlyAmount), (1000000, 100000));
      expect(readShiftNumbers('1,200', '').hourlyWage, 1200);
    });

    test('カードの金利: 読めない・範囲の外は変えない。空欄は既定の 15.0%', () {
      final vm = c.read(cardRatesViewModelProvider.notifier);
      expect(vm.setRate('A', '12.5'), isNull);
      for (final bad in ['abc', 'NaN', 'Infinity', '100.5', '-1', '12%']) {
        expect(vm.setRate('A', bad), isNotNull, reason: '「$bad」');
      }
      expect(app.cardInterestRates['A'], 12.5);
      expect(vm.setRate('A', ''), isNull);
      expect(app.cardInterestRates['A'], 15);
    });

    test('休憩: 0〜1440 分', () {
      expect(readShiftNumbers('1000', '1440').problem, isNull);
      for (final bad in ['1441', '-10', '1時間']) {
        expect(readShiftNumbers('1000', bad).problem, isNotNull, reason: bad);
      }
    });

    test('確認待ちの額・受け取った給料の額: 桁違いは読まない', () {
      expect(BalanceActions.drawAmountOf(_max, fallback: 1), kMaxInputYen);
      expect(BalanceActions.salaryAmountOf(_max), kMaxInputYen);
      expect((BalanceActions.drawAmountOf(_over, fallback: 1), BalanceActions.salaryAmountOf(_over)), (null, null));
    });
  });

  group('金利は、開いて保存しただけで変わらない（1.25% が 1.3% になっていた）', () {
    test('ローンの編集', () {
      final vm = c.read(loansViewModelProvider.notifier);
      expect(vm.save(null, loan(principal: '1000000', count: '100', rate: '1.25')), isNull);
      final before = app.loans.single;
      final line = c.read(loansViewModelProvider).lines.single;
      expect(line.input.rateText, '1.25');
      expect(vm.save(line.id, line.input), isNull);
      expect(app.loans.single.toJson(), before.toJson());
    });

    testWidgets('カードの金利の画面: 開いて保存しても同じ。読めない入力は閉じずに理由を出す', (tester) async {
      app.cardRepository.setInterestRate('A', 12.25);
      await tester.pumpWidget(hostApp(app, const MaterialApp(home: CardSettingsScreen())));
      expect(find.text('12.25 %'), findsOneWidget);
      await tester.tap(find.byType(ItemRow));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, '12.25');
      await tester.enterText(find.byType(TextField), '12%');
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(find.text('年率は0〜100の数字で入力してください'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '12.25');
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(app.cardInterestRates['A'], 12.25);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    });
  });

  testWidgets('給料情報の画面: 倍率・時給・交通費の範囲の外は、理由を出して保存しない', (tester) async {
    WagePeriod? saved;
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () async => saved = await Navigator.push<WagePeriod>(
              context,
              MaterialPageRoute(
                  builder: (_) => WagePeriodEditScreen(period: WagePeriod(hourlyWage: 1000), periodLabel: '全期間'))),
          child: const Text('開く'),
        ),
      ),
    ));
    await tester.tap(find.text('開く'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('深夜給料'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(SwitchListTile));
    await tester.pumpAndSettle();
    final dialogField = find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField));
    await tester.enterText(dialogField, '125'); // 1.25 の打ち間違い
    await tester.tap(find.text('決定'));
    await tester.pumpAndSettle();
    expect(find.text('倍率は1〜10の数字で入力してください'), findsOneWidget);
    await tester.enterText(dialogField, '1.25');
    await tester.tap(find.text('決定'));
    await tester.pumpAndSettle();
    expect(find.text('1.25倍'), findsOneWidget);

    await tester.tap(find.text('交通費（一日）'));
    await tester.pumpAndSettle();
    await tester.enterText(dialogField, _over);
    await tester.tap(find.text('決定'));
    await tester.pumpAndSettle();
    expect(find.textContaining('金額が大きすぎます'), findsOneWidget);
    await tester.enterText(dialogField, '1,100');
    await tester.tap(find.text('決定'));
    await tester.pumpAndSettle();

    // 画面の「決定」はいちばん下（一覧の外なので、送ってから押す）
    Future<void> submit() async {
      await tester.scrollUntilVisible(find.text('決定'), 200, scrollable: find.byType(Scrollable).first);
      await tester.ensureVisible(find.text('決定'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('決定'));
      await tester.pumpAndSettle();
    }

    await tester.enterText(find.byType(TextField), '千円');
    await submit();
    expect(find.text('時給は0以上の数字で入力してください'), findsOneWidget);
    expect(saved, isNull);
    await tester.pump(const Duration(seconds: 5)); // 下に出ている知らせが消えるのを待つ（決定に重なる）
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.byType(TextField), -200, scrollable: find.byType(Scrollable).first);
    await tester.enterText(find.byType(TextField), '1,200');
    await submit();
    expect((saved!.hourlyWage, saved!.transportPerDay, saved!.nightMultiplier), (1200, 1100, 1.25));
  });

  group('③ 以前の版で登録できた桁違いの値', () {
    // 以前の画面には上限が無く、この JSON がそのまま端末に保存されていた
    Future<HouseholdHarness> oldDevice() => fixedApp(kTestNow, prefs: {
          'saved_loans': jsonEncode([
            {
              'id': 'l1',
              'name': '車',
              'principal': 10000,
              'interestRate': 1000001.0,
              'totalCount': 2,
              'startMonth': '2026-12-01T00:00:00.000',
              'payDay': 27,
              'method': '',
              'monthlyOverride': 0,
            },
            {
              'id': 'l2',
              'name': '家',
              'principal': 9999999999999999,
              'interestRate': 1.25,
              'totalCount': 1000000000,
              'startMonth': '2026-12-01T00:00:00.000',
              'payDay': 27,
              'method': '',
              'monthlyOverride': 0,
            },
          ]),
          'saved_installments': jsonEncode([
            {
              'id': 'i1',
              'name': 'PC',
              'cardName': 'A',
              'totalAmount': 12000,
              'installmentCount': -3,
              'remainingMonths': 1000000000,
              'monthlyAmount': 1000,
              'interestRate': 0.0,
              'startDate': '2026-12-01T00:00:00.000',
            },
          ]),
        });

    test('読み込める・書き出せる・取り込める・再起動できる（値はそのまま。推測で直さない）', () async {
      final old = await oldDevice();
      expect(old.session.store.phase, StartupPhase.ready);
      expect(unrestorableAt(old.session.store.state), isNull);
      expect(old.loans.map((l) => (l.interestRate, l.totalCount)), [(1000001.0, 2), (1.25, 1000000000)]);
      await _expectRoundTrip(old);
    });

    test('画面で開くと今の値が見え、範囲に直すまでは保存できず、直せば保存できる。ほかの編集はできる', () async {
      final old = await oldDevice();
      final oc = containerFor(old);
      addTearDown(oc.dispose);
      final vm = oc.read(loansViewModelProvider.notifier);
      final line = oc.read(loansViewModelProvider).lines.firstWhere((l) => l.id == 'l1');
      expect(line.input.rateText, '1000001.0');
      expect(vm.save('l1', line.input), '年利は0〜100の数字で入力してください');
      expect(vm.save('l1', loan(name: '車', rate: '10')), isNull);
      expect(old.loans.first.interestRate, 10);
      expect(oc.read(homeActionsProvider).updateBalance('5000'), isNull);
      expect(old.currentBalance, 5000);
      await settle();
    });
  });

  group('④ 画面の確認が漏れても、戻せない値は保存しない（Store の取引）', () {
    test('断って何も残さない。どの項目かを言い、値は出さない', () async {
      final revision = app.session.store.revision, before = app.exportJson();
      Matcher refusedAt(String at) => throwsA(isA<UnrestorableValueException>()
          .having((e) => e.at, 'at', at)
          .having((e) => '$e', '文', isNot(contains('Infinity'))));
      final repo = app.commitmentRepository;
      expect(() => repo.addLoan(name: 'x', principal: 1, totalCount: 2, startMonth: DateTime(2026, 4), interestRate: double.infinity),
          refusedAt('loans[0].interestRate'));
      expect(() => app.cardRepository.setInterestRate('A', double.nan), refusedAt('cardInterestRates[0]'));
      expect(app.session.store.revision, revision);
      expect(exportWithoutStamp(app), before.replaceAll(RegExp(r'"exportedAt": "[^"]*",?\n'), ''));
    });

    test('以前から戻せない値がある端末でも、関係ない編集は止めない', () async {
      // どの版も書かない値（引落日 45 日）が、何かの理由で端末にあった場合
      final odd = await fixedApp(kTestNow, prefs: {'saved_card_payment_days': jsonEncode({'A': 45})});
      expect(unrestorableAt(odd.session.store.state), isNotNull);
      odd.balanceRepository.updateBalance(3000);
      expect(odd.currentBalance, 3000);
      await settle();
    });
  });

  test('予算・実給料も、上限の値で往復する', () async {
    c.read(budgetViewModelProvider.notifier).setBudget('A', kMaxInputYen);
    c.read(breakdownViewModelProvider(BreakdownKind.income).notifier).setActualSalary('w', kMaxInputYen);
    expect((app.budgets['A'], app.actualSalariesByWp.values.single), (kMaxInputYen, kMaxInputYen));
    await _expectRoundTrip(app);
  });
}
