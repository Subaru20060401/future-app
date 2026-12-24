// 2 回目の独立レビュー（2026-12-24）で見つかった、画面が落ちる・消えるもの（計算の方は review_second_test.dart）
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/ui/features/payments/widgets/installment_plan_preview.dart';
import 'package:my_counter_app/ui/features/payments/widgets/payment_screen.dart';
import 'package:my_counter_app/ui/features/settings/view_models/settings_view_model.dart';
import 'package:my_counter_app/ui/features/shifts/widgets/shift_sheets.dart';
import 'package:my_counter_app/widgets/main_navigation.dart';

import 'support/household_harness.dart';
import 'support/test_app.dart';

final _now = DateTime(2026, 12, 18, 10);

/// 本文の取得が、こちらが決めるまで終わらない
class _SlowMail extends SettingsActions {
  _SlowMail(super.ref, this.body);
  final Future<String> body;

  @override
  Future<String> mailRawBody(String query) => body;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  void size(WidgetTester t, {double height = 1600}) {
    t.view.physicalSize = Size(430, height);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
  }

  testWidgets('分割の追加: 回数に「1,2」のように区切りを入れても、見込みの表示で落ちない', (t) async {
    size(t);
    final app = await fixedApp(_now);
    app.cardPaymentDays['A'] = 26;
    await t.pumpWidget(hostApp(app, const MaterialApp(home: PaymentScreen())));
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(Tab, '分割'));
    await t.pumpAndSettle();
    await t.tap(find.byType(FloatingActionButton));
    await t.pumpAndSettle();
    await t.enterText(find.widgetWithText(TextField, '総額'), '30000');
    if (find.byType(InstallmentPlanPreview).evaluate().isEmpty) {
      await t.tap(find.byType(DropdownButtonFormField<String>).last);
      await t.pumpAndSettle();
      await t.tap(find.text('A').last);
      await t.pumpAndSettle();
    }
    await t.enterText(find.widgetWithText(TextField, '回数'), '1,2');
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    expect(t.widget<InstallmentPlanPreview>(find.byType(InstallmentPlanPreview)).count, 12);
  });

  Future<Completer<String>> openMail(WidgetTester t) async {
    size(t, height: 4000); // 設定の画面が、下のタブの帯に隠れず全部入る高さ
    final app = await fixedApp(_now);
    final body = Completer<String>();
    await t.pumpWidget(hostApp(app, const MaterialApp(home: MainNavigationScreen()),
        overrides: [settingsActionsProvider.overrideWith((ref) => _SlowMail(ref, body.future))]));
    await t.pump(const Duration(seconds: 1));
    await t.tap(find.text('設定').last);
    await t.pump(const Duration(seconds: 1));
    await t.tap(find.text('メールの取り込み直し'));
    await t.pump(); // 開く動きの始まり
    await t.pump(const Duration(seconds: 1));
    await t.tap(find.text('楽天メールの中身を確認'));
    await t.pump(const Duration(milliseconds: 500));
    expect(find.descendant(of: find.byType(AlertDialog), matching: find.byType(CircularProgressIndicator)), findsOneWidget);
    return body;
  }

  testWidgets('診断の読み込み中に外側を押して閉じても、あとからアプリの画面を閉じない', (t) async {
    final body = await openMail(t);
    await t.tapAt(const Offset(5, 5));
    await t.pump(const Duration(seconds: 1));
    expect(find.byType(AlertDialog), findsNothing);
    body.complete('本文');
    await t.pump(const Duration(seconds: 1));
    await t.pump(const Duration(seconds: 1));
    expect(find.byType(MainNavigationScreen), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing); // 閉じたのに、また開かない
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('診断は、読み終えたら同じダイアログに出る', (t) async {
    final body = await openMail(t);
    body.complete('本文');
    await t.pump(const Duration(milliseconds: 100));
    expect(find.text('本文'), findsOneWidget);
    await t.tap(find.text('閉じる'));
    await t.pump(); // 閉じる動きの始まり
    await t.pump(const Duration(seconds: 1));
    expect(find.byType(AlertDialog), findsNothing);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('診断が読めなければ、読み込み中のままにしない', (t) async {
    final body = await openMail(t);
    body.completeError(StateError('x'));
    await t.pump(const Duration(milliseconds: 100));
    expect(find.textContaining('取得できませんでした'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('繰り返しシフト: 期間の途中で時給が変わるときだけ、そう案内する', (t) async {
    size(t);
    final app = await fixedApp(_now);
    app.addWorkplace(Workplace(id: 'w1', name: 'カフェ', wagePeriods: [
      WagePeriod(hourlyWage: 1000),
      WagePeriod(hourlyWage: 1200, effectiveFrom: DateTime(2027, 1, 1)),
    ]));
    Future<void> open(DateTime day) async {
      await t.pumpWidget(hostApp(app, MaterialApp(key: ValueKey(day), home: Scaffold(body: RecurringShiftDialog(day: day)))));
      await t.pumpAndSettle();
    }

    await open(DateTime(2026, 12, 22)); // 1/22 まで
    expect(find.textContaining('期間の途中で時給が変わります'), findsOneWidget);
    await open(DateTime(2027, 1, 5));
    expect(find.textContaining('期間の途中で時給が変わります'), findsNothing);
  });
}
