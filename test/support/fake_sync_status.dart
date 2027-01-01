import 'package:my_counter_app/app/sync/sync_providers.dart';

/// 決めた状態を出す同期の状態（画面のテスト用）
class FakeSyncStatus extends SyncStatusNotifier {
  FakeSyncStatus([this.initial = const SyncStatus()]);
  final SyncStatus initial;

  @override
  SyncStatus build() => initial;

  void show(SyncStatus s) => state = s;
}
