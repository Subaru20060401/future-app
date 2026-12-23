// 💡 予定入金（仕送り・返金・臨時収入など）の管理シート（Phase 5-5c で ViewModel へ。以前は lib/widgets）。
//   給料はシフトから自動計算するので、それ以外の入ってくるお金をここに登録する。
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../../money_format.dart';
import '../../../../widgets/app_sheet.dart';
import '../../../../widgets/edit_check.dart';
import '../../balance/widgets/balance_dialogs.dart' show confirmDrawsBeforeDeposit;
import '../view_models/planned_incomes_view_model.dart';

Future<void> showPlannedIncomeSheet(BuildContext context) async {
  await showAppSheet<void>(context, (_) => const _PlannedIncomeSheet());
}

class _PlannedIncomeSheet extends ConsumerWidget {
  const _PlannedIncomeSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(plannedIncomesViewModelProvider);
    final vm = ref.read(plannedIncomesViewModelProvider.notifier);
    return Padding(
      padding: EdgeInsets.only(left: 20, right: 20, top: 20, bottom: MediaQuery.of(context).viewInsets.bottom + 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(child: Text('予定入金', style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold))),
              TextButton.icon(
                icon: const Icon(Icons.add, size: 18),
                label: const Text('追加'),
                onPressed: () => _editPlanned(context, null),
              ),
            ],
          ),
          const Text('給料以外に入ってくる予定のお金（仕送り・返金など）', style: TextStyle(fontSize: 12, color: Colors.grey)),
          const SizedBox(height: 10),

          // 予定日が過ぎて未受け取りのもの
          if (s.due.isNotEmpty) ...[
            const Text('受け取り待ち', style: TextStyle(fontSize: 12, color: Colors.grey)),
            for (final e in s.due)
              Card(
                color: Colors.green[50],
                child: ListTile(
                  dense: true,
                  title: Text(e.title, style: const TextStyle(fontSize: 14)),
                  subtitle: Text(DateFormat('M月d日').format(e.date), style: const TextStyle(fontSize: 12)),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text('+¥${yenNum(e.amount)}',
                          style: const TextStyle(color: Colors.green, fontWeight: FontWeight.bold)),
                      const SizedBox(width: 8),
                      TextButton(
                        style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
                        onPressed: () async {
                          // ⚠️ 受け取りも残高の基準日を進める。未処理の引き落としを先に
                          if (!await confirmDrawsBeforeDeposit(context)) return;
                          // ⚠️ 引き落としを確かめている間に処理されていたら、二重に足さない（判定は取引の中）
                          if (!vm.receive(e) && context.mounted) {
                            ScaffoldMessenger.of(context)
                                .showSnackBar(const SnackBar(content: Text(PlannedIncomesViewModel.changed)));
                          }
                        },
                        child: const Text('受け取った'),
                      ),
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        tooltip: '今回は無し',
                        icon: const Icon(Icons.close, size: 16),
                        onPressed: () {
                          if (vm.skip(e)) return;
                          ScaffoldMessenger.of(context)
                              .showSnackBar(const SnackBar(content: Text(PlannedIncomesViewModel.changed)));
                        },
                      ),
                    ],
                  ),
                ),
              ),
            const Divider(height: 20),
          ],

          // 登録一覧
          if (s.lines.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 16),
              child: Text('登録された予定入金はありません', style: TextStyle(fontSize: 13, color: Colors.grey)),
            )
          else
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 280),
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final p in s.lines)
                    Card(
                      child: ListTile(
                        dense: true,
                        leading: const Icon(Icons.event_available, color: Colors.green, size: 20),
                        title: Text(p.title),
                        subtitle: Text(p.monthly ? '毎月${p.date.day}日' : DateFormat('yyyy/M/d').format(p.date)),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text('+¥${yenNum(p.amount)}', style: const TextStyle(fontWeight: FontWeight.bold)),
                            IconButton(
                              visualDensity: VisualDensity.compact,
                              icon: const Icon(Icons.edit, size: 16),
                              onPressed: () => _editPlanned(context, p),
                            ),
                            IconButton(
                              visualDensity: VisualDensity.compact,
                              icon: const Icon(Icons.delete_outline, size: 16, color: Colors.red),
                              onPressed: () => vm.remove(p.id),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

// 予定入金の追加・編集
Future<void> _editPlanned(BuildContext context, PlannedIncomeLine? existing) =>
    showDialog<void>(context: context, builder: (_) => _PlannedIncomeDialog(existing: existing));

class _PlannedIncomeDialog extends ConsumerStatefulWidget {
  const _PlannedIncomeDialog({required this.existing});

  final PlannedIncomeLine? existing;

  @override
  ConsumerState<_PlannedIncomeDialog> createState() => _PlannedIncomeDialogState();
}

class _PlannedIncomeDialogState extends ConsumerState<_PlannedIncomeDialog> {
  late final _title = TextEditingController(text: widget.existing?.title ?? '');
  late final _amount = TextEditingController(text: widget.existing == null ? '' : '${widget.existing!.amount}');
  late DateTime _date = widget.existing?.date ?? ref.read(plannedIncomesViewModelProvider).today;
  late bool _monthly = widget.existing?.monthly ?? false;
  late final EditCheck _check;

  @override
  void initState() {
    super.initState();
    _check = EditCheck(ref, EditedRow.plannedIncome, widget.existing?.id);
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
        .read(plannedIncomesViewModelProvider.notifier)
        .save(widget.existing?.id, title: _title.text, amountText: _amount.text, date: _date, monthly: _monthly);
    if (err != null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err)));
      return;
    }
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    // 💡 開いている間も ViewModel を見ておく（autoDispose で消えて、保存先が無くならないように）
    ref.watch(plannedIncomesViewModelProvider);
    return AlertDialog(
      title: Text(widget.existing == null ? '予定入金を追加' : '予定入金を編集'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: _title,
              decoration: const InputDecoration(labelText: '内容（仕送り・返金など）', isDense: true),
            ),
            TextField(
              controller: _amount,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: '金額', prefixText: '¥ ', isDense: true),
            ),
            const SizedBox(height: 8),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('入金予定日'),
              trailing: Text(DateFormat('yyyy/M/d').format(_date)),
              onTap: () async {
                final picked = await showDatePicker(
                  context: context,
                  initialDate: _date,
                  firstDate: DateTime(2020),
                  lastDate: DateTime(2035),
                );
                if (picked != null) setState(() => _date = picked);
              },
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              title: const Text('毎月繰り返す', style: TextStyle(fontSize: 14)),
              subtitle: Text('毎月${_date.day}日に入る予定にする', style: const TextStyle(fontSize: 12)),
              value: _monthly,
              onChanged: (v) => setState(() => _monthly = v),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('キャンセル')),
        ElevatedButton(onPressed: _save, child: const Text('保存')),
      ],
    );
  }
}
