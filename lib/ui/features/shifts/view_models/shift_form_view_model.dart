// 💡 シフトの入力（追加・編集）の ViewModel（Phase 5-4b）。形は予定の編集と同じ
//   （入力中の値は View の State。ここは最初の値・時給の自動入力・保存）。
//   保存はカレンダーにも書くので calendarLinkedActionsProvider を通す。
import 'package:flutter/foundation.dart' show immutable, listEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/providers.dart';
import '../../../../app/undo.dart';
import '../../../../domain/household/household_calc.dart';
import '../../../../domain/models/shift.dart';
import '../../../../domain/rules/date_keys.dart';
import '../../../../domain/rules/value_limits.dart';

/// 時刻（時・分）。画面の TimeOfDay と行き来する（ViewModel は material を import しない）
typedef ClockTime = ({int hour, int minute});

/// 勤務先の選択肢（表示に要る値だけ。モデルを画面に渡さない）
@immutable
class WorkplaceChoice {
  const WorkplaceChoice({required this.id, required this.name, required this.colorValue});

  final String id;
  final String name;
  final int colorValue;

  @override
  bool operator ==(Object other) =>
      other is WorkplaceChoice && other.id == id && other.name == name && other.colorValue == colorValue;

  @override
  int get hashCode => Object.hash(id, name, colorValue);
}

/// シフトを入れる勤務先の選択肢。退職済みの勤務先は出さない（[editing]＝編集中のシフトの勤務先だけは、選んだまま残す）
List<WorkplaceChoice> workplaceChoicesOf(HouseholdCalc calc, {String? editing}) => [
      for (final w in calc.workplaces)
        if (!w.isRetired || w.id == editing)
          WorkplaceChoice(id: w.id, name: w.isRetired ? '${w.name}（退職済み）' : w.name, colorValue: w.colorValue),
    ];

/// 入力の値から保存するシフトを作る（追加・編集・繰り返し・履歴から、で同じ決まり）。
///   ・終わりが始まりより前なら翌日（日をまたぐ勤務）
///   ・勤務先を選んだら、その日の給料の期間をスナップショット（時給は入力を優先）。選ばなければ手動の名前と時給だけ
ShiftData shiftFromInput(
  HouseholdCalc calc, {
  required DateTime day,
  required String? workplaceId,
  required String manualName,
  required int hourlyWage,
  required int breakMinutes,
  required ClockTime start,
  required ClockTime end,
}) {
  final s = DateTime(day.year, day.month, day.day, start.hour, start.minute);
  var e = DateTime(day.year, day.month, day.day, end.hour, end.minute);
  if (e.isBefore(s)) e = e.add(const Duration(days: 1)); // 翌日跨ぎ
  final w = calc.income.workplaceById(workplaceId);
  return w != null
      ? calc.income.buildShiftFromWorkplace(w, day, s, e, breakMinutes: breakMinutes, overrideWage: hourlyWage)
      : ShiftData(workplace: manualName, hourlyWage: hourlyWage, start: s, end: e, breakMinutes: breakMinutes);
}

/// 時給・休憩の欄を読む（空欄は 0）。読めない・範囲の外なら [problem]（保存しない）
/// ⚠️ 以前は「1,200」のように読めない時給が、黙って 0 円で保存されていた
({int hourlyWage, int breakMinutes, String? problem}) readShiftNumbers(String wageText, String breakText) {
  final wage = readYenInput(wageText, label: '時給', empty: 0);
  final rest = readBreakInput(breakText);
  return (hourlyWage: wage.value ?? 0, breakMinutes: rest.value ?? 0, problem: wage.problem ?? rest.problem);
}

/// シフトの入力の値
@immutable
class ShiftDraft {
  const ShiftDraft({
    required this.workplaceId,
    required this.manualName,
    required this.hourlyWage,
    required this.breakMinutes,
    required this.start,
    required this.end,
  });

  /// null＝手動（その他）
  final String? workplaceId;
  final String manualName;
  final int hourlyWage;
  final int breakMinutes;
  final ClockTime start;
  final ClockTime end;

  @override
  bool operator ==(Object other) =>
      other is ShiftDraft &&
      other.workplaceId == workplaceId &&
      other.manualName == manualName &&
      other.hourlyWage == hourlyWage &&
      other.breakMinutes == breakMinutes &&
      other.start == start &&
      other.end == end;

  @override
  int get hashCode => Object.hash(workplaceId, manualName, hourlyWage, breakMinutes, start, end);
}

@immutable
class ShiftFormState {
  const ShiftFormState({required this.isNew, required this.found, required this.initial, required this.workplaces});

  final bool isNew;

  /// 編集するシフトが見つかったか（開いている間に消えたら false。保存しない）
  final bool found;
  final ShiftDraft initial;
  final List<WorkplaceChoice> workplaces;

  @override
  bool operator ==(Object other) =>
      other is ShiftFormState &&
      other.isNew == isNew &&
      other.found == found &&
      other.initial == initial &&
      listEquals(other.workplaces, workplaces);

  @override
  int get hashCode => Object.hash(isNew, found, initial, Object.hashAll(workplaces));
}

