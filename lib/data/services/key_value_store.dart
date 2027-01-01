// 💡 端末の保存（SharedPreferences。Web では localStorage、キーは `flutter.` 付き）の入口。
//   家計データの保存の仕組み（lib/data/stores）は、端末の保存をここだけから触る。
//   ⚠️ SharedPreferences の保存・削除は、失敗を例外ではなく false で返すことがある（API の約束）。
//     false を見落とすと、復旧点を書けていないのに上書きを始めたり、保存できていないのに成功扱いにしたりする
//     （GPT 実装レビュー P2）。保存・削除はすべてここを通し、false は例外にする。
//   💡 Phase 4-5: 端末ごとの設定・Google のトークン・解析のキャッシュもここを通す。失敗しても困らないものは
//     tryPut / tryRemove（例外を投げず、できたかを返す）で、使う側が「失敗をどう扱うか」を書き分ける。
import 'package:shared_preferences/shared_preferences.dart';

class KeyValueStore {
  const KeyValueStore();

  /// 端末の保存を開く。
  /// ⚠️ 開くたびに SharedPreferences.getInstance() を取り直す（以前の保存の処理と同じ）。
  ///   1 回の保存（一時保存 → 全キー → 一時保存を消す）の間は、開いた 1 つを使い続ける。
  Future<KeyValueSession> open() async => KeyValueSession(await SharedPreferences.getInstance());
}

/// 開いた端末の保存。読み取りはその時点の内容、書き込みは false も失敗（例外）。
class KeyValueSession {
  KeyValueSession(this._prefs);
  final SharedPreferences _prefs;

  /// 端末の保存を読み直す（開いてからほかのタブが書いた値を取り込む）
  Future<void> reload() => _prefs.reload();

  /// 値（文字列のリストは `List<String>` にそろえる）。無ければ null。
  Object? get(String key) {
    final v = _prefs.get(key);
    return v is List ? [for (final x in v) '$x'] : v;
  }

  String? getString(String key) => _prefs.getString(key);
  bool? getBool(String key) => _prefs.getBool(key);
  bool contains(String key) => _prefs.containsKey(key);

  Future<void> put(String key, Object value) {
    if (value is int) return _checked(_prefs.setInt(key, value), key);
    if (value is bool) return _checked(_prefs.setBool(key, value), key);
    if (value is List) {
      return _checked(_prefs.setStringList(key, [for (final e in value) '$e']), key);
    }
    return _checked(_prefs.setString(key, value as String), key);
  }

  Future<void> remove(String key) => _checked(_prefs.remove(key), '$key の削除');

  /// 失敗しても困らないもの（解析のキャッシュ・トークンの写し・カレンダーの ID など）の保存。
  /// 例外を投げず、保存できたか（false・例外は false）を返す。
  /// ⚠️ 家計データや、保存できなかったことを知らせる必要があるものには使わない（put を使う）
  Future<bool> tryPut(String key, Object value) async {
    try {
      await put(key, value);
      return true;
    } catch (_) {
      return false;
    }
  }

  /// tryPut の削除版。例外を投げず、消せたかを返す
  Future<bool> tryRemove(String key) async {
    try {
      await remove(key);
      return true;
    } catch (_) {
      return false;
    }
  }

  static Future<void> _checked(Future<bool> op, String what) async {
    if (!await op) throw StateError('保存先が失敗を返しました: $what');
  }
}
