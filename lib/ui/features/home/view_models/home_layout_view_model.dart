// 💡 ホームの並び・表示の ViewModel（Phase 7f）。並びは端末ごとの設定（lib/app/home_layout.dart）
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/device_settings.dart';
import '../../../../app/home_layout.dart';
import 'home_notices_view_model.dart';

export '../../../../app/home_layout.dart' show HomeLayout, HomePlace, HomeSection;

final homeLayoutProvider =
    Provider.autoDispose<HomeLayout>((ref) => ref.watch(deviceSettingsProvider.select((s) => s.homeLayout)));

/// 「確認待ち」をいつもの場所に出していないときの、見込みの金額に関わる確認待ちの件数。
/// ⚠️ 答えないと見込みが正しくならないので、並びで隠していても上に出す
final hiddenDecisionsProvider = Provider.autoDispose<int>((ref) {
  if (ref.watch(homeLayoutProvider).placeOf(HomeSection.notices) == HomePlace.shown) return 0;
  return ref.watch(homeNoticesProvider).rows.where((r) => r.kind.changesForecast).length;
});

final homeLayoutActionsProvider = Provider<HomeLayoutActions>(HomeLayoutActions.new);

class HomeLayoutActions {
  HomeLayoutActions(this._ref);
  final Ref _ref;

  HomeLayout get _now => _ref.read(deviceSettingsProvider).homeLayout;
  Future<void> _save(HomeLayout v) => _ref.read(deviceSettingsProvider.notifier).setHomeLayout(v);

  Future<void> move(HomeSection section, HomePlace place, [int? index]) => _save(_now.move(section, place, index));
  Future<void> setMoreOpen(bool open) => _save(_now.withMoreOpen(open));
  Future<void> reset() => _save(HomeLayout.initial);
}
