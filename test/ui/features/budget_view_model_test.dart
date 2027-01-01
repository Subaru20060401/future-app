// 💡 予算の ViewModel（Phase 5-2）。今月の支出（利用月の支出）と予算を並べる。期待値は手で計算した額。
//   今日＝2026-12-18。12 月の支出＝12 月に使ったカードの明細（銀行の確定はまだ無い）
import 'package:flutter_test/flutter_test.dart';
import '../../support/household_harness.dart';
import 'package:my_counter_app/ui/features/budget/view_models/budget_view_model.dart';

import '../../support/test_app.dart';

void main() {
  Future<HouseholdHarness> build() async {
    final app = await fixedApp(kTestNow);
    app.cardPaymentDays.addAll({'A': 26, 'B': 27});
    app.payments.addAll([
      usage('A', 3000, DateTime(2026, 12, 5, 12)),
      usage('A', 2000, DateTime(2026, 12, 10, 12)),
      usage('B', 12000, DateTime(2026, 12, 1, 12)),
      usage('B', 7000, DateTime(2026, 11, 30, 12)), // 先月の利用（今月の支出に入らない）
    ]);
    app.budgets.addAll({'A': 4000, 'Z': 10000});
    return app;
  }

  test('今月の支出がある内訳と、予算を決めた内訳を名前順に並べる', () async {
    final app = await build();
    final c = containerFor(app);
    addTearDown(c.dispose);
    final rows = c.read(budgetViewModelProvider).rows;
    expect([for (final r in rows) r.label], ['A', 'B', 'Z']);
    // A: 3,000 + 2,000 = 5,000。予算 4,000 を超えている。棒は上限の 1
    expect((rows[0].spent, rows[0].budget, rows[0].over, rows[0].ratio), (5000, 4000, true, 1.0));
    // B: 12,000（11/30 の 7,000 は先月）。予算なし
    expect((rows[1].spent, rows[1].hasBudget, rows[1].over, rows[1].ratio), (12000, false, false, 0.0));
    // Z: 使っていない。予算 10,000
    expect((rows[2].spent, rows[2].budget, rows[2].over, rows[2].ratio), (0, 10000, false, 0.0));
  });

  test('予算を決めると一覧が作り直される（0 で外す）', () async {
    final app = await build();
    final c = containerFor(app);
    addTearDown(c.dispose);
    // 💡 Riverpod は変わった Provider を読まれたとき（画面なら次のフレーム）に作り直す。ここでは read で確かめる
    BudgetViewState state() => c.read(budgetViewModelProvider);
    expect(state().rows.singleWhere((r) => r.label == 'B').hasBudget, isFalse);

    c.read(budgetViewModelProvider.notifier).setBudget('B', 10000);
    final b = state().rows.singleWhere((r) => r.label == 'B');
    expect((b.budget, b.over, b.ratio), (10000, true, 1.0)); // 12,000 > 10,000
    expect(app.budgets['B'], 10000); // 保存されるのは Repository の取引

    c.read(budgetViewModelProvider.notifier).setBudget('Z', 0);
    expect([for (final r in state().rows) r.label], ['A', 'B']); // 予算も支出も無い Z は消える
    expect(app.budgets.containsKey('Z'), isFalse);
    await settle();
  });

  test('同じ中身なら状態は等しい（画面を作り直さない）', () async {
    final app = await build();
    final c = containerFor(app);
    addTearDown(c.dispose);
    var notified = 0;
    c.listen(budgetViewModelProvider, (_, _) => notified++);
    final before = c.read(budgetViewModelProvider);
    // 予算と関係の無い家計データの変更（リビジョンは上がり、計算は作り直される）
    app.store.debugBumpRevision();
    await Future<void>.delayed(Duration.zero);
    expect(c.read(budgetViewModelProvider), before);
    expect(notified, 0);
    // 💡 確かめ: 中身が変われば通知される（上の 0 が「通知が届かないだけ」ではない）
    c.read(budgetViewModelProvider.notifier).setBudget('A', 9000);
    await Future<void>.delayed(Duration.zero);
    c.read(budgetViewModelProvider);
    expect(notified, 1);
    await settle();
  });
}
