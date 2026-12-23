// 💡 月ごとの収入・支出の内訳の ViewModel（Phase 5-3b）。期待値は手で計算した額。
//   今日＝2026-12-18。収入はその月に働いたシフトの給料（時給×時間）、支出は利用月の支出（予想のゲートは使わない）
import 'package:flutter_test/flutter_test.dart';
import '../../support/household_harness.dart';
import 'package:my_counter_app/ui/features/breakdown/view_models/breakdown_view_model.dart';

import '../../support/test_app.dart';

void main() {
  final cafe = Workplace(id: 'w1', name: 'カフェ', colorValue: 0xFF42A5F5);
  final books = Workplace(id: 'w2', name: '本屋', colorValue: 0xFF66BB6A);

  Future<HouseholdHarness> build() async {
    final app = await fixedApp(kTestNow);
    app.shiftRepository.addWorkplace(cafe);
    app.shiftRepository.addWorkplace(books);
    // 12 月: 5h ＋ 4h（時給 1,000）。11 月: 2h
    addShift(app, shiftAt(cafe, DateTime(2026, 12, 3, 10), DateTime(2026, 12, 3, 15)));
    addShift(app, shiftAt(cafe, DateTime(2026, 12, 10, 9), DateTime(2026, 12, 10, 13)));
    addShift(app, shiftAt(cafe, DateTime(2026, 11, 20, 9), DateTime(2026, 11, 20, 11)));
    // カード A・B（月末締め）
    app.cardPaymentDays.addAll({'A': 26, 'B': 27});
    app.payments.addAll([
      usage('A', 3000, DateTime(2026, 12, 5, 12)),
      usage('A', 2000, DateTime(2026, 12, 10, 12)),
      usage('B', 12000, DateTime(2026, 12, 1, 12)),
      usage('B', 7000, DateTime(2026, 11, 30, 12)),
    ]);
    // A の分割払い: 12 月から 3 回、月 10,000（A の請求に合算する）
    app.installments.add(Installment(
      id: 'i1',
      name: 'PC',
      cardName: 'A',
      totalAmount: 30000,
      installmentCount: 3,
      remainingMonths: 3,
      monthlyAmount: 10000,
      startDate: DateTime(2026, 12, 1),
    ));
    app.store.debugBumpRevision();
    return app;
  }

  group('収入', () {
    test('今月の勤務先ごとの給料・勤務時間・年収と、実給料の欄', () async {
      final app = await build();
      final c = containerFor(app);
      addTearDown(c.dispose);
      final s = c.read(breakdownViewModelProvider(BreakdownKind.income));
      expect(s.month, DateTime(2026, 12));
      // カフェ: 5h＋4h＝9h × 1,000＝9,000。色は勤務先の色
      expect(s.rows, [const BreakdownRow(label: 'カフェ', amount: 9000, colorValue: 0xFF42A5F5, workHours: 9.0)]);
      expect(s.total, 9000);
      // 2026 年の年収: 11 月 2,000 ＋ 12 月 9,000＝11,000
      expect(s.yearValue, 11000);
      final inc = s.income!;
      expect((inc.totalHours, inc.totalEstimated), (9.0, 9000));
      // シフトの無い登録済みの勤務先（本屋）も、実給料を入れられるように出す
      expect([for (final w in inc.workplaces) (w.key, w.estimated, w.actual, w.hours)],
          [('w1', 9000, null, 9.0), ('w2', 0, null, 0.0)]);
      expect((inc.anyActual, inc.totalActual), (false, 9000));
    });

    test('実給料を入れると、合計は入れた額＋入れていない勤務先の見込み', () async {
      final app = await build();
      final c = containerFor(app);
      addTearDown(c.dispose);
      c.read(breakdownViewModelProvider(BreakdownKind.income).notifier).setActualSalary('w1', 8500);
      final inc = c.read(breakdownViewModelProvider(BreakdownKind.income)).income!;
      // 8,500（カフェの実給料）＋ 0（本屋の見込み）
      expect((inc.anyActual, inc.totalActual), (true, 8500));
      expect(inc.workplaces.first.actual, 8500);
      // 💡 見込み（シフトからの計算）は変わらない。予想に使う「入った額」とは別
      expect(inc.totalEstimated, 9000);
      expect(app.actualSalaryOfWorkplace(DateTime(2026, 12), 'w1'), 8500);
      await settle();
    });

    test('月を動かすと、その月の内訳と明細になる', () async {
      final app = await build();
      final c = containerFor(app);
      addTearDown(c.dispose);
      final vm = c.read(breakdownViewModelProvider(BreakdownKind.income).notifier);
      vm.shiftMonth(-1);
      final s = c.read(breakdownViewModelProvider(BreakdownKind.income));
      expect(s.month, DateTime(2026, 11));
      // 11 月: 2h × 1,000＝2,000
      expect(s.rows.single.amount, 2000);
      expect(s.rows.single.workHours, 2.0);
      expect(vm.detailsOf('カフェ'), [(title: '11/20（2.0h）', subtitle: '9:00〜11:00', amount: 2000)]);
      // 💡 家計データが変わっても、選んだ月のまま
      app.store.debugBumpRevision();
      expect(c.read(breakdownViewModelProvider(BreakdownKind.income)).month, DateTime(2026, 11));
      // 年は同じなので年収も同じ（11,000）
      expect(s.yearValue, 11000);
    });
  });

  group('支出', () {
    test('カードごとの利用月の支出。分割払いはそのカードに合算し、うち分割の額を持つ', () async {
      final app = await build();
      final c = containerFor(app);
      addTearDown(c.dispose);
      final s = c.read(breakdownViewModelProvider(BreakdownKind.expense));
      final byLabel = {for (final r in s.rows) r.label: r};
      // A: 3,000＋2,000＋分割 10,000＝15,000（うち分割 10,000）
      expect(byLabel['A'], const BreakdownRow(label: 'A', amount: 15000, expenseKind: ExpenseKind.card, installmentPart: 10000));
      // B: 12,000（11/30 の 7,000 は 11 月の支出）。分割なし
      expect(byLabel['B'], const BreakdownRow(label: 'B', amount: 12000, expenseKind: ExpenseKind.card));
      expect(s.total, 27000);
      // 💡 色は ViewModel が持たない（View が種類から決める）
      expect(s.rows.every((r) => r.colorValue == null), isTrue);
      // 年間支出: 11 月 7,000 ＋ 12 月 27,000＝34,000
      expect(s.yearValue, 34000);
      expect(s.income, isNull);
      // 明細の合計は内訳の額と一致する
      final detailA = c.read(breakdownViewModelProvider(BreakdownKind.expense).notifier).detailsOf('A');
      expect(detailA.fold<int>(0, (t, d) => t + d.amount), 15000);
    });

    test('収入と支出は別の ViewModel（月を別々に持つ）', () async {
      final app = await build();
      final c = containerFor(app);
      addTearDown(c.dispose);
      c.read(breakdownViewModelProvider(BreakdownKind.expense).notifier).shiftMonth(1);
      expect(c.read(breakdownViewModelProvider(BreakdownKind.expense)).month, DateTime(2027, 1));
      expect(c.read(breakdownViewModelProvider(BreakdownKind.income)).month, DateTime(2026, 12));
    });
  });
}
