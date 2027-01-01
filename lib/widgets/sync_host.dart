// 💡 自動の同期（SyncCoordinator）へ、画面のきっかけを渡す（Phase 6d）: 起動・表示/非表示・画面ロック・日付の変わり。
//   ふだんの画面（MainNavigationScreen）を包む。読込の失敗・ログインの画面の間は、同期を始めない。
import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/providers.dart';
import '../app/sync/sync_coordinator.dart';
import '../app/sync/sync_providers.dart';
import '../lock_service.dart';
import 'drive_sync_dialog.dart';

class SyncHost extends ConsumerStatefulWidget {
  const SyncHost({super.key, required this.child});
  final Widget child;

  @override
  ConsumerState<SyncHost> createState() => _SyncHostState();
}

class _SyncHostState extends ConsumerState<SyncHost> with WidgetsBindingObserver {
  late final SyncCoordinator _sync = ref.read(syncCoordinatorProvider);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    LockService.instance.addListener(_onVisibility);
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_start()));
  }

  Future<void> _start() async {
    if (!mounted) return;
    await _sync.start();
    // 💡 起動したときに、両方の端末で変わっていたら、どちらを残すか選んでもらう。
    //   使っている途中に分かったときは、画面を遮らずにホームのお知らせに出す
    if (mounted && _sync.status.value.choice != null) await runDriveSyncFrom(context, silent: true);
  }

  // 💡 ロック中は、見えていないのと同じ（連携の更新のためのページ移動も、解除された後にする）
  void _onVisibility() {
    final state = WidgetsBinding.instance.lifecycleState;
    final hidden = switch (state) {
      AppLifecycleState.hidden || AppLifecycleState.paused || AppLifecycleState.detached => true,
      // 別のウィンドウを使っていても、見えている間は更新する
      AppLifecycleState.inactive || AppLifecycleState.resumed || null => false,
    };
    unawaited(_sync.setVisible(!hidden && !LockService.instance.isLocked));
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 眠っている間はタイマーが止まるので、戻ってきたら時計を読み直す（日付が変わっていれば、下の listen に届く）
    if (state == AppLifecycleState.resumed) {
      ref.read(nowProvider.notifier).refresh();
      if (LockService.instance.isLocked) unawaited(_sync.returnedLocked());
    }
    if (state != AppLifecycleState.inactive) _onVisibility();
  }

  @override
  void dispose() {
    LockService.instance.removeListener(_onVisibility);
    WidgetsBinding.instance.removeObserver(this);
    _sync.stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(todayProvider, (_, _) => unawaited(_sync.dayChanged()));
    return widget.child;
  }
}
