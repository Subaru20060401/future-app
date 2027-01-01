import 'dart:js_interop';

import 'package:web/web.dart' as web;

import 'network_status.dart';

NetworkStatus createNetworkStatus() => const BrowserNetworkStatus();

class BrowserNetworkStatus implements NetworkStatus {
  const BrowserNetworkStatus();

  @override
  bool get online => web.window.navigator.onLine;

  @override
  void Function() watch(void Function() onChanged) {
    void handler(web.Event _) => onChanged();
    final listener = handler.toJS;
    web.window.addEventListener('online', listener);
    web.window.addEventListener('offline', listener);
    return () {
      web.window.removeEventListener('online', listener);
      web.window.removeEventListener('offline', listener);
    };
  }
}
