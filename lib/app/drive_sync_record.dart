// 💡 Google ドライブ同期の記録（端末ごと。家計データではない。書き出し・ドライブ同期に入らない）。Phase 5-7a で AppState から移した。
//   ・同期するか・起動時にログインを求めるか・最後にそろえた時刻（この端末の変更時刻）・そのときのドライブ側の時刻
//   ・「こちらだけ変わった／向こうだけ変わった／両方変わった」の判定（decideSyncState）は、この記録と家計データの変更時刻を比べる
//   ⚠️ 保存できなければ例外（false も失敗）。同期済みの記録を残せなかったのに「最新」と見せない
//     （ドライブの保存・取り込みは失敗として返る）。読み方・キー・失敗の扱いは以前の AppState と同じ
import 'package:flutter/foundation.dart' show ChangeNotifier;

import '../domain/household/household_codec.dart' show StoredValues;

class DriveSyncRecord extends ChangeNotifier {
  /// [_put]: 端末の保存（HouseholdStore.putDeviceValue。false も失敗）
  DriveSyncRecord(this._put);

  final Future<void> Function(String key, Object value) _put;

  static const kEnabled = 'saved_drive_sync_enabled';
  static const kRequireGoogleLogin = 'saved_require_google_login';
  static const kSyncedAt = 'saved_drive_synced_at';
  static const kRemoteAt = 'saved_drive_remote_at';

  bool _enabled = false;
  bool _requireGoogleLogin = false;
  DateTime? _syncedAt;
  DateTime? _knownRemoteAt;

  /// ドライブと同期するか
  bool get enabled => _enabled;

  /// 起動時に Google のログインを求めるか（ON だとログイン後にドライブから復元される）。
  /// ⚠️ 他人からデータを守る仕組みではない（データはこの端末の中にある）。守るのはパスコードロック（LockService）
  bool get requireGoogleLogin => _requireGoogleLogin;

  /// 最後にドライブとそろえた時刻（この端末の変更時刻の側）
  DateTime? get syncedAt => _syncedAt;

  /// そのときのドライブ側の更新時刻
  DateTime? get knownRemoteAt => _knownRemoteAt;

  /// 起動時の読込（以前の AppState._loadDataInner と同じ読み方）
  void load(StoredValues pv) {
    DateTime? readAt(String key) {
      final s = pv.getString(key);
      return (s == null || s.isEmpty) ? null : DateTime.tryParse(s);
    }

    _enabled = pv.getBool(kEnabled) ?? false;
    _requireGoogleLogin = pv.getBool(kRequireGoogleLogin) ?? false;
    _syncedAt = readAt(kSyncedAt);
    _knownRemoteAt = readAt(kRemoteAt);
    notifyListeners();
  }

  /// テストの準備（保存しない）。⚠️ 移行中は AppState のテスト用の setter から呼ぶので印（@visibleForTesting）を付けていない。
  ///   画面・ViewModel からは呼ばない（5-8 で AppState を外したら印を付ける）
  void debugSet({bool? enabled, bool? requireGoogleLogin}) {
    if (enabled != null) _enabled = enabled;
    if (requireGoogleLogin != null) _requireGoogleLogin = requireGoogleLogin;
    notifyListeners();
  }

  Future<void> markSynced({required DateTime localAt, required DateTime remoteAt}) async {
    _syncedAt = localAt;
    _knownRemoteAt = remoteAt;
    notifyListeners();
    await _save();
  }

  // ⚠️ 端末に保存できなければ例外（呼び出し側が知らせる）。値は変えたまま画面にも知らせる
  //   （以前は例外で知らせが飛ばされ、この起動の間は ON なのに画面は OFF のまま、と食い違っていた。5-6c で直した）
  Future<void> setRequireGoogleLogin(bool on) async {
    _requireGoogleLogin = on;
    try {
      await _save();
    } finally {
      notifyListeners();
    }
  }

  Future<void> setEnabled(bool on) async {
    _enabled = on;
    try {
      await _save();
    } finally {
      notifyListeners();
    }
  }

  // ⚠️ saved_data_updated_at（家計データの変更時刻）は保存の列だけが書く（ここで書くと順序が崩れる）
  Future<void> _save() async {
    await _put(kEnabled, _enabled);
    await _put(kRequireGoogleLogin, _requireGoogleLogin);
    await _put(kSyncedAt, _syncedAt?.toIso8601String() ?? '');
    await _put(kRemoteAt, _knownRemoteAt?.toIso8601String() ?? '');
  }
}
