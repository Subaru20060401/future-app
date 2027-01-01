// 💡 設定の画面の ViewModel（Phase 5-6c）。
//   ・状態は端末の設定（deviceSettingsProvider）・ドライブ同期の記録（driveSyncSettingsProvider）・
//     カレンダーへの自動連携（家計の設定＝全端末で共有）を写した不変の値
//   ・操作は窓口（Gmail・ドライブ・端末の通知・カレンダーの書き出し）へ渡し、画面に出す言葉を返す
//   ⚠️ 確認（置き換える・上書きする）は画面で済ませてから呼ぶ。ここでは確認しない
import 'package:flutter/foundation.dart' show immutable;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../../app/device_notifications.dart';
import '../../../../app/device_settings.dart';
import '../../../../app/drive_link.dart';
import '../../../../app/providers.dart';
import '../../../../domain/rules/calendar_reminders.dart';
import '../../../../money_format.dart';

export '../../../../app/drive_link.dart' show DriveActionOutcome;
export '../../../../domain/rules/calendar_reminders.dart' show ShiftReminder;

final _monthDayTime = DateFormat('M/d HH:mm');

@immutable
class SettingsState {
  const SettingsState({
    required this.requireGoogleLogin,
    required this.driveSyncEnabled,
    required this.driveSyncedAt,
    required this.calendarAutoSync,
    required this.shiftReminder,
    required this.shortfallAlerts,
    required this.showMonthAfterNext,
    required this.showWalletCash,
    required this.backgroundTheme,
    required this.autoBackupEnabled,
    required this.lastAutoBackupAt,
  });

  final bool requireGoogleLogin;
  final bool driveSyncEnabled;
  final DateTime? driveSyncedAt;

  /// カレンダーへの自動連携（家計の設定。全端末で共有）
  final bool calendarAutoSync;
  final ShiftReminder shiftReminder;
  final bool shortfallAlerts;
  final bool showMonthAfterNext;
  final bool showWalletCash;
  final String backgroundTheme;
  final bool autoBackupEnabled;
  final DateTime? lastAutoBackupAt;

  /// ドライブ同期の行の説明
  String get driveSyncLabel => driveSyncEnabled
      ? '最終同期: ${driveSyncedAt == null ? 'まだ' : _monthDayTime.format(driveSyncedAt!)}'
      : 'iPhone・iPad・Macで同じデータを使う';

  /// 自動バックアップの行の説明
  String get autoBackupLabel =>
      lastAutoBackupAt != null ? '最終: ${_monthDayTime.format(lastAutoBackupAt!)}' : '1日1回、アプリ内に自動保存';

  @override
  bool operator ==(Object other) =>
      other is SettingsState &&
      other.requireGoogleLogin == requireGoogleLogin &&
      other.driveSyncEnabled == driveSyncEnabled &&
      other.driveSyncedAt == driveSyncedAt &&
      other.calendarAutoSync == calendarAutoSync &&
      other.shiftReminder == shiftReminder &&
      other.shortfallAlerts == shortfallAlerts &&
      other.showMonthAfterNext == showMonthAfterNext &&
      other.showWalletCash == showWalletCash &&
      other.backgroundTheme == backgroundTheme &&
      other.autoBackupEnabled == autoBackupEnabled &&
      other.lastAutoBackupAt == lastAutoBackupAt;

  @override
  int get hashCode => Object.hash(requireGoogleLogin, driveSyncEnabled, driveSyncedAt, calendarAutoSync, shiftReminder,
      shortfallAlerts, showMonthAfterNext, showWalletCash, backgroundTheme, autoBackupEnabled, lastAutoBackupAt);
}

