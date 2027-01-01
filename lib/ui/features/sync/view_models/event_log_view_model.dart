// 💡 動作の記録の画面（Phase 7g）。記録そのものは lib/app/event_log.dart。ここは日ごとにまとめて言葉にするだけ
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../../app/event_log.dart';

typedef EventLogRow = ({String title, String detail, String time, bool good});
typedef EventLogDay = ({String label, List<EventLogRow> rows});

/// 日ごと（新しい日から。日の中も新しい順）
final eventLogDaysProvider = Provider.autoDispose<List<EventLogDay>>((ref) {
  final time = DateFormat('H:mm');
  final days = <String, List<EventLogRow>>{};
  final entries = [...ref.watch(eventLogProvider)]..sort((a, b) => b.to.compareTo(a.to));
  for (final e in entries) {
    (days[DateFormat('M月d日(E)', 'ja_JP').format(e.from)] ??= []).add((
      title: e.kind.label,
      detail: '${e.result.label}${e.count > 0 ? '（${e.count}件）' : ''}',
      time: e.times > 1 ? '${time.format(e.from)}〜${time.format(e.to)}（${e.times}回）' : time.format(e.from),
      good: e.result.good,
    ));
  }
  return [for (final d in days.entries) (label: d.key, rows: d.value)];
});

final eventLogActionsProvider = Provider<EventLogActions>(EventLogActions.new);

class EventLogActions {
  const EventLogActions(this._ref);
  final Ref _ref;

  /// 文字だけの一覧（困ったときに、そのまま貼って見せられるように）
  String asText() => describeLog(_ref.read(eventLogProvider));

  void clear() => _ref.read(eventLogProvider.notifier).clear();
}
