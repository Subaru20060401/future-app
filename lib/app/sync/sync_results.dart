import 'package:flutter/foundation.dart' show ChangeNotifier;

/// 同期の結果の知らせ（開いている間だけ。保存しない）。
/// 💡 前と同じ結果でも、そのたびに知らせる（「また失敗した」「また確認できた」が分かるように、ValueNotifier は使わない）
class SyncResults<T extends Object> extends ChangeNotifier {
  T? _last;
  T? get last => _last;

  void add(T result) {
    _last = result;
    notifyListeners();
  }
}
