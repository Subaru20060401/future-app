// 💡 アプリのパスコードロック。
//   ⚠️ 正直に書いておくと、Web版はデータがブラウザのlocalStorageにあるため、
//     開発者ツールを開ける人には中身を読まれる。これは「端末を他人が触ったときの
//     目隠し」であって、本物の暗号化ではない。
//     だからこそ、せめてパスコード自体は平文で保存しない（ソルト付きハッシュ）。
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:local_auth/local_auth.dart';

import 'data/services/key_value_store.dart';

class LockService extends ChangeNotifier {
  LockService._();
  static final LockService instance = LockService._();

  static const KeyValueStore _storage = KeyValueStore();

  static const _kHash = 'saved_lock_hash';
  static const _kSalt = 'saved_lock_salt';
  static const _kBio = 'saved_lock_biometric';
  static const _kGrace = Duration(seconds: 60); // 一瞬離れただけで聞かれないように

  // 💡 Chromeのパスワード自動生成（英数記号まじりの長い文字列）をそのまま
  //   使えるように、数字4桁固定ではなく 4〜20文字の任意の文字を受け付ける。
  static const int minLength = 4;
  static const int maxLength = 20;

  String? _hash;
  String? _salt;
  bool _biometric = false;
  bool _loaded = false;

  DateTime? _leftAt; // 画面を離れた時刻（戻ってきたら消す）
  bool _locked = false;

  bool get isEnabled => _hash != null && _hash!.isNotEmpty;
  bool get biometricEnabled => _biometric;
  bool get isLocked => isEnabled && _locked;

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    final kv = await _storage.open();
    _hash = kv.getString(_kHash);
    _salt = kv.getString(_kSalt);
    _biometric = kv.getBool(_kBio) ?? false;
    _locked = isEnabled; // 起動時は必ずロック
  }

  String _digest(String code, String salt) =>
      sha256.convert(utf8.encode('$salt:$code')).toString();

  /// パスワードを決める・変える。端末に保存できなければ例外（前の設定のまま）。
  /// ⚠️ ソルトとハッシュは 2 つで 1 組。片方だけ新しくなると、次に開いたときどのパスワードでも開けなくなる。
  ///   途中で失敗したら前の組へ戻してから知らせ、使っている値（_salt・_hash）は両方書けてから替える
  Future<void> setPasscode(String code) async {
    final rnd = Random.secure();
    final salt = base64Url.encode(List<int>.generate(16, (_) => rnd.nextInt(256)));
    final hash = _digest(code, salt);
    final kv = await _storage.open();
    try {
      await kv.put(_kSalt, salt);
      await kv.put(_kHash, hash);
    } catch (_) {
      await _restore(kv, _kSalt, _salt);
      await _restore(kv, _kHash, _hash);
      rethrow;
    }
    _salt = salt;
    _hash = hash;
    _setLocked(false);
  }

  void _setLocked(bool locked) {
    if (_locked == locked) return;
    _locked = locked;
    notifyListeners();
  }

  static Future<bool> _restore(KeyValueSession kv, String key, String? before) =>
      before == null ? kv.tryRemove(key) : kv.tryPut(key, before);

  /// ロックをやめる。端末から消せなければ例外（ロックは掛かったまま。消えたふりをすると、次に開いたとき急に聞かれる）
  Future<void> clearPasscode() async {
    final kv = await _storage.open();
    await kv.put(_kBio, false);
    _biometric = false;
    await kv.remove(_kHash); // ロックが掛かるかはハッシュの有無だけで決まる
    _hash = null;
    _salt = null;
    _setLocked(false);
    await kv.tryRemove(_kSalt); // 残っても単独では使わない（次に決めるとき上書きする）
  }

  bool verify(String code) {
    final salt = _salt;
    final hash = _hash;
    if (salt == null || hash == null) return true;
    return _digest(code, salt) == hash;
  }

  void unlock() => _setLocked(false);

  /// 画面を離れた（ほかのアプリ・ウィンドウへ移った・隠れた）。続けて呼ばれたら、最初の時刻のまま
  void onLeave() => _leftAt ??= clock();

  // 💡 戻ってきたとき。少しの離席で毎回聞かれると使いづらいので、離れていた時間が猶予（60秒）を過ぎていたらロックし直す。
  //   ⚠️ 以前は「解除してからの時間」で見ていたので、1 分以上使っていると、別のウィンドウを一瞬見ただけで聞かれた
  void onResume() {
    final left = _leftAt;
    _leftAt = null;
    if (!isEnabled || left == null) return;
    final away = clock().difference(left);
    if (away > _kGrace || away.isNegative) _setLocked(true); // 時計が巻き戻っていたら、離れていた時間が分からない
  }

  /// 端末の実時刻（テストで差し替える）
  @visibleForTesting
  DateTime Function() clock = DateTime.now;

  /// 端末に保存できなければ例外（前の設定のまま）
  Future<void> setBiometricEnabled(bool on) async {
    await (await _storage.open()).put(_kBio, on);
    _biometric = on;
  }

  // Face ID / Touch ID が使えるか（Webは常に false）
  Future<bool> canUseBiometrics() async {
    if (kIsWeb) return false;
    try {
      final auth = LocalAuthentication();
      if (!await auth.isDeviceSupported()) return false;
      return await auth.canCheckBiometrics;
    } catch (_) {
      return false;
    }
  }

  Future<bool> authenticateBiometric() async {
    if (kIsWeb || !_biometric) return false;
    try {
      final ok = await LocalAuthentication().authenticate(
        localizedReason: 'ポケットメイドを開きます',
        options: const AuthenticationOptions(stickyAuth: true, biometricOnly: true),
      );
      if (ok) unlock();
      return ok;
    } catch (_) {
      return false;
    }
  }
}
