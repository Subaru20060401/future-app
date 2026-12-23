// 💡 Google ドライブの同期のうち、設定の画面が使う窓口（Phase 5-6c）。
//   ・同期の記録（ON/OFF・起動時にログインを求めるか・最後にそろえた時刻）は端末ごと（家計データではない）
//   ・「同期の状態を確認」「ドライブの内容で置き換える」「この端末の内容で上書きする」は明示の操作。結果は言葉で返す
//   ・ViewModel はこの抽象だけを見る（テストでは偽物に差し替える）
//   ・同期の記録の持ち主は DriveSyncRecord（5-7a で AppState から移した）
//   ・明示の操作は DriveSync（lib/drive_sync.dart）に家計の部品をまとめる側（HouseholdSession）を渡す。判定・保存の仕方は変えていない。
//     ⚠️ Phase 6 で DriveSyncRepository・SyncCoordinator へ差し替える（画面と ViewModel は変えない）
//   ⚠️ 競合を選ばせる同期（runDriveSync）は、選ぶダイアログを出すので lib/widgets/drive_sync_dialog.dart のまま
import 'package:flutter/foundation.dart' show immutable;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../drive_sync.dart';
import 'drive_sync_record.dart';
import 'household_session.dart';
import 'providers.dart';

@immutable
class DriveSyncSettings {
  const DriveSyncSettings({required this.enabled, required this.requireGoogleLogin, this.syncedAt});

  /// ドライブと同期するか
  final bool enabled;

  /// 起動時に Google のログインを求めるか（⚠️ 他人からデータを守る仕組みではない。守るのはパスコードロック）
  final bool requireGoogleLogin;

  /// 最後にドライブとそろえた時刻（まだなら null）
  final DateTime? syncedAt;

  factory DriveSyncSettings.of(DriveSyncRecord r) =>
      DriveSyncSettings(enabled: r.enabled, requireGoogleLogin: r.requireGoogleLogin, syncedAt: r.syncedAt);

  @override
  bool operator ==(Object other) =>
      other is DriveSyncSettings &&
      other.enabled == enabled &&
      other.requireGoogleLogin == requireGoogleLogin &&
      other.syncedAt == syncedAt;

  @override
  int get hashCode => Object.hash(enabled, requireGoogleLogin, syncedAt);
}

/// ドライブ同期の記録の持ち主（lib/app/drive_sync_record.dart。家計の部品をまとめる側が作る）
final driveSyncRecordProvider =
    Provider<DriveSyncRecord>((ref) => ref.watch(householdSessionProvider).driveSyncRecord);

final driveSyncSettingsProvider =
    NotifierProvider<DriveSyncSettingsNotifier, DriveSyncSettings>(DriveSyncSettingsNotifier.new);

class DriveSyncSettingsNotifier extends Notifier<DriveSyncSettings> {
  @override
  DriveSyncSettings build() {
    final record = ref.watch(driveSyncRecordProvider);
    void onChange() => state = DriveSyncSettings.of(record);
    record.addListener(onChange);
    ref.onDispose(() => record.removeListener(onChange));
    return DriveSyncSettings.of(record);
  }

  /// ⚠️ 端末に保存できなければ例外（false も失敗）。画面の値は変えたまま（次に開いたときは前の値に戻る）
  Future<void> setEnabled(bool on) => ref.read(driveSyncRecordProvider).setEnabled(on);

  /// ⚠️ 端末に保存できなければ例外（false も失敗）
  Future<void> setRequireGoogleLogin(bool on) => ref.read(driveSyncRecordProvider).setRequireGoogleLogin(on);
}

/// 明示の操作の結果（できたか・画面に出す言葉）
typedef DriveActionOutcome = ({bool ok, String message});

abstract interface class DriveLink {
  /// 同期の状態の説明（連携・ドライブのファイル・時刻）。「データが出てこない」の切り分けに使う
  Future<String> diagnose();

  /// ドライブの内容でこの端末を置き換える（確認は画面で済ませてから呼ぶ）
  Future<DriveActionOutcome> replaceWithDrive();

  /// この端末の内容でドライブを上書きする（確認は画面で済ませてから呼ぶ）
  Future<DriveActionOutcome> overwriteDrive();
}

class SessionDriveLink implements DriveLink {
  SessionDriveLink(this._session, [DriveSync? sync]) : _sync = sync ?? DriveSync.instance;

  final HouseholdSession _session;
  final DriveSync _sync;

  @override
  Future<String> diagnose() => _sync.diagnose(_session);

  // ⚠️ できたのは「最新（upToDate）」のときだけ。以前は「失敗（error）以外」をできたとしていたので、
  //   ドライブにまだバックアップが無い（noRemote）・連携が切れている（notSignedIn）・連携の復帰中でも
  //   「ドライブの内容にしました」「ドライブへ保存しました」と出て、何も変わっていないのに済んだように見えた
  @override
  Future<DriveActionOutcome> replaceWithDrive() async {
    final r = await _sync.pullNow(_session);
    final ok = r.state == DriveSyncState.upToDate;
    return (ok: ok, message: ok ? 'ドライブの内容にしました' : r.message);
  }

  @override
  Future<DriveActionOutcome> overwriteDrive() async {
    final r = await _sync.pushNow(_session, force: true);
    final ok = r.state == DriveSyncState.upToDate;
    return (ok: ok, message: ok ? 'ドライブへ保存しました' : r.message);
  }
}

/// ドライブの同期の本体（lib/drive_sync.dart）。テストではドライブの窓口を差し替えたもの（DriveSync.withStore）にする
final driveSyncProvider = Provider<DriveSync>((ref) => DriveSync.instance);

final driveLinkProvider =
    Provider<DriveLink>((ref) => SessionDriveLink(ref.watch(householdSessionProvider), ref.watch(driveSyncProvider)));
