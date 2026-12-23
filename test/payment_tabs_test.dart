// 支払い管理の5つのタブのテスト（UI改善計画 2026-10-14 の段階1）。
// ⚠️ 以前は TabController の数(4)とタブ・中身の数(5)が食い違っていて、
//   ATM のタブに正しく届かなかった。5つとも中身と追加画面が開けることを固定する。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'support/household_harness.dart';
import 'package:my_counter_app/ui/features/payments/widgets/payment_screen.dart';
import 'support/test_app.dart' show hostApp, testClock;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<void> pumpScreen(WidgetTester t) async {
    t.view.physicalSize = const Size(430, 900);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final app = HouseholdHarness(clock: testClock);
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
    final app = HouseholdHarness(clock: testClock);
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

  // ───── Phase 5-5b: 分割・定期・ローン・ATM のダイアログ ─────
  // 💡 以前は空欄のまま保存でき、0 円の分割・定期・引き出しが残った。理由を出して保存しないことを固定する
  Future<HouseholdHarness> pumpWith(WidgetTester t, String tab, [void Function(HouseholdHarness app)? seed]) async {
    t.view.physicalSize = const Size(430, 1200);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final app = HouseholdHarness(clock: testClock);
    await app.ready;
    seed?.call(app);
    await t.pumpWidget(hostApp(app, const MaterialApp(home: PaymentScreen())));
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(Tab, tab));
    await t.pumpAndSettle();
    return app;
  }

  Future<void> save(WidgetTester t) async {
    await t.tap(find.widgetWithText(ElevatedButton, '保存'));
    await t.pumpAndSettle();
  }

  testWidgets('分割払いを追加: 空欄なら理由を出して保存しない。入れれば最初のカードで保存して一覧に出る', (t) async {
    final app = await pumpWith(t, '分割');
    await t.tap(find.byType(FloatingActionButton));
    await t.pumpAndSettle();
    await save(t);
    expect(find.text('品名を入力してください'), findsOneWidget);
    expect(app.installments, isEmpty);

    await t.enterText(find.widgetWithText(TextField, '品名'), 'PC');
    await t.enterText(find.widgetWithText(TextField, '総額(円)'), '36000');
    await t.pumpAndSettle();
    expect(find.text('品名を入力してください'), findsNothing, reason: '入力し直したら理由を消す');
    await save(t);
    expect(find.text('分割払いを追加'), findsNothing);
    final i = app.installments.single;
    // 💡 期待値を変えた（2026-12-23）: 以前は手入力の分割だけ金利が 0%（月 3,000）になっていた。カードの設定の金利を使う。
    //   設定なし＝15%・回数の初期値 12 回: 手数料 36,000×0.15×12÷12＝5,400 → (36,000＋5,400)÷12＝3,450
    expect((i.name, i.totalAmount, i.installmentCount, i.monthlyAmount), ('PC', 36000, 12, 3450));
    expect(i.cardName, isNotEmpty);
    expect(find.text('月¥3,450'), findsOneWidget);
  });

  testWidgets('定期支払いを追加: 支払日が 1〜31 でなければ理由を出す', (t) async {
    final app = await pumpWith(t, '定期');
    await t.tap(find.byType(FloatingActionButton));
    await t.pumpAndSettle();
    await t.enterText(find.widgetWithText(TextField, 'サービス名'), '動画');
    await t.enterText(find.widgetWithText(TextField, '金額(円)'), '990');
    await t.enterText(find.widgetWithText(TextField, '支払日(日)'), '40');
    await save(t);
    expect(find.text('支払日は1〜31の日にちを入力してください'), findsOneWidget);
    expect(app.subscriptions, isEmpty);

    await t.enterText(find.widgetWithText(TextField, '支払日(日)'), '10');
    await save(t);
    final s = app.subscriptions.single;
    expect((s.title, s.amount, s.payDay, s.method, s.startMonth), ('動画', 990, 10, '', DateTime(2026, 12)));
    expect(find.text('毎月10日 ・ 口座振替 ・ 2026年12月から'), findsOneWidget);
  });

  testWidgets('ATM引き出しを追加: 金額が空なら保存しない。入れれば口座から引いて財布に足す', (t) async {
    final app = await pumpWith(t, 'ATM', (a) => a.currentBalance = 50000);
    await t.tap(find.byType(FloatingActionButton));
    await t.pumpAndSettle();
    await save(t);
    expect(find.text('金額を入力してください'), findsOneWidget);
    expect(app.withdrawals, isEmpty);

    final wallet = app.walletCash;
    await t.enterText(find.widgetWithText(TextField, '金額(円)'), '20000');
    await save(t);
    expect((app.currentBalance, app.walletCash - wallet), (30000, 20000));
    expect(find.text('¥20,000'), findsOneWidget);
  });

  testWidgets('ローンの編集: 開いている間にほかで消されたら、保存しても作り直さずに知らせる', (t) async {
    final app = await pumpWith(
        t,
        'ローン',
        (a) => a.loans.add(Loan(id: 'l', name: '奨学金', principal: 1200000, totalCount: 240,
            startMonth: DateTime(2027, 4))));
    await t.tap(find.text('奨学金'));
    await t.pumpAndSettle();
    expect(find.text('ローンを編集'), findsOneWidget);
    expect(find.widgetWithText(TextField, '1200000'), findsOneWidget, reason: '入力欄はローンの値から');

    app.removeLoan('l');
    await t.pumpAndSettle();
    await save(t);
    expect(find.text('このローンは削除されています'), findsOneWidget);
    expect(app.loans, isEmpty);
  });
}
