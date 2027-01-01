// 💡 「確定との差額」の画面と操作（引き落としのシート・ホームの確認待ち）。家計は support/difference_household.dart
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:my_counter_app/ui/features/balance/view_models/balance_actions_view_model.dart';
import 'package:my_counter_app/ui/features/balance/widgets/balance_dialogs.dart' show showDrawSheet;
import 'package:my_counter_app/ui/features/home/view_models/home_notices_view_model.dart';
import 'package:my_counter_app/ui/features/home/view_models/home_view_model.dart' show moneyActionsProvider;
import 'package:my_counter_app/ui/features/home/widgets/home_cards.dart';

import '../../support/difference_household.dart';
import '../../support/household_harness.dart';
import '../../support/test_app.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => initializeDateFormatting('ja_JP', null));

  Future<(HouseholdHarness, ProviderContainer)> open({String cards = 'ABCDE'}) async {
    final a = await differenceHousehold(cards: cards), c = containerFor(a);
    addTearDown(c.dispose);
    return (a, c);
  }

  group('状態', () {
    test('シート: 差額は別に並べ、式を出す。500 円未満は、引くものと戻すものを分けてまとめる', () async {
      final (a, c) = await open();
      final s = c.read(drawSheetProvider);
      expect((s.balance, a.thisMonthBalance), (170000, 163820));
      expect([for (final l in s.lines) l.draw.label], ['カードF（予定）']);
      expect({for (final d in s.largeDifferences) (d.draw?.label ?? d.overpaid!.label, d.amount, d.formula)}, {
        ('カードA（確定との差額）', 4000, '確定 ¥14,000 − 引いた ¥10,000'),
        ('カードB（多く引いた分）', 2000, '引いた ¥12,000 − 確定 ¥10,000'),
        ('カードE（確定との差額）', 1200, '確定 ¥9,200 − 処理済み ¥8,000'),
      });
      expect([for (final small in s.smallDifferences) [for (final d in small) d.amount]], [
        [120, 60],
      ]);
      // まとめて引く: F 2,000・A 4,000・C 120・D 60。E（分からない）は入れない
      expect((s.notIncluded.length, s.notIncludedTotal), (4, 6180));
      expect(s.skippable, hasLength(4));
      final e = s.differences.singleWhere((d) => d.amount == 1200);
      expect(e.reflectionText, kUnsureDifferenceText);
      expect(c.read(moneyActionsProvider).pendingDraws, 6, reason: '確認待ち 5 件と、多く引いた 1 件');
    });

    test('少し多く引いた分も、まとめる。引くものとは差し引きしない', () async {
      final (a, c) = await open(cards: 'CD');
      a.reconcilePayments([confirmationOf('C'), confirmationOf('D', amount: 4700)], since: DateTime(2026, 9));
      final s = c.read(drawSheetProvider);
      expect([for (final small in s.smallDifferences) [for (final d in small) (d.draw != null, d.amount)]], [
        [(true, 120)],
        [(false, 300)],
      ]);
      expect([for (final n in c.read(homeNoticesProvider).rows) (n.title, n.isOutgoing, n.amount)], [
        ('カードF（予定）', true, 2000),
        ('カードC（確定との差額）', true, 120),
        ('カードD（多く引いた分）', false, 300),
      ]);
    });

    test('ホームの確認待ち: 小さい差額は 1 行。見込みに入れていないものは、並びで隠していても知らせる', () async {
      final (_, c) = await open();
      final rows = c.read(homeNoticesProvider).rows;
      expect([for (final n in rows) (n.title, n.amount, n.isOutgoing, n.kind.changesForecast)], [
        ('カードF（予定）', 2000, true, false),
        ('カードA（確定との差額）', 4000, true, false),
        ('カードE（確定との差額）', 1200, true, true),
        ('確定との差額（2件）', 180, true, false),
        ('カードB（多く引いた分）', 2000, false, true),
      ]);
      expect(rows[1].detail, '1/12 の引き落とし・確定 ¥14,000 − 引いた ¥10,000。まだ残高に入っていない見込みです');
      expect(rows[2].detail, '1/12 の引き落とし・確定 ¥9,200 − 処理済み ¥8,000。残高に入っているか確かめてください');
      expect(rows[3].detail, '¥500 未満のものをまとめています');
      expect(rows[4].detail, '1/12 の引き落とし・引いた ¥12,000 − 確定 ¥10,000。残高に戻すか確かめてください');
    });
  });

  // ───── 二重押し・古い画面 ─────
  final ops = <String, ({bool Function() Function(BalanceActions x) open, String card, int balance})>{
    '差額を引く': (
      open: (x) {
        final d = x.pendingDraws().singleWhere((d) => d.label == 'カードA（確定との差額）'), r = x.reflectionOf(d);
        return () => x.applyDraw(d, d.amount, reflection: r);
      },
      card: 'A',
      balance: 166000,
    ),
    '差額は残高に入っている': (
      open: (x) {
        final d = x.pendingDraws().singleWhere((d) => d.label == 'カードA（確定との差額）');
        return () => x.skipDraw(d);
      },
      card: 'A',
      balance: 170000,
    ),
    '多く引いた分を戻す': (open: (x) => _overpaid(x, (d) => x.returnOverpaid(d)), card: 'B', balance: 172000),
    '多く引いた分はそのまま': (open: (x) => _overpaid(x, (d) => x.keepOverpaid(d)), card: 'B', balance: 170000),
  };
  final changes = <String, void Function(HouseholdHarness a, String card)>{
    '確定の額が訂正された': (a, card) => a.reconcilePayments([
          for (final name in ['A', 'B', 'C', 'D', 'E']) confirmationOf(name, amount: name == card ? 11000 : null),
        ], since: DateTime(2026, 9)),
    '見込みの方を取り消した': (a, card) =>
        a.undoBalanceEntry(a.balanceHistory.singleWhere((e) => e.label == 'カード$card（予定）').id),
    '確定のメールがなくなった': (a, card) => a.reconcilePayments([
          for (final name in ['A', 'B', 'C', 'D', 'E']) if (name != card) confirmationOf(name),
        ], since: DateTime(2026, 9)),
    'もう処理した': (a, card) {
      final over = a.session.calc.pending.overpaidDraws.where((d) => d.label.startsWith('カード$card'));
      over.isEmpty
          ? a.balanceRepository.skipDraw(a.pendingDraws.singleWhere((d) => d.label.startsWith('カード$card')))
          : a.balanceRepository.keepOverpaid(over.single);
    },
  };
  for (final MapEntry(key: name, value: op) in ops.entries) {
    test('$name: 1 回だけ。開いている間に内容が変わったら、何もしない', () async {
      final (a, c) = await open();
      final press = op.open(c.read(balanceActionsProvider));
      expect([press(), press()], [true, false]);
      expect(a.currentBalance, op.balance);
      for (final MapEntry(key: what, value: change) in changes.entries) {
        final (a, c) = await open();
        final press = op.open(c.read(balanceActionsProvider));
        change(a, op.card);
        final revision = a.store.revision;
        expect(press(), isFalse, reason: what);
        expect(a.store.revision, revision, reason: '$what: 保存もしない');
      }
    });
  }

  test('残高を入力し直したら、開いたままの画面の「引く」は断る。まとめて引く・まとめて確認からも外す', () async {
    final (a, c) = await open();
    final actions = c.read(balanceActionsProvider), press = ops['差額を引く']!.open(actions), seen = c.read(drawSheetProvider);
    a.updateBalance(150000); // 1/15 に入力（引き落とし日より後）
    expect(press(), isFalse);
    expect(actions.applyNotIncluded(seen.notIncluded), contains('4件のうち0件'));
    final s = c.read(drawSheetProvider);
    expect(s.notIncluded, isEmpty);
    expect([for (final d in s.skippable) d.label], ['カードF（予定）']);
    expect(actions.skipAll(actions.pendingDraws()), contains('5件のうち1件'), reason: '残高に入っているか分からない差額は、まとめて済みにしない');
    expect(a.currentBalance, 150000);
    expect(c.read(drawSheetProvider).differences, hasLength(5), reason: '多く引いた分も含めて、1 件ずつ決めてもらう');
  });

  // ───── 画面 ─────
  Future<HouseholdHarness> pump(WidgetTester t, Widget child) async {
    t.view.physicalSize = const Size(390, 2400);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    late HouseholdHarness a;
    await t.runAsync(() async => a = await differenceHousehold());
    await t.pumpWidget(hostApp(a, MaterialApp(home: Scaffold(body: child))));
    await t.pumpAndSettle();
    return a;
  }

  Future<void> press(WidgetTester t, Finder f) async {
    await t.ensureVisible(f);
    await t.tap(f);
    await t.pumpAndSettle();
  }

  Finder inCard(String title, String button) => find.descendant(
      of: find.ancestor(of: find.text(title), matching: find.byWidgetPredicate((w) => '${w.runtimeType}' == '_RowWithActions')),
      matching: find.text(button));

  testWidgets('シート: まとめた行を開く・多く引いた分を戻す・差額を引く・まとめて引く', (t) async {
    final a = await pump(t, Builder(builder: (c) => TextButton(onPressed: () => showDrawSheet(c), child: const Text('開く'))));
    await press(t, find.text('開く'));
    expect(find.text('1/12  カードC（確定との差額）'), findsNothing);
    await press(t, find.text('小さな差額　2件・合計 ¥180'));
    expect(find.text('1/12  カードC（確定との差額）'), findsOneWidget);

    await press(t, inCard('1/12  カードB（多く引いた分）', '残高に戻す…'));
    expect(find.text('戻した後の残高'), findsOneWidget);
    expect(find.text('¥172,000'), findsOneWidget);
    await press(t, find.text('やめる'));
    expect(a.currentBalance, 170000);
    await press(t, inCard('1/12  カードB（多く引いた分）', '残高に戻す…'));
    await press(t, find.text('戻す'));
    expect(a.currentBalance, 172000);
    expect(find.text('1/12  カードB（多く引いた分）'), findsNothing);

    await press(t, inCard('1/12  カードA（確定との差額）', '残高から引く…'));
    await press(t, find.text('引く').last);
    expect(a.currentBalance, 168000);

    await press(t, find.textContaining('まだ入っていない見込みの3件を引く（−¥2,180）'));
    await press(t, find.text('引く').last);
    expect(a.currentBalance, 165820); // 200,000 − 10,000 − 4,000 − 10,000 − 3,120 − 5,060 − 2,000。E（9,200）は残高に入れていない
    expect(find.text('1/12  カードE（確定との差額）'), findsOneWidget, reason: '分からないものは残る');
    await press(t, inCard('1/12  カードE（確定との差額）', '残高はそのまま'));
    expect(find.text('確認待ちの引き落としはありません'), findsOneWidget);
    expect((a.currentBalance, a.thisMonthBalance), (165820, 165820));
  });

  testWidgets('シート: 小さな差額だけを、まとめて引く・まとめてそのままにする', (t) async {
    for (final (button, balance) in [('2件を引く…', 169820), ('2件ともそのまま', 170000)]) { // 170,000 − 120 − 60
      final a = await pump(t, Builder(builder: (c) => TextButton(onPressed: () => showDrawSheet(c), child: const Text('開く'))));
      await press(t, find.text('開く'));
      await press(t, find.text(button));
      if (button.endsWith('…')) await press(t, find.text('引く').last);
      expect(a.currentBalance, balance);
      expect(find.textContaining('小さな差額'), findsNothing);
      expect(a.pendingDraws, hasLength(3), reason: 'A・E・F は残る');
      await t.pumpWidget(const SizedBox());
    }
  });

  testWidgets('ホーム: まとめた行・多く引いた分は一覧を開き、1 件の差額は確認のダイアログを開く（式を出す）', (t) async {
    await pump(t, Builder(builder: (c) => TextButton(onPressed: () => showAllNotices(c), child: const Text('開く'))));
    await press(t, find.text('開く'));
    await press(t, find.text('カードA（確定との差額）'));
    expect(find.text('引き落としの確認'), findsOneWidget);
    expect(find.text('確定 ¥14,000 − 引いた ¥10,000'), findsOneWidget);
    await press(t, find.text('あとで'));
    await press(t, find.text('カードB（多く引いた分）'));
    expect(find.text('口座から引き落とし'), findsOneWidget);
  });
}

bool Function() _overpaid(BalanceActions x, bool Function(OverpaidDraw d) press) {
  final d = x.overpaidDraws().single;
  return () => press(d);
}
