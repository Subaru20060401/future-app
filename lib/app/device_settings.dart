// 💡 端末ごとの設定（家計データではない。書き出し・ドライブ同期に入れない）の窓口（Phase 5-6a・5-6c で設定の画面の項目を足した）。
//   ・画面（ViewModel）はこの Provider だけを見る。値が変わったときだけ知らせる（== で比べる）
//   ・使う側は要る項目だけを select で見る（別の設定が変わっただけで描き直さない）
//   ・値と保存の持ち主は DeviceSettingsStore（5-7a で AppState から移した）。作るのは家計の部品をまとめる側（HouseholdSession）。
//     変えたあとにカレンダーを書き直す・自動バックアップを試す設定は、まとめる側を通す（5-7b）
import 'package:flutter/foundation.dart' show ChangeNotifier, immutable, visibleForTesting;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../domain/household/household_codec.dart' show StoredValues;
import '../domain/rules/calendar_reminders.dart';
import 'home_layout.dart';
import 'household_session.dart';
import 'providers.dart';

/// バックアップの案内を、閉じてから（書き出してから）次に出すまでの日数
const int kBackupHintDays = 30;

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
    this.homeLayout = HomeLayout.initial,
    this.backupHintHiddenUntil,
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

  /// ホームの並び・表示
  final HomeLayout homeLayout;

  /// バックアップの案内（ホーム）を、この日の前まで出さない（まだ一度も閉じていなければ null）
  final DateTime? backupHintHiddenUntil;

  /// まだ何も保存していない端末の値（以前の AppState の初期値と同じ）
  static const initial = DeviceSettings(showWalletCash: true, showMonthAfterNext: true);

  DeviceSettings copyWith({
    bool? showWalletCash,
    bool? showMonthAfterNext,
    String? backgroundTheme,
    ShiftReminder? shiftReminder,
    bool? shortfallAlerts,
    bool? autoBackupEnabled,
    DateTime? lastAutoBackupAt,
    HomeLayout? homeLayout,
    DateTime? backupHintHiddenUntil,
  }) =>
      DeviceSettings(
        showWalletCash: showWalletCash ?? this.showWalletCash,
        showMonthAfterNext: showMonthAfterNext ?? this.showMonthAfterNext,
        backgroundTheme: backgroundTheme ?? this.backgroundTheme,
        shiftReminder: shiftReminder ?? this.shiftReminder,
        shortfallAlerts: shortfallAlerts ?? this.shortfallAlerts,
        autoBackupEnabled: autoBackupEnabled ?? this.autoBackupEnabled,
        lastAutoBackupAt: lastAutoBackupAt ?? this.lastAutoBackupAt,
        homeLayout: homeLayout ?? this.homeLayout,
        backupHintHiddenUntil: backupHintHiddenUntil ?? this.backupHintHiddenUntil,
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
      other.lastAutoBackupAt == lastAutoBackupAt &&
      other.homeLayout == homeLayout &&
      other.backupHintHiddenUntil == backupHintHiddenUntil;

  @override
  int get hashCode => Object.hash(showWalletCash, showMonthAfterNext, backgroundTheme, shiftReminder, shortfallAlerts,
      autoBackupEnabled, lastAutoBackupAt, homeLayout, backupHintHiddenUntil);
}

/// 💡 端末ごとの設定の持ち主（Phase 5-7a で AppState から移した。読み方・保存のキー・失敗の扱いは以前と同じ）。
///   ・読むのは起動時の読込の中（端末の保存データ。家計データと同じ読み口）
///   ・⚠️ 保存に失敗しても（false も）値は変えたまま進め、知らせる。続きの処理（画面の更新・カレンダーの書き直し）を
///     止めない。保存できていなければ次の起動で前の値に戻る（以前と同じ）
///   ・変えたあとの外への処理（カレンダーの書き直し・自動バックアップ）は呼び出し側が行う（この部品は値と保存だけ）
class DeviceSettingsStore extends ChangeNotifier {
  /// [_put]: 端末の保存（HouseholdStore.putDeviceValue。false も失敗）
  DeviceSettingsStore(this._put);

  final Future<void> Function(String key, Object value) _put;

  DeviceSettings _value = DeviceSettings.initial;
  DeviceSettings get value => _value;

  // 保存のキー（以前と同じ。家計データではないので書き出し・ドライブ同期に入らない）
  static const kShiftReminder = 'saved_shift_reminder';
  static const kShortfallAlerts = 'saved_shortfall_alerts';
  static const kAutoBackupEnabled = 'saved_auto_backup_enabled';
  static const kShowMonthAfterNext = 'saved_show_month_after_next';
  static const kShowWalletCash = 'saved_show_wallet_cash';
  static const kBackgroundTheme = 'saved_background_theme';
  static const kLastAutoBackupAt = 'saved_last_backup_at';
  static const kHomeLayout = 'local_home_layout';
  static const kBackupHintHiddenUntil = 'local_backup_hint_hidden_until';

