// 💡 ホームの「見込みが変わった理由」（Phase 7c。設計 §9.1）。計算は lib/domain/forecast/forecast_change.dart。
//   ここは、変わった月と理由を画面の言葉にするだけ
import 'package:flutter/foundation.dart' show immutable, listEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/forecast_baseline.dart';
import '../../../../app/providers.dart';
import '../../../../domain/forecast/forecast_change.dart';
import '../../../../domain/rules/date_keys.dart';
import '../../../../money_format.dart';
import 'home_view_model.dart' show forecastCardProvider;

/// 理由の 1 行。[amount] は月末の見込みへの影響
typedef ChangeRow = ({String title, String detail, int amount});

/// 1 か月分。前回の記録にその月が無ければ [before] は null（比べられない）
@immutable
class MonthChangeState {
  const MonthChangeState({required this.month, required this.before, required this.after, required this.rows});

  final DateTime month;
  final int? before;
  final int after;
  final List<ChangeRow> rows;

  /// 前回との差（比べられなければ 0）
  int get amount => before == null ? 0 : after - before!;

  @override
  bool operator ==(Object other) =>
      other is MonthChangeState &&
      other.month == month &&
      other.before == before &&
      other.after == after &&
      listEquals(other.rows, rows);

  @override
  int get hashCode => Object.hash(month, before, after, Object.hashAll(rows));
}

@immutable
class ForecastChangeState {
  const ForecastChangeState({required this.since, required this.months, required this.seen});

  /// 前回の記録の日時
  final DateTime since;
  final List<MonthChangeState> months;

  /// いま見ている見込み（「確認した」で次の記録になる）。同じ内容なら作り直さないので、== では見ない
  final ForecastRecord seen;

  /// 月末の見込みが変わった月
  List<MonthChangeState> get changed => [for (final m in months) if (m.amount != 0) m];

  /// 月末は同じでも、打ち消し合う変更があったか
  bool get hasReasons => months.any((m) => m.rows.isNotEmpty);

  @override
  bool operator ==(Object other) =>
      other is ForecastChangeState && other.since == since && listEquals(other.months, months);

  @override
  int get hashCode => Object.hash(since, Object.hashAll(months));
}

/// 前回の記録が無ければ null
final forecastChangeProvider = Provider.autoDispose<ForecastChangeState?>((ref) {
  final before = ref.watch(forecastBaselineProvider);
  if (before == null) return null;
  final calc = ref.watch(householdCalcProvider);
  final now = calc.forecast.record();
  final settled = calc.forecast.settledKeys;
  return ForecastChangeState(
    since: before.at,
    seen: now,
    months: [
      for (final m in ref.watch(forecastCardProvider).months)
        switch (forecastChangeIn(m.month, before, now, settled: settled, cardName: calc.billing.resolveCardName)) {
          null => MonthChangeState(month: m.month, before: null, after: m.end, rows: const []),
          final c => MonthChangeState(month: m.month, before: c.before, after: c.after, rows: [for (final r in c.reasons) _rowOf(r)]),
        },
    ],
  );
});

ChangeRow _rowOf(ChangeReason r) {
  String signed(int? v) => yen(v ?? 0, signed: true);
  String day(DateTime? d) => d == null ? '' : monthDay(d);
  final where = switch (r.bill) {
    final b? => '${b.label}（${monthDay(b.date)} 引き落とし）',
    null => day(r.to ?? r.from),
  };
  final what = switch (r.kind) {
    ChangeKind.balance => '予想していた入出金のほかに、口座の残高が${r.amount > 0 ? '増えた' : '減った'}分',
    ChangeKind.added => '増えた',
    ChangeKind.removed => 'なくなった',
    ChangeKind.changed => '${signed(r.before)} → ${signed(r.after)}',
    ChangeKind.confirmed => '請求額が確定 ${signed(r.before)} → ${signed(r.after)}',
    ChangeKind.moved => '日付が ${day(r.from)} → ${day(r.to)} に変わった',
  };
  return (
    title: r.label,
    detail: where.isEmpty || r.kind == ChangeKind.moved ? what : '$where ・ $what',
    amount: r.amount,
  );
}

final forecastChangeActionsProvider = Provider<ForecastChangeActions>(ForecastChangeActions.new);

class ForecastChangeActions {
  ForecastChangeActions(this._ref);
  final Ref _ref;

  /// 見ている見込みを「確認した」にする（次からはこれと比べる）。残せなければ理由を返す
  Future<String?> confirm(ForecastChangeState seen) async {
    try {
      await _ref.read(forecastBaselineProvider.notifier).confirm(seen.seen);
      return null;
    } catch (_) {
      return '端末に記録できませんでした。もう一度お試しください';
    }
  }
}
