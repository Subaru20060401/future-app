// 💡 勤務先の一覧の ViewModel（Phase 5-2）。並びは登録した順（今の画面と同じ）。
import 'package:flutter/foundation.dart' show immutable, listEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/providers.dart';
import '../../../../domain/models/workplace.dart';

@immutable
class WorkplaceRow {
  const WorkplaceRow({required this.id, required this.name, required this.colorValue, required this.subtitle});

  final String id;
  final String name;
  final int colorValue;
  final String? subtitle; // 「ジャンル / 場所」。どちらも空なら null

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
  const WorkplaceListViewState(this.rows);

  final List<WorkplaceRow> rows;

  @override
  bool operator ==(Object other) => other is WorkplaceListViewState && listEquals(other.rows, rows);

  @override
  int get hashCode => Object.hashAll(rows);
}

final workplaceListViewModelProvider =
    NotifierProvider<WorkplaceListViewModel, WorkplaceListViewState>(WorkplaceListViewModel.new);

class WorkplaceListViewModel extends Notifier<WorkplaceListViewState> {
  @override
  WorkplaceListViewState build() {
    final calc = ref.watch(householdCalcProvider);
    return WorkplaceListViewState([
      for (final w in calc.workplaces)
        WorkplaceRow(
          id: w.id,
          name: w.name,
          colorValue: w.colorValue,
          subtitle: _subtitleOf(w),
        ),
    ]);
  }

  static String? _subtitleOf(Workplace w) {
    final parts = [w.genre, w.location].where((e) => e.isNotEmpty);
    return parts.isEmpty ? null : parts.join(' / ');
  }

  /// ⚠️ 移行の途中だけ: 編集画面（workplace_edit_screen.dart）はまだ Workplace を受け取る形なので、
  ///   開くときにだけ渡す。編集画面を ViewModel にしたら（5-3）消す。中身は書き換えない（保存は Repository）
  Workplace? workplaceForEdit(String id) => ref.read(householdCalcProvider).income.workplaceById(id);
}
