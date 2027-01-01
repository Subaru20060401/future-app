// 💡 やることの ViewModel（Phase 5-3）。一覧は期限の順。ラベルで絞り込む。
//   ・行はやること（変更できるモデル）を持たず、表示と編集の最初の値に要る値だけをコピーする
//   ・追加・変更・済みの切り替え・削除は Repository の取引（変更は取引の中で当てる。Phase 4-7）
//   ・やることはカレンダーへ書き出していない（通知は端末の通知。main.dart が家計データの変化で予約し直す）
import 'package:flutter/foundation.dart' show immutable, listEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/providers.dart';
import '../../../../app/undo.dart';
import '../../../../domain/models/calendar_items.dart';

/// やることの入力の値（追加・変更のダイアログ）
@immutable
class TodoDraft {
  const TodoDraft({
    required this.title,
    required this.description,
    required this.deadline,
    required this.hasTime,
    required this.priority,
    required this.repeatType,
    required this.label,
    required this.reminderDaysBefore,
  });

  final String title;
  final String description;
  final DateTime deadline;
  final bool hasTime;
  final Priority priority;
  final RepeatType repeatType;
  final String label;
  final Set<int> reminderDaysBefore; // 何日前に通知するか（0＝当日）

  @override
  bool operator ==(Object other) =>
      other is TodoDraft &&
      other.title == title &&
      other.description == description &&
      other.deadline == deadline &&
      other.hasTime == hasTime &&
      other.priority == priority &&
      other.repeatType == repeatType &&
      other.label == label &&
      other.reminderDaysBefore.length == reminderDaysBefore.length &&
      other.reminderDaysBefore.containsAll(reminderDaysBefore);

  @override
  int get hashCode => Object.hash(title, description, deadline, hasTime, priority, repeatType, label,
      Object.hashAllUnordered(reminderDaysBefore));
}

@immutable
class TodoRow {
  const TodoRow({
    required this.id,
    required this.dateKey,
    required this.title,
    required this.description,
    required this.deadline,
    required this.hasTime,
    required this.completed,
    required this.priority,
    required this.repeatType,
    required this.label,
    required this.reminderDaysBefore,
    required this.overdue,
  });

  factory TodoRow.of(String dateKey, TodoData t, DateTime now) => TodoRow(
        id: t.id,
        dateKey: dateKey,
        title: t.title,
        description: t.description,
        deadline: t.deadline,
        hasTime: t.hasTime,
        completed: t.completed,
        priority: t.priority,
        repeatType: t.repeatType,
        label: t.label,
        reminderDaysBefore: List.unmodifiable(t.reminderDaysBefore),
        // 時刻を決めていなければ、その日のうちは過ぎていない
        overdue: !t.completed &&
            t.deadline.isBefore(t.hasTime ? now : DateTime(now.year, now.month, now.day)),
      );

  final String id;
  final String dateKey; // 入っている日（期限の日）。変更・削除のときに使う
  final String title;
  final String description;
  final DateTime deadline;
  final bool hasTime;
  final bool completed;
  final Priority priority;
  final RepeatType repeatType;
  final String label;
  final List<int> reminderDaysBefore;

  /// 締め切りを過ぎていて、まだ済んでいない
  final bool overdue;

  /// 編集のダイアログの最初の値
  TodoDraft get draft => TodoDraft(
        title: title,
        description: description,
        deadline: deadline,
        hasTime: hasTime,
        priority: priority,
        repeatType: repeatType,
        label: label,
        reminderDaysBefore: {...reminderDaysBefore},
      );

  @override
  bool operator ==(Object other) =>
      other is TodoRow &&
      other.id == id &&
      other.dateKey == dateKey &&
      other.title == title &&
      other.description == description &&
      other.deadline == deadline &&
      other.hasTime == hasTime &&
      other.completed == completed &&
      other.priority == priority &&
      other.repeatType == repeatType &&
      other.label == label &&
      other.overdue == overdue &&
      listEquals(other.reminderDaysBefore, reminderDaysBefore);

