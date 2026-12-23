// 💡 勤務先の一覧の ViewModel（Phase 5-2）。並びは登録した順（今の画面と同じ）。退職済みは分けて出す。
//   以前の版で勤務先を削除して、つながりの切れたシフトもここに出す（どの勤務先かは本人が選ぶ。IncomeCalc.unlinkedShifts）
import 'package:flutter/foundation.dart' show immutable, listEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/providers.dart';
import '../../../../domain/income/income.dart' show UnlinkedShifts;
import '../../../../domain/models/workplace.dart';

export '../../../../domain/income/income.dart' show UnlinkedShifts;

@immutable
class WorkplaceRow {
  const WorkplaceRow({required this.id, required this.name, required this.colorValue, required this.subtitle});

  final String id;
  final String name;
  final int colorValue;
  final String? subtitle; // 「（退職済みの日 / ）ジャンル / 場所」。どれも無ければ null

  @override
  bool operator ==(Object other) =>
      other is WorkplaceRow &&
      other.id == id &&
      other.name == name &&
      other.colorValue == colorValue &&
      other.subtitle == subtitle;

  @override
  int get hashCode => Object.hash(id, name, colorValue, subtitle);
}

@immutable
class WorkplaceListViewState {
  const WorkplaceListViewState(this.rows, {this.retired = const [], this.unlinked = const []});

  /// 勤務中
  final List<WorkplaceRow> rows;

  /// 退職済み
  final List<WorkplaceRow> retired;

  /// 勤務先がもう無いシフトのまとまり（新しい順）
  final List<UnlinkedShifts> unlinked;

  @override
  bool operator ==(Object other) =>
      other is WorkplaceListViewState &&
      listEquals(other.rows, rows) &&
      listEquals(other.retired, retired) &&
      listEquals(other.unlinked, unlinked);

  @override
  int get hashCode => Object.hash(Object.hashAll(rows), Object.hashAll(retired), Object.hashAll(unlinked));
}

final workplaceListViewModelProvider =
    NotifierProvider<WorkplaceListViewModel, WorkplaceListViewState>(WorkplaceListViewModel.new);

class WorkplaceListViewModel extends Notifier<WorkplaceListViewState> {
  @override
  WorkplaceListViewState build() {
    final calc = ref.watch(householdCalcProvider);
    List<WorkplaceRow> rowsOf({required bool retired}) => [
          for (final w in calc.workplaces)
            if (w.isRetired == retired)
              WorkplaceRow(id: w.id, name: w.name, colorValue: w.colorValue, subtitle: _subtitleOf(w)),
        ];
    return WorkplaceListViewState(rowsOf(retired: false),
        retired: rowsOf(retired: true), unlinked: calc.income.unlinkedShifts);
  }

  /// つながりの切れたシフトを、選んだ勤務先につなぐ。つないだ件数を返す
  int link(UnlinkedShifts group, String workplaceId) =>
      ref.read(shiftRepositoryProvider).linkShifts(group.missingId, workplaceId);

  static String? _subtitleOf(Workplace w) {
    final parts = [
      if (w.retiredOn case final on?) '${on.year}/${on.month}/${on.day} に退職済み',
      ...[w.genre, w.location].where((e) => e.isNotEmpty),
    ];
    return parts.isEmpty ? null : parts.join(' / ');
  }
}
