// 💡 くり返しのやること（2026-12-24）。済みにしたら、次の回を 1 つ足す。
//   以前は「毎日・毎週・毎月」を選べるのに、選んでも何も起きなかった。
//   ・次の回の ID は「もとの ID @ 日の基準 / 期限の日」から作る（乱数を使わない）。済み・未済みを何度切り替えても増えず、
//     2 台の端末で同じやることを済みにしても同じ ID になる
//   ・済みを取り消したら、足した次の回のうち、手を付けていないもの（足したときのまま）だけを外す
import 'dart:convert';

import '../models/calendar_items.dart';
import 'date_keys.dart';

final _nextId = RegExp(r'^(.*)@(\d{1,2})/\d{4}-\d{2}-\d{2}$');

/// 次の回（くり返さないなら null）。期限は、いまの期限より後で [today] 以降の最初の回（たまっていても 1 つだけ）
TodoData? nextOccurrenceOf(TodoData todo, DateTime today) {
  if (todo.repeatType == RepeatType.none) return null;
  final d = todo.deadline;
  final parsed = _nextId.firstMatch(todo.id);
  // 💡 毎月 31 日は、短い月では月末になる。もとの日を覚えておき、次の長い月では 31 日に戻す（期限を直していたら、その日から）
  final kept = int.tryParse(parsed?.group(2) ?? '');
  final anchor = kept != null && d.day == kept.clamp(1, _lastDay(d.year, d.month)) ? kept : d.day;
  DateTime at(int n) {
    if (todo.repeatType == RepeatType.monthly) {
      final m = DateTime(d.year, d.month + n);
      return DateTime(m.year, m.month, anchor.clamp(1, _lastDay(m.year, m.month)), d.hour, d.minute);
    }
    return DateTime(d.year, d.month, d.day + n * (todo.repeatType == RepeatType.weekly ? 7 : 1), d.hour, d.minute);
  }

  final from = DateTime(today.year, today.month, today.day);
  // ⚠️ 何年も前の期限（毎日）でも、1 回ずつ数えない
  final step = switch (todo.repeatType) { RepeatType.weekly => 7, RepeatType.monthly => 31, _ => 1 };
  final behind = DateTime.utc(from.year, from.month, from.day).difference(DateTime.utc(d.year, d.month, d.day)).inDays;
  var n = behind > 0 ? (behind ~/ step).clamp(1, 1 << 30) : 1;
  while (at(n).isBefore(from)) {
    n++;
  }
  final next = at(n);
  return TodoData(
    id: '${parsed?.group(1) ?? todo.id}@$anchor/${dayKey(next)}',
    title: todo.title,
    description: todo.description,
    deadline: next,
    priority: todo.priority,
    repeatType: todo.repeatType,
    label: todo.label,
    reminderDaysBefore: todo.reminderDaysBefore,
    hasTime: todo.hasTime,
  );
}

/// [todo] を済みにしたときに足した次の回のうち、手を付けていないもの（内容を直した・済みにした・消したものは対象外）。無ければ null
TodoData? untouchedNextOf(TodoData todo, Iterable<TodoData> todos) {
  String rootOf(String id) => _nextId.firstMatch(id)?.group(1) ?? id;
  final later = [
    for (final t in todos)
      if (t.id != todo.id && rootOf(t.id) == rootOf(todo.id) && t.deadline.isAfter(todo.deadline)) t,
  ]..sort((a, b) => a.deadline.compareTo(b.deadline));
  if (later.isEmpty) return null;
  // ⚠️ 見るのは「すぐ次の回」だけ（その先は、次の回を済みにして足したもの）
  String content(TodoData t) => jsonEncode(t.toJson()..removeWhere((k, _) => const {'id', 'deadline', 'completed'}.contains(k)));
  final next = later.first;
  return !next.completed && content(next) == content(todo) ? next : null;
}

int _lastDay(int year, int month) => DateTime(year, month + 1, 0).day;
