import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../components.dart';
import '../../../tokens.dart';
import '../view_models/workplace_list_view_model.dart';
import 'workplace_edit_screen.dart';
import '../../../notice.dart';
import '../../../form_parts.dart';

// 勤務先一覧。タップで編集、下部のボタンで追加。退職済みは下に畳む。ViewModel: workplace_list_view_model.dart
class WorkplaceListScreen extends ConsumerWidget {
  const WorkplaceListScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(workplaceListViewModelProvider);
    void open(String? id) =>
        Navigator.push(context, MaterialPageRoute(builder: (_) => WorkplaceEditScreen(workplaceId: id)));

    Widget tile(WorkplaceRow w) => ItemCard(
          leading: ColorDot(w.colorValue),
          title: w.name,
          caption: w.subtitle,
          action: const Padding(
            padding: EdgeInsets.only(right: AppSpace.m),
            child: Icon(Icons.chevron_right, color: AppColors.subtle),
          ),
          onTap: () => open(w.id),
        );

    return Scaffold(
      appBar: AppBar(title: const Text('勤務先一覧')),
      body: Column(
        children: [
          Expanded(
            child: PageList(
              children: [
                for (final u in s.unlinked)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: AppSpace.m),
                    child: StatusBanner(
                      kind: BannerKind.caution,
                      message: '「${u.name}」のシフト ${u.count} 件が、勤務先とつながっていません',
                      detail: '以前に勤務先を削除したシフトです（${_day(u.first)}〜${_day(u.last)}）。'
                          '給料日が分からないため、残高の見込みに入っていません',
                      actionLabel: '勤務先を選ぶ',
                      onAction: () => _link(context, ref, u, [...s.rows, ...s.retired]),
                    ),
                  ),
                if (s.rows.isEmpty)
                  s.retired.isEmpty
                      ? const EmptyState(
                          icon: Icons.storefront_outlined,
                          message: '勤務先がまだありません',
                          detail: '勤務先に時給と給料日を入れると、シフトから給料の見込みを計算します',
                        )
                      : const PageNote('勤務中の勤務先はありません'),
                for (final w in s.rows) tile(w),
                if (s.retired.isNotEmpty)
                  Card(
                    clipBehavior: Clip.antiAlias,
                    child: ExpansionTile(
                      shape: const Border(),
                      title: Text('退職済み（${s.retired.length}）', style: AppText.bodyBold),
                      children: [
                        for (final w in s.retired)
                          ListTile(
                            leading: ColorDot(w.colorValue),
                            title: Text(w.name),
                            subtitle: w.subtitle == null ? null : Text(w.subtitle!),
                            trailing: const Icon(Icons.chevron_right, color: AppColors.subtle),
                            onTap: () => open(w.id),
                          ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: AppWidth.form),
              child: Padding(
                padding: const EdgeInsets.all(AppSpace.l),
                child: WideButton('勤務先を追加する', icon: Icons.add, onPressed: () => open(null)),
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
    final notify = noticesOf(context);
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
                ColorDot(w.colorValue, size: 12),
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
    notify(n > 0 ? 'シフト $n 件をつなぎました' : 'つなげませんでした。開いている間に内容が変わったので、もう一度確認してください');
  }
}
