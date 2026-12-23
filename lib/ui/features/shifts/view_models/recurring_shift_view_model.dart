// 💡 繰り返しシフト（曜日＋期間でまとめて登録）の ViewModel（Phase 5-4b）。入力中の値は View の State。
//   ここは最初の値・時給の自動入力・日付の展開と保存（カレンダーにも書くので calendarLinkedActionsProvider）。
import 'package:flutter/foundation.dart' show immutable, listEquals, setEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/providers.dart';
import '../../../../app/undo.dart';
import '../../../../domain/household/household_calc.dart';
import '../../../../domain/models/shift.dart';
import 'shift_form_view_model.dart';

@immutable
class RecurringShiftState {
  const RecurringShiftState({
    required this.workplaces,
    required this.initial,
    required this.rangeStart,
    required this.rangeEnd,
    required this.weekdays,
  });

  final List<WorkplaceChoice> workplaces;
  final ShiftDraft initial;
  final DateTime rangeStart;
  final DateTime rangeEnd;

  /// DateTime.weekday（月=1..日=7）
  final Set<int> weekdays;

  @override
  bool operator ==(Object other) =>
      other is RecurringShiftState &&
      listEquals(other.workplaces, workplaces) &&
      other.initial == initial &&
      other.rangeStart == rangeStart &&
      other.rangeEnd == rangeEnd &&
      setEquals(other.weekdays, weekdays);

  @override
  int get hashCode =>
      Object.hash(Object.hashAll(workplaces), initial, rangeStart, rangeEnd, Object.hashAllUnordered(weekdays));
}

/// 引数: 開いた日（期間の始まり・最初の曜日）
final recurringShiftViewModelProvider = NotifierProvider.autoDispose
    .family<RecurringShiftViewModel, RecurringShiftState, DateTime>(RecurringShiftViewModel.new);

class RecurringShiftViewModel extends Notifier<RecurringShiftState> {
  RecurringShiftViewModel(DateTime day) : _day = DateTime(day.year, day.month, day.day);

  final DateTime _day;

  @override
  RecurringShiftState build() {
    final calc = ref.watch(householdCalcProvider);
    final workplaces = workplaceChoicesOf(calc);
    final wpId = workplaces.isEmpty ? null : workplaces.first.id;
    return RecurringShiftState(
      workplaces: workplaces,
      initial: ShiftDraft(
        workplaceId: wpId,
        manualName: 'バイト',
        hourlyWage: _wageOf(calc, wpId, _day) ?? 1000,
        breakMinutes: 60,
        start: (hour: 9, minute: 0),
        end: (hour: 17, minute: 0),
      ),
      // 💡 既定はその日から 1 か月（以前の画面と同じ）
      rangeStart: _day,
      rangeEnd: DateTime(_day.year, _day.month + 1, _day.day),
      weekdays: {_day.weekday},
    );
  }

  int? _wageOf(HouseholdCalc calc, String? workplaceId, DateTime date) {
    final w = calc.income.workplaceById(workplaceId);
    if (w == null) return null;
    return calc.income.wagePeriodFor(w, date)?.hourlyWage;
  }

  /// 勤務先・期間を選び直したときの時給（期間の始まりの日の給料の期間）。無ければ null（欄はそのまま）
  int? wageFor(String? workplaceId, DateTime rangeStart) =>
      _wageOf(ref.read(householdCalcProvider), workplaceId, rangeStart);

  /// 期間の中の選んだ曜日に足す。曜日を選んでいなければ理由を返す（足さない）。足した件数を返す
  String? add(
    ShiftDraft d, {
    required Set<int> weekdays,
    required DateTime rangeStart,
    required DateTime rangeEnd,
  }) {
    if (weekdays.isEmpty) return '曜日を選んでください';
    final calc = ref.read(householdCalcProvider);
    final entries = <({DateTime date, ShiftData shift})>[];
    final last = DateTime(rangeEnd.year, rangeEnd.month, rangeEnd.day);
    for (var day = DateTime(rangeStart.year, rangeStart.month, rangeStart.day);
        !day.isAfter(last);
        day = DateTime(day.year, day.month, day.day + 1)) {
      if (!weekdays.contains(day.weekday)) continue;
      entries.add((
        date: day,
        shift: shiftFromInput(
          calc,
          day: day,
          workplaceId: d.workplaceId,
          manualName: d.manualName,
          hourlyWage: d.hourlyWage,
          breakMinutes: d.breakMinutes,
          start: d.start,
          end: d.end,
        ),
      ));
    }
    ref
        .read(undoProvider.notifier)
        .offer('${entries.length}件のシフトを追加しました', () => ref.read(calendarLinkedActionsProvider).addShiftsBulk(entries));
    return null;
  }
}