final settingsProvider = Provider.autoDispose<SettingsState>((ref) {
  final device = ref.watch(deviceSettingsProvider);
  final drive = ref.watch(driveSyncSettingsProvider);
  // 💡 カレンダーへの自動連携は家計データ（取引でリビジョンが上がる）。リビジョンが変わったときだけ読み直す
  ref.watch(householdRevisionProvider);
  final calendarAutoSync = ref.watch(householdStoreProvider).state.calendarAutoSync;
  return SettingsState(
    requireGoogleLogin: drive.requireGoogleLogin,
    driveSyncEnabled: drive.enabled,
    driveSyncedAt: drive.syncedAt,
    calendarAutoSync: calendarAutoSync,
    shiftReminder: device.shiftReminder,
    shortfallAlerts: device.shortfallAlerts,
    showMonthAfterNext: device.showMonthAfterNext,
    showWalletCash: device.showWalletCash,
    backgroundTheme: device.backgroundTheme,
    autoBackupEnabled: device.autoBackupEnabled,
    lastAutoBackupAt: device.lastAutoBackupAt,
  );
});

/// シフト画像の読み取り（Gemini）の行の説明。キーを変えたシートを閉じたら作り直す（invalidate）
/// 💡 以前は設定の画面を描き直すまで前の説明のままだった
final geminiSummaryProvider = FutureProvider.autoDispose<String>((ref) async {
  final reader = ref.watch(shiftImageReaderProvider);
  if (!await reader.hasGeminiKey()) return 'APIキーとモデルの設定';
  return 'APIキー設定済み・モデル: ${await reader.geminiModel()}';
});

String shiftReminderLabel(ShiftReminder m) {
  switch (m) {
    case ShiftReminder.calendarDefault:
      return 'カレンダーの既定のまま';
    case ShiftReminder.none:
      return '通知しない';
    case ShiftReminder.hourBefore:
      return '開始の1時間前';
    case ShiftReminder.eveningBefore:
      return '前日の21時';
    case ShiftReminder.both:
      return '前日の21時と、開始の1時間前';
  }
}

/// Google の連携を求めた結果
enum GoogleConnectResult {
  connected,

  /// 連携できなかった（ポップアップが止められた・取り消した）
  failed,

  /// ページを移動して連携する途中（このあとページが切り替わるので、失敗を知らせない）
  redirecting,
}

/// 画面に出す一言（ok でなければ長めに出す）
typedef SettingsMessage = ({bool ok, String message});

final settingsActionsProvider = Provider<SettingsActions>(SettingsActions.new);

class SettingsActions {
  SettingsActions(this._ref);

  final Ref _ref;

  /// 端末の保存に失敗したとき（ドライブ同期の記録は false も失敗）
  static const saveFailedMessage = 'この端末に設定を保存できませんでした（次に開いたときは元の設定に戻ります）';

  // ───── Google 連携・ドライブ ─────

  /// 今 API を叩けなければ、この操作の中で連携を求める（押した操作の中で呼ぶ。ポップアップは操作中だけ開ける）
  Future<GoogleConnectResult> ensureGoogle() async {
    final r = await _ref.read(gmailLinkProvider).ensureConnected();
    if (r.ok) return GoogleConnectResult.connected;
    return r.redirecting ? GoogleConnectResult.redirecting : GoogleConnectResult.failed;
  }

  /// 起動時にログインを求めるか。保存できなければ理由を返す
  Future<String?> setRequireGoogleLogin(bool on) async {
    try {
      await _ref.read(driveSyncSettingsProvider.notifier).setRequireGoogleLogin(on);
      return null;
    } catch (_) {
      return saveFailedMessage;
    }
  }

  /// ドライブと同期するか。保存できなければ理由を返す（⚠️ そのときは続けて同期しない）
  /// 💡 以前は保存の失敗が例外のまま画面に届かず、ON にした直後の同期も黙って走らなかった
  Future<String?> setDriveSyncEnabled(bool on) async {
    try {
      await _ref.read(driveSyncSettingsProvider.notifier).setEnabled(on);
      return null;
    } catch (_) {
      return saveFailedMessage;
    }
  }

  Future<String> diagnoseDrive() => _ref.read(driveLinkProvider).diagnose();

  Future<DriveActionOutcome> replaceWithDrive() => _ref.read(driveLinkProvider).replaceWithDrive();

  Future<DriveActionOutcome> overwriteDrive() => _ref.read(driveLinkProvider).overwriteDrive();

