// 💡 「元に戻す」の帯（lib/widgets/undo_bar.dart。Phase 7d）。main.dart と同じく MaterialApp.builder の中に置く。
//   ⚠️ SnackBar だと、下から出るシートの後ろに隠れて押せない。シートの上から押せることをここで確かめる
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/app/providers.dart';
import 'package:my_counter_app/app/undo.dart';
import 'package:my_counter_app/widgets/undo_bar.dart';

import '../support/household_harness.dart';
import '../support/test_app.dart';

void main() {
  const bar = Key('undo-bar');
  late HouseholdHarness app;
  late ProviderContainer c;

  Future<void> open(WidgetTester t, {Size size = const Size(390, 800), bool accessible = false, double textScale = 1}) async {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    app = (await t.runAsync(() async {
      final a = await fixedApp(kTestNow);
      a.balanceRepository.updateBalance(1000);
      await a.store.drain();
      return a;
    }))!;
    await t.pumpWidget(hostApp(
      app,
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(accessibleNavigation: accessible, textScaler: TextScaler.linear(textScale)),
          child: UndoBar(child: child!),
        ),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showModalBottomSheet<void>(
                  context: context, builder: (_) => const SizedBox(height: 500, child: Text('シート'))),
              child: const Text('開く'),
            ),
          ),
        ),
      ),
    ));
    c = ProviderScope.containerOf(t.element(find.text('開く')));
  }

  Future<void> setBalance(WidgetTester t, int v) async {
    c.read(undoProvider.notifier).offer('残高を $v にしました', () => c.read(balanceRepositoryProvider).updateBalance(v));
    await t.pump();
  }

  testWidgets('下から出るシートの上に出て、押すと戻る。結果は少しすると消える', (t) async {
    await open(t);
    await t.tap(find.text('開く'));
    await t.pumpAndSettle();
    expect(find.byKey(bar), findsNothing);
    await setBalance(t, 700);
    expect(find.text('残高を 700 にしました'), findsOneWidget);
    await t.tap(find.text('元に戻す')); // シートに隠れていれば、ここで押せない（warnIfMissed の例外）
    await t.pump();
    expect(app.currentBalance, 1000);
    expect(find.text('元に戻しました'), findsOneWidget);
    expect(find.text('元に戻す'), findsNothing);
    expect(find.text('シート'), findsOneWidget, reason: '開いている画面は閉じない');
    await t.pump(const Duration(seconds: 5));
    expect(find.byKey(bar), findsNothing);
    await t.runAsync(app.store.drain);
  });

  testWidgets('8 秒で消える。次の操作をすると、そこから数え直す', (t) async {
    await open(t);
    await setBalance(t, 700);
    await t.pump(const Duration(seconds: 6));
    await setBalance(t, 600);
    await t.pump(const Duration(seconds: 6));
    expect(find.text('残高を 600 にしました'), findsOneWidget);
    await t.pump(const Duration(seconds: 3));
    expect(find.byKey(bar), findsNothing);
    expect(app.currentBalance, 600, reason: '消えても、操作はそのまま');
    await t.runAsync(app.store.drain);
  });

  testWidgets('そのあとで変わっていれば、戻さずに理由を出す。閉じるで消える', (t) async {
    await open(t);
    await setBalance(t, 700);
    app.balanceRepository.addDeposit(50);
    await t.tap(find.text('元に戻す'));
    await t.pump();
    expect(app.currentBalance, 750);
    expect(find.text(UndoNotifier.changedSince), findsOneWidget);
    await t.tap(find.byIcon(Icons.close));
    await t.pump();
    expect(find.byKey(bar), findsNothing);
    await t.runAsync(app.store.drain);
  });

  testWidgets('結果が出ている間に次の操作をしたら、次の案内に替わる', (t) async {
    await open(t);
    await setBalance(t, 700);
    await t.tap(find.text('元に戻す'));
    await t.pump();
    await setBalance(t, 500);
    expect(find.text('元に戻しました'), findsNothing);
    expect(find.text('残高を 500 にしました'), findsOneWidget);
    await t.pump(const Duration(seconds: 9));
    expect(find.byKey(bar), findsNothing, reason: '次の案内が消えたあとに、前の結果をまた出さない');
    await setBalance(t, 400);
    await t.tap(find.text('元に戻す'));
    await t.pump();
    expect(app.currentBalance, 500);
    await t.pump(const Duration(seconds: 5));
    expect(find.byKey(bar), findsNothing);
    await t.runAsync(app.store.drain);
  });

  testWidgets('読み上げを使っているときは時間で消さない。狭い画面・大きい文字でもはみ出さず、押せる大きさがある', (t) async {
    await open(t, size: const Size(320, 568), accessible: true, textScale: 2);
    c.read(undoProvider.notifier).offer('「とても長い名前の勤務先・本店」の給料 ¥123,456 を残高に足しました',
        () => c.read(balanceRepositoryProvider).updateBalance(1));
    await t.pump();
    await t.pump(const Duration(minutes: 2));
    expect(find.byKey(bar), findsOneWidget);
    expect(t.takeException(), isNull);
    expect(t.getSize(find.widgetWithText(TextButton, '元に戻す')).height, greaterThanOrEqualTo(44));
    expect(t.getSize(find.byType(IconButton)).width, greaterThanOrEqualTo(44));
    expect(t.getRect(find.byKey(bar)).left, greaterThanOrEqualTo(0));
    expect(t.getRect(find.byKey(bar)).right, lessThanOrEqualTo(320));
    await t.tap(find.byIcon(Icons.close));
    await t.pump();
    expect(find.byKey(bar), findsNothing);
    await t.runAsync(app.store.drain);
  });
}
