// 💡 同じ端末の保存を、複数のタブで使うときの窓口（Phase 6a。設計 docs/architecture-plan.md §15 S2）。
//   ブラウザの localStorage は同じサイトの全部のタブで共有で、どのタブからも書ける。ここは「いま端末に入っている値を読む」・
//   「保存の間、ほかのタブを待たせる」・「ほかのタブが書いたことを知る」だけを持つ。誰が編集してよいかの判断は
//   lib/data/stores/tab_coordinator.dart。
//   端末アプリは 1 つの画面でしか動かないので、何もしない実装（OneTabStorage）を使う。
import 'tab_storage_stub.dart' if (dart.library.js_interop) 'tab_storage_web.dart' as impl;

abstract class TabStorage {
  /// この環境の実装（Web＝localStorage・Web Locks・storage イベント、端末アプリ＝何もしない）
  factory TabStorage() => impl.createTabStorage();

  /// 同じ保存を使うほかのタブがありうるか。false なら、引き継がれたかの確認をしない（端末アプリ）
  bool get shared;

  /// 端末にいま入っている文字列。[cached] は、開いてある保存（SharedPreferences の写し）から読む関数。
  /// ⚠️ 写しにはほかのタブが書いた値が出ないので、Web では写しを使わずに localStorage を直接読む
  String? readNow(String key, String? Function(String key) cached);

  /// ほかのタブと同時に走らないように [body] を実行する。
  /// ⚠️ 中で重ねて呼ばない（自分を待って止まる）。通信もしない（ほかのタブの保存を待たせる）
  Future<T> exclusive<T>(Future<T> Function() body);

  /// [keys] のどれかをほかのタブが書いたら呼ぶ（自分の書き込みでは呼ばない）。戻り値は解除
  void Function() watch(Set<String> keys, void Function() onChanged);
}

/// ほかのタブが無い環境
class OneTabStorage implements TabStorage {
  const OneTabStorage();

  @override
  bool get shared => false;

  @override
  String? readNow(String key, String? Function(String key) cached) => cached(key);

  @override
  Future<T> exclusive<T>(Future<T> Function() body) => body();

  @override
  void Function() watch(Set<String> keys, void Function() onChanged) => () {};
}
