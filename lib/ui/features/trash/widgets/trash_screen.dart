import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import '../../../../money_format.dart';
import '../../../card_icon.dart';
import '../view_models/trash_view_model.dart';

// 削除した支払いのゴミ箱。復元・完全削除ができる（PCのゴミ箱と同じ）。ViewModel: trash_view_model.dart
class TrashScreen extends ConsumerWidget {
  const TrashScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final trash = ref.watch(trashViewModelProvider).rows;
    final vm = ref.read(trashViewModelProvider.notifier);

    return Scaffold(
      appBar: AppBar(
        title: const Text('削除した金額（ゴミ箱）'),
        actions: [
          if (trash.isNotEmpty)
            TextButton(
              onPressed: () async {
                final ok = await showDialog<bool>(
                  context: context,
                  builder: (_) => AlertDialog(
                    title: const Text('ゴミ箱を空にする'),
                    content: const Text('完全に削除します。元に戻せません。よろしいですか？'),
                    actions: [
                      TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('キャンセル')),
                      TextButton(
                          onPressed: () => Navigator.pop(context, true),
                          child: const Text('空にする', style: TextStyle(color: Colors.red))),
                    ],
                  ),
                );
                if (ok == true) vm.emptyTrash();
              },
              child: const Text('空にする', style: TextStyle(color: Colors.red)),
            ),
        ],
      ),
      body: trash.isEmpty
          ? const Center(
              child: Text('ゴミ箱は空です', style: TextStyle(color: Colors.grey)))
          : Column(
              children: [
                const Padding(
                  padding: EdgeInsets.all(12),
                  child: Text('削除した明細はここに入ります。更新（メール取得）で復活しません。\n復元すると支払い管理に戻ります。',
                      style: TextStyle(fontSize: 12, color: Colors.grey)),
                ),
                Expanded(
                  child: ListView(
                    children: trash.map((p) {
                      return Card(
                        child: ListTile(
                          leading: CardIcon(p.cardName, size: 28),
                          title: Text(p.cardName),
                          subtitle: Text(p.note.isNotEmpty
                              ? '${DateFormat('yyyy/M/d').format(p.date)} ・ ${p.note}'
                              : DateFormat('yyyy/M/d').format(p.date)),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text('¥${yenNum(p.amount)}', style: const TextStyle(color: Colors.grey)),
                              IconButton(
                                tooltip: '復元',
                                icon: const Icon(Icons.restore, color: Colors.green),
                                onPressed: () => vm.restore(p.id),
                              ),
                              IconButton(
                                tooltip: '完全に削除',
                                icon: const Icon(Icons.delete_forever, color: Colors.red),
                                onPressed: () => vm.deleteForever(p.id),
                              ),
                            ],
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                ),
              ],
            ),
    );
  }
}
