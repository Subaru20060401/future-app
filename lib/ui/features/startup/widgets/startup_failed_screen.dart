// 💡 端末の保存データを読めなかったときの画面（起動の段階が failed の間、ふだんの画面の代わりに出す。lib/widgets/app_gate.dart）。
//   ⚠️ 空の家計簿を出さない（残高 0 円・明細なしを正しいものとして見せない・その上に入力させない）。
//   ⚠️ 復元は、読めない保存データを置き換える。先に「読めないデータを書き出す」ができることを必ず見せる
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/command.dart';
import '../../../tokens.dart';
import '../../backup/widgets/backup_sheets.dart';
import '../view_models/startup_view_model.dart';

class StartupFailedScreen extends ConsumerWidget {
  const StartupFailedScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(startupRecoveryProvider);
    final vm = ref.read(startupRecoveryProvider.notifier);
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.all(AppSpace.l),
              children: [
                const Icon(Icons.error_outline, size: 48, color: AppColors.warning),
                const SizedBox(height: AppSpace.m),
                const Text('保存データを読み込めませんでした', style: AppText.title, textAlign: TextAlign.center),
                const SizedBox(height: AppSpace.s),
                const Text(
                  '端末の中のデータはそのまま残っています。上書きを防ぐため、入力・同期・自動保存を止めています。',
                  style: AppText.body,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: AppSpace.l),
                _Action(
                  icon: Icons.refresh,
                  label: 'もう一度読み込む',
                  state: s.reload,
                  primary: true,
                  onPressed: s.busy ? null : vm.reload,
                ),
                const SizedBox(height: AppSpace.l),
                const Text('直らないとき', style: AppText.title),
                const Text('復元すると、この端末の読めないデータは復元した内容に置き換わります。先に書き出しておくと、あとで調べられます。',
                    style: AppText.caption),
                const SizedBox(height: AppSpace.s),
                _Action(
                  icon: Icons.save_alt,
                  label: '読めないデータを書き出す',
                  onPressed: s.busy ? null : () => _exportRaw(context, vm),
                ),
                _Action(
                  icon: Icons.cloud_download,
                  label: 'Googleドライブから復元',
                  state: s.drive,
                  onPressed: s.busy ? null : () => _restoreFromDrive(context, vm),
                ),
                _Action(
                  icon: Icons.file_open,
                  label: 'バックアップのファイルから復元',
                  onPressed: s.busy ? null : () => importBackupFromFile(context),
                ),
                _Action(
                  icon: Icons.content_paste,
                  label: 'バックアップを貼り付けて復元',
                  onPressed: s.busy ? null : () => showPasteImportDialog(context),
                ),
                if (!kIsWeb)
                  _Action(
                    icon: Icons.history,
                    label: '自動バックアップから復元',
                    onPressed: s.busy ? null : () => showRestoreBackupSheet(context),
                  ),
                _Action(
                  icon: Icons.info_outline,
                  label: '読めない理由を見る',
                  onPressed: s.busy ? null : () => _showDiagnosis(context, vm),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  static Future<void> _restoreFromDrive(BuildContext context, StartupRecoveryViewModel vm) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('ドライブから復元しますか？'),
        content: const Text('この端末の読めないデータを、Googleドライブに保存してある内容で置き換えます。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog, false), child: const Text('やめる')),
          FilledButton(onPressed: () => Navigator.pop(dialog, true), child: const Text('復元する')),
        ],
      ),
    );
    if (ok == true) await vm.restoreFromDrive();
  }

  static Future<void> _exportRaw(BuildContext context, StartupRecoveryViewModel vm) async {
    final messenger = ScaffoldMessenger.of(context);
    final String text;
    try {
      text = await vm.exportRaw();
    } catch (_) {
      messenger.showSnackBar(const SnackBar(content: Text('端末の保存を開けませんでした')));
      return;
    }
    if (context.mounted) await exportTextToFile(context, 'pocket_maid_unreadable', 'json', text);
  }

  static Future<void> _showDiagnosis(BuildContext context, StartupRecoveryViewModel vm) async {
    final text = await vm.diagnosis();
    if (!context.mounted) return;
    await showDialog<void>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('読めない理由'),
        content: SingleChildScrollView(child: SelectableText(text, style: AppText.caption)),
        actions: [
          TextButton(
            onPressed: () => Clipboard.setData(ClipboardData(text: text)),
            child: const Text('コピー'),
          ),
          TextButton(onPressed: () => Navigator.pop(dialog), child: const Text('閉じる')),
        ],
      ),
    );
  }
}

/// 1 つの操作（押せる高さ 48 以上・実行中の表示・失敗の理由）
class _Action extends StatelessWidget {
  const _Action({
    required this.icon,
    required this.label,
    required this.onPressed,
    this.state = CommandState.idle,
    this.primary = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  final CommandState state;
  final bool primary;

  @override
  Widget build(BuildContext context) {
    final leading = state.isRunning
        ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
        : Icon(icon);
    const size = Size.fromHeight(AppSpace.minTap);
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpace.s),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (primary)
            FilledButton.icon(
                onPressed: onPressed,
                icon: leading,
                label: Text(label),
                style: FilledButton.styleFrom(minimumSize: size))
          else
            OutlinedButton.icon(
                onPressed: onPressed,
                icon: leading,
                label: Text(label),
                style: OutlinedButton.styleFrom(minimumSize: size)),
          if (state.error case final error?)
            Padding(
              padding: const EdgeInsets.only(top: AppSpace.xs),
              child: Semantics(
                liveRegion: true,
                child: Text(error, style: AppText.caption.copyWith(color: AppColors.warning)),
              ),
            ),
        ],
      ),
    );
  }
}
