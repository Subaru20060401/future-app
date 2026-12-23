// 💡 ホームの上に出す、端末の保存の状態の知らせ（同期の状態は lib/ui/features/sync）。
//   順調なときは何も出さない。自分の操作が要るとき（保存の失敗・回復待ち）だけ出す。
//   保存の状態は storageStatusProvider。
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/drive_link.dart';
import '../app/household_status.dart';
import '../data/stores/persistence_engine.dart';
import '../ui/components.dart';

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
