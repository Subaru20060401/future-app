// 💡 予定・やることのデータ型。保存の JSON の形を変えないこと（既存データとドライブ同期の互換）。
//   💡 すべて不変。変えるときは copyWith（money.dart の冒頭）。
import '../ids.dart';

// copyWith で「渡さなかった」と「null にする」を区別する印
const Object _keep = Object();

// ───────────────────────── 列挙型 ─────────────────────────
enum Priority { high, middle, low }

enum RepeatType { none, daily, weekly, monthly }

// ───────────────────────── 予定 ─────────────────────────
class EventData {
  final String id;
  final String title;
  final String location;
  final String url;
  final String memo;
  final int colorValue; // 色タグ（ARGB）
  final bool allDay; // 終日
  final DateTime? start; // 開始日時（allDay時は日付のみ意味を持つ）
  final DateTime? end; // 終了日時
  final int? notifyMinutesBefore; // 通知（開始の何分前。null=なし）
  final String? calendarEventId; // Appleカレンダー連携で作成したイベントID

  EventData({
    required this.id,
    required this.title,
    this.location = '',
    this.url = '',
    this.memo = '',
    this.colorValue = 0xFFFFA726, // オレンジ
    this.allDay = false,
    this.start,
    this.end,
    this.notifyMinutesBefore,
    this.calendarEventId,
  });

  EventData copyWith({
    String? title,
    String? location,
    String? url,
    String? memo,
    int? colorValue,
    bool? allDay,
    Object? start = _keep,
    Object? end = _keep,
    Object? notifyMinutesBefore = _keep,
    Object? calendarEventId = _keep,
  }) =>
      EventData(
        id: id,
        title: title ?? this.title,
        location: location ?? this.location,
        url: url ?? this.url,
        memo: memo ?? this.memo,
        colorValue: colorValue ?? this.colorValue,
        allDay: allDay ?? this.allDay,
        start: identical(start, _keep) ? this.start : start as DateTime?,
        end: identical(end, _keep) ? this.end : end as DateTime?,
        notifyMinutesBefore:
            identical(notifyMinutesBefore, _keep) ? this.notifyMinutesBefore : notifyMinutesBefore as int?,
        calendarEventId: identical(calendarEventId, _keep) ? this.calendarEventId : calendarEventId as String?,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'location': location,
        'url': url,
        'memo': memo,
        'colorValue': colorValue,
        'allDay': allDay,
        'start': start?.toIso8601String(),
        'end': end?.toIso8601String(),
        'notifyMinutesBefore': notifyMinutesBefore,
        'calendarEventId': calendarEventId,
      };

  factory EventData.fromJson(Map<String, dynamic> json) => EventData(
        // 旧データ（title のみ）も吸収。id 無ければ採番。
        id: json['id'] ?? 'ev-${Ids.unique()}-${json['title']}',
        title: json['title'] ?? '',
        location: json['location'] ?? '',
        url: json['url'] ?? '',
        memo: json['memo'] ?? '',
        colorValue: json['colorValue'] ?? 0xFFFFA726,
        allDay: json['allDay'] ?? false,
        start: (json['start'] as String?) != null ? DateTime.parse(json['start']) : null,
        end: (json['end'] as String?) != null ? DateTime.parse(json['end']) : null,
        notifyMinutesBefore: json['notifyMinutesBefore'],
        calendarEventId: json['calendarEventId'],
      );
}

// ───────────────────────── Todo ─────────────────────────
class TodoData {
  final String id;
  final String title;
  final String description;
  final DateTime deadline; // 締切（日時。時刻も通知に使う）
  final bool completed;
  final Priority priority;
  final RepeatType repeatType;
  final String label; // ラベル（学校/就活/イベント等。空=なし）
  final List<int> reminderDaysBefore; // 何日前に通知するか（0=当日/締切時刻）。空=通知なし
  final bool hasTime; // 締切に時刻指定があるか（false=日付のみ→通知は9:00）

  TodoData({
    required this.id,
    required this.title,
    this.description = '',
    required this.deadline,
    this.completed = false,
    this.priority = Priority.middle,
    this.repeatType = RepeatType.none,
    this.label = '',
    List<int>? reminderDaysBefore,
    this.hasTime = false,
  }) : reminderDaysBefore = List.unmodifiable(reminderDaysBefore ?? const [1, 0]);

  TodoData copyWith({
    String? title,
    String? description,
    DateTime? deadline,
    bool? completed,
    Priority? priority,
    RepeatType? repeatType,
    String? label,
    List<int>? reminderDaysBefore,
    bool? hasTime,
  }) =>
      TodoData(
        id: id,
        title: title ?? this.title,
        description: description ?? this.description,
        deadline: deadline ?? this.deadline,
        completed: completed ?? this.completed,
        priority: priority ?? this.priority,
        repeatType: repeatType ?? this.repeatType,
        label: label ?? this.label,
        reminderDaysBefore: reminderDaysBefore ?? this.reminderDaysBefore,
        hasTime: hasTime ?? this.hasTime,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'description': description,
        'deadline': deadline.toIso8601String(),
        'completed': completed,
        'priority': priority.index,
        'repeatType': repeatType.index,
        'label': label,
        'reminderDaysBefore': reminderDaysBefore,
        'hasTime': hasTime,
      };

  factory TodoData.fromJson(Map<String, dynamic> json) => TodoData(
        id: json['id'],
        title: json['title'],
        description: json['description'] ?? '',
        deadline: DateTime.parse(json['deadline']),
        completed: json['completed'] ?? false,
        priority: Priority.values[json['priority'] ?? 1],
        repeatType: RepeatType.values[json['repeatType'] ?? 0],
        label: json['label'] ?? '',
        reminderDaysBefore: (json['reminderDaysBefore'] as List?)?.map((e) => e as int).toList(),
        hasTime: json['hasTime'] ?? false,
      );
}
