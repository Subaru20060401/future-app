// 💡 根の画面（下のタブ）の上に、ダイアログ・シート・入力の画面が開いている間を「入力・確認の途中」とする（Phase 6d）。
//   ⚠️ 1 つずつ名乗らせると、足した画面で忘れたときに、入力の途中で中身が入れ替わる。だから、開いているものは全部「途中」とみなし、
//     見るだけの画面だけが名乗る（lib/ui/core/routes.dart の viewRoute）
import 'package:flutter/widgets.dart';

import '../app/sync/editing_session.dart';
import '../ui/core/routes.dart';

class EditingRouteObserver extends NavigatorObserver {
  EditingRouteObserver(this.session);
  final EditingSession session;
  final Set<Route<dynamic>> _editing = {};

  void _add(Route<dynamic> route, {required bool isRoot}) {
    if (!isRoot && !isViewOnly(route) && _editing.add(route)) session.begin();
  }

  void _remove(Route<dynamic>? route) {
    if (_editing.remove(route)) session.end();
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) => _add(route, isRoot: previousRoute == null);

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) => _remove(route);

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) => _remove(route);

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    if (newRoute != null) _add(newRoute, isRoot: newRoute.isFirst);
    _remove(oldRoute);
  }
}
