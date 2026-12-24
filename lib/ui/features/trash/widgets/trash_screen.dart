import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import '../../../../money_format.dart';
import '../../../card_icon.dart';
import '../view_models/trash_view_model.dart';
import '../../../tokens.dart';
import '../../../components.dart';
import '../../../form_parts.dart';

// 削除した支払いのゴミ箱。復元・完全削除ができる（PCのゴミ箱と同じ）。ViewModel: trash_view_model.dart
class TrashScreen extends ConsumerWidget {
  const TrashScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final trash = ref.watch(trashViewModelProvider).rows;
    final vm = ref.read(trashViewModelProvider.notifier);

    return Scaffold(
      appBar: AppBar(
        title: const Text('削除した明細（ゴミ箱）'),
        actions: [
          if (trash.isNotEmpty)
            TextButton(
              style: TextButton.styleFrom(foregroundColor: AppColors.warning),
              onPressed: () async {
                final ok = await confirmAction(context,
                    title: 'ゴミ箱を空にする', message: '完全に削除します。元に戻せません。よろしいですか？', action: '空にする', danger: true);
                if (ok) vm.emptyTrash();
              },
              child: const Text('空にする'),
            ),
        ],
      ),
      body: trash.isEmpty
          ? const EmptyState(
              icon: Icons.delete_outline,
              message: 'ゴミ箱は空です',
              detail: '削除した明細はここに入り、メールを取り込み直しても復活しません',
            )
          : PageList(
              children: [
                const PageNote('削除した明細はここに入ります。更新（メール取得）で復活しません。復元すると支払い管理に戻ります'),
                for (final p in trash)
                  ItemCard(
                    leading: CardIcon(p.cardName, size: 28),
                    title: p.cardName,
                    caption: [DateFormat('yyyy/M/d').format(p.date), if (p.note.isNotEmpty) p.note].join(' ・ '),
                    trailing: Text(yen(p.amount), style: AppText.amount),
                    action: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          tooltip: '復元',
                          icon: const Icon(Icons.restore, color: AppColors.income),
                          onPressed: () => vm.restore(p.id),
                        ),
                        IconButton(
                          tooltip: '完全に削除',
                          icon: const Icon(Icons.delete_forever_outlined, color: AppColors.warning),
                          onPressed: () => vm.deleteForever(p.id),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
    );
  }
}
