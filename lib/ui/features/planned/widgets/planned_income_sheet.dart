// 💡 予定入金（仕送り・返金・臨時収入など）の管理シート（Phase 5-5c で ViewModel へ。以前は lib/widgets）。
//   給料はシフトから自動計算するので、それ以外の入ってくるお金をここに登録する。
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../../widgets/app_sheet.dart';
import '../../../../widgets/edit_check.dart';
import '../../balance/widgets/balance_dialogs.dart' show confirmDrawsBeforeDeposit;
import '../view_models/planned_incomes_view_model.dart';
import '../../../notice.dart';
import '../../../tokens.dart';
import '../../../components.dart';
import '../../../form_parts.dart';

Future<void> showPlannedIncomeSheet(BuildContext context) async {
  await showAppSheet<void>(context, (_) => const _PlannedIncomeSheet());
}

class _PlannedIncomeSheet extends ConsumerWidget {
  const _PlannedIncomeSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(plannedIncomesViewModelProvider);
    final vm = ref.read(plannedIncomesViewModelProvider.notifier);
    return SheetBody(
      title: '予定入金',
      caption: '給料以外に入ってくる予定のお金（仕送り・返金など）',
      trailing: TextButton.icon(
        icon: const Icon(Icons.add),
        label: const Text('追加'),
        onPressed: () => _editPlanned(context, null),
      ),
      children: [
        // 予定日が過ぎて未受け取りのもの
        if (s.due.isNotEmpty) ...[
          const Text('受け取り待ち', style: AppText.bodyBold),
          for (final e in s.due)
            Container(
              margin: const EdgeInsets.only(top: AppSpace.s),
              padding: const EdgeInsets.symmetric(horizontal: AppSpace.m),
              decoration: BoxDecoration(color: AppColors.incomeBg, borderRadius: BorderRadius.circular(AppRadius.m)),
              child: Column(
                children: [
                  ItemRow(
                    title: e.title,
                    caption: DateFormat('M月d日').format(e.date),
                    trailing: MoneyText(e.amount, signed: true),
                  ),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      TextButton(
                        onPressed: () {
                          if (vm.skip(e)) return;
                          showNotice(context, PlannedIncomesViewModel.changed);
                        },
                        child: const Text('今回は無し'),
                      ),
                      TextButton(
                        onPressed: () async {
                          // ⚠️ 受け取りも残高の基準日を進める。未処理の引き落としを先に
                          if (!await confirmDrawsBeforeDeposit(context)) return;
                          // ⚠️ 引き落としを確かめている間に処理されていたら、二重に足さない（判定は取引の中）
                          if (!vm.receive(e) && context.mounted) {
                            showNotice(context, PlannedIncomesViewModel.changed);
                          }
                        },
                        child: const Text('受け取った'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          const SizedBox(height: AppSpace.l),
          const Text('登録した予定', style: AppText.bodyBold),
        ],

        // 登録一覧
        if (s.lines.isEmpty)
          const EmptyState(icon: Icons.savings_outlined, message: '登録された予定入金はありません')
        else
          for (final p in s.lines)
            ItemRow(
              leading: IconBadge(p.monthly ? Icons.event_repeat : Icons.event_available,
                  color: AppColors.income, background: AppColors.incomeBg),
              title: p.title,
              caption: p.monthly ? '毎月${p.date.day}日' : DateFormat('yyyy/M/d').format(p.date),
              trailing: MoneyText(p.amount, signed: true),
              onTap: () => _editPlanned(context, p),
              action: IconButton(
                tooltip: '${p.title}を削除',
                icon: const Icon(Icons.delete_outline, color: AppColors.subtle),
                onPressed: () => vm.remove(p),
              ),
            ),
      ],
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
  String? _error;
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
      setState(() => _error = err);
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
        child: FormColumn(
          children: [
            TextField(
              controller: _title,
              decoration: const InputDecoration(labelText: '内容', hintText: '例: 仕送り、返金'),
            ),
            TextField(
              controller: _amount,
              keyboardType: TextInputType.number,
              decoration: yenInput('金額'),
            ),
            PickField(
              label: '入金予定日',
              value: DateFormat('yyyy/M/d').format(_date),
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
              title: const Text('毎月くり返す'),
              subtitle: Text('毎月${_date.day}日に入る予定にする'),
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
