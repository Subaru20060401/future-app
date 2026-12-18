import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../screens/workplace_edit_screen.dart';
import '../view_models/workplace_list_view_model.dart';

// 勤務先一覧。参考画像1準拠。タップで編集、下部のボタンで追加。ViewModel: workplace_list_view_model.dart
class WorkplaceListScreen extends ConsumerWidget {
  const WorkplaceListScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final rows = ref.watch(workplaceListViewModelProvider).rows;

    return Scaffold(
      appBar: AppBar(title: const Text('勤務先一覧')),
      body: Column(
        children: [
          Expanded(
            child: rows.isEmpty
                ? const Center(
                    child: Text('勤務先がまだありません。\n下のボタンから追加してください。',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: Colors.grey)),
                  )
                : ListView.separated(
                    itemCount: rows.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (context, i) {
                      final w = rows[i];
                      return ListTile(
                        leading: Container(
                          width: 14,
                          height: 14,
                          decoration: BoxDecoration(
                              color: Color(w.colorValue), shape: BoxShape.circle),
                        ),
                        title: Text(w.name),
                        subtitle: w.subtitle != null
                            ? Text(w.subtitle!, style: const TextStyle(fontSize: 12))
                            : null,
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () {
                          final workplace =
                              ref.read(workplaceListViewModelProvider.notifier).workplaceForEdit(w.id);
                          if (workplace == null) return; // 💡 開く前に消えていたら何もしない
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                                builder: (_) => WorkplaceEditScreen(workplace: workplace)),
                          );
                        },
                      );
                    },
                  ),
          ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: SizedBox(
              height: 52,
              width: double.infinity,
              child: ElevatedButton(
                style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.green, foregroundColor: Colors.white),
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const WorkplaceEditScreen()),
                ),
                child: const Text('勤務先を追加する', style: TextStyle(fontSize: 16)),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
