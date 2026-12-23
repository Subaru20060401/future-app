// やることの編集の画面（Phase 4-7）: 画面はやることを直接書き換えず、書き換えを Repository の取引の中で当てる。
//   ・同じやること（同じ ID の行）が変わり、期限が変われば新しい日へ移る。保存は 1 回
//   ・開いている間に取り込みで置き換わった・消されたやることには当てない（以前は消えたものを足し直していた）
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'support/household_harness.dart';
import 'package:my_counter_app/ui/features/todo/widgets/todo_screen.dart';
import 'support/test_app.dart' show hostApp, testClock;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<(HouseholdHarness, TodoData)> open(WidgetTester t) async {
    t.view.physicalSize = const Size(430, 1400);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final app = HouseholdHarness(clock: testClock);
    await app.ready;
    final today = testClock();
    // 💡 通知なし（保存の前の通知の許可の確認を通らない）
    final todo = TodoData(
        id: 'td-1', title: '振込', deadline: DateTime(today.year, today.month, today.day + 3), reminderDaysBefore: []);
    app.addTodo(todo);
    await t.pumpWidget(hostApp(app, const MaterialApp(home: TodoScreen()),
    ));
    await t.pumpAndSettle();
    await t.tap(find.text('振込'));
    await t.pumpAndSettle();
    expect(find.text('Todo編集'), findsOneWidget);
    return (app, todo);
  }

  testWidgets('変えると同じやることが変わる（保存 1 回）', (t) async {
    final (app, todo) = await open(t);
    final r = app.revision;
    await t.enterText(find.widgetWithText(TextField, 'タイトル'), '家賃の振込');
    await t.tap(find.widgetWithText(ElevatedButton, '保存'));
    await t.pumpAndSettle();
    expect(app.allTodos.single.title, '家賃の振込');
    // 💡 モデルは不変（GPT 第 2 回レビュー A2）。同じ ID の行が差し替わり、前に受け取った物は変わらない
    expect((app.allTodos.single.id, todo.title), (todo.id, '振込'));
    expect(app.revision, r + 1);
  });

  testWidgets('開いている間に消えたやることには当てない（足し直さない・保存しない）', (t) async {
    final (app, todo) = await open(t);
    // 開いている間に消える（別の端末で消して、ドライブから取り込んだのと同じ結果）
    app.removeTodo(dateKey(todo.deadline), todo.id);
    final r = app.revision;
    await t.enterText(find.widgetWithText(TextField, 'タイトル'), '家賃の振込');
    await t.tap(find.widgetWithText(ElevatedButton, '保存'));
    await t.pumpAndSettle();
    expect(app.allTodos, isEmpty);
    expect(todo.title, '振込');
    expect(app.revision, r);
  });
}