  /// 起動時の読込（以前の AppState._loadDataInner と同じ読み方・既定値）
  void load(StoredValues pv) {
    final reminderIdx = pv.getInt(kShiftReminder);
    final lba = pv.getString(kLastAutoBackupAt);
    _value = DeviceSettings(
      shiftReminder: reminderIdx != null && reminderIdx >= 0 && reminderIdx < ShiftReminder.values.length
          ? ShiftReminder.values[reminderIdx]
          : ShiftReminder.calendarDefault,
      shortfallAlerts: pv.getBool(kShortfallAlerts) ?? true,
      autoBackupEnabled: pv.getBool(kAutoBackupEnabled) ?? true,
      showMonthAfterNext: pv.getBool(kShowMonthAfterNext) ?? true,
      showWalletCash: pv.getBool(kShowWalletCash) ?? true,
      backgroundTheme: pv.getString(kBackgroundTheme) ?? 'pink',
      lastAutoBackupAt: lba != null && lba.isNotEmpty ? DateTime.tryParse(lba) : null,
      homeLayout: HomeLayout.decode(pv.getString(kHomeLayout)),
      backupHintHiddenUntil: DateTime.tryParse(pv.getString(kBackupHintHiddenUntil) ?? ''),
    );
    notifyListeners();
  }

  /// テストの準備（保存しない）
  @visibleForTesting
  void debugReplace(DeviceSettings v) {
    _value = v;
    notifyListeners();
  }

  Future<void> setShowWalletCash(bool on) => _set(_value.copyWith(showWalletCash: on), kShowWalletCash, on);

  Future<void> setShowMonthAfterNext(bool on) =>
      _set(_value.copyWith(showMonthAfterNext: on), kShowMonthAfterNext, on);

  Future<void> setBackgroundTheme(String key) => _set(_value.copyWith(backgroundTheme: key), kBackgroundTheme, key);

  Future<void> setShiftReminder(ShiftReminder mode) =>
      _set(_value.copyWith(shiftReminder: mode), kShiftReminder, mode.index);

  Future<void> setShortfallAlerts(bool on) => _set(_value.copyWith(shortfallAlerts: on), kShortfallAlerts, on);

  Future<void> setAutoBackupEnabled(bool on) => _set(_value.copyWith(autoBackupEnabled: on), kAutoBackupEnabled, on);

  Future<void> setHomeLayout(HomeLayout v) => _set(_value.copyWith(homeLayout: v), kHomeLayout, v.encode());

  Future<void> setBackupHintHiddenUntil(DateTime at) =>
      _set(_value.copyWith(backupHintHiddenUntil: at), kBackupHintHiddenUntil, at.toIso8601String());

  /// 自動バックアップを書いた時刻を残す
  Future<void> recordAutoBackup(DateTime at) =>
      _set(_value.copyWith(lastAutoBackupAt: at), kLastAutoBackupAt, at.toIso8601String());

  Future<void> _set(DeviceSettings next, String key, Object stored) async {
    _value = next;
    try {
      await _put(key, stored);
    } catch (_) {}
    notifyListeners();
  }
}

/// 端末ごとの設定の持ち主（家計の部品をまとめる側が作る）
final deviceSettingsStoreProvider =
    Provider<DeviceSettingsStore>((ref) => ref.watch(householdSessionProvider).deviceSettings);

final deviceSettingsProvider = NotifierProvider<DeviceSettingsNotifier, DeviceSettings>(DeviceSettingsNotifier.new);

class DeviceSettingsNotifier extends Notifier<DeviceSettings> {
  @override
  DeviceSettings build() {
    final store = ref.watch(deviceSettingsStoreProvider);
    void onChange() => state = store.value;
    store.addListener(onChange);
    ref.onDispose(() => store.removeListener(onChange));
    return store.value;
  }

  DeviceSettingsStore get _store => ref.read(deviceSettingsStoreProvider);
  HouseholdSession get _session => ref.read(householdSessionProvider);

  Future<void> setShowWalletCash(bool on) => _store.setShowWalletCash(on);

  Future<void> setShowMonthAfterNext(bool on) => _store.setShowMonthAfterNext(on);

  Future<void> setBackgroundTheme(String key) => _store.setBackgroundTheme(key);

  Future<void> setHomeLayout(HomeLayout v) => _store.setHomeLayout(v);

  /// バックアップの案内を、しばらく出さない（閉じた・ファイルに書き出した）
  Future<void> snoozeBackupHint() {
    final now = ref.read(clockProvider)();
    return _store.setBackupHintHiddenUntil(DateTime(now.year, now.month, now.day + kBackupHintDays));
  }

  // 💡 下の 3 つは変えたあとの外への処理（カレンダーの書き直し・自動バックアップ）があるので、家計の部品をまとめる側を通す

  /// 変えたら、まだ始まっていないシフトのカレンダーの予定を書き直す
  Future<void> setShiftReminder(ShiftReminder mode) => _session.setShiftReminder(mode);

  /// 変えたら、残高不足の見込みの予定を書き直す
  Future<void> setShortfallAlerts(bool on) => _session.setShortfallAlerts(on);

  /// ON にしたら、その場で自動バックアップを試す
  Future<void> setAutoBackupEnabled(bool on) => _session.setAutoBackupEnabled(on);
}

/// 保存データを読み終えたか（読み終えるまでホームは金額を出さない。0 円から動いて見えないように）
/// 💡 家計の部品をまとめる側（HouseholdSession.isLoaded）を写す
final householdLoadedProvider = NotifierProvider<HouseholdLoadedNotifier, bool>(HouseholdLoadedNotifier.new);

class HouseholdLoadedNotifier extends Notifier<bool> {
  @override
  bool build() {
    final session = ref.watch(householdSessionProvider);
    void onChange() => state = session.isLoaded;
    session.addListener(onChange);
    ref.onDispose(() => session.removeListener(onChange));
    return session.isLoaded;
  }
}