  // ───── メール ─────

  /// カード利用のメールを取り込む（full: 過去 2 年分）。許可が無ければ、この操作の中で求めてからもう一度
  Future<String> fetchMails({bool full = false}) async {
    final link = _ref.read(gmailLinkProvider);
    final r = full ? await link.fetchAll() : await link.fetchRecent();
    return r.message;
  }

  Future<void> clearMailCache() => _ref.read(gmailLinkProvider).clearCache();

  Future<String> mailRawBody(String query) => _ref.read(gmailLinkProvider).rawBodyOf(query);

  Future<String> amazonMailSummary() => _ref.read(gmailLinkProvider).amazonSummary();

  /// 🔧 診断: 取り込んだあとアプリに残っている Amazon の明細（新しい順に 60 件）
  String amazonInAppReport() {
    final payments = _ref.read(householdStoreProvider).state.payments;
    // 💡 同じ日は ID の順（List.sort は安定ではないので、開くたびに並びが変わらないように）
    final amzn = payments.where((p) => p.cardName == 'Amazonマスター').toList()
      ..sort((a, b) {
        final byDate = b.paymentDate.compareTo(a.paymentDate);
        return byDate != 0 ? byDate : a.id.compareTo(b.id);
      });
    final sb = StringBuffer()
      ..writeln('全支払い: ${payments.length}件')
      ..writeln('Amazonマスター: ${amzn.length}件')
      ..writeln('────────────');
    for (final p in amzn.take(60)) {
      sb.writeln('${p.paymentDate.toString().substring(0, 10)}  ¥${yenNum(p.amount)}  ${p.note}');
    }
    return sb.toString();
  }

  // ───── 表示・通知（端末ごと） ─────

  DeviceSettingsNotifier get _device => _ref.read(deviceSettingsProvider.notifier);

  Future<void> setBackgroundTheme(String key) => _device.setBackgroundTheme(key);

  Future<void> setShowMonthAfterNext(bool on) => _device.setShowMonthAfterNext(on);

  Future<void> setShowWalletCash(bool on) => _device.setShowWalletCash(on);

  Future<void> setShiftReminder(ShiftReminder mode) => _device.setShiftReminder(mode);

  Future<void> setShortfallAlerts(bool on) => _device.setShortfallAlerts(on);

  Future<void> setAutoBackupEnabled(bool on) => _device.setAutoBackupEnabled(on);

  /// カレンダーへの自動連携（家計の設定）。ON にしたときは結果の一言を返す（OFF は何も返さない）。
  /// 連携できなければ OFF に戻る（CalendarExport）。理由が分かれば、その理由を返す
  Future<SettingsMessage?> setCalendarAutoSync(bool on) async {
    final export = _ref.read(calendarExportProvider);
    final bool ok;
    try {
      ok = await export.setAutoSync(on);
    } catch (e) {
      // 💡 取り込み中（連携を求めている間に始まった）など。以前は例外のまま画面に届かなかった
      return (ok: false, message: '$e');
    }
    if (!on) return null;
    return ok
        ? (ok: true, message: 'Googleカレンダーに連携しました')
        : (ok: false, message: export.hook?.lastError ?? 'カレンダーに連携できませんでした');
  }

  // ───── 端末の通知（端末アプリ版だけ） ─────

  Future<String> requestNotificationPermission() async {
    final granted = await _ref.read(deviceNotificationsProvider).requestPermission();
    return granted ? '通知を許可しました 🔔' : '通知が許可されませんでした';
  }

  /// 今月末の見込みが足りなければ通知で知らせる（予想の行 1 か所から作った今月末の見込み）
  Future<String> checkShortage() async {
    final balance = _ref.read(householdCalcProvider).forecast.thisMonthBalance;
    if (balance < 0) {
      await _ref.read(deviceNotificationsProvider).notifyShortage(balance);
      return '残高不足の通知を送りました ⚠';
    }
    return '今月末の予想残高は ${yen(balance)} です 👍';
  }
}
