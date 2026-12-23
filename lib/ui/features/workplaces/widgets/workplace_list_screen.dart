import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../components.dart';
import '../../../tokens.dart';
import '../view_models/workplace_list_view_model.dart';
import 'workplace_edit_screen.dart';

// 勤務先一覧。タップで編集、下部のボタンで追加。退職済みは下に畳む。ViewModel: workplace_list_view_model.dart
class WorkplaceListScreen extends ConsumerWidget {
  const WorkplaceListScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(workplaceListViewModelProvider);
    void open(String? id) =>
        Navigator.push(context, MaterialPageRoute(builder: (_) => WorkplaceEditScreen(workplaceId: id)));

    Widget tile(WorkplaceRow w) => ListTile(
          leading: Container(
            width: 14,
            height: 14,
            decoration: BoxDecoration(color: Color(w.colorValue), shape: BoxShape.circle),
          ),
          title: Text(w.name),
          subtitle: w.subtitle == null ? null : Text(w.subtitle!, style: AppText.caption),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => open(w.id),
        );

    return Scaffold(
      appBar: AppBar(title: const Text('勤務先一覧')),
      body: Column(
        children: [
          Expanded(
            child: ListView(
              children: [
                for (final u in s.unlinked)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: AppSpace.m),
                    child: StatusBanner(
                      kind: BannerKind.caution,
                      message: '「${u.name}」のシフト ${u.count} 件が、勤務先とつながっていません',
                      detail: '以前に勤務先を削除したシフトです（${_day(u.first)}〜${_day(u.last)}）。'
                          '給料日が分からないため、残高の予想に入っていません',
                      actionLabel: '勤務先を選ぶ',
                      onAction: () => _link(context, ref, u, [...s.rows, ...s.retired]),
                    ),
                  ),
                if (s.rows.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(AppSpace.xl),
                    child: Text(
                      s.retired.isEmpty ? '勤務先がまだありません。\n下のボタンから追加してください。' : '勤務中の勤務先はありません。',
                      textAlign: TextAlign.center,
                      style: AppText.body.copyWith(color: AppColors.subtle),
                    ),
                  ),
                for (final (i, w) in s.rows.indexed) ...[if (i > 0) const Divider(height: 1), tile(w)],
                if (s.retired.isNotEmpty) ...[
                  const Divider(height: 1),
                  ExpansionTile(
                    shape: const Border(),
                    title: Text('退職済み（${s.retired.length}）', style: AppText.body.copyWith(color: AppColors.subtle)),
                    children: [for (final w in s.retired) tile(w)],
                  ),
                ],
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(AppSpace.l),
            child: SizedBox(
              height: 52,
              width: double.infinity,
              child: ElevatedButton(
                style: ElevatedButton.styleFrom(backgroundColor: Colors.green, foregroundColor: Colors.white),
                onPressed: () => open(null),
                child: const Text('勤務先を追加する', style: TextStyle(fontSize: 16)),
              ),
            ),
          ),
        ],
      ),
    );
  }

  static String _day(DateTime d) => '${d.year}/${d.month}/${d.day}';

  // つながりの切れたシフトを、どの勤務先のものか選んでつなぐ
  static Future<void> _link(
      BuildContext context, WidgetRef ref, UnlinkedShifts group, List<WorkplaceRow> choices) async {
    final messenger = ScaffoldMessenger.of(context);
    final id = await showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text('「${group.name}」のシフト ${group.count} 件の勤務先', style: AppText.title),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, AppSpace.s),
            child: Text(
              choices.isEmpty
                  ? '先に「勤務先を追加する」で、締日と給料日を登録してください。'
                  : '選んだ勤務先の締日・給料日で、給料が計算されます。シフトの時給と手当は変わりません。\n'
                      'もう受け取った給料がホームの「確認待ち」に出たら、残高に入っていると答えてください。\n'
                      '同じ勤務先が無ければ、先に「勤務先を追加する」で登録してください。',
              style: AppText.caption,
            ),
          ),
          for (final w in choices)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, w.id),
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
              child: Row(children: [
                Container(
                    width: 12, height: 12, decoration: BoxDecoration(color: Color(w.colorValue), shape: BoxShape.circle)),
                const SizedBox(width: AppSpace.s),
                Expanded(child: Text(w.name)),
              ]),
            ),
          Align(
            alignment: Alignment.centerRight,
            child: Padding(
              padding: const EdgeInsets.only(right: AppSpace.m),
              child: TextButton(onPressed: () => Navigator.pop(context), child: const Text('キャンセル')),
            ),
          ),
        ],
      ),
    );
    if (id == null || !context.mounted) return;
    final n = ref.read(workplaceListViewModelProvider.notifier).link(group, id);
    messenger.showSnackBar(SnackBar(
        content: Text(n > 0 ? 'シフト $n 件をつなぎました' : 'つなげませんでした。開いている間に内容が変わったので、もう一度確認してください')));
  }
}
