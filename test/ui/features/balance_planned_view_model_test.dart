// 入金・引き落とし・給料の確認（BalanceActions）と、予定支出・予定入金のシートの ViewModel のテスト（Phase 5-5c）。
// 期待値は下のデータから手で計算した（計算式はそれぞれのテストのコメント）。
// 💡 今日は 2026-11-25（水）2:45 に固定する。データは架空。
//   暦: 11/18 水、11/20 金、11/23 月・勤労感謝の日、11/24 火、11/25 水
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:my_counter_app/app/providers.dart';
import '../../support/household_harness.dart';
import 'package:my_counter_app/ui/features/balance/view_models/balance_actions_view_model.dart';
import 'package:my_counter_app/ui/features/balance/widgets/balance_dialogs.dart';
import 'package:my_counter_app/ui/features/planned/view_models/planned_expenses_view_model.dart';
import 'package:my_counter_app/ui/features/planned/view_models/planned_incomes_view_model.dart';
import 'package:my_counter_app/ui/features/planned/widgets/planned_expense_sheet.dart';

import '../../support/test_app.dart';

void main() {
  final today = DateTime(2026, 11, 25, 2, 45);

  Future<(HouseholdHarness, ProviderContainer)> setup(void Function(HouseholdHarness app) seed) async {
    final app = await fixedApp(today);
    app.currentBalance = 200000;
    // 残高を入力したのは 11/20 9:00（引き落としが「含まれているか」の推定の基準）
    app.balanceUpdatedAt = DateTime(2026, 11, 20, 9);
    app.balanceEnteredAt = DateTime(2026, 11, 20, 9);
    seed(app);
    final c = containerFor(app);
    addTearDown(c.dispose);
    return (app, c);
  }

  // 確認待ちの引き落とし:
  //   古い買い物 3,000（11/18）… 残高を入力した日より前 → 含まれている可能性がある
  //   同じ日     2,000（11/20）… 入力した日と同じ → 判断できない
  //   I Phone   83,000（11/24）… 入力した日より後 → まだ入っていない見込み
  //   PCローン  10,000（11/23 祝日 → 11/24）… 同上
  // 給料: カフェ（翌月 25 日払い）10/6 10:00〜15:00 時給 1,000 → 5,000 を 11/25 に受け取る
  void seedBalance(HouseholdHarness a) {
    a.plannedExpenses.addAll([
      PlannedExpense(id: 'old', title: '古い買い物', amount: 3000, date: DateTime(2026, 11, 18)),
      PlannedExpense(id: 'same', title: '同じ日', amount: 2000, date: DateTime(2026, 11, 20)),
      PlannedExpense(id: 'pe', title: 'I Phone', amount: 83000, date: DateTime(2026, 11, 24)),
    ]);
    a.loans.add(Loan(id: 'pc', name: 'PCローン', principal: 120000, totalCount: 12, startMonth: DateTime(2026, 10), payDay: 23));
    final w = Workplace(id: 'cafe', name: 'カフェ', paydayDay: 25, paydayMonthOffset: 1);
    a.workplaces.add(w);
    addShift(a, shiftAt(w, DateTime(2026, 10, 6, 10), DateTime(2026, 10, 6, 15)));
  }

  String byLabel(PendingDraw d) => d.label;

  group('引き落とし', () {
    test('シート: 残高・確認待ち（推定と説明つき）・まとめて引けるのは「まだ入っていない見込み」だけ', () async {
      final (_, c) = await setup(seedBalance);
      c.listen(drawSheetProvider, (_, _) {});
      final s = c.read(drawSheetProvider);
      expect(s.balance, 200000);
      final lines = {for (final l in s.lines) l.draw.label: (l.draw.amount, l.draw.date, l.reflection)};
      expect(lines, {
        '古い買い物（予定支出）': (3000, DateTime(2026, 11, 18), DrawReflection.maybeIncluded),
        '同じ日（予定支出）': (2000, DateTime(2026, 11, 20), DrawReflection.unknown),
        'I Phone（予定支出）': (83000, DateTime(2026, 11, 24), DrawReflection.likelyNotIncluded),
        'PCローン（返済）': (10000, DateTime(2026, 11, 24), DrawReflection.likelyNotIncluded),
      });
      // 古い順
      expect(s.lines.first.draw.label, '古い買い物（予定支出）');
      // まとめて引ける＝ I Phone・PCローン。合計 83,000 + 10,000 = 93,000
      expect(s.notIncluded.map(byLabel).toSet(), {'I Phone（予定支出）', 'PCローン（返済）'});
      expect(s.notIncludedTotal, 93000);
      // 説明は推定の言葉（「反映済み」とは言わない）
      final old = s.lines.firstWhere((l) => l.draw.label == '古い買い物（予定支出）');
      expect(old.reflectionText, '11/20 に入力した残高に、この引き落としが含まれている可能性があります。通帳やアプリの残高と比べてください');
      final same = s.lines.firstWhere((l) => l.draw.label == '同じ日（予定支出）');
      expect(same.reflectionText, '残高を入力した日と同じ日の引き落としです。入力の前か後か分かりません');
    });

    test('説明の言葉: 残高を入力した記録が無ければ「分からない」', () {
      expect(drawReflectionTextOf(DrawReflection.unknown, null), '残高を入力した記録が無いため、残高に入っているか分かりません');
      expect(drawReflectionTextOf(DrawReflection.likelyNotIncluded, DateTime(2026, 11, 20, 9)),
          '11/20 に入力した残高より後の引き落としです。まだ残高に入っていない見込みです');
    });

    test('まとめて引く: まだ入っていない見込みの 2 件だけ（含まれている可能性があるもの・判断できないものは残す）', () async {
      final (a, c) = await setup(seedBalance);
      final actions = c.read(balanceActionsProvider);
      // 93,000 を引く: 200,000 − 93,000 = 107,000
      expect(actions.applyNotIncluded(c.read(drawSheetProvider).notIncluded), isNull, reason: '全部引けた');
      expect(a.currentBalance, 107000);
      expect(actions.pendingDraws().map(byLabel).toSet(), {'古い買い物（予定支出）', '同じ日（予定支出）'});
      expect(actions.effectiveBalance, 107000);
    });

    test('1 件ずつ: 「そのまま」も「引く」も一度だけ（処理済みなら何もしない）', () async {
      final (a, c) = await setup(seedBalance);
      final actions = c.read(balanceActionsProvider);
      final iphone = actions.pendingDraws().singleWhere((d) => d.label == 'I Phone（予定支出）');
      final old = actions.pendingDraws().singleWhere((d) => d.label == '古い買い物（予定支出）');
      expect(actions.isPending(old.id), isTrue);
      expect(actions.skipDraw(old), isTrue);
      expect(actions.skipDraw(old), isFalse, reason: '2 回目は状態を変えない');
      expect(actions.isPending(old.id), isFalse);
      expect(a.currentBalance, 200000, reason: '「そのまま」は残高を変えない');
      // 実際は 80,000 だった: 200,000 − 80,000 = 120,000
      expect(actions.applyDraw(iphone, 80000, reflection: DrawReflection.likelyNotIncluded), isTrue);
      expect(actions.applyDraw(iphone, 80000, reflection: DrawReflection.likelyNotIncluded), isFalse, reason: '二重に引かない');
      expect(a.currentBalance, 120000);
    });

    test('すべて確認済み: 残高は変えずに 4 件とも消える', () async {
      final (a, c) = await setup(seedBalance);
      final actions = c.read(balanceActionsProvider);
      expect(actions.skipAll(actions.pendingDraws()), isNull, reason: '全部確認済みにできた');
      expect(actions.pendingDraws(), isEmpty);
      expect(a.currentBalance, 200000);
    });

    test('引き落とし額の入力: 空は見込みの額、負・読めないものは受け付けない（以前は負の額で残高が増えた）', () {
      expect(BalanceActions.drawAmountOf('', fallback: 83000), 83000);
      expect(BalanceActions.drawAmountOf('  ', fallback: 83000), 83000);
      expect(BalanceActions.drawAmountOf('80,000', fallback: 83000), 80000);
      expect(BalanceActions.drawAmountOf('0', fallback: 83000), 0);
      expect(BalanceActions.drawAmountOf('-500', fallback: 83000), isNull);
      expect(BalanceActions.drawAmountOf('abc', fallback: 83000), isNull);
    });

    test('手入力で引く: 空・0 は理由を返して何もしない。1,500 なら 200,000 − 1,500 = 198,500', () async {
      final (a, c) = await setup(seedBalance);
      final actions = c.read(balanceActionsProvider);
      final rev = c.read(householdRevisionProvider);
      expect(actions.subtract(''), '金額を入力してください');
      expect(actions.subtract('0'), '金額を入力してください');
      expect(c.read(householdRevisionProvider), rev, reason: '保存していない');
      expect(actions.subtract('1,500'), isNull);
      expect(a.currentBalance, 198500);
    });

    test('入金の前の確認の対象: 予想のゲートより後の未処理（入力した日より後の 2 件）', () async {
      final (_, c) = await setup(seedBalance);
      // ゲート（balanceUpdatedAt＝11/20 9:00）より後の日付は 11/24 の 2 件だけ
      expect(c.read(balanceActionsProvider).drawsAtRisk().map(byLabel).toSet(), {'I Phone（予定支出）', 'PCローン（返済）'});
    });
  });

  group('入金', () {
    final notice = DepositNotice(sourceId: 'n1', date: DateTime(2026, 11, 25, 9));

    test('お知らせの初期値: 給料日が近い未入金の勤務先を選び、見込みの手取り（5,000）を入れる', () async {
      final (_, c) = await setup((a) {
        seedBalance(a);
        a.pendingDeposits.add(notice);
      });
      final actions = c.read(balanceActionsProvider);
      final s = actions.depositSetupOf(notice);
      expect([for (final w in s.workplaces) (w.id, w.name, w.recommended)], [('cafe', 'カフェ', true)]);
      expect(s.transfer, isNull);
      expect(s.initialTarget, isA<SalaryDeposit>());
      final chosen = (s.initialTarget! as SalaryDeposit).choice!;
      expect(chosen, s.workplaces.single.suggested);
      // 10/6 の 5 時間 × 1,000 = 5,000
      expect(s.initialAmountText, '5000');
      expect((chosen.workplaceId, chosen.amount, chosen.label), ('cafe', 5000, '11/25 の給料（10月分）'));
    });

    test('お知らせの初期値: PayPay の出金の着金と見られるなら、その額を入れて勤務先は選ばない', () async {
      final (_, c) = await setup((a) {
        seedBalance(a);
        // 11/23 受付・11/25 振込予定の 30,000 → 11/25 の入金は受付日〜予定日の 3 日後に入る
        a.paypayTransfers.add(PayPayTransfer(
            id: 't1', amount: 30000, acceptedAt: DateTime(2026, 11, 23, 10), scheduledDate: DateTime(2026, 11, 25), bank: '架空銀行'));
      });
      final s = c.read(balanceActionsProvider).depositSetupOf(notice);
      expect(s.transfer, (id: 't1', amount: 30000, acceptedAt: DateTime(2026, 11, 23, 10)));
      expect((s.initialTarget! as TransferDeposit).transferId, 't1');
      expect(s.initialAmountText, '30000');
      expect([for (final w in s.workplaces) w.id], ['cafe'], reason: '勤務先も選べる');
    });

    test('お知らせを反映: 空は理由を返して保存しない。勤務先を選ぶと給料も受け取り済み（200,000 + 5,000 = 205,000）', () async {
      final (a, c) = await setup((a) {
        seedBalance(a);
        a.pendingDeposits.add(notice);
      });
      final actions = c.read(balanceActionsProvider);
      final rev = c.read(householdRevisionProvider);
      final target = suggestedSalary(actions.depositSetupOf(notice), 'cafe');
      expect(actions.applyDeposit('n1', '', target: target), '入金額を入力してください');
      expect(actions.applyDeposit('n1', '5,000', target: null), '何の入金か選んでください');
      expect(actions.applyDeposit('n1', '5,000', target: const SalaryDeposit(workplaceId: 'cafe')), 'どの給料か選んでください');
      expect(c.read(householdRevisionProvider), rev);
      expect(actions.applyDeposit('n1', '5,000', target: target), isNull);
      expect(a.currentBalance, 205000);
      expect(a.pendingDeposits, isEmpty);
      expect(a.dueSalaries, isEmpty, reason: '同じ給料を確認待ちに出さない');
    });

    test('お知らせのスキップ: 残高は変えず、お知らせは消える', () async {
      final (a, c) = await setup((a) {
        seedBalance(a);
        a.pendingDeposits.add(notice);
      });
      c.read(balanceActionsProvider).skipDeposit('n1');
      expect(a.pendingDeposits, isEmpty);
      expect(a.currentBalance, 200000);
    });

    test('手入力の入金: 選べるのは今日まだ受け取っていない勤務先。12,000 なら 200,000 + 12,000 = 212,000', () async {
      final (a, c) = await setup(seedBalance);
      final actions = c.read(balanceActionsProvider);
      final options = actions.manualDepositSetup();
      expect([for (final w in options.workplaces) (w.id, w.recommended)], [('cafe', false)]);
      expect(options.initialTarget, isA<OtherDeposit>());
      expect(actions.addDeposit('0'), '入金額を入力してください');
      expect(actions.addDeposit('12,000'), isNull);
      expect(a.currentBalance, 212000);
    });
  });

  group('給料', () {
    SalaryDue dueOf(HouseholdHarness a) {
      final s = a.dueSalaries.single;
      return (workplaceId: s.workplace.id, workplaceName: s.workplace.name, payMonth: s.payday.payMonth, payDate: s.payDate, amount: s.amount);
    }

    test('受け取った額の入力: 空・0・負・読めないものは受け付けない（以前は 0 で受け取り済みになり予想から消えた）', () {
      expect(BalanceActions.salaryAmountOf(''), isNull);
      expect(BalanceActions.salaryAmountOf('0'), isNull);
      expect(BalanceActions.salaryAmountOf('-1'), isNull);
      expect(BalanceActions.salaryAmountOf('abc'), isNull);
      expect(BalanceActions.salaryAmountOf('5,200'), 5200);
    });

    test('受け取った: 5,200 なら 200,000 + 5,200 = 205,200。もう残高に入っている: 残高は変えない', () async {
      final (a, c) = await setup(seedBalance);
      final actions = c.read(balanceActionsProvider);
      final s = dueOf(a);
      expect((s.workplaceId, s.workplaceName, s.payDate, s.amount), ('cafe', 'カフェ', DateTime(2026, 11, 25), 5000));
      actions.receiveSalary(s, 5200);
      expect(a.currentBalance, 205200);
      expect(a.dueSalaries, isEmpty);

      final (b, c2) = await setup(seedBalance);
      c2.read(balanceActionsProvider).markSalaryIncluded(dueOf(b));
      expect(b.currentBalance, 200000);
      expect(b.dueSalaries, isEmpty);
    });
  });

  group('予定支出', () {
    // past: 一度きり 1,000（11/10）… 日付が過ぎた → 次の回は無い（払い済みではない）
    // gym : 毎月 5,000・12/10 から → 次回 12/10
    // car : 一度きり 80,000（12/20）→ 次回 12/20
    void seed(HouseholdHarness a) => a.plannedExpenses.addAll([
          PlannedExpense(id: 'car', title: '車検', amount: 80000, date: DateTime(2026, 12, 20)),
          PlannedExpense(id: 'gym', title: 'ジム', amount: 5000, date: DateTime(2026, 12, 10), monthly: true),
          PlannedExpense(id: 'past', title: '過去', amount: 1000, date: DateTime(2026, 11, 10)),
        ]);

    Future<(HouseholdHarness, ProviderContainer, PlannedExpensesViewModel)> open() async {
      final (a, c) = await setup(seed);
      c.listen(plannedExpensesViewModelProvider, (_, _) {});
      return (a, c, c.read(plannedExpensesViewModelProvider.notifier));
    }

    test('一覧: 予定日の順。次の回・払い済み', () async {
      final (_, c, _) = await open();
      final s = c.read(plannedExpensesViewModelProvider);
      expect([for (final l in s.lines) (l.id, l.next, l.paidOnce)], [
        ('past', null, false),
        ('gym', DateTime(2026, 12, 10), false),
        ('car', DateTime(2026, 12, 20), false),
      ]);
      expect(s.today, DateTime(2026, 11, 25)); // 日付だけ（予定の行と同じ日かを日付だけで比べるため。時計は 2:45）
    });

    PlannedExpenseLine line(ProviderContainer c, String id) =>
        c.read(plannedExpensesViewModelProvider).lines.singleWhere((l) => l.id == id);

    test('払った（残高から引く）: 200,000 − 80,000 = 120,000。取り消すと戻る', () async {
      final (a, c, vm) = await open();
      expect(vm.pay(line(c, 'car'), DateTime(2026, 12, 20), subtract: true), isTrue);
      expect(a.currentBalance, 120000);
      var car = c.read(plannedExpensesViewModelProvider).lines.singleWhere((l) => l.id == 'car');
      expect((car.paidOnce, car.next), (true, null));
      vm.unmarkPaid(car);
      expect(a.currentBalance, 200000);
      car = c.read(plannedExpensesViewModelProvider).lines.singleWhere((l) => l.id == 'car');
      expect((car.paidOnce, car.next), (false, DateTime(2026, 12, 20)));
    });

    test('払った（もう残高に入っている）: 残高は変えず、毎月のものは次の月が次回になる', () async {
      final (a, c, vm) = await open();
      expect(vm.pay(line(c, 'gym'), DateTime(2026, 12, 10), subtract: false), isTrue);
      expect(a.currentBalance, 200000);
      final gym = c.read(plannedExpensesViewModelProvider).lines.singleWhere((l) => l.id == 'gym');
      expect((gym.paidOnce, gym.next), (false, DateTime(2027, 1, 10)));
    });

    test('保存: 内容・金額が無ければ理由を返す。編集中に消されていたら保存しない', () async {
      final (a, c, vm) = await open();
      final d = DateTime(2027, 1, 5);
      final rev = c.read(householdRevisionProvider);
      expect(vm.save(null, title: '  ', amountText: '1000', date: d, monthly: false), '内容を入力してください');
      expect(vm.save(null, title: '旅行', amountText: '0', date: d, monthly: false), '金額を入力してください');
      expect(vm.save(null, title: '旅行', amountText: '', date: d, monthly: false), '金額を入力してください');
      expect(c.read(householdRevisionProvider), rev, reason: '保存していない');
      expect(vm.save(null, title: ' 旅行 ', amountText: '30,000', date: d, monthly: false), isNull);
      final added = a.plannedExpenses.singleWhere((e) => e.title == '旅行');
      expect((added.amount, added.date, added.monthly), (30000, d, false));

      expect(vm.save('car', title: '車検（見積）', amountText: '90000', date: DateTime(2026, 12, 21), monthly: false), isNull);
      final car = a.plannedExpenses.singleWhere((e) => e.id == 'car');
      expect((car.title, car.amount, car.date), ('車検（見積）', 90000, DateTime(2026, 12, 21)));

      vm.remove(line(c, 'past'));
      final rev2 = c.read(householdRevisionProvider);
      expect(vm.save('past', title: '過去', amountText: '1000', date: d, monthly: false), 'この予定支出は削除されています');
      expect(c.read(householdRevisionProvider), rev2);
      expect(a.plannedExpenses.map((e) => e.id), isNot(contains('past')));
    });
  });

  group('予定入金', () {
    // ticket: 一度きり 11,000（11/25）… 今日 → 受け取り待ち
    // home  : 毎月 30,000・12/1 から → まだ来ていない
    void seed(HouseholdHarness a) => a.plannedIncomes.addAll([
          PlannedIncome(id: 'home', title: '仕送り', amount: 30000, date: DateTime(2026, 12, 1), monthly: true),
          PlannedIncome(id: 'ticket', title: 'チケット', amount: 11000, date: DateTime(2026, 11, 25)),
        ]);

    Future<(HouseholdHarness, ProviderContainer, PlannedIncomesViewModel)> open() async {
      final (a, c) = await setup(seed);
      c.listen(plannedIncomesViewModelProvider, (_, _) {});
      return (a, c, c.read(plannedIncomesViewModelProvider.notifier));
    }

    test('一覧: 受け取り待ち（今日まで）と、予定日の順の登録一覧', () async {
      final (_, c, _) = await open();
      final s = c.read(plannedIncomesViewModelProvider);
      expect([for (final l in s.due) (l.id, l.amount, l.date)], [('ticket', 11000, DateTime(2026, 11, 25))]);
      expect([for (final l in s.lines) (l.id, l.monthly)], [('ticket', false), ('home', true)]);
    });

    test('受け取った: 200,000 + 11,000 = 211,000。今回は無し: 残高は変えない', () async {
      final (a, c, vm) = await open();
      vm.receive(c.read(plannedIncomesViewModelProvider).due.single);
      expect(a.currentBalance, 211000);
      expect(c.read(plannedIncomesViewModelProvider).due, isEmpty);

      final (b, c2, vm2) = await open();
      vm2.skip(c2.read(plannedIncomesViewModelProvider).due.single);
      expect(b.currentBalance, 200000);
      expect(c2.read(plannedIncomesViewModelProvider).due, isEmpty);
    });

    test('保存: 内容・金額が無ければ理由を返す。編集中に消されていたら保存しない', () async {
      final (a, c, vm) = await open();
      final d = DateTime(2027, 1, 5);
      expect(vm.save(null, title: '', amountText: '1000', date: d, monthly: false), '内容と金額を入力してください');
      expect(vm.save(null, title: '返金', amountText: '-1', date: d, monthly: false), '内容と金額を入力してください');
      expect(vm.save(null, title: ' 返金 ', amountText: '2,500', date: d, monthly: false), isNull);
      final added = a.plannedIncomes.singleWhere((e) => e.title == '返金');
      expect((added.amount, added.date), (2500, d));
      vm.remove(c.read(plannedIncomesViewModelProvider).lines.singleWhere((l) => l.id == 'ticket'));
      final rev = c.read(householdRevisionProvider);
      expect(vm.save('ticket', title: 'チケット', amountText: '11000', date: d, monthly: false), 'この予定入金は削除されています');
      expect(c.read(householdRevisionProvider), rev);
    });
  });

  group('画面', () {
    Future<void> pumpOpener(WidgetTester t, HouseholdHarness a, void Function(BuildContext) open) async {
      await initializeDateFormatting('ja_JP', null);
      await t.pumpWidget(hostApp(
        a,
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(onPressed: () => open(context), child: const Text('開く')),
            ),
          ),
        ),
      ));
      await t.tap(find.text('開く'));
      await t.pumpAndSettle();
    }

    testWidgets('引き落としの確認: 負の額は受け付けず、ダイアログに理由を出す（残高は変えない）', (t) async {
      late HouseholdHarness a;
      await t.runAsync(() async => (a, _) = await setup(seedBalance));
      final d = a.pendingDraws.singleWhere((d) => d.label == 'I Phone（予定支出）');
      await pumpOpener(t, a, (context) => showDrawDialog(context, d));
      await t.enterText(find.byType(TextField), '-500');
      await t.tap(find.text('残高から引く…'));
      await t.pumpAndSettle();
      expect(find.text('引き落とし額を正しく入力してください'), findsOneWidget);
      expect(find.text('残高から引きますか？'), findsNothing, reason: '最終確認に進まない');
      expect(a.currentBalance, 200000);
      // 直して引く: 200,000 − 80,000 = 120,000
      await t.enterText(find.byType(TextField), '80000');
      await t.tap(find.text('残高から引く…'));
      await t.pumpAndSettle();
      expect(find.text('残高から引きますか？'), findsOneWidget);
      await t.tap(find.text('引く'));
      await t.pumpAndSettle();
      expect(a.currentBalance, 120000);
    });

    testWidgets('給料の確認: 金額が空のまま「受け取った」は受け付けない（給料は確認待ちに残る）', (t) async {
      late HouseholdHarness a;
      await t.runAsync(() async {
        (a, _) = await setup(seedBalance);
        // 受け取りの前の確認（引き落とし）を出さないため、先に処理しておく
        a.skipAllDraws();
      });
      final s = a.dueSalaries.single;
      await pumpOpener(
          t,
          a,
          (context) => showSalaryDialog(context,
              (workplaceId: s.workplace.id, workplaceName: s.workplace.name, payMonth: s.payday.payMonth, payDate: s.payDate, amount: s.amount)));
      await t.enterText(find.byKey(const Key('salary-amount')), '');
      await t.tap(find.text('受け取った（残高に足す）'));
      await t.pumpAndSettle();
      expect(find.text('受け取った金額を入力してください'), findsOneWidget);
      expect(a.dueSalaries, hasLength(1));
      expect(a.currentBalance, 200000);
    });

    // 💡 入金で基準日が進むと、未処理の引き落としが予想から外れる。入金の前に 1 件ずつ確かめ、「あとで」ならそこで止める
    testWidgets('入金の前の確認: 「あとで」で閉じたら入金に進まない。全部確かめたら入金の画面へ', (t) async {
      late HouseholdHarness a;
      await t.runAsync(() async => (a, _) = await setup(seedBalance));
      await pumpOpener(t, a, (context) => showManualDepositDialog(context));
      expect(find.text('先に引き落としを確認してください'), findsOneWidget);
      await t.tap(find.text('引き落としを先に確認'));
      await t.pumpAndSettle();
      expect(find.text('引き落としの確認'), findsOneWidget);
      await t.tap(find.text('あとで'));
      await t.pumpAndSettle();
      expect(find.text('引き落としの確認'), findsNothing);
      expect(find.text('口座に入金'), findsNothing, reason: '入金に進まない');

      // もう一度: 2 件とも「残高はそのまま」にすると、入金の画面が開く
      await t.tap(find.text('開く'));
      await t.pumpAndSettle();
      await t.tap(find.text('引き落としを先に確認'));
      await t.pumpAndSettle();
      for (var i = 0; i < 2; i++) {
        await t.tap(find.text('残高はそのまま'));
        await t.pumpAndSettle();
      }
      expect(find.text('口座に入金'), findsOneWidget);
      expect(a.currentBalance, 200000);
      expect(a.drawsAtRiskOnSnapshotAdvance, isEmpty);
    });

    testWidgets('予定支出の追加: 空のまま保存すると理由を出す（以前は何も起きなかった）', (t) async {
      late HouseholdHarness a;
      await t.runAsync(() async => (a, _) = await setup((_) {}));
      await pumpOpener(t, a, (context) => showPlannedExpenseSheet(context));
      await t.tap(find.text('追加'));
      await t.pumpAndSettle();
      await t.tap(find.text('保存'));
      await t.pumpAndSettle();
      expect(find.text('内容を入力してください'), findsOneWidget);
      expect(a.plannedExpenses, isEmpty);
    });
  });
}
