// ローンの追加画面に出す額と、保存後に予想で使う額が一致するテスト（コード点検 2026-10-22 の指摘）。
// ⚠️ 以前は画面が同じ計算を自前で持っていて、端数の丸め方が違った。
//   元金100円・年利3%・3回・初回2円で、画面は「49円×2」、保存後は「50円×2」だった。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'support/household_harness.dart';
import 'package:my_counter_app/money_format.dart';
import 'package:my_counter_app/ui/features/payments/widgets/payment_screen.dart';
import 'support/test_app.dart' show hostApp, testClock;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<HouseholdHarness> openDialog(WidgetTester t) async {
    t.view.physicalSize = const Size(430, 1400);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final app = HouseholdHarness(clock: testClock);
    await app.ready;
    await t.pumpWidget(hostApp(app, const MaterialApp(home: PaymentScreen()),
    ));
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(Tab, 'ローン'));
    await t.pumpAndSettle();
    await t.tap(find.byType(FloatingActionButton));
    await t.pumpAndSettle();
    return app;
  }

  Future<void> fill(WidgetTester t, String label, String v) async {
    await t.enterText(find.widgetWithText(TextField, label), v);
    await t.pump();
  }

  testWidgets('初回だけ違う契約：画面の額と保存後の額が同じ', (t) async {
    final app = await openDialog(t);
    await fill(t, '名前', 'テストローン');
    await fill(t, '借入総額(円)', '100');
    await fill(t, '返済回数（月）', '3');
    await fill(t, '年利(%)', '3');
    await fill(t, '初回だけ違う金額（任意）', '2');

    final l = Loan(
        id: '', name: '', principal: 100, totalCount: 3,
        startMonth: DateTime(2026, 1), interestRate: 3, firstPaymentAmount: 2);
    expect(find.text('初回 ¥2 ＋ 2回目以降 ¥${yenNum(l.monthlyAmount)} × 2回'), findsOneWidget);
    expect(find.text('支払総額 ¥${yenNum(l.totalRepayment)}'), findsOneWidget);

    await t.tap(find.widgetWithText(ElevatedButton, '保存'));
    await t.pumpAndSettle();
    final saved = app.loans.single;
    expect(saved.monthlyAmount, l.monthlyAmount);
    expect(saved.totalRepayment, l.totalRepayment);
  });

  testWidgets('ふつうの契約・月額指定でも一致する', (t) async {
    final app = await openDialog(t);
    await fill(t, '名前', 'テストローン');
    await fill(t, '借入総額(円)', '1000000');
    await fill(t, '返済回数（月）', '36');
    await fill(t, '年利(%)', '2.9');
    final l = Loan(
        id: '', name: '', principal: 1000000, totalCount: 36,
        startMonth: DateTime(2026, 1), interestRate: 2.9);
    expect(find.text('毎月 ¥${yenNum(l.monthlyAmount)} × 36回'), findsOneWidget);
    expect(find.text('支払総額 ¥${yenNum(l.totalRepayment)}'), findsOneWidget);

    await fill(t, '2回目以降の返済額を指定（任意）', '30000');
    expect(find.text('毎月 ¥30,000 × 36回'), findsOneWidget);
    expect(find.text('支払総額 ¥1,080,000'), findsOneWidget);
    await t.tap(find.widgetWithText(ElevatedButton, '保存'));
    await t.pumpAndSettle();
    expect(app.loans.single.totalRepayment, 1080000);
  });

  // 💡 Phase 4-7: 画面はローンを直接書き換えない。頭金は足す取引に入れ（保存 1 回）、変更は取引の中で当てる
  testWidgets('頭金つきで足すと、頭金も同じ 1 回の保存に入る', (t) async {
    final app = await openDialog(t);
    final r = app.revision;
    await fill(t, '名前', 'テストローン');
    await fill(t, '借入総額(円)', '120000');
    await fill(t, '返済回数（月）', '12');
    await fill(t, '頭金(円)', '30000');
    await t.ensureVisible(find.text('支払日'));
    await t.tap(find.text('支払日'));
    await t.pumpAndSettle();
    await t.tap(find.text('OK')); // 日付の選択は初期値（今日）のまま
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(ElevatedButton, '保存'));
    await t.pumpAndSettle();
    final saved = app.loans.single;
    expect((saved.name, saved.downPayment, saved.downPaymentMethod), ('テストローン', 30000, ''));
    final today = testClock();
    expect(saved.downPaymentDate, DateTime(today.year, today.month, today.day));
    expect(app.revision, r + 1, reason: '以前は足したあとに書き換えて 2 回保存していた');
  });

  testWidgets('変える: 書き換えは取引の中で当たる（保存 1 回・同じローン）', (t) async {
    final app = await openDialog(t);
    await fill(t, '名前', 'テストローン');
    await fill(t, '借入総額(円)', '120000');
    await fill(t, '返済回数（月）', '12');
    await t.tap(find.widgetWithText(ElevatedButton, '保存'));
    await t.pumpAndSettle();
    final loan = app.loans.single;
    final r = app.revision;

    await t.tap(find.text('テストローン'));
    await t.pumpAndSettle();
    expect(find.text('ローンを編集'), findsOneWidget);
    await fill(t, '名前', '  名前を変えた ');
    await fill(t, '返済日（毎月）', '10');
    await t.tap(find.widgetWithText(ElevatedButton, '保存'));
    await t.pumpAndSettle();
    // 💡 モデルは不変（GPT 第 2 回レビュー A2）。以前は「同じ物が書き換わった」ことを見ていたが、今は
    //   同じ ID の行が差し替わり、前に受け取った物は変わらないことを見る
    expect((app.loans.single.id, app.loans.single.name, app.loans.single.payDay), (loan.id, '名前を変えた', 10));
    expect(loan.name, 'テストローン');
    expect(app.revision, r + 1);
  });
}
