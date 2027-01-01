// 💡 収入・支出の推移（過去 6 か月）の ViewModel（Phase 5-2）。
//   収入はシフトからの給与の見込み、支出は利用月の支出（月ごとの支出詳細と同じ。予想のゲートは使わない）。
//   前月比（差額・割合）もここで出す（画面は言葉と色を付けるだけ）
import 'package:flutter/foundation.dart' show immutable, listEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/providers.dart';

typedef TrendMonth = ({DateTime month, int income, int expense});

/// 前月との差（[percent] は前月が 0 のとき null）
typedef MonthChange = ({int diff, int? percent});

MonthChange _changeOf(int cur, int prev) =>
    (diff: cur - prev, percent: prev == 0 ? null : ((cur - prev) / prev * 100).round());

@immutable
class TrendViewState {
  const TrendViewState({required this.months, required this.income, required this.expense});

  /// 古い順
  final List<TrendMonth> months;

  /// 最新の月と 1 つ前の月の差（月が 2 つ未満なら null）
  final MonthChange? income;
  final MonthChange? expense;

  @override
  bool operator ==(Object other) =>
      other is TrendViewState && listEquals(other.months, months) && other.income == income && other.expense == expense;

  @override
  int get hashCode => Object.hash(Object.hashAll(months), income, expense);
}

final trendViewModelProvider = NotifierProvider<TrendViewModel, TrendViewState>(TrendViewModel.new);

class TrendViewModel extends Notifier<TrendViewState> {
  static const int monthCount = 6;

  @override
  TrendViewState build() {
    final months = ref.watch(householdCalcProvider).monthlyTrend(monthCount);
    if (months.length < 2) return TrendViewState(months: months, income: null, expense: null);
    final cur = months.last;
    final prev = months[months.length - 2];
    return TrendViewState(
      months: months,
      income: _changeOf(cur.income, prev.income),
      expense: _changeOf(cur.expense, prev.expense),
    );
  }
}
