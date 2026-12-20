// 💡 端末ごとの設定（家計データではない。書き出し・ドライブ同期に入れない）の窓口（Phase 5-6a・5-6c で設定の画面の項目を足した）。
//   ・画面（ViewModel）はこの Provider だけを見る。値が変わったときだけ知らせる（== で比べる）
//   ・使う側は要る項目だけを select で見る（別の設定が変わっただけで描き直さない）
//   ⚠️ 移行中の橋渡し: 中身は AppState の項目を写し、変更も AppState を通す（保存の仕方＝端末の保存・false も失敗、は今のまま）。
//     Phase 5-7 で端末の設定を AppState の外へ出すときに、実装だけを差し替える（画面と ViewModel は変えない）
import 'package:flutter/foundation.dart' show immutable;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app_state.dart';
import 'providers.dart';

@immutable
class DeviceSettings {
  const DeviceSettings({
    required this.showWalletCash,
    required this.showMonthAfterNext,
    this.backgroundTheme = 'pink',
    this.shiftReminder = ShiftReminder.calendarDefault,
    this.shortfallAlerts = true,
    this.autoBackupEnabled = true,
    this.lastAutoBackupAt,
  });

  /// 財布の現金を出すか（口座の予想には、どちらでも入れない）
  final bool showWalletCash;

  /// 翌々月末の見込みを出すか
  final bool showMonthAfterNext;

  /// アプリの背景（lib/background_themes.dart のキー）
  final String backgroundTheme;

  /// シフトの通知（カレンダーの予定の通知として届く）
  final ShiftReminder shiftReminder;

  /// 残高不足の見込みをカレンダーの通知で知らせるか
  final bool shortfallAlerts;

  /// 自動バックアップ（端末アプリ版だけ。1 日 1 回アプリの中へ）
  final bool autoBackupEnabled;

  /// 最後に自動バックアップした時刻（まだなら null）
  final DateTime? lastAutoBackupAt;

  factory DeviceSettings.of(AppState app) => DeviceSettings(
        showWalletCash: app.showWalletCash,
        showMonthAfterNext: app.showMonthAfterNext,
        backgroundTheme: app.backgroundTheme,
        shiftReminder: app.shiftReminder,
        shortfallAlerts: app.shortfallAlerts,
        autoBackupEnabled: app.autoBackupEnabled,
        lastAutoBackupAt: app.lastAutoBackupAt,
      );

  @override
  bool operator ==(Object other) =>
      other is DeviceSettings &&
      other.showWalletCash == showWalletCash &&
      other.showMonthAfterNext == showMonthAfterNext &&
      other.backgroundTheme == backgroundTheme &&
      other.shiftReminder == shiftReminder &&
      other.shortfallAlerts == shortfallAlerts &&
      other.autoBackupEnabled == autoBackupEnabled &&
      other.lastAutoBackupAt == lastAutoBackupAt;

  @override
  int get hashCode => Object.hash(showWalletCash, showMonthAfterNext, backgroundTheme, shiftReminder, shortfallAlerts,
      autoBackupEnabled, lastAutoBackupAt);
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

  AppState get _app => ref.read(appStateProvider);

  Future<void> setShowWalletCash(bool on) => _app.setShowWalletCash(on);

  Future<void> setShowMonthAfterNext(bool on) => _app.setShowMonthAfterNext(on);

  Future<void> setBackgroundTheme(String key) => _app.setBackgroundTheme(key);

  /// 変えたら、まだ始まっていないシフトのカレンダーの予定を書き直す（AppState のまま）
  Future<void> setShiftReminder(ShiftReminder mode) => _app.setShiftReminder(mode);

  /// 変えたら、残高不足の見込みの予定を書き直す（AppState のまま）
  Future<void> setShortfallAlerts(bool on) => _app.setShortfallAlerts(on);

  Future<void> setAutoBackupEnabled(bool on) => _app.setAutoBackupEnabled(on);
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