/// 引数: 勤務日（編集はそのシフトの日）と、編集するシフトの ID（null＝新規）
/// ⚠️ 「その日の何番目か」では渡さない。開いている間に並びが変わると、別のシフトを書き換えて給料の見込みが狂う
typedef ShiftFormArgs = ({DateTime day, String? id});

/// 画面を閉じたら捨てる（autoDispose。画面は build で watch して保つ）
final shiftFormViewModelProvider =
    NotifierProvider.autoDispose.family<ShiftFormViewModel, ShiftFormState, ShiftFormArgs>(ShiftFormViewModel.new);

class ShiftFormViewModel extends Notifier<ShiftFormState> {
  ShiftFormViewModel(this.args);

  final ShiftFormArgs args;

  DateTime get _day => DateTime(args.day.year, args.day.month, args.day.day);

  @override
  ShiftFormState build() {
    final calc = ref.watch(householdCalcProvider);
    final existing = _find(calc);
    final workplaces = workplaceChoicesOf(calc, editing: existing?.workplaceId);
    final ShiftDraft initial;
    if (existing != null) {
      // ⚠️ 勤務先は、そのシフトの勤務先が今もあるときだけ選ぶ。以前は手動で入れたシフト（勤務先なし）を編集すると
      //   先頭の勤務先が選ばれていて、そのまま保存するとその勤務先のシフトに変わっていた（名前・手当が入れ替わる）。
      //   消した勤務先のシフトも手動として開く（以前は一覧に無い勤務先を選んだ状態で開いていた）
      final wpId = workplaces.any((w) => w.id == existing.workplaceId) ? existing.workplaceId : null;
      initial = ShiftDraft(
        workplaceId: wpId,
        manualName: existing.workplace,
        hourlyWage: existing.hourlyWage,
        breakMinutes: existing.breakMinutes,
        start: (hour: existing.start.hour, minute: existing.start.minute),
        end: (hour: existing.end.hour, minute: existing.end.minute),
      );
    } else {
      // 新規: 先頭の勤務先と、その日の時給から（勤務先が無ければ手動・1,000 円）
      final wpId = workplaces.isEmpty ? null : workplaces.first.id;
      initial = ShiftDraft(
        workplaceId: wpId,
        manualName: 'バイト',
        hourlyWage: _wageOf(calc, wpId) ?? 1000,
        breakMinutes: 60,
        start: (hour: 9, minute: 0),
        end: (hour: 17, minute: 0),
      );
    }
    return ShiftFormState(
      isNew: args.id == null,
      found: args.id == null || existing != null,
      initial: initial,
      workplaces: workplaces,
    );
  }

  // 編集するシフトが、いま何番目にあるか（新規・もう無ければ null）
  int? _indexOf(HouseholdCalc calc) {
    if (args.id == null) return null;
    final i = (calc.shifts[dayKey(_day)] ?? const <ShiftData>[]).indexWhere((s) => s.id == args.id);
    return i < 0 ? null : i;
  }

  ShiftData? _find(HouseholdCalc calc) {
    final i = _indexOf(calc);
    return i == null ? null : calc.shifts[dayKey(_day)]![i];
  }

  int? _wageOf(HouseholdCalc calc, String? workplaceId) {
    final w = calc.income.workplaceById(workplaceId);
    if (w == null) return null;
    return calc.income.wagePeriodFor(w, _day)?.hourlyWage;
  }

  /// 勤務先を選び直したときの時給（その日の給料の期間）。勤務先・期間が無ければ null（欄はそのまま）
  int? wageFor(String? workplaceId) => _wageOf(ref.read(householdCalcProvider), workplaceId);

  /// 保存する（新規は足す・編集は置き換える。カレンダーにも書く）。編集するシフトがもう無ければ、何もせず理由を返す
  String? save(ShiftDraft d) {
    final calc = ref.read(householdCalcProvider);
    var shift = shiftFromInput(
      calc,
      day: _day,
      workplaceId: d.workplaceId,
      manualName: d.manualName,
      hourlyWage: d.hourlyWage,
      breakMinutes: d.breakMinutes,
      start: d.start,
      end: d.end,
    );
    final actions = ref.read(calendarLinkedActionsProvider);
    if (args.id == null) {
      actions.addShift(_day, shift);
      return null;
    }
    final i = _indexOf(calc);
    if (i == null) return 'このシフトは削除されています';
    // ⚠️ 勤務先が見つからないシフト（勤務先を消した・以前の記録）は手動として開く。勤務先を選び直していなければ、
    //   手当と元の勤務先の記録は残す（以前は開いて保存しただけで消え、給料が減り、「勤務先が見つからないシフト」からも外れた）
    final old = calc.shifts[dayKey(_day)]![i];
    if (d.workplaceId == null && calc.income.workplaceById(old.workplaceId) == null) {
      shift = old.copyWith(
          workplace: shift.workplace,
          hourlyWage: shift.hourlyWage,
          start: shift.start,
          end: shift.end,
          breakMinutes: shift.breakMinutes);
    }
    ref
        .read(undoProvider.notifier)
        .offer('「${shift.workplace}」のシフトを変更しました', () => actions.updateShift(dayKey(_day), i, shift));
    return null;
  }
}
