// 💡 ホームの「自由に使える金額」（Phase 7b。設計 §9.2・§15 A5）。計算は ForecastEngine.freeToSpendAhead。
//   ここは、その数字を安心して見せてよいかを、データの外のこと（保存・ドライブの競合）も合わせて決める
import 'package:flutter/foundation.dart' show immutable, listEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/household_status.dart';
import '../../../../app/providers.dart';
import '../../../../app/sync/sync_providers.dart';
import '../../../../domain/rules/value_limits.dart';
import 'home_view_model.dart' show kStaleBalanceDays;

@immutable
class FreeToSpendState {
  const FreeToSpendState({
    required this.free,
    required this.shortage,
    required this.reserve,
    required this.low,
    required this.freeWithoutExpectedIncome,
    required this.hasExpected,
    required this.cautions,
  });

  /// 自由に使える金額（0 以上）と、確保額に足りない分
  final int free, shortage;

  /// 確保しておきたい金額
  final int reserve;

  /// いちばん少なくなる日と、そのときの残高
  final ({DateTime date, int balance}) low;

  /// まだ確かでない入金（給料の見込みなど）が入らなかったときの額
  final int freeWithoutExpectedIncome;

  /// 確定していない入出金から計算しているか
  final bool hasExpected;

  /// 数字をそのまま信じてもらえない理由。空でなければ「参考」として控えめに出す
  final List<String> cautions;

  bool get isReference => cautions.isNotEmpty;

  @override
  bool operator ==(Object other) =>
      other is FreeToSpendState &&
      other.free == free &&
      other.shortage == shortage &&
      other.reserve == reserve &&
      other.low == low &&
      other.freeWithoutExpectedIncome == freeWithoutExpectedIncome &&
      other.hasExpected == hasExpected &&
      listEquals(other.cautions, cautions);

  @override
  int get hashCode =>
      Object.hash(free, shortage, reserve, low, freeWithoutExpectedIncome, hasExpected, Object.hashAll(cautions));
}

final freeToSpendProvider = Provider.autoDispose<FreeToSpendState>((ref) {
  final forecast = ref.watch(householdCalcProvider).forecast;
  final f = forecast.freeToSpendAhead();
  final days = forecast.daysSinceBalanceUpdate;
  return FreeToSpendState(
    free: f.free,
    shortage: f.shortage,
    reserve: f.reserve,
    low: f.low,
    freeWithoutExpectedIncome: f.freeWithoutExpectedIncome,
    hasExpected: f.hasExpected,
    cautions: [
      if (days == null) '口座の残高がまだ入力されていません',
      if (days != null && days >= kStaleBalanceDays) '口座の残高を入力してから $days 日たっています',
      if (f.needsReview) '金額が決まっていない引き落とし（要確認）があります',
      if (ref.watch(storageStatusProvider.select((s) => s.issue != null))) '端末への保存が終わっていません',
      if (ref.watch(syncStatusProvider.select((s) => s.choice != null))) '別の端末と内容が食い違っています（ドライブの同期）',
    ],
  );
});

final reserveActionsProvider = Provider<ReserveActions>(ReserveActions.new);

class ReserveActions {
  ReserveActions(this._ref);
  final Ref _ref;

  /// 確保しておきたい金額を決める（0 なら確保しない）。入力に問題があれば理由を返す（保存しない）
  String? setReserve(String text) {
    final r = readYenInput(text, label: '確保しておきたい金額');
    if (r.value case final v?) _ref.read(budgetRepositoryProvider).setReserve(v);
    return r.problem;
  }
}