  @override
  int get hashCode => Object.hash(id, dateKey, title, description, deadline, hasTime, completed, priority, repeatType,
      label, overdue, Object.hashAll(reminderDaysBefore));
}

@immutable
class TodoViewState {
  const TodoViewState({required this.todos, required this.labels});

  /// すべてのやること（期限の順）
  final List<TodoRow> todos;

  /// 使われているラベル（名前順）
  final List<String> labels;

  /// [label] で絞り込んだ一覧（'' はすべて）
  List<TodoRow> filtered(String label) => label.isEmpty ? todos : todos.where((t) => t.label == label).toList();

  @override
  bool operator ==(Object other) =>
      other is TodoViewState && listEquals(other.todos, todos) && listEquals(other.labels, labels);

  @override
  int get hashCode => Object.hash(Object.hashAll(todos), Object.hashAll(labels));
}

final todoViewModelProvider = NotifierProvider<TodoViewModel, TodoViewState>(TodoViewModel.new);

class TodoViewModel extends Notifier<TodoViewState> {
  @override
  TodoViewState build() {
    final calc = ref.watch(householdCalcProvider);
    // 💡 並びは以前の AppState.allTodos と同じ（日ごとの一覧をつなげて、期限で並べる）
    final todos = [
      for (final e in calc.todos.entries)
        for (final t in e.value) TodoRow.of(e.key, t, calc.now),
    ]..sort((a, b) => a.deadline.compareTo(b.deadline));
    final labels = <String>{for (final t in todos) if (t.label.isNotEmpty) t.label}.toList()..sort();
    return TodoViewState(todos: todos, labels: labels);
  }

  /// 新しく足すときの期限の最初の値（今）
  DateTime now() => ref.read(clockProvider)();

  /// 新しく足すときの最初の値（以前の画面と同じ: 今・時刻なし・優先度「中」・繰り返しなし・前日と当日に通知）
  TodoDraft newDraft() => TodoDraft(
        title: '',
        description: '',
        deadline: now(),
        hasTime: false,
        priority: Priority.middle,
        repeatType: RepeatType.none,
        label: '',
        reminderDaysBefore: const {1, 0},
      );

  /// 保存する（[original] が null なら追加、あれば変更）。タイトルが空なら保存せず false（以前と同じく何も出さない）
  bool save(TodoRow? original, TodoDraft d) {
    if (d.title.isEmpty) return false;
    final reminders = d.reminderDaysBefore.toList()..sort((a, b) => b.compareTo(a)); // 早い通知から（以前と同じ）
    final repo = ref.read(calendarItemRepositoryProvider);
    if (original == null) {
      repo.addTodo(TodoData(
        id: repo.newTodoId(),
        title: d.title,
        description: d.description,
        deadline: d.deadline,
        priority: d.priority,
        repeatType: d.repeatType,
        label: d.label.trim(),
        reminderDaysBefore: reminders,
        hasTime: d.hasTime,
      ));
    } else {
      // 💡 書き換えは取引の中で当てる（取り込み中なら当てずに断る）
      _undo.offer(
          '「${d.title}」を変更しました',
          () => repo.updateTodo(
              original.dateKey,
              original.id,
              (t) => t.copyWith(
                  title: d.title,
                  description: d.description,
                  deadline: d.deadline,
                  priority: d.priority,
                  repeatType: d.repeatType,
                  label: d.label.trim(),
                  reminderDaysBefore: reminders,
                  hasTime: d.hasTime)));
    }
    return true;
  }

  void toggle(String id) => ref.read(calendarItemRepositoryProvider).toggleTodo(id);

  UndoNotifier get _undo => ref.read(undoProvider.notifier);

  void remove(TodoRow row) => _undo.offer(
      '「${row.title}」を削除しました', () => ref.read(calendarItemRepositoryProvider).removeTodo(row.dateKey, row.id));
}
