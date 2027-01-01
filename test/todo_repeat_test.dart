// くり返しのやること（2026-12-24）。済みにしたら次の回が 1 つ入る。以前は「毎週」などを選べるのに何も起きなかった
import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/domain/rules/todo_repeat.dart';

import 'support/household_harness.dart';
import 'support/test_app.dart';

void main() {
  TodoData todo(RepeatType repeat, DateTime deadline, {String id = 't', bool hasTime = false}) => TodoData(
      id: id, title: 'ゴミ出し', description: '燃える', deadline: deadline, repeatType: repeat, label: '家',
      priority: Priority.high, reminderDaysBefore: [1], hasTime: hasTime);
  String rows(HouseholdHarness a) => [
        for (final t in a.allTodos..sort((x, y) => x.deadline.compareTo(y.deadline)))
          '${t.deadline.month}/${t.deadline.day}${t.completed ? '済' : ''}',
      ].join(' ');
  void toggleAt(HouseholdHarness a, int month, int day) =>
      a.toggleTodo(a.allTodos.singleWhere((t) => t.deadline.month == month && t.deadline.day == day));

  test('次の回の期限: いまの期限より後で、今日以降の最初の回', () {
    DateTime? next(RepeatType r, DateTime d, DateTime today) => nextOccurrenceOf(todo(r, d), today)?.deadline;
    final today = DateTime(2026, 12, 24, 15);
    expect(next(RepeatType.none, DateTime(2026, 12, 24), today), isNull);
    expect(next(RepeatType.daily, DateTime(2026, 12, 24), today), DateTime(2026, 12, 25));
    expect(next(RepeatType.daily, DateTime(2026, 12, 26), today), DateTime(2026, 12, 27)); // 先の分を先に済ませた
    expect(next(RepeatType.weekly, DateTime(2026, 12, 22, 9, 30), today), DateTime(2026, 12, 29, 9, 30));
    // たまっていても 1 つだけ（きのうまでの分を並べない）
    expect(next(RepeatType.daily, DateTime(2026, 12, 1), today), DateTime(2026, 12, 24));
    expect(next(RepeatType.weekly, DateTime(2026, 12, 3), today), DateTime(2026, 12, 24));
    expect(next(RepeatType.monthly, DateTime(2026, 8, 25), today), DateTime(2026, 12, 25));
    expect(next(RepeatType.monthly, DateTime(2026, 8, 23), today), DateTime(2027, 1, 23));
    expect(next(RepeatType.daily, DateTime(1970, 1, 1), today), DateTime(2026, 12, 24));
  });

  test('毎月 31 日は、短い月では月末になり、長い月では 31 日に戻る', () {
    var t = todo(RepeatType.monthly, DateTime(2026, 12, 31));
    final days = <String>[];
    for (var i = 0; i < 5; i++) {
      t = nextOccurrenceOf(t, t.deadline)!;
      days.add('${t.deadline.month}/${t.deadline.day}');
    }
    expect(days, ['1/31', '2/28', '3/31', '4/30', '5/31']);
    // 2/28 に入った回の期限を 2/10 に直したら、その日から数える
    final moved = nextOccurrenceOf(todo(RepeatType.monthly, DateTime(2027, 2, 10), id: 't@31/2027-02-28'), DateTime(2027, 2, 10));
    expect(moved!.deadline, DateTime(2027, 3, 10));
  });

  test('済みにすると次の回が入り、内容は同じ。もう一度切り替えても増えず、取り消すと外れる。保存しても残る', () async {
    final now = DateTime(2026, 12, 24, 10);
    final a = await fixedApp(now);
    a.addTodo(todo(RepeatType.weekly, DateTime(2026, 12, 24, 8), hasTime: true));
    toggleAt(a, 12, 24);
    expect(rows(a), '12/24済 12/31');
    final next = a.allTodos.singleWhere((t) => !t.completed);
    expect((next.title, next.description, next.label, next.priority, next.repeatType, next.hasTime, next.reminderDaysBefore, next.deadline),
        ('ゴミ出し', '燃える', '家', Priority.high, RepeatType.weekly, true, next.reminderDaysBefore, DateTime(2026, 12, 31, 8)));
    expect(next.reminderDaysBefore, [1]);
    toggleAt(a, 12, 24);
    expect(rows(a), '12/24');
    toggleAt(a, 12, 24);
    expect(rows(a), '12/24済 12/31');
    toggleAt(a, 12, 31);
    expect(rows(a), '12/24済 12/31済 1/7');
    // 手前の回だけ取り消しても、その次の次は外さない（12/31 を済みにして入ったもの）
    toggleAt(a, 12, 24);
    expect(rows(a), '12/24 12/31済 1/7');
    toggleAt(a, 12, 24);
    expect(rows(a), '12/24済 12/31済 1/7');
    await a.store.drain();
    expect(rows(await reloadApp(now)), '12/24済 12/31済 1/7');
  });

  test('次の回の内容・期限を直していたら、取り消しても消さない', () async {
    final a = await fixedApp(DateTime(2026, 12, 24, 10));
    a.addTodo(todo(RepeatType.weekly, DateTime(2026, 12, 24)));
    toggleAt(a, 12, 24);
    final next = a.allTodos.singleWhere((t) => !t.completed);
    a.updateTodo('2026-12-31', next.id, (t) => t.copyWith(title: 'ゴミ出し（粗大）'));
    toggleAt(a, 12, 24);
    expect(rows(a), '12/24 12/31');
    toggleAt(a, 12, 24);
    expect(rows(a), '12/24済 12/31'); // 直した方が残る（もう 1 つ足さない）
  });

  test('くり返さないやることは、これまでどおり', () async {
    final a = await fixedApp(DateTime(2026, 12, 24, 10));
    a.addTodo(todo(RepeatType.none, DateTime(2026, 12, 24)));
    toggleAt(a, 12, 24);
    expect(rows(a), '12/24済');
    toggleAt(a, 12, 24);
    expect(rows(a), '12/24');
  });
}
