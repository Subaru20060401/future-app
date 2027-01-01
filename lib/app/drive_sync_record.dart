// 💡 Google ドライブ同期の記録（端末ごと。家計データではない。書き出し・ドライブ同期に入らない）。Phase 5-7a で AppState から移した。
//   ・同期するか・起動時にログインを求めるか・最後にそろえた時刻（この端末の変更時刻）・そのときのドライブ側の時刻
//   ・そろえた版の ID・系譜・中身のハッシュ（base。Phase 6b）。「どちらが変わったか」はこれで決める（lib/domain/sync/drive_lineage.dart）。
//     時刻は、base がまだ無い（以前の版のアプリの記録しか無い）ときと、画面の表示にだけ使う
//   ⚠️ 保存できなければ例外（false も失敗）。同期済みの記録を残せなかったのに「最新」と見せない
//     （ドライブの保存・取り込みは失敗として返る）。読み方・キー・失敗の扱いは以前の AppState と同じ
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart' show ChangeNotifier, visibleForTesting;

import '../domain/household/household_codec.dart' show StoredValues;
import '../domain/sync/drive_lineage.dart';

class DriveSyncRecord extends ChangeNotifier {
  /// [_put]: 端末の保存（HouseholdStore.putOwnedValue。false・別のタブが引き受けているときも失敗）
  DriveSyncRecord(this._put);

  final Future<void> Function(String key, Object value) _put;

  static const kEnabled = 'saved_drive_sync_enabled';
  static const kRequireGoogleLogin = 'saved_require_google_login';
  static const kSyncedAt = 'saved_drive_synced_at';
  static const kRemoteAt = 'saved_drive_remote_at';
  static const kBase = 'saved_drive_base';

  bool _enabled = false;
  bool _requireGoogleLogin = false;
  DateTime? _syncedAt;
  DateTime? _knownRemoteAt;
  DriveBase? _base;

  /// ドライブと同期するか
  bool get enabled => _enabled;

  /// 起動時に Google のログインを求めるか（ON だとログイン後にドライブから復元される）。
  /// ⚠️ 他人からデータを守る仕組みではない（データはこの端末の中にある）。守るのはパスコードロック（LockService）
  bool get requireGoogleLogin => _requireGoogleLogin;

  /// 最後にドライブとそろえた時刻（この端末の変更時刻の側）
  DateTime? get syncedAt => _syncedAt;

  /// そのときのドライブ側の更新時刻
  DateTime? get knownRemoteAt => _knownRemoteAt;

  /// ドライブとそろえた版・系譜・中身（まだ無ければ、この端末の ID だけを持つ空の記録）
  DriveBase get base => _base ??= DriveBase(writer: _newWriterId());

  // 💡 端末（ブラウザ）を区別するだけの乱数。名前・アカウントなどの個人情報は入れない
  static String _newWriterId() {
    final r = Random();
    return [for (var i = 0; i < 4; i++) r.nextInt(0x10000).toRadixString(16).padLeft(4, '0')].join();
  }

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
    final base = pv.getString(kBase);
    _base = base == null || base.isEmpty ? null : _parseBase(base);
    notifyListeners();
  }

  /// テストの準備（保存しない）
  @visibleForTesting
  void debugSet({bool? enabled, bool? requireGoogleLogin}) {
    if (enabled != null) _enabled = enabled;
    if (requireGoogleLogin != null) _requireGoogleLogin = requireGoogleLogin;
    notifyListeners();
  }

  static DriveBase? _parseBase(String text) {
    try {
      return DriveBase.tryParse(jsonDecode(text));
    } catch (_) {
      return null; // 読めなければ、そろえた記録が無いのと同じ（時刻で判定し、両方変わっていれば選んでもらう）
    }
  }

  /// 送る前の記録など、同期の時刻は変えずに [base] だけを残す。⚠️ 残せなければ例外（呼び出し側は送らない）
  Future<void> saveBase(DriveBase base) async {
    _base = base;
    await _put(kBase, jsonEncode(base.toJson()));
  }

  Future<void> markSynced({required DateTime localAt, required DateTime remoteAt, DriveBase? base}) async {
    _syncedAt = localAt;
    _knownRemoteAt = remoteAt;
    if (base != null) _base = base;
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
    if (_base case final base?) await _put(kBase, jsonEncode(base.toJson()));
  }
}
