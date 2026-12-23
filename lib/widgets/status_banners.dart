// 💡 ホームの上に出す、保存とドライブ同期の状態の知らせ（Phase 5-6a で home_sections.dart から分けた）。
//   順調なときは何も出さない。自分の操作が要るとき（保存の失敗・回復待ち・競合・連携切れ）だけ出す。
//   保存の状態は storageStatusProvider、同期するかは driveSyncSettingsProvider。
//   ⚠️ 移行中: 最後のドライブ同期の結果（lastDriveSyncState）は Phase 6 の同期の仕組みで置き換える
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/drive_link.dart';
import '../app/household_status.dart';
import '../data/stores/persistence_engine.dart';
import '../drive_sync.dart';
import '../ui/components.dart';
import 'drive_sync_dialog.dart';

/// ドライブ同期で、自分の操作が要る状態（競合・連携切れ・失敗）だけを知らせる。順調なときは何も出さない。
class DriveSyncBanner extends ConsumerWidget {
  const DriveSyncBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final enabled = ref.watch(driveSyncSettingsProvider.select((s) => s.enabled));
    if (!enabled) return const SizedBox.shrink();
    return ValueListenableBuilder<DriveSyncState?>(
      valueListenable: lastDriveSyncState,
      builder: (context, state, _) {
        void sync() => runDriveSyncFrom(context);
        return switch (state) {
          DriveSyncState.conflict => StatusBanner(
              kind: BannerKind.caution,
              message: 'この端末と別の端末の両方でデータが変わっています',
              detail: 'どちらを残すか選ぶまで、ドライブへの自動保存を止めています',
              actionLabel: '選ぶ',
              onAction: sync,
            ),
          DriveSyncState.notSignedIn => StatusBanner(
              kind: BannerKind.caution,
              message: 'ドライブと同期できていません',
              detail: 'Googleとの連携を更新してください',
              actionLabel: '同期する',
              onAction: sync,
            ),
          DriveSyncState.error => StatusBanner(
              kind: BannerKind.error,
              message: 'ドライブとの同期に失敗しました',
              detail: '保存済みのデータはそのままです。電波の良い場所でもう一度お試しください',
              actionLabel: 'もう一度',
              onAction: sync,
            ),
          _ => const SizedBox.shrink(),
        };
      },
    );
  }
}

/// 保存の状態（失敗・回復待ち・回復不能・起動時に戻したこと）と、次にする操作。
class StorageStatusBanner extends ConsumerWidget {
  const StorageStatusBanner({super.key});

  Future<void> _retry(BuildContext context, WidgetRef ref) async {
    final ok = await ref.read(storageStatusProvider.notifier).retry();
    if (!context.mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(ok ? '保存しました' : 'まだ保存できません。空き容量を確認してください')));
  }

  Future<void> _pullFromDrive(BuildContext context, WidgetRef ref) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('ドライブから取り込み直しますか？'),
        content: const Text('この端末のデータを、ドライブに保存されている内容で置き換えます。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('やめる')),
          ElevatedButton(onPressed: () => Navigator.pop(c, true), child: const Text('取り込む')),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    final r = await ref.read(driveLinkProvider).replaceWithDrive();
    if (!context.mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(r.message)));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(storageStatusProvider);
    return switch (status.issue) {
      StorageIssue.saveFailed => StatusBanner(
          kind: BannerKind.error,
          message: '保存できませんでした',
          detail: 'いまの画面の内容は、まだこの端末に保存されていません。空き容量を確認してから、もう一度保存してください',
          actionLabel: 'もう一度保存',
          onAction: () => _retry(context, ref),
        ),
      StorageIssue.recoveryPending => StatusBanner(
          kind: BannerKind.error,
          message: '前回止まった保存を、まだ元に戻せていません',
          detail: '表示中のデータは記録から読んだ整った状態です。戻せるまで、ドライブへの保存と自動バックアップを止めています',
          actionLabel: 'もう一度保存',
          onAction: () => _retry(context, ref),
        ),
      StorageIssue.unrecoverable => StatusBanner(
          kind: BannerKind.error,
          message: '保存データが途中で混ざっている可能性があります',
          detail: 'ドライブから取り込み直すか、設定の「バックアップから復元」で戻してください。それまでドライブへの保存と自動バックアップを止めています',
          actionLabel: 'ドライブから取り込む',
          onAction: () => _pullFromDrive(context, ref),
        ),
      null => status.recoveredOnStartup
          ? const StatusBanner(
              kind: BannerKind.info,
              message: '前回の保存が途中で止まっていたため、整った状態に戻しました',
            )
          : const SizedBox.shrink(),
    };
  }
}
