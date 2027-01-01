// 💡 推移（6 か月）と収支の履歴（24 か月）の ViewModel（Phase 5-2）。期待値は手で計算した額。
//   支出は利用月の支出（残高の予想のゲートは使わない）。今日＝2026-12-18
import 'package:flutter_test/flutter_test.dart';
import '../../support/household_harness.dart';
import 'package:my_counter_app/ui/features/history/view_models/history_view_model.dart';
import 'package:my_counter_app/ui/features/history/view_models/trend_view_model.dart';

import '../../support/test_app.dart';

void main() {
  Future<HouseholdHarness> build() async {
    final app = await fixedApp(kTestNow);
    app.cardPaymentDays.addAll({'A': 26, 'B': 27});
    app.payments.addAll([
      usage('A', 5000, DateTime(2026, 11, 10, 12)), // 11 月の利用
      usage('A', 6000, DateTime(2026, 12, 3, 12)), // 12 月の利用
      usage('B', 2000, DateTime(2026, 12, 4, 12)), // 12 月の利用
    ]);
    app.currentBalance = 100000;
    app.updateBalance(50000); // 予想のゲートを今日まで進めても、支出の履歴は変わらない
    return app;
  }

  group('推移', () {
    test('6 か月を古い順に並べ、前月比（差額・割合）を出す', () async {
      final app = await build();
      final c = containerFor(app);
      addTearDown(c.dispose);
      final s = c.read(trendViewModelProvider);
      expect([for (final m in s.months) m.month],
          [for (var m = 7; m <= 12; m++) DateTime(2026, m)]);
      // 支出: 11 月 5,000 / 12 月 6,000 + 2,000 = 8,000
      expect([for (final m in s.months) m.expense], [0, 0, 0, 0, 5000, 8000]);
      // 前月比: 8,000 − 5,000 = +3,000、3,000 ÷ 5,000 = 60%
      expect(s.expense, (diff: 3000, percent: 60));
      // 収入はシフトが無いので 0。前月も 0 なので割合は出さない
      expect(s.income, (diff: 0, percent: null));
    });

    test('支出が減った月は差額がマイナス（割合は四捨五入）', () async {
      final app = await fixedApp(kTestNow);
      app.cardPaymentDays['A'] = 26;
      app.payments.addAll([
        usage('A', 3000, DateTime(2026, 11, 10, 12)),
        usage('A', 1000, DateTime(2026, 12, 3, 12)),
      ]);
      final c = containerFor(app);
      addTearDown(c.dispose);
      // 1,000 − 3,000 = −2,000、−2,000 ÷ 3,000 = −66.67% → −67%
      expect(c.read(trendViewModelProvider).expense, (diff: -2000, percent: -67));
    });
  });

  group('収支の履歴', () {
    test('24 か月（2025-01〜2026-12）の内訳と、期間内に出てくる内訳の凡例', () async {
      final app = await build();
      final c = containerFor(app);
      addTearDown(c.dispose);
      final s = c.read(historyViewModelProvider);
      expect(s.months, hasLength(24));
      expect(s.months.first.month, DateTime(2025, 1));
      expect(s.months.last.month, DateTime(2026, 12));
      final nov = s.months[22];
      final dec = s.months[23];
      expect([for (final e in nov.items) (e.label, e.amount)], [('A', 5000)]);
      // 内訳は金額の多い順
      expect([for (final e in dec.items) (e.label, e.amount)], [('A', 6000), ('B', 2000)]);
      expect(dec.expense, 8000);
      expect(dec.income, 0);
      expect(s.legend, [(label: 'A', kind: ExpenseKind.card), (label: 'B', kind: ExpenseKind.card)]);
    });

    test('年ごとの集計（データのある年だけ・新しい順）', () async {
      final app = await build();
      final c = containerFor(app);
      addTearDown(c.dispose);
      final years = c.read(historyViewModelProvider).years;
      expect(years.map((y) => y.year), [2026]);
      // 2026 年: 5,000 + 6,000 + 2,000 = 13,000（定期の推定は無し）
      expect((years.single.expenseTotal, years.single.expenseFromSettings, years.single.salary), (13000, 0, 0));
    });
  });
}
