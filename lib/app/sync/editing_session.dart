// 💡 本人が入力・確認の途中か（Phase 6d。設計 docs/architecture-plan.md §15 A8）。
//   途中の間は、画面の下で中身が入れ替わらないように、ドライブの自動の取り込みと、連携の更新のためのページ移動を待たせる。
//   数えるのは画面側（lib/widgets/editing_route_observer.dart）。この端末の変更を送るのは止めない
import 'package:flutter/foundation.dart' show ChangeNotifier;

class EditingSession extends ChangeNotifier {
  int _open = 0;

  bool get active => _open > 0;

  void begin() {
    _open++;
    if (_open == 1) notifyListeners();
  }

  void end() {
    assert(_open > 0);
    _open--;
    if (_open == 0) notifyListeners();
  }
}
