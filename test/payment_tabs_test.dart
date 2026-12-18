// 支払い管理の5つのタブのテスト（UI改善計画 2026-10-14 の段階1）。
// ⚠️ 以前は TabController の数(4)とタブ・中身の数(5)が食い違っていて、
//   ATM のタブに正しく届かなかった。5つとも中身と追加画面が開けることを固定する。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:my_counter_app/app_state.dart';
import 'package:my_counter_app/screens/payment_screen.dart';
import 'support/test_app.dart' show hostApp, testClock;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<void> pumpScreen(WidgetTester t) async {
    t.view.physicalSize = const Size(430, 900);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final app = AppState(clock: testClock);
    await app.ready;
    await t.pumpWidget(hostApp(app, const MaterialApp(home: PaymentScreen()),
    ));
    await t.pumpAndSettle();
  }

  // タブ名 → そのタブの中身（空のとき）と、＋で開く追加画面の見出し
  const cases = [
    ('カード', 'この月の請求はありません', 'カードの利用を追加'),
    ('分割', '分割払いはありません', '分割払いを追加'),
    ('定期', '定期支払いはありません', '定期支払いを追加'),
    ('ローン', 'ローンはありません', 'ローンを追加'),
    ('ATM', '引き出し履歴はありません', 'ATM引き出しを追加'),
  ];

  for (final (tab, empty, addTitle) in cases) {
    testWidgets('「$tab」タブの中身と追加画面が開ける', (t) async {
      await pumpScreen(t);
      await t.tap(find.widgetWithText(Tab, tab));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      expect(find.textContaining(empty), findsOneWidget);

      await t.tap(find.byType(FloatingActionButton));
      await t.pumpAndSettle();
      expect(find.text(addTitle), findsOneWidget);
    });
  }

  // 💡 Phase 5-5a でカードのタブを ViewModel へ移した。以前は画面がまとめて絞り込みを持っていたので、
  //   タブを切り替えても消えなかった。移した後も同じであることを固定する（タブの中身を生かしておく）
  testWidgets('カードのタブの月・検索は、ほかのタブへ行って戻っても残る', (t) async {
    await pumpScreen(t);
    await t.tap(find.byTooltip('前の月'));
    await t.enterText(find.byType(TextField), 'コンビニ');
    // ⚠️ 入力欄にフォーカスがあると、それだけでタブの中身が生き残る（EditableText の keep alive）。外してから確かめる
    FocusManager.instance.primaryFocus?.unfocus();
    await t.pumpAndSettle();
    expect(find.text('2026年11月'), findsOneWidget);

    await t.tap(find.widgetWithText(Tab, 'ATM'));
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(Tab, 'カード'));
    await t.pumpAndSettle();
    expect(find.text('2026年11月'), findsOneWidget);
    expect(find.widgetWithText(TextField, 'コンビニ'), findsOneWidget);
  });

  testWidgets('カードの利用を追加: 金額が空なら保存せず理由を出す（以前は 0 円の明細ができた）', (t) async {
    t.view.physicalSize = const Size(430, 900);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final app = AppState(clock: testClock);
    await app.ready;
    await t.pumpWidget(hostApp(app, const MaterialApp(home: PaymentScreen())));
    await t.pumpAndSettle();
    await t.tap(find.byType(FloatingActionButton));
    await t.pumpAndSettle();
    await t.tap(find.text('保存'));
    await t.pumpAndSettle();
    expect(find.text('利用額を入力してください'), findsOneWidget);
    expect(app.payments, isEmpty);

    await t.enterText(find.widgetWithText(TextField, '利用額(円)'), '2400');
    await t.tap(find.text('保存'));
    await t.pumpAndSettle();
    expect(find.text('カードの利用を追加'), findsNothing);
    expect(app.payments.single.amount, 2400);
    expect(app.payments.single.paymentDate, testClock(), reason: '利用日の初期値は時計の今日');
  });
}
