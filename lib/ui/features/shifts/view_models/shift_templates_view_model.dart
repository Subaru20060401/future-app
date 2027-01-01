// 💡 「履歴から追加」の ViewModel（Phase 5-4b）。過去のシフトから定型（勤務先＋時刻＋休憩）を新しい順に出し、
//   1 回押すとその日に足す（カレンダーにも書くので calendarLinkedActionsProvider）。
import 'package:flutter/foundation.dart' show immutable;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/providers.dart';
import '../../../../app/undo.dart';
import 'shift_form_view_model.dart';

/// 定型 1 つ（表示に要る値だけ）
@immutable
class ShiftTemplateRow {
  const ShiftTemplateRow({
    required this.workplaceId,
    required this.workplace,
    required this.colorValue,
    required this.hourlyWage,
    required this.start,
    required this.end,
    required this.breakMinutes,
  });

  final String? workplaceId;
  final String workplace;

  /// 勤務先の色。勤務先が無い（手動・消した）ときは null（色は View が決める）
  final int? colorValue;
  final int hourlyWage;
  final ClockTime start;
  final ClockTime end;
  final int breakMinutes;

  @override
  bool operator ==(Object other) =>
      other is ShiftTemplateRow &&
      other.workplaceId == workplaceId &&
      other.workplace == workplace &&
      other.colorValue == colorValue &&
      other.hourlyWage == hourlyWage &&
      other.start == start &&
      other.end == end &&
      other.breakMinutes == breakMinutes;

  @override
  int get hashCode => Object.hash(workplaceId, workplace, colorValue, hourlyWage, start, end, breakMinutes);
}

final shiftTemplatesViewModelProvider =
    NotifierProvider.autoDispose<ShiftTemplatesViewModel, List<ShiftTemplateRow>>(ShiftTemplatesViewModel.new);

class ShiftTemplatesViewModel extends Notifier<List<ShiftTemplateRow>> {
  @override
  List<ShiftTemplateRow> build() {
    final calc = ref.watch(householdCalcProvider);
    return [
      for (final t in calc.recentShiftTemplates())
        ShiftTemplateRow(
          workplaceId: t.workplaceId,
          workplace: t.workplace,
          colorValue: calc.income.workplaceById(t.workplaceId)?.colorValue,
          hourlyWage: t.hourlyWage,
          start: (hour: t.startHour, minute: t.startMinute),
          end: (hour: t.endHour, minute: t.endMinute),
          breakMinutes: t.breakMinutes,
        ),
    ];
  }

  /// 定型を [day] に足す（時給は定型のまま。勤務先が今もあれば手当はその日の給料の期間から）
  void addFrom(ShiftTemplateRow t, DateTime day) {
    final d = DateTime(day.year, day.month, day.day);
    final shift = shiftFromInput(
      ref.read(householdCalcProvider),
      day: d,
      workplaceId: t.workplaceId,
      manualName: t.workplace,
      hourlyWage: t.hourlyWage,
      breakMinutes: t.breakMinutes,
      start: t.start,
      end: t.end,
    );
    ref
        .read(undoProvider.notifier)
        .offer('「${shift.workplace}」のシフトを追加しました', () => ref.read(calendarLinkedActionsProvider).addShift(d, shift));
  }
}
