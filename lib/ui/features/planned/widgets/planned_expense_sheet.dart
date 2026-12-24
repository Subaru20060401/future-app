// 💡 予定支出（車検・旅行・家電の買い替えなど）の管理シート（Phase 5-5c で ViewModel へ。以前は lib/widgets）。
//   毎月の固定費は「定期支払い」、カードの請求は「支払い」で扱う。
//   ここは「決まった日に一度だけ出ていくお金」を登録する場所。
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../../money_format.dart';
import '../../../../widgets/app_sheet.dart';
import '../../../../widgets/edit_check.dart';
import '../../../components.dart';
import '../view_models/planned_expenses_view_model.dart';
import '../../../notice.dart';
import '../../../tokens.dart';
import '../../../form_parts.dart';

Future<void> showPlannedExpenseSheet(BuildContext context) async {
  await showAppSheet<void>(context, (_) => const _PlannedExpenseSheet());
}

class _PlannedExpenseSheet extends ConsumerWidget {
  const _PlannedExpenseSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(plannedExpensesViewModelProvider);
    final vm = ref.read(plannedExpensesViewModelProvider.notifier);
    return SheetBody(
      title: '予定支出',
      caption: '車検・旅行・家電の買い替えなど、決まった日に出ていくお金。予定日の月の残高から引かれます。',
      trailing: TextButton.icon(
        icon: const Icon(Icons.add),
        label: const Text('追加'),
        onPressed: () => _edit(context, null),
      ),
      children: [
        if (s.lines.isEmpty)
          const EmptyState(icon: Icons.event_busy_outlined, message: 'まだありません')
        else
          for (final e in s.lines)
            ItemRow(
              leading: IconBadge(e.monthly ? Icons.event_repeat : Icons.event_outlined),
              title: e.title,
              muted: e.paidOnce,
              tags: [if (e.paidOnce) const Tag('払い済み')],
              caption: e.paidOnce
                  ? '見込みから外しています'
                  : e.monthly
                      ? '毎月${e.date.day}日${e.next != null ? '・次回 ${DateFormat('M/d').format(e.next!)}' : ''}'
                      : DateFormat('yyyy年M月d日').format(e.date),
              trailing: MoneyText(e.amount, color: e.paidOnce ? AppColors.subtle : null),
              onTap: () => _edit(context, e),
              action: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (e.paidOnce)
                    IconButton(
                      tooltip: '払い済みを取り消す',
                      icon: const Icon(Icons.undo, color: AppColors.subtle),
                      onPressed: () => vm.unmarkPaid(e),
                    )
                  else if (e.next != null)
                    IconButton(
                      tooltip: '払い済みにする',
                      icon: const Icon(Icons.check_circle_outline, color: AppColors.income),
                      onPressed: () async {
                        final next = e.next!;
                        final choice = await _confirmPaid(context, e, next);
                        if (choice == null) return;
                        // ⚠️ 確認の画面で見せた額・日付のまま渡す（開いている間に変わっていたら、取引の中で断る）
                        if (vm.pay(e, next, subtract: choice) || !context.mounted) return;
                        showNotice(context, PlannedExpensesViewModel.changed);
                      },
                    ),
                  IconButton(
                    tooltip: '${e.title}を削除',
                    icon: const Icon(Icons.delete_outline, color: AppColors.subtle),
                    onPressed: () => vm.remove(e),
                  ),
                ],
              ),
            ),
      ],
    );
  }
}

// 💡 予定日より前に払ったとき用。払ったお金は今の口座残高に入っている前提なので、
//   予想からこの回を外す（外さないと、残高と予想の両方で二重に引かれる）。
// 払った予定支出を、残高から引くか（true）、もう残高に入っているか（false）。やめたら null。
// 💡 以前は予想から外すだけで残高からは引かず、「先に残高を書き直して」と頼んでいた。
Future<bool?> _confirmPaid(BuildContext context, PlannedExpenseLine e, DateTime date) {
  return showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('払った'),
      content: Text(
        '「${e.title}」（${DateFormat('M/d').format(date)}・${yen(e.amount)}）を払い済みにします。\n\n'
        'いまの口座残高から引きますか？ 残高をすでに書き直していて、この支払いが入っているなら'
        '「もう残高に入っている」を選んでください。どちらも見込みからは外れます。',
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('やめる')),
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('もう残高に入っている')),
        FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('残高から引く')),
      ],
    ),
  );
}

Future<void> _edit(BuildContext context, PlannedExpenseLine? edit) =>
    showDialog<void>(context: context, builder: (_) => _PlannedExpenseDialog(edit: edit));

class _PlannedExpenseDialog extends ConsumerStatefulWidget {
  const _PlannedExpenseDialog({required this.edit});

  final PlannedExpenseLine? edit;

  @override
  ConsumerState<_PlannedExpenseDialog> createState() => _PlannedExpenseDialogState();
}

class _PlannedExpenseDialogState extends ConsumerState<_PlannedExpenseDialog> {
  late final _title = TextEditingController(text: widget.edit?.title ?? '');
  late final _amount = TextEditingController(text: widget.edit == null ? '' : '${widget.edit!.amount}');
  late DateTime _date = widget.edit?.date ?? ref.read(plannedExpensesViewModelProvider).today;
  late bool _monthly = widget.edit?.monthly ?? false;
  String? _error;
  late final EditCheck _check;

  @override
  void initState() {
    super.initState();
    _check = EditCheck(ref, EditedRow.plannedExpense, widget.edit?.id);
  }

  @override
  void dispose() {
    _title.dispose();
    _amount.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!await _check.confirm(context) || !mounted) return;
    final err = ref
        .read(plannedExpensesViewModelProvider.notifier)
        .save(widget.edit?.id, title: _title.text, amountText: _amount.text, date: _date, monthly: _monthly);
    if (err != null) {
      setState(() => _error = err);
      return;
    }
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    // 💡 開いている間も ViewModel を見ておく（autoDispose で消えて、保存先が無くならないように）
    ref.watch(plannedExpensesViewModelProvider);
    return AlertDialog(
      title: Text(widget.edit == null ? '予定支出を追加' : '予定支出を編集'),
      content: SingleChildScrollView(
        child: FormColumn(
          children: [
            TextField(
              controller: _title,
              decoration: const InputDecoration(labelText: '内容', hintText: '例: 車検、旅行'),
            ),
            TextField(
              controller: _amount,
              keyboardType: TextInputType.number,
              decoration: yenInput('金額'),
            ),
            PickField(
              label: '支払予定日',
              value: DateFormat('yyyy/M/d').format(_date),
              onTap: () async {
                final picked = await showDatePicker(
                  context: context,
                  initialDate: _date,
                  firstDate: DateTime(2020),
                  lastDate: DateTime(2060),
                );
                if (picked != null) setState(() => _date = picked);
              },
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('毎月くり返す'),
              subtitle: const Text('毎月同じ日に出ていくとき'),
              value: _monthly,
              onChanged: (v) => setState(() => _monthly = v),
            ),
            if (_error != null) FormErrorLine(_error!),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('キャンセル')),
        FilledButton(onPressed: _save, child: const Text('保存')),
      ],
    );
  }
}
