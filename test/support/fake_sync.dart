// 自動の同期のまわりの偽物（Google の連携・端末の通信の状態）
import 'package:flutter/foundation.dart' show ValueNotifier;
import 'package:my_counter_app/data/services/google/google_auth_recovery.dart' show SyncAuth;
import 'package:my_counter_app/data/services/network_status.dart';

class FakeAuth implements SyncAuth {
  @override
  bool signedInOnce = true;
  @override
  bool isRedirecting = false;
  @override
  void stayedOnPage() => isRedirecting = false;
  bool expired = false; // 期限が切れていて、ページの移動で更新できる
  int restores = 0;

  @override
  Future<bool> tryRestoreSilently() async {
    if (!expired) return false;
    restores++;
    return isRedirecting = true;
  }

  bool Function() policy = () => true;
  @override
  set mayLeavePage(bool Function() value) => policy = value;
  @override
  final ValueNotifier<int> linkChanges = ValueNotifier(0);
}

class FakeNetwork implements NetworkStatus {
  bool _online = true;
  final _watchers = <void Function()>[];

  /// つながっていない状態で始める（知らせは出ない）
  void startOffline() => _online = false;

  @override
  bool get online => _online;
  set online(bool v) {
    _online = v;
    for (final w in [..._watchers]) {
      w();
    }
  }

  @override
  void Function() watch(void Function() onChanged) {
    _watchers.add(onChanged);
    return () => _watchers.remove(onChanged);
  }
}
