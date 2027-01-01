// 💡 Phase 5-3 で ViewModel に移したフォームの画面（勤務先の編集・予定の編集）。入力して保存すると家計データに届く。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import '../../support/household_harness.dart';
import 'package:my_counter_app/ui/features/events/widgets/event_edit_screen.dart';
import 'package:my_counter_app/ui/features/workplaces/widgets/workplace_edit_screen.dart';
import 'package:my_counter_app/ui/features/workplaces/widgets/workplace_list_screen.dart';

import '../../support/test_app.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<void> pump(WidgetTester t, HouseholdHarness app, Widget screen) async {
    t.view.physicalSize = const Size(430, 1400);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await t.pumpWidget(hostApp(app, MaterialApp(home: screen)));
    await t.pumpAndSettle();
  }

  testWidgets('勤務先の追加: 名前が空なら知らせて保存しない。入力して保存すると一覧に出る', (t) async {
    final app = await fixedApp(kTestNow);
    await pump(t, app, const WorkplaceListScreen());
    await t.tap(find.text('勤務先を追加する'));
    await t.pumpAndSettle();
    await t.tap(find.text('保存する'));
    await t.pump();
    expect(find.text('勤務先名を入力してください'), findsOneWidget);
    expect(app.workplaces, isEmpty);
    await t.enterText(find.widgetWithText(TextField, '例: コンビニバイト'), 'カフェ');
    await t.tap(find.text('保存する'));
    await t.pumpAndSettle();
    expect(app.workplaces.single.name, 'カフェ');
    expect(find.text('カフェ'), findsOneWidget); // 一覧に戻って出ている
  });

  testWidgets('勤務先の編集: 保存されている値で開き、名前を変えて保存する', (t) async {
    final app = await fixedApp(kTestNow);
    app.shiftRepository.addWorkplace(Workplace(id: 'w1', name: 'カフェ', location: '駅前'));
    await pump(t, app, const WorkplaceEditScreen(workplaceId: 'w1'));
    expect(find.text('カフェの編集'), findsOneWidget);
    expect(find.text('駅前'), findsOneWidget);
    await t.enterText(find.widgetWithText(TextField, 'カフェ'), '本屋');
    await t.tap(find.text('保存する'));
    await t.pumpAndSettle();
    expect((app.workplaces.single.id, app.workplaces.single.name, app.workplaces.single.location), ('w1', '本屋', '駅前'));
  });

  testWidgets('予定の追加: タイトルが空なら知らせる。入力して保存するとその日に入る', (t) async {
    final app = await fixedApp(kTestNow);
    await pump(t, app, EventEditScreen(day: DateTime(2026, 12, 24)));
    await t.tap(find.text('保存する'));
    await t.pump();
    expect(find.text('タイトルを入力してください'), findsOneWidget);
    await t.enterText(find.widgetWithText(TextField, 'タイトル'), '面接');
    await t.tap(find.text('保存する'));
    await t.pumpAndSettle();
    final e = app.events['2026-12-24']!.single;
    expect((e.title, e.start, e.end), ('面接', DateTime(2026, 12, 24, 9), DateTime(2026, 12, 24, 10)));
  });
}
