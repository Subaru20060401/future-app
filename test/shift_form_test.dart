// シフトの入力フォーム（追加と編集で共通）のテスト（コード点検 2026-10-22 の指摘）。
// ⚠️ 以前は追加と編集に同じフォームが別々にあり、編集では勤務先を変えても時給が入れ替わらなかった。
// 💡 Phase 5-4b でフォームは ViewModel（shiftFormViewModelProvider）へ。保存の行き先（calendarLinkedActionsProvider）を偽物に
//   差し替えて、渡したシフトを確かめる。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/app/providers.dart';
import 'support/household_harness.dart';
import 'package:my_counter_app/ui/features/shifts/widgets/shift_sheets.dart';

import 'support/recording_calendar_actions.dart';
import 'support/test_app.dart';

void main() {
  final day = DateTime(2026, 11, 5);

  Future<(HouseholdHarness, RecordingCalendarActions)> open(WidgetTester t, {ShiftData? initial}) async {
    final app = await fixedApp(kTestNow);
    app.workplaces.addAll([
      Workplace(id: 'w1', name: 'カフェ', wagePeriods: [WagePeriod(hourlyWage: 1100)]),
      Workplace(id: 'w2', name: '本屋', wagePeriods: [WagePeriod(hourlyWage: 1300, transportPerDay: 200)]),
    ]);
    if (initial != null) addShift(app, initial);
    final actions = RecordingCalendarActions();
    await t.pumpWidget(hostApp(
      app,
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: ElevatedButton(
              onPressed: () => showShiftFormDialog(context, day: day, index: initial == null ? null : 0),
              child: const Text('開く'),
            ),
          ),
        ),
      ),
      overrides: [calendarLinkedActionsProvider.overrideWithValue(actions)],
    ));
    await t.tap(find.text('開く'));
    await t.pumpAndSettle();
    return (app, actions);
  }

  testWidgets('新規は先頭の勤務先の時給から始まる', (t) async {
    final (_, actions) = await open(t);
    expect(find.text('シフト入力'), findsOneWidget);
    expect(find.widgetWithText(TextField, '1100'), findsOneWidget);
    await t.tap(find.text('保存'));
    await t.pumpAndSettle();
    expect(actions.calls, ['addShift']);
    final saved = actions.shifts.single;
    expect(saved.dateKey, '2026-11-05');
    expect(saved.shift.workplaceId, 'w1');
    expect(saved.shift.hourlyWage, 1100);
    expect(saved.shift.start, DateTime(2026, 11, 5, 9));
    expect(saved.shift.breakMinutes, 60);
  });

  testWidgets('編集は保存してある値から始まり、勤務先を変えたら時給と手当も入れ替わる', (t) async {
    final initial = ShiftData(
      workplace: 'カフェ',
      workplaceId: 'w1',
      hourlyWage: 1050, // 当時の時給（今の設定とは違う）
      start: DateTime(2026, 11, 5, 18),
      end: DateTime(2026, 11, 5, 22),
      breakMinutes: 15,
    );
    final (_, actions) = await open(t, initial: initial);
    expect(find.text('シフトを編集'), findsOneWidget);
    expect(find.widgetWithText(TextField, '1050'), findsOneWidget, reason: '開いただけでは時給を変えない');
    expect(find.widgetWithText(TextField, '15'), findsOneWidget);

    await t.tap(find.text('カフェ'));
    await t.pumpAndSettle();
    await t.tap(find.text('本屋').last);
    await t.pumpAndSettle();
    expect(find.widgetWithText(TextField, '1300'), findsOneWidget);

    await t.tap(find.text('保存'));
    await t.pumpAndSettle();
    expect(actions.calls, ['updateShift:2026-11-05:0']);
    final saved = actions.shifts.single.shift;
    expect(saved.workplaceId, 'w2');
    expect(saved.hourlyWage, 1300);
    expect(saved.transportPerDay, 200);
    expect(saved.start, DateTime(2026, 11, 5, 18));
    expect(saved.end, DateTime(2026, 11, 5, 22));
    expect(saved.breakMinutes, 15);
  });

  // ⚠️ 以前は手動で入れたシフト（勤務先なし）を編集すると先頭の勤務先が選ばれていて、そのまま保存すると
  //   「カフェ」のシフトに変わっていた（2026-12-18 に一時テストで確かめた: 単発の手伝い → カフェ w1）
  testWidgets('手動で入れたシフトの編集は手動のまま開き、そのまま保存しても勤務先は変わらない', (t) async {
    final initial = ShiftData(
      workplace: '単発の手伝い',
      hourlyWage: 900,
      start: DateTime(2026, 11, 5, 10),
      end: DateTime(2026, 11, 5, 12),
      breakMinutes: 0,
    );
    final (_, actions) = await open(t, initial: initial);
    expect(find.widgetWithText(TextField, '単発の手伝い'), findsOneWidget);
    await t.tap(find.text('保存'));
    await t.pumpAndSettle();
    final saved = actions.shifts.single.shift;
    expect(saved.workplace, '単発の手伝い');
    expect(saved.workplaceId, isNull);
    expect(saved.hourlyWage, 900);
  });

  testWidgets('日をまたぐ勤務（22:00〜翌 2:00）は終わりを翌日にする', (t) async {
    final initial = ShiftData(
      workplace: 'カフェ',
      workplaceId: 'w1',
      hourlyWage: 1100,
      start: DateTime(2026, 11, 5, 22),
      end: DateTime(2026, 11, 6, 2),
      breakMinutes: 0,
    );
    final (_, actions) = await open(t, initial: initial);
    await t.tap(find.text('保存'));
    await t.pumpAndSettle();
    final saved = actions.shifts.single.shift;
    expect(saved.start, DateTime(2026, 11, 5, 22));
    expect(saved.end, DateTime(2026, 11, 6, 2));
  });
}
