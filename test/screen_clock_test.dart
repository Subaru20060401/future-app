// 💡 画面の「今日」が AppState の時計に従うこと（Phase 2）。
//   ⚠️ 以前は画面が DateTime.now() を読んでいたので、テストのデータ（固定の日付）と画面の「今月」が
//     実行した月によってずれ、月が変わるとテストが落ちる形になっていた（調査 B-1・C-1）。
//   時計を実際の日付とも既定のテスト時刻（2026-12-18）とも違う日にして、画面がその月を出すかを見る。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:my_counter_app/app_state.dart';
import 'package:my_counter_app/screens/breakdown_screen.dart';
import 'package:my_counter_app/screens/payment_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  final day = DateTime(2031, 3, 5, 9);

  Future<AppState> pump(WidgetTester t, Widget home) async {
    t.view.physicalSize = const Size(390, 900);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final app = AppState(clock: () => day);
    await app.ready;
    await t.pumpWidget(ChangeNotifierProvider.value(value: app, child: MaterialApp(home: home)));
    await t.pumpAndSettle();
    return app;
  }

  testWidgets('支払い管理の絞り込みの初期は、時計の今月', (t) async {
    await pump(t, const PaymentScreen());
    expect(find.text('2031年3月'), findsOneWidget);
  });

  testWidgets('内訳の画面の初期は、時計の今月', (t) async {
    await pump(
      t,
      BreakdownScreen(
        title: '支出の内訳',
        totalLabel: '支出合計',
        accent: Colors.pink,
        builder: (_, _) => const [],
        centerLabel: '年支出',
        yearValueBuilder: (_, _) => 0,
      ),
    );
    expect(find.text('2031年3月'), findsOneWidget);
  });
}
