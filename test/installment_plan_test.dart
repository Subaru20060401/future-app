// 分割の見込み（金利・月額）と保存後の額が一致するテスト（コード点検 2026-10-22 で見つけたもの）。
// ⚠️ 以前は「分割払いを編集」の見込みが元のカードの金利で出ていて、
//   カードを選び直すと保存後の月額（新しいカードの金利）と食い違っていた。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'support/household_harness.dart';
import 'package:my_counter_app/money_format.dart';
import 'package:my_counter_app/ui/features/payments/view_models/installments_view_model.dart';
import 'package:my_counter_app/ui/features/payments/widgets/payment_screen.dart';
import 'support/test_app.dart' show containerFor, hostApp, testClock, usage;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<HouseholdHarness> app() async {
    final a = HouseholdHarness(clock: testClock);
    await a.ready;
    a.cardPaymentDays
      ..['楽天カード'] = 27
      ..['三井OLIVE'] = 26;
    a.setInterestRate('楽天カード', 15.0);
    a.setInterestRate('三井OLIVE', 0.0);
    a.installments.add(Installment(
      id: 'i1',
      name: 'テスト分割',
      cardName: '楽天カード',
      totalAmount: 120000,
      installmentCount: 6,
      remainingMonths: 6,
      monthlyAmount: 0,
      interestRate: 15,
      startDate: DateTime(2026, 10, 1),
    ));
    return a;
  }

  test('編集でカードを変えたら、新しいカードの金利で計算し直す（見込みと同じ）', () async {
    final a = await app();
    final plan = a.installmentPlanOf('三井OLIVE', 120000, 6);
    a.editInstallment('i1', count: 6, cardName: '三井OLIVE');
    final i = a.installments.single;
    expect(i.interestRate, plan.rate);
    expect(i.monthlyAmount, plan.monthly);
    expect(i.monthlyAmount, 20000, reason: '金利0%なら12万÷6');
  });

  test('Amazonの2・3回は手数料無料', () {
    expect(computeInstallmentMonthly(30000, 3, 0), 10000);
  });

  testWidgets('編集画面の見込みは、選び直したカードの金利で出る', (t) async {
    t.view.physicalSize = const Size(430, 1200);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final a = await app();
    await t.pumpWidget(hostApp(a, const MaterialApp(home: PaymentScreen()),
    ));
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(Tab, '分割'));
    await t.pumpAndSettle();
    await t.tap(find.text('テスト分割'));
    await t.pumpAndSettle();

    final rakuten = a.installmentPlanOf('楽天カード', 120000, 6);
    expect(find.text('月額 ¥${yenNum(rakuten.monthly)} × 6回'), findsOneWidget);

    await t.tap(find.text('楽天カード').last);
    await t.pumpAndSettle();
    await t.tap(find.text('三井OLIVE').last);
    await t.pumpAndSettle();
    expect(find.text('月額 ¥20,000 × 6回'), findsOneWidget);
    expect(find.text('金利(年率): 0.0%'), findsOneWidget);

    await t.tap(find.widgetWithText(ElevatedButton, '保存'));
    await t.pumpAndSettle();
    expect(a.installments.single.monthlyAmount, 20000);
  });

  // ── 手入力の追加の金利（既知の問題 2。GPT 第 2 回レビュー）──
  //   以前は「分割払いを追加」だけが金利を渡しておらず、どのカードでも 0% で登録された（明細からの変換・編集はカードの設定どおり）。
  //   月額が本当より少なくなり、カードの請求の予想もその分だけ少なく出ていた
  group('手入力の追加の金利は、明細からの変換・編集と同じカードの規則', () {
    Future<(HouseholdHarness, InstallmentsViewModel)> open() async {
      final a = await app();
      final c = containerFor(a);
      addTearDown(c.dispose);
      c.listen(installmentsViewModelProvider, (_, _) {});
      return (a, c.read(installmentsViewModelProvider.notifier));
    }

    // カード・回数 → 金利と月額（総額 120,000 円。手計算）
    const table = [
      ('楽天カード', 12, 15.0, 11500), // 設定 15%: 手数料 120,000×0.15×12÷12＝18,000 → 138,000÷12
      ('三井OLIVE', 12, 0.0, 10000), // 設定で 0% にしたカード: 120,000÷12（正しい 0%）
      ('Amazonマスター', 3, 0.0, 40000), // 3 回は手数料無料: 120,000÷3（正しい 0%）
      ('Amazonマスター', 6, 15.0, 21500), // 6 回は設定なしの 15%: 120,000×0.15×6÷12＝9,000 → 129,000÷6
    ];

    test('カードの設定・Amazon の 2・3 回無料・設定で 0% のカード', () async {
      for (final (card, count, rate, monthly) in table) {
        final (a, vm) = await open();
        a.installments.clear();
        expect(vm.add(name: 'PC', totalText: '120000', countText: '$count', card: card), isNull);
        final added = a.installments.single;
        expect((added.interestRate, added.monthlyAmount), (rate, monthly), reason: '$card $count 回');
        // 同じ買い物を明細から変換したときと同じ
        a.payments.add(usage(card, 120000, DateTime(2026, 12, 1), id: 'p1'));
        a.convertPaymentToInstallment('p1', count);
        final converted = a.installments.last;
        expect((converted.interestRate, converted.monthlyAmount), (rate, monthly), reason: '$card $count 回（変換）');
      }
    });

    test('手数料なしを選ぶと 0% で登録する。回数を直しても 0% のまま。外せばカードの金利になる', () async {
      final (a, vm) = await open();
      a.installments.clear();
      vm.add(name: 'PC', totalText: '120000', countText: '12', card: '楽天カード', interestFree: true);
      expect((a.installments.single.interestRate, a.installments.single.monthlyAmount), (0.0, 10000)); // 120,000÷12
      final line = vm.state.lines.single;
      expect(vm.initialInterestFreeOf(line), isTrue, reason: '編集を開いたとき、選んだ状態から始まる');
      vm.edit(line.id, count: 6, card: '楽天カード', interestFree: vm.initialInterestFreeOf(line));
      expect((a.installments.single.interestRate, a.installments.single.monthlyAmount), (0.0, 20000)); // 120,000÷6
      vm.edit(line.id, count: 12, card: '楽天カード');
      expect((a.installments.single.interestRate, a.installments.single.monthlyAmount), (15.0, 11500));
      expect(vm.initialInterestFreeOf(vm.state.lines.single), isFalse);
    });

    test('カードの規則で 0% になっているだけの分割は、「手数料なし」を選んだことにしない（カードを変えたら金利が付く）', () async {
      final (a, vm) = await open();
      a.installments.clear();
      vm.add(name: 'PC', totalText: '120000', countText: '3', card: 'Amazonマスター');
      final line = vm.state.lines.single;
      expect(line.interestRate, 0);
      expect(vm.initialInterestFreeOf(line), isFalse);
      vm.edit(line.id, count: 6, card: 'Amazonマスター', interestFree: vm.initialInterestFreeOf(line));
      expect(a.installments.single.monthlyAmount, 21500); // 表の 4 行目と同じ
    });

    testWidgets('画面: 追加の前に見込みが出て、保存した月額と同じ。「手数料なし」で 0% に変わる', (t) async {
      t.view.physicalSize = const Size(390, 844);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);
      final a = await app();
      a.installments.clear();
      a.cardPaymentDays.removeWhere((k, _) => k != '楽天カード');
      await t.pumpWidget(hostApp(a, const MaterialApp(home: PaymentScreen())));
      await t.pumpAndSettle();
      await t.tap(find.widgetWithText(Tab, '分割'));
      await t.pumpAndSettle();
      Future<void> addWith({required bool free, int total = 120000}) async {
        await t.tap(find.byType(FloatingActionButton));
        await t.pumpAndSettle();
        await t.enterText(find.widgetWithText(TextField, '品名'), free ? '無金利' : 'PC');
        await t.enterText(find.widgetWithText(TextField, '総額(円)'), '$total');
        await t.pumpAndSettle();
        expect(find.text('金利(年率): 15.0%'), findsOneWidget);
        if (!free) expect(find.text('月額 ¥11,500 × 12回'), findsOneWidget);
        if (free) {
          await t.ensureVisible(find.text('手数料なし（金利0%）'));
          await t.tap(find.text('手数料なし（金利0%）'));
          await t.pumpAndSettle();
          expect(find.text('月額 ¥20,000 × 12回'), findsOneWidget); // 240,000÷12
        }
        expect(t.takeException(), isNull);
        await t.tap(find.widgetWithText(ElevatedButton, '保存'));
        await t.pumpAndSettle();
      }

      await addWith(free: false);
      // 同じ日・同じカード・総額・回数はもう一度登録しない（二重登録の防止）。以前は何も言わずに閉じていた
      await addWith(free: false);
      expect(find.text('同じカード・総額・回数の分割払いを、今日もう登録しています'), findsOneWidget);
      await t.tap(find.text('キャンセル'));
      await t.pumpAndSettle();
      await addWith(free: true, total: 240000);
      expect([for (final i in a.installments) (i.name, i.interestRate, i.monthlyAmount)],
          [('PC', 15.0, 11500), ('無金利', 0.0, 20000)]);
    });
  });
}
