// 💡 予定の編集・追加の ViewModel（Phase 5-3）。形は勤務先の編集と同じ
//   （入力中の値は View の State。ここは最初の値・保存・入力の検査。保存はカレンダーにも書くので calendarLinkedActionsProvider）。
import 'package:flutter/foundation.dart' show immutable;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/providers.dart';
import '../../../../app/undo.dart';
import '../../../../domain/models/calendar_items.dart';

/// 予定の入力の値
@immutable
class EventDraft {
  const EventDraft({
    required this.title,
    required this.location,
    required this.url,
    required this.memo,
    required this.colorValue,
    required this.allDay,
    required this.start,
    required this.end,
    required this.notifyMinutesBefore,
  });

  /// 新規の既定: その日の 9:00〜10:00・オレンジ・通知なし（以前の画面と同じ）
  factory EventDraft.initial(DateTime day) {
    final base = DateTime(day.year, day.month, day.day, 9, 0);
    return EventDraft(
      title: '',
      location: '',
      url: '',
      memo: '',
      colorValue: 0xFFFFA726,
      allDay: false,
      start: base,
      end: base.add(const Duration(hours: 1)),
      notifyMinutesBefore: null,
    );
  }

  /// 保存されている予定から。開始・終了が無ければ [day] の既定
  factory EventDraft.of(EventData e, DateTime day) {
    final d = EventDraft.initial(day);
    return EventDraft(
      title: e.title,
      location: e.location,
      url: e.url,
      memo: e.memo,
      colorValue: e.colorValue,
      allDay: e.allDay,
      start: e.start ?? d.start,
      end: e.end ?? d.end,
      notifyMinutesBefore: e.notifyMinutesBefore,
    );
  }

  final String title;
  final String location;
  final String url;
  final String memo;
  final int colorValue;
  final bool allDay;
  final DateTime start;
  final DateTime end;
  final int? notifyMinutesBefore;

  @override
  bool operator ==(Object other) =>
      other is EventDraft &&
      other.title == title &&
      other.location == location &&
      other.url == url &&
      other.memo == memo &&
      other.colorValue == colorValue &&
      other.allDay == allDay &&
      other.start == start &&
      other.end == end &&
      other.notifyMinutesBefore == notifyMinutesBefore;

  @override
  int get hashCode =>
      Object.hash(title, location, url, memo, colorValue, allDay, start, end, notifyMinutesBefore);
}

@immutable
class EventEditState {
  const EventEditState({required this.isNew, required this.initial});

  final bool isNew;
  final EventDraft initial;

  @override
  bool operator ==(Object other) => other is EventEditState && other.isNew == isNew && other.initial == initial;

  @override
  int get hashCode => Object.hash(isNew, initial);
}

/// 引数: 予定の ID（null＝新規）と、新規のときの日
typedef EventEditArgs = ({String? eventId, DateTime day});

/// 画面を閉じたら捨てる（autoDispose。画面は build で watch して保つ）
final eventEditViewModelProvider = NotifierProvider.autoDispose
    .family<EventEditViewModel, EventEditState, EventEditArgs>(EventEditViewModel.new);

class EventEditViewModel extends Notifier<EventEditState> {
  EventEditViewModel(this.args);

  final EventEditArgs args;

  @override
  EventEditState build() {
    final e = _find(ref.watch(householdCalcProvider).events);
    return EventEditState(
      isNew: args.eventId == null,
      initial: e == null ? EventDraft.initial(args.day) : EventDraft.of(e, args.day),
    );
  }

  EventData? _find(Map<String, List<EventData>> events) {
    final id = args.eventId;
    if (id == null) return null;
    for (final list in events.values) {
      for (final e in list) {
        if (e.id == id) return e;
      }
    }
    return null;
  }

  /// 保存する。入力に足りないものがあれば、その理由を返す（保存しない）。保存したら null
  String? save(EventDraft d) {
    if (d.title.trim().isEmpty) return 'タイトルを入力してください';
    // ⚠️ 書き出したカレンダーの予定の ID を引き継ぐ。以前は編集のたびに ID の無い予定を作っていたので、
    //   カレンダーに新しい予定がもう 1 つ作られ、前の予定が残っていた（編集した回数だけ重なる）
    final existing = _find(ref.read(householdCalcProvider).events);
    final e = EventData(
      id: args.eventId ?? ref.read(calendarItemRepositoryProvider).newEventId(),
      title: d.title.trim(),
      location: d.location.trim(),
      url: d.url.trim(),
      memo: d.memo.trim(),
      colorValue: d.colorValue,
      allDay: d.allDay,
      start: d.start,
      end: d.end,
      notifyMinutesBefore: d.notifyMinutesBefore,
      calendarEventId: existing?.calendarEventId,
    );
    void write() => ref.read(calendarLinkedActionsProvider).upsertEvent(e);
    existing == null ? write() : ref.read(undoProvider.notifier).offer('「${e.title}」を変更しました', write);
    return null;
  }
}
