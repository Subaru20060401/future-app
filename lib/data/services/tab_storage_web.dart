// 💡 複数のタブの窓口（Web）。中身の意味は tab_storage.dart。
import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;

import 'tab_storage.dart';

TabStorage createTabStorage() => BrowserTabStorage();

class BrowserTabStorage implements TabStorage {
  // shared_preferences_web が付ける前置きと、値の形（JSON）
  static const String _prefix = 'flutter.';
  static const String _lockName = 'pocket-maid-store';

  /// 鍵が取れないまま待つ上限。⚠️ 止まったタブが鍵を持ち続けても、起動・保存ができなくならないようにする。
  ///   超えたら鍵なしで進む（書く前の印の確認は残るので、ほかのタブの変更は上書きしない）
  static const Duration _patience = Duration(seconds: 5);

  @override
  bool get shared => true;

  @override
  String? readNow(String key, String? Function(String key) cached) {
    final raw = web.window.localStorage.getItem('$_prefix$key');
    if (raw == null) return null;
    final value = jsonDecode(raw);
    return value is String ? value : null;
  }

  @override
  Future<T> exclusive<T>(Future<T> Function() body) {
    if (!(web.window.navigator as JSObject).has('locks')) return body(); // 古いブラウザ
    final done = Completer<T>();
    var started = false;
    Future<void> run() async {
      if (started) return;
      started = true;
      try {
        done.complete(await body());
      } catch (e, st) {
        done.completeError(e, st);
      }
    }

    final abort = web.AbortController();
    final timer = Timer(_patience, () {
      if (started) return;
      abort.abort();
      run();
    });
    JSPromise<JSAny?> granted(JSAny? lock) => run().then((_) => null).toJS;
    final request = web.window.navigator.locks.request(
      _lockName,
      web.LockOptions(signal: abort.signal),
      granted.toJS,
    );
    // ⚠️ 鍵の仕組みそのものが使えなかったとき（中断を含む）も、本体は必ず 1 回だけ走らせる
    request.toDart.then((_) {}, onError: (Object _) { run(); }).whenComplete(timer.cancel);
    return done.future;
  }

  @override
  void Function() watch(Set<String> keys, void Function() onChanged) {
    final names = {for (final k in keys) '$_prefix$k'};
    void handler(web.StorageEvent e) {
      final key = e.key;
      if (key == null || names.contains(key)) onChanged(); // null＝全部消された
    }

    final listener = handler.toJS;
    web.window.addEventListener('storage', listener);
    return () => web.window.removeEventListener('storage', listener);
  }
}
