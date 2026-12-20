// 💡 端末ごとの設定（家計データではない。書き出し・ドライブ同期に入れない）の窓口（Phase 5-6a）。
//   ・画面（ViewModel）はこの Provider だけを見る。値が変わったときだけ知らせる（== で比べる）
//   ⚠️ 移行中の橋渡し: 中身は AppState の項目を写し、変更も AppState を通す（保存の仕方＝端末の保存・false も失敗、は今のまま）。
//     Phase 5-7 で端末の設定を AppState の外へ出すときに、実装だけを差し替える（画面と ViewModel は変えない）
import 'package:flutter/foundation.dart' show immutable;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app_state.dart';
import 'providers.dart';

@immutable
class DeviceSettings {
  const DeviceSettings({required this.showWalletCash, required this.showMonthAfterNext});

  /// 財布の現金を出すか（口座の予想には、どちらでも入れない）
  final bool showWalletCash;

  /// 翌々月末の見込みを出すか
  final bool showMonthAfterNext;

  factory DeviceSettings.of(AppState app) =>
      DeviceSettings(showWalletCash: app.showWalletCash, showMonthAfterNext: app.showMonthAfterNext);

  @override
  bool operator ==(Object other) =>
      other is DeviceSettings && other.showWalletCash == showWalletCash && other.showMonthAfterNext == showMonthAfterNext;

  @override
  int get hashCode => Object.hash(showWalletCash, showMonthAfterNext);
}

final deviceSettingsProvider = NotifierProvider<DeviceSettingsNotifier, DeviceSettings>(DeviceSettingsNotifier.new);

class DeviceSettingsNotifier extends Notifier<DeviceSettings> {
  @override
  DeviceSettings build() {
    final app = ref.watch(appStateProvider);
    void onChange() => state = DeviceSettings.of(app);
    app.addListener(onChange);
    ref.onDispose(() => app.removeListener(onChange));
    return DeviceSettings.of(app);
  }

  Future<void> setShowWalletCash(bool on) => ref.read(appStateProvider).setShowWalletCash(on);

  Future<void> setShowMonthAfterNext(bool on) => ref.read(appStateProvider).setShowMonthAfterNext(on);
}

/// 保存データを読み終えたか（読み終えるまでホームは金額を出さない。0 円から動いて見えないように）
/// ⚠️ 移行中の橋渡し（AppState.isLoaded を写す）。Phase 5-7 で起動の手順を移すときに差し替える
final householdLoadedProvider = NotifierProvider<HouseholdLoadedNotifier, bool>(HouseholdLoadedNotifier.new);

class HouseholdLoadedNotifier extends Notifier<bool> {
  @override
  bool build() {
    final app = ref.watch(appStateProvider);
    void onChange() => state = app.isLoaded;
    app.addListener(onChange);
    ref.onDispose(() => app.removeListener(onChange));
    return app.isLoaded;
  }
}
