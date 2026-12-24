// 💡 Phase 5-3b で ViewModel に移した画面（内訳・入出金の履歴・Gmail）が、ViewModel の状態を出し、操作が保存まで届くこと。
//   画面は hostApp（main.dart と同じ包み方）で作る。今日＝2026-12-18
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/ui/components.dart';
import 'package:my_counter_app/app/providers.dart' show gmailLinkProvider;
import '../../support/household_harness.dart';
import 'package:my_counter_app/domain/gmail/mail_models.dart' show MailKind;
import 'package:my_counter_app/ui/features/balance_history/widgets/balance_history_screen.dart';
import 'package:my_counter_app/ui/features/breakdown/view_models/breakdown_view_model.dart';
import 'package:my_counter_app/ui/features/breakdown/widgets/breakdown_screen.dart';
import 'package:my_counter_app/ui/features/gmail/widgets/gmail_screen.dart';

import '../../support/fake_gmail_link.dart';
import '../../support/test_app.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final cafe = Workplace(id: 'w1', name: 'カフェ', colorValue: 0xFF42A5F5);

  Future<HouseholdHarness> data() async {
    final app = await fixedApp(kTestNow);
    app.shiftRepository.addWorkplace(cafe);
    addShift(app, shiftAt(cafe, DateTime(2026, 12, 3, 10), DateTime(2026, 12, 3, 15)));
    app.cardPaymentDays['A'] = 26;
    app.payments.add(usage('A', 6000, DateTime(2026, 12, 3, 12), id: 'p1', note: 'お店'));
    app.installments.add(Installment(
      id: 'i1',
      name: 'PC',
      cardName: 'A',
      totalAmount: 12000,
      installmentCount: 3,
      remainingMonths: 3,
      monthlyAmount: 4000,
      startDate: DateTime(2026, 12, 1),
    ));
    app.store.debugBumpRevision();
    return app;
  }

  Future<void> pump(WidgetTester t, HouseholdHarness app, Widget screen) async {
    t.view.physicalSize = const Size(390, 1400);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await t.pumpWidget(hostApp(app, MaterialApp(home: screen)));
    await t.pumpAndSettle();
  }

  testWidgets('内訳（収入）: 勤務時間・見込みを出し、実給料を入れると合計が変わる', (t) async {
    final app = await data();
    await pump(t, app, const BreakdownScreen(kind: BreakdownKind.income));
    expect(find.text('月ごとの収入'), findsOneWidget);
    expect(find.text('2026年12月'), findsOneWidget);
    expect(find.text('勤務 5.0h'), findsOneWidget); // 凡例の補足（5h）
    expect(find.text('実給料 未入力'), findsOneWidget);
    expect(find.text('未入力'), findsOneWidget); // 実給料（合計）

    await t.tap(find.text('実給料 未入力'));
    await t.pumpAndSettle();
    expect(find.text('カフェ の実給料（12月）'), findsOneWidget);
    await t.enterText(find.byType(TextField), '4800');
    await t.tap(find.text('保存'));
    await t.pumpAndSettle();
    expect(find.text('実 ¥4,800'), findsOneWidget);
    expect(find.text('¥4,800'), findsOneWidget); // 実給料（合計）
    expect(app.actualSalaryOfWorkplace(DateTime(2026, 12), 'w1'), 4800);
  });

  testWidgets('内訳（支出）: カードの明細を開くと、うち分割払いの額と割合を出す', (t) async {
    final app = await data();
    await pump(t, app, const BreakdownScreen(kind: BreakdownKind.expense));
    expect(find.text('月ごとの支出'), findsOneWidget);
    // A: 6,000＋分割 4,000＝10,000
    expect(find.text('¥10,000'), findsWidgets);
    await t.tap(find.text('A'));
    await t.pumpAndSettle();
    expect(find.text('A（12月）'), findsOneWidget);
    // 4,000 / 10,000＝40%
    expect(find.text('うち分割払い（40%）'), findsOneWidget);
    expect(find.text('¥4,000'), findsWidgets);
  });

  testWidgets('内訳: 月を動かすと、その月の表示になる（データの無い月は案内）', (t) async {
    final app = await data();
    await pump(t, app, const BreakdownScreen(kind: BreakdownKind.expense));
    await t.tap(find.byIcon(Icons.chevron_left));
    await t.pumpAndSettle();
    expect(find.text('2026年11月'), findsOneWidget);
    expect(find.text('この月のデータはありません'), findsOneWidget);
  });

  group('入出金の履歴', () {
    Future<HouseholdHarness> ledger() async {
      final app = await fixedApp(kTestNow);
      app.updateBalance(100000);
      app.balanceRepository.addDeposit(30000, label: 'お祝い');
      app.balanceRepository.addPastBalanceEntry(
          kind: BalanceEntryKind.draw, label: 'カードB', amount: 8000, at: DateTime(2026, 12, 1));
      return app;
    }

    Finder undoOf(String label) => find.descendant(
        of: find.ancestor(of: find.text(label), matching: find.byType(ItemCard)), matching: find.byTooltip('取り消す'));

    testWidgets('記録だけの行は「記録のみ」と出し、取り消しても残高は変わらない', (t) async {
      final app = await ledger();
      await pump(t, app, const BalanceHistoryScreen());
      expect(find.text('12/18 10:00  →  残高 ¥130,000'), findsOneWidget);
      expect(find.text('12/1 00:00  ・  記録のみ（残高は動かしていません）'), findsOneWidget);
      await t.tap(undoOf('カードB'));
      await t.pumpAndSettle();
      expect(find.text('記録だけを消します。残高は変わりません。'), findsOneWidget);
      await t.tap(find.widgetWithText(FilledButton, '取り消す'));
      await t.pumpAndSettle();
      expect(find.text('カードB'), findsNothing);
      expect(app.currentBalance, 130000);
    });

    testWidgets('反映した行の取り消しは、戻ったあとの残高を案内して戻す', (t) async {
      final app = await ledger();
      await pump(t, app, const BalanceHistoryScreen());
      await t.tap(undoOf('お祝い'));
      await t.pumpAndSettle();
      expect(find.text('残高が ¥100,000 に戻ります。'), findsOneWidget);
      await t.tap(find.widgetWithText(FilledButton, '取り消す'));
      await t.pumpAndSettle();
      expect(app.currentBalance, 100000);
      expect(find.text('取り消しました'), findsOneWidget);
    });

    testWidgets('記録を追加: 足りなければ理由を出して閉じない。入れれば一覧に出る', (t) async {
      final app = await ledger();
      await pump(t, app, const BalanceHistoryScreen());
      await t.tap(find.text('記録を追加'));
      await t.pumpAndSettle();
      await t.tap(find.text('記録する'));
      await t.pump();
      expect(find.text('内容と金額を入力してください'), findsOneWidget);
      await t.enterText(find.widgetWithText(TextField, '内容（カード名・バイト名など）'), '家賃');
      await t.enterText(find.widgetWithText(TextField, '金額'), '52,000');
      await t.tap(find.text('記録する'));
      await t.pumpAndSettle();
      expect(find.text('家賃'), findsOneWidget);
      expect(find.text('−¥52,000'), findsOneWidget);
      expect(app.currentBalance, 130000);
    });

    testWidgets('絞り込み: 入金だけにすると引き落としの行が消える', (t) async {
      final app = await ledger();
      await pump(t, app, const BalanceHistoryScreen());
      await t.tap(find.widgetWithText(ChoiceChip, '入金'));
      await t.pumpAndSettle();
      expect(find.text('お祝い'), findsOneWidget);
      expect(find.text('カードB'), findsNothing);
      expect(find.text('−¥8,000'), findsOneWidget); // 合計は全部の行のまま
    });
  });

  group('Gmail連携', () {
    Future<FakeGmailLink> pumpGmail(WidgetTester t, {bool usable = false}) async {
      final app = await fixedApp(kTestNow);
      final link = FakeGmailLink()
        ..usable = usable
        ..email = usable ? 'someone@example.com' : null;
      t.view.physicalSize = const Size(390, 900);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      await t.pumpWidget(hostApp(app, const MaterialApp(home: GmailScreen()),
          overrides: [gmailLinkProvider.overrideWithValue(link)]));
      await t.pumpAndSettle();
      return link;
    }

    testWidgets('未連携ならログインのボタン。ログインすると取得のボタンになる', (t) async {
      final link = await pumpGmail(t);
      expect(find.text('未連携'), findsOneWidget);
      await t.tap(find.text('Googleでログイン'));
      await t.pumpAndSettle();
      expect(find.text('連携中'), findsOneWidget);
      expect(find.text('someone@example.com'), findsOneWidget);
      expect(find.text('カード利用メールを取得'), findsOneWidget);
      expect(link.calls, ['restore', 'connect']);
    });

    testWidgets('取得すると種別（文字）付きで一覧に出し、一言を知らせる', (t) async {
      final link = await pumpGmail(t, usable: true);
      link.fetchResult = (
        ok: true,
        needsPermission: false,
        message: '',
        shortMessage: 'メールを確認しました',
        items: [mail('A', 3000, MailKind.usage), mail('B', 12000, MailKind.bank)],
      );
      await t.tap(find.text('カード利用メールを取得'));
      await t.pumpAndSettle();
      expect(find.text('メールを確認しました'), findsOneWidget);
      expect(find.text('¥3,000'), findsOneWidget);
      expect(find.text('¥12,000'), findsOneWidget);
      expect(find.text('利用'), findsOneWidget);
      expect(find.text('銀行確定'), findsOneWidget);
    });

    testWidgets('失敗は赤の文言で出す。解除すると未連携に戻り、一覧も消える', (t) async {
      final link = await pumpGmail(t, usable: true);
      link.fetchResult = (
        ok: false,
        needsPermission: false,
        message: '一部のメールを取得できませんでした',
        shortMessage: '',
        items: [mail('A', 3000, MailKind.usage)],
      );
      await t.tap(find.text('カード利用メールを取得'));
      await t.pumpAndSettle();
      expect(find.text('一部のメールを取得できませんでした'), findsOneWidget);
      await t.tap(find.text('解除'));
      await t.pumpAndSettle();
      expect(find.text('未連携'), findsOneWidget);
      expect(find.text('A  ¥3,000'), findsNothing);
      expect(find.text('Googleでログイン'), findsOneWidget);
    });
  });
}
