// 💡 端末がネットにつながっていそうか（Phase 6d。設計 docs/architecture-plan.md §15 Q8）。
//   ブラウザの navigator.onLine と online/offline イベントだけを見る。⚠️ これは「端末の線がつながっているか」で、
//   Google に届くかは分からない。同期できたかは、実際の API の結果（SyncStatus）で決める。
//   端末アプリでは分からないので、いつもつながっているとみなす（失敗したら時間をおいて再試行する）。
import 'network_status_stub.dart' if (dart.library.js_interop) 'network_status_web.dart' as impl;

abstract class NetworkStatus {
  factory NetworkStatus() => impl.createNetworkStatus();

  bool get online;

  /// 変わったら呼ぶ。戻り値は解除
  void Function() watch(void Function() onChanged);
}

/// 分からない環境（端末アプリ・テスト）
class AlwaysOnline implements NetworkStatus {
  const AlwaysOnline();

  @override
  bool get online => true;

  @override
  void Function() watch(void Function() onChanged) => () {};
}
