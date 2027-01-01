// 💡 自動の同期の結線（Phase 6d）。動かすのは SyncCoordinator 1 つ（きっかけを渡すのは lib/widgets/sync_host.dart）
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/services/network_status.dart';
import '../../gmail_service.dart';
import '../drive_link.dart';
import '../providers.dart';
import 'editing_session.dart';
import 'sync_coordinator.dart';
import 'sync_status.dart';

export 'sync_status.dart';

/// 本人が入力・確認の途中か
final editingSessionProvider = Provider<EditingSession>((ref) {
  final session = EditingSession();
  ref.onDispose(session.dispose);
  return session;
});

/// 端末がネットにつながっていそうか（テストでは偽物に差し替える）
final networkStatusProvider = Provider<NetworkStatus>((ref) => NetworkStatus());

/// 自動の同期の段取り（1 つだけ）
final syncCoordinatorProvider = Provider<SyncCoordinator>((ref) {
  final coordinator = SyncCoordinator(
    session: ref.watch(householdSessionProvider),
    gmail: ref.watch(gmailSyncProvider),
    drive: ref.watch(driveSyncProvider),
    auth: GmailService.instance,
    network: ref.watch(networkStatusProvider),
    editing: ref.watch(editingSessionProvider),
  );
  ref.onDispose(coordinator.dispose);
  return coordinator;
});

/// 同期の状態（家計データの Provider とは分ける。同期の表示が変わっても、予想などは作り直さない）
final syncStatusProvider = NotifierProvider<SyncStatusNotifier, SyncStatus>(SyncStatusNotifier.new);

class SyncStatusNotifier extends Notifier<SyncStatus> {
  @override
  SyncStatus build() {
    final status = ref.watch(syncCoordinatorProvider).status;
    void onChange() => state = status.value;
    status.addListener(onChange);
    ref.onDispose(() => status.removeListener(onChange));
    return status.value;
  }
}
