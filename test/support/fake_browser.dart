// 💡 複数のタブを再現する（Phase 6a）。端末の保存（localStorage）は 1 つで、タブごとに
//   ・SharedPreferences の写しを別に持つ（開いた後にほかのタブが書いた値は、読み直すまで見えない＝本物と同じ）
//   ・保存の排他（Web Locks）と、ほかのタブが書いた知らせ（storage イベント）を使う。どちらも切れる
//   書き込みは 1 つずつ間を空けるので、タブどうしの保存・読み込みが途中で入れ替わる
import 'dart:async';

import 'package:my_counter_app/app/household_session.dart';
import 'package:my_counter_app/data/services/key_value_store.dart';
import 'package:my_counter_app/data/services/tab_storage.dart';
import 'package:my_counter_app/data/stores/household_store.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

class FakeBrowser {
  /// [locks]: Web Locks がある。[events]: storage イベントが届く
  FakeBrowser({this.locks = true, this.events = true}) {
    SharedPreferencesStorePlatform.instance = storage;
  }

  final bool locks;
  bool events;
  late final FakeLocalStorage storage = FakeLocalStorage(this);
  final List<_FakeTab> _tabs = [];
  Future<void> _lockQueue = Future.value();

  /// 新しいタブ（まだ読み込まない）
  HouseholdSession tab(DateTime Function() clock) {
    final t = _FakeTab(this);
    _tabs.add(t);
    return HouseholdSession(clock: clock, tabs: TabCoordinator(tabs: t, tabId: 'tab${_tabs.length}'), storage: _OwnCopy());
  }

  /// タブを開く（読み込みまで）
  Future<HouseholdSession> open(DateTime Function() clock) async {
    final s = tab(clock);
    await s.load();
    return s;
  }

  /// 端末の保存を開いたもの（いまの値は写しではなく本体から読むので、どのタブの確認にも使える）
  Future<KeyValueSession> kv() async => KeyValueSession(await SharedPreferences.getInstance());

  void _wrote(String key) {
    if (!events) return;
    for (final t in _tabs) {
      final f = t.onChanged;
      // 💡 本物は書いたタブ自身には届かない。ここでは区別せずに全部へ届ける（自分の書き込みを取り違えないことも確かめる）
      if (f != null && t.keys.any((k) => 'flutter.$k' == key)) scheduleMicrotask(f);
    }
  }
}

class FakeLocalStorage extends SharedPreferencesStorePlatform {
  FakeLocalStorage(this._browser);
  final FakeBrowser _browser;
  final Map<String, Object> data = {};

  /// このキー（`flutter.` なし）の書き込みは失敗する
  final Set<String> failing = {};

  /// このキーを書く直前に止めて待つ
  final Map<String, Future<void> Function()> before = {};

  /// このキーを書いた直後（書いた側に「書けた」と返る前）に呼ぶ
  final Map<String, void Function()> after = {};

  Object? operator [](String key) => data['flutter.$key'];

  @override
  Future<bool> setValue(String valueType, String key, Object value) async {
    final name = key.substring('flutter.'.length);
    await Future<void>.delayed(Duration.zero);
    await before.remove(name)?.call();
    if (failing.contains(name)) return false;
    data[key] = value;
    after.remove(name)?.call();
    _browser._wrote(key);
    return true;
  }

  @override
  Future<bool> remove(String key) async {
    await Future<void>.delayed(Duration.zero);
    data.remove(key);
    _browser._wrote(key);
    return true;
  }

  @override
  Future<bool> clear() async {
    data.clear();
    return true;
  }

  @override
  Future<Map<String, Object>> getAll() async => Map.of(data);
}

/// タブごとの SharedPreferences の写し
class _OwnCopy implements KeyValueStore {
  Future<KeyValueSession>? _mine;

  @override
  Future<KeyValueSession> open() => _mine ??= () {
        SharedPreferences.resetStatic();
        return SharedPreferences.getInstance().then(KeyValueSession.new);
      }();
}

class _FakeTab implements TabStorage {
  _FakeTab(this._browser);
  final FakeBrowser _browser;
  Set<String> keys = const {};
  void Function()? onChanged;

  @override
  bool get shared => true;

  @override
  String? readNow(String key, String? Function(String key) cached) => _browser.storage[key] as String?;

  @override
  Future<T> exclusive<T>(Future<T> Function() body) {
    if (!_browser.locks) return body();
    final result = _browser._lockQueue.then((_) => body());
    _browser._lockQueue = result.then((_) {}, onError: (_) {});
    return result;
  }

  @override
  void Function() watch(Set<String> keys, void Function() onChanged) {
    this.keys = keys;
    this.onChanged = onChanged;
    return () => this.onChanged = null;
  }
}
