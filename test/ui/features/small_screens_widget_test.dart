// 💡 Phase 5-2 で ViewModel に移した小さな画面が、ViewModel の状態を出し、操作が保存まで届くこと。
//   画面は hostApp（main.dart と同じ包み方）で作る。今日＝2026-12-18
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import '../../support/household_harness.dart';
import 'package:my_counter_app/ui/features/budget/widgets/budget_screen.dart';
import 'package:my_counter_app/ui/features/cards/widgets/card_settings_screen.dart';
import 'package:my_counter_app/ui/features/history/widgets/history_screen.dart';
import 'package:my_counter_app/ui/features/history/widgets/trend_screen.dart';
import 'package:my_counter_app/ui/features/trash/widgets/trash_screen.dart';
import 'package:my_counter_app/ui/features/workplaces/widgets/workplace_list_screen.dart';

import '../../support/test_app.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<HouseholdHarness> data() async {
    final app = await fixedApp(kTestNow);
    app.cardPaymentDays['A'] = 26;
    app.payments.addAll([
      usage('A', 5000, DateTime(2026, 11, 10, 12), id: 'p0'),
      usage('A', 6000, DateTime(2026, 12, 3, 12), id: 'p1', note: 'お店'),
    ]);
    return app;
  }

  Future<void> pump(WidgetTester t, HouseholdHarness app, Widget screen) async {
    t.view.physicalSize = const Size(390, 900);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await t.pumpWidget(hostApp(app, MaterialApp(home: screen)));
    await t.pumpAndSettle();
  }

  testWidgets('予算: タップして予算を決めると、実績との比較に変わる', (t) async {
    final app = await data();
    await pump(t, app, const BudgetScreen());
    expect(find.text('実績 ¥6,000 ・予算未設定'), findsOneWidget);
    await t.tap(find.text('A'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField), '5000');
    await t.tap(find.text('決定'));
    await t.pumpAndSettle();
    expect(find.text('¥6,000 / ¥5,000'), findsOneWidget);
    expect(find.text('超過'), findsOneWidget); // 色だけでなく文字でも超過を示す
    expect(app.budgets['A'], 5000);

  });

  testWidgets('ゴミ箱: 削除した明細を出し、戻すと支払い管理に戻る', (t) async {
    final app = await data();
    app.cardRepository.removePayment('p1');
    await pump(t, app, const TrashScreen());
    expect(find.text('2026/12/3 ・ お店'), findsOneWidget);
    await t.tap(find.byTooltip('復元'));
    await t.pumpAndSettle();
    expect(find.text('ゴミ箱は空です'), findsOneWidget);
    expect(app.payments.map((p) => p.id), contains('p1'));

  });

  testWidgets('ゴミ箱: 空にするは確認してから（キャンセルなら何もしない）', (t) async {
    final app = await data();
    app.cardRepository.removePayment('p1');
    await pump(t, app, const TrashScreen());
    await t.tap(find.text('空にする'));
    await t.pumpAndSettle();
    await t.tap(find.text('キャンセル'));
    await t.pumpAndSettle();
    expect(app.trashedPayments, hasLength(1));
    await t.tap(find.text('空にする'));
    await t.pumpAndSettle();
    await t.tap(find.text('空にする').last);
    await t.pumpAndSettle();
    expect(app.trashedPayments, isEmpty);
    expect(find.text('ゴミ箱は空です'), findsOneWidget);

  });

  testWidgets('推移: 前月比を記号と言葉で出す', (t) async {
    final app = await data();
    await pump(t, app, const TrendScreen());
    // 支出 11 月 5,000 → 12 月 6,000: +1,000、1,000 ÷ 5,000 = 20%
    expect(find.text('前月より多い +¥1,000（+20%）'), findsOneWidget);
    expect(find.text('前月と同じ ¥0'), findsOneWidget); // 収入（シフトなし）
  });

  testWidgets('履歴: 年ごとの集計を出す', (t) async {
    final app = await data();
    await pump(t, app, const HistoryScreen());
    expect(find.text('2026年'), findsOneWidget);
    expect(find.text('年間支出 ¥11,000'), findsOneWidget); // 5,000 + 6,000
  });

  testWidgets('カードの金利: 入力した年率を保存する', (t) async {
    final app = await data();
    await pump(t, app, const CardSettingsScreen());
    expect(find.text('15.0 %'), findsOneWidget);
    await t.tap(find.text('15.0 %')); // 💡 カード名の「A」はアイコンの文字にもあるので、金利の行を押す
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField), '9.5');
    await t.tap(find.text('保存'));
    await t.pumpAndSettle();
    expect(find.text('9.5 %'), findsOneWidget);
    expect(app.cardInterestRates['A'], 9.5);

  });

  testWidgets('勤務先の一覧: 登録した勤務先を出し、タップで編集画面を開く', (t) async {
    final app = await data();
    app.shiftRepository.addWorkplace(Workplace(id: 'w1', name: 'カフェ', genre: '飲食'));
    await pump(t, app, const WorkplaceListScreen());
    expect(find.text('飲食'), findsOneWidget);
    await t.tap(find.text('カフェ'));
    await t.pumpAndSettle();
    expect(find.text('勤務先一覧'), findsNothing); // 編集画面に移った

  });
}
