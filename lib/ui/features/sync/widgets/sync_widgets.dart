// 💡 同期の状態の表示（Phase 6d）。ふだんの画面には更新ボタンを置かず（自動で更新する）、いまの状態だけを出す。
//   ・SyncIndicator: アプリバーの小さな印。押すと詳細
//   ・SyncStatusLine: ホームの一番上の 1 行。本人の操作が要るとき・失敗したときは、色と操作を変えて出す
//   ・SyncStatusTile: 設定の行
//   ・詳細のシート: 端末の保存・メール・ドライブを分けて出す。「今すぐ確認」はここと設定から
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../widgets/app_sheet.dart';
import '../../../../widgets/drive_sync_dialog.dart';
import '../../../components.dart';
import '../../../core/routes.dart';
import '../../../tokens.dart';
import '../view_models/sync_view_model.dart';
import 'event_log_screen.dart';

(IconData, Color) _look(SyncTone tone) => switch (tone) {
      SyncTone.ok => (Icons.cloud_done_outlined, AppColors.subtle),
      SyncTone.working => (Icons.cloud_sync_outlined, AppColors.subtle),
      SyncTone.waiting => (Icons.cloud_queue, AppColors.subtle),
      SyncTone.problem => (Icons.cloud_off_outlined, AppColors.caution),
    };

Future<void> _run(BuildContext context, WidgetRef ref, SyncAction action) async {
  if (action == SyncAction.choose) {
    await runDriveSyncFrom(context);
    return;
  }
  final messenger = ScaffoldMessenger.of(context);
  final error = await ref.read(syncActionsProvider).syncNow();
  if (error != null) messenger.showSnackBar(SnackBar(content: Text(error)));
}

/// アプリバーの印。同期を使っていなければ出さない
class SyncIndicator extends ConsumerWidget {
  const SyncIndicator({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(syncViewProvider);
    if (!s.used) return const SizedBox.shrink();
    final (icon, color) = _look(s.tone);
    return IconButton(
      tooltip: '同期の状態: ${s.label}',
      onPressed: () => showSyncDetails(context),
      icon: Icon(icon, color: color),
    );
  }
}

/// ホームの一番上の 1 行（同期を使っていなければ出さない）
class SyncStatusLine extends ConsumerWidget {
  const SyncStatusLine({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(syncViewProvider);
    if (!s.used) return const SizedBox.shrink();
    if (s.action != SyncAction.none) {
      return StatusBanner(
        kind: BannerKind.caution,
        message: s.label,
        detail: s.detail,
        actionLabel: s.busy
            ? null
            : switch (s.action) {
                SyncAction.choose => '選ぶ',
                SyncAction.reconnect => '更新する',
                _ => '再試行',
              },
        onAction: () => _run(context, ref, s.action),
      );
    }
    final (icon, color) = _look(s.tone);
    return Align(
      alignment: Alignment.centerRight,
      child: TextButton.icon(
        style: TextButton.styleFrom(
          foregroundColor: color,
          minimumSize: const Size(AppSpace.minTap, AppSpace.minTap),
          textStyle: AppText.caption,
        ),
        onPressed: () => showSyncDetails(context),
        icon: Icon(icon, size: 16),
        label: Text(s.label),
      ),
    );
  }
}

/// 設定の行（自動の更新・同期が今どうなっているか。押すと詳細と「今すぐ確認」）
class SyncStatusTile extends ConsumerWidget {
  const SyncStatusTile({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(syncViewProvider);
    if (!s.used) return const SizedBox.shrink();
    final (icon, color) = _look(s.tone);
    return ListTile(
      leading: Icon(icon, color: color),
      title: const Text('更新と同期の状態'),
      subtitle: Text(s.label),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => showSyncDetails(context),
    );
  }
}

Future<void> showSyncDetails(BuildContext context) => showAppSheet<void>(context, (_) => const _SyncDetails(), dragHandle: true);

class _SyncDetails extends ConsumerWidget {
  const _SyncDetails();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(syncViewProvider);
    return Padding(
      padding: const EdgeInsets.fromLTRB(AppSpace.l, 0, AppSpace.l, AppSpace.l),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('同期の状態', style: AppText.title),
          const SizedBox(height: AppSpace.s),
          for (final line in [s.storage, s.gmail, s.drive]) _DetailRow(line),
          const SizedBox(height: AppSpace.s),
          const Text('画面を開いている間は、自動で確認します。', style: AppText.caption),
          const SizedBox(height: AppSpace.m),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: s.busy || !s.used
                  ? null
                  : () async {
                      // 選ぶ画面は、このシートを閉じてから出す
                      final host = Navigator.of(context).context;
                      if (s.action == SyncAction.choose) Navigator.pop(context);
                      await _run(s.action == SyncAction.choose ? host : context, ref, s.action);
                    },
              child: Text(s.busy
                  ? '確認しています…'
                  : switch (s.action) {
                      SyncAction.choose => 'どちらを残すか選ぶ',
                      SyncAction.reconnect => 'Google の連携を更新する',
                      _ => '今すぐ確認',
                    }),
            ),
          ),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: () {
                final navigator = Navigator.of(context)..pop();
                navigator.push(viewRoute<void>((_) => const EventLogScreen()));
              },
              child: const Text('これまでの記録を見る'),
            ),
          ),
        ],
      ),
    );
  }
}

class _DetailRow extends StatelessWidget {
  const _DetailRow(this.line);
  final SyncLine line;

  @override
  Widget build(BuildContext context) {
    final (icon, color) = switch (line.tone) {
      SyncTone.ok => (Icons.check_circle_outline, AppColors.income),
      SyncTone.working => (Icons.sync, AppColors.subtle),
      SyncTone.waiting => (Icons.remove_circle_outline, AppColors.subtle),
      SyncTone.problem => (Icons.error_outline, AppColors.caution),
    };
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpace.s),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 20, color: color),
          const SizedBox(width: AppSpace.s),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(line.title, style: AppText.body),
                for (final d in line.details) Text(d, style: AppText.caption),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
