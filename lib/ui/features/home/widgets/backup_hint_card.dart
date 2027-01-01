// 💡 バックアップの案内（Phase 7h）。ドライブと同期していない人にだけ出す。閉じたら 30 日は出さない
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../components.dart';
import '../../../tokens.dart';
import '../../backup/widgets/backup_sheets.dart';
import '../../settings/widgets/settings_screen.dart' show turnOnDriveSync;
import '../view_models/backup_hint_view_model.dart';

class BackupHintCard extends ConsumerWidget {
  const BackupHintCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(backupHintProvider)) return const SizedBox.shrink();
    return SectionCard(
      title: 'データの控えを残しませんか？',
      icon: Icons.save_outlined,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            '家計のデータは、この端末の中に保存しています。端末が壊れたり、ブラウザのデータやアプリを消したりすると、控えが無ければ元に戻せません。',
            style: AppText.body,
          ),
          const SizedBox(height: AppSpace.xs),
          Wrap(
            spacing: AppSpace.xs,
            children: [
              TextButton(onPressed: () => turnOnDriveSync(context), child: const Text('Google ドライブと同期する')),
              TextButton(onPressed: () => exportBackupFile(context), child: const Text('ファイルに書き出す')),
              TextButton(
                onPressed: () => ref.read(backupHintActionsProvider).later(),
                child: const Text('あとで', style: TextStyle(color: AppColors.subtle)),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
