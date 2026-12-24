import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import '../../../../domain/models/money.dart' show BalanceEntryKind;
import '../../../../money_format.dart';
import '../../../tokens.dart';
import '../view_models/balance_history_view_model.dart';
import '../../../notice.dart';
import '../../../form_parts.dart';
import '../../../components.dart';

// 💡 口座残高に反映した「入金・引き落とし」の履歴。ViewModel: balance_history_view_model.dart
//   いつ・何を・いくら反映したかを確認でき、間違えたら取り消せる。
//   💡 デビットは残高を書き換えないので履歴に残らない。口座からは出ていくお金なので、明細から作って一緒に並べる（ViewModel）。
class BalanceHistoryScreen extends ConsumerWidget {
  const BalanceHistoryScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(balanceHistoryViewModelProvider);
    final vm = ref.read(balanceHistoryViewModelProvider.notifier);
    // 月の見出しと行を 1 つの一覧にする（行が多くても、見えるぶんだけ作る）
    final items = <Object>[];
    DateTime? month;
    for (final e in state.rows) {
      final m = DateTime(e.at.year, e.at.month);
      if (m != month) items.add(m);
      month = m;
      items.add(e);
    }

    return Scaffold(
      appBar: AppBar(title: const Text('入出金の履歴')),
      floatingActionButton: FloatingActionButton.extended(
        heroTag: 'add_past_entry',
        icon: const Icon(Icons.playlist_add),
        label: const Text('記録を追加'),
        onPressed: () => showDialog<void>(context: context, builder: (_) => _PastEntryDialog(vm)),
      ),
      body: LayoutBuilder(
        builder: (context, c) => ListView.builder(
          padding: EdgeInsets.fromLTRB(_side(c), 0, _side(c), 88),
          itemCount: items.length + 1 + (items.isEmpty ? 1 : 0),
          itemBuilder: (context, i) {
            if (i == 0) return _header(state, vm);
            if (items.isEmpty) {
              return const EmptyState(
                icon: Icons.receipt_long_outlined,
                message: '履歴はまだありません',
                detail: '入金や引き落としを残高に反映すると、ここに残ります',
              );
            }
            final e = items[i - 1];
            return e is LedgerItem ? _row(context, vm, e) : GroupHeader(DateFormat('yyyy年M月').format(e as DateTime));
          },
        ),
      ),
    );
  }

  static double _side(BoxConstraints c) => c.maxWidth > AppWidth.form ? (c.maxWidth - AppWidth.form) / 2 : 0;

  Widget _header(BalanceHistoryState state, BalanceHistoryViewModel vm) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: AppSpace.l, vertical: AppSpace.s),
              child: Column(
                children: [
                  AmountRow(label: '入金の合計', amount: state.depositTotal, signed: true),
                  AmountRow(label: '引き落としの合計', amount: -state.drawTotal, signed: true),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpace.l, vertical: AppSpace.xs),
            child: Wrap(
              spacing: AppSpace.s,
              children: [
                for (final (filter, label) in const [
                  (LedgerFilter.all, 'すべて'),
                  (LedgerFilter.deposits, '入金'),
                  (LedgerFilter.draws, '引き落とし'),
                ])
                  ChoiceChip(
                    label: Text(label),
                    selected: state.filter == filter,
                    onSelected: (_) => vm.setFilter(filter),
                  ),
              ],
            ),
          ),
        ],
      );

  Widget _row(BuildContext context, BalanceHistoryViewModel vm, LedgerItem e) {
    final at = DateFormat('M/d HH:mm').format(e.at);
    return ItemCard(
      leading: IconBadge(
        e.isDeposit ? Icons.south_west : Icons.north_east,
        color: e.isDeposit ? AppColors.income : AppColors.expense,
        background: e.isDeposit ? AppColors.incomeBg : AppColors.expenseBg,
      ),
      title: e.label,
      // 💡 デビットは明細から作った行。残高は動かしていない
      tags: [if (e.isDebit) const Tag('デビット')],
      caption: e.balanceAfter == null
          ? '$at  ・  使った時点で口座から引かれています'
          // 💡 記録だけの行は残高を動かしていない（「→ 残高」と出すと反映したように見える）
          : e.recordOnly
              ? '$at  ・  記録のみ（残高は動かしていません）'
              : '$at  →  残高 ${yen(e.balanceAfter!)}',
      trailing: MoneyText(e.isDeposit ? e.amount : -e.amount, signed: true),
      // デビットは明細が正本なので、ここでは取り消せない
      action: e.isDebit
          ? null
          : IconButton(
              tooltip: '取り消す',
              icon: const Icon(Icons.undo),
              onPressed: () => _confirmUndo(context, vm, e),
            ),
    );
  }

  Future<void> _confirmUndo(BuildContext context, BalanceHistoryViewModel vm, LedgerItem e) async {
    final ok = await confirmAction(
      context,
      title: 'この記録を取り消しますか？',
      action: '取り消す',
      cancel: 'やめる',
      danger: true,
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('${e.label}  ${yen(e.isDeposit ? e.amount : -e.amount, signed: true)}', style: AppText.bodyBold),
          const SizedBox(height: AppSpace.s),
          // 💡 記録だけの行は残高を動かしていないので、取り消しても残高は変わらない
          if (e.recordOnly)
            const Text('記録だけを消します。残高は変わりません。', style: AppText.body)
          else ...[
            Text('残高が ${yen(vm.balanceAfterUndo(e))} に戻ります。', style: AppText.body),
            const Text('元の通知は未処理に戻るので、入力し直せます。', style: AppText.caption),
          ],
        ],
      ),
    );
    if (!ok) return;
    final message = vm.undo(e);
    if (message != null && context.mounted) showNotice(context, message);
  }
}

// 💡 過去の入出金を履歴だけに書き足す（残高は変えない）
class _PastEntryDialog extends StatefulWidget {
  const _PastEntryDialog(this.vm);

  final BalanceHistoryViewModel vm;

  @override
  State<_PastEntryDialog> createState() => _PastEntryDialogState();
}

class _PastEntryDialogState extends State<_PastEntryDialog> {
  final _label = TextEditingController();
  final _amount = TextEditingController();
  var _kind = BalanceEntryKind.draw;
  late DateTime _date = widget.vm.now();
  String? _error;

  @override
  void dispose() {
    _label.dispose();
    _amount.dispose();
    super.dispose();
  }

  void _save() {
    final error = widget.vm.addPastEntry(kind: _kind, label: _label.text, amountText: _amount.text, at: _date);
    if (error != null) return setState(() => _error = error);
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('記録を追加'),
        content: SingleChildScrollView(
          child: FormColumn(
            children: [
              const Text('すでに反映済みの入出金を、記録としてだけ残します。残高は変わりません。', style: AppText.caption),
              Wrap(
                spacing: AppSpace.s,
                children: [
                  for (final (kind, label) in const [
                    (BalanceEntryKind.deposit, '入金'),
                    (BalanceEntryKind.draw, '引き落とし'),
                  ])
                    ChoiceChip(
                      label: Text(label),
                      selected: _kind == kind,
                      onSelected: (_) => setState(() => _kind = kind),
                    ),
                ],
              ),
              TextField(controller: _label, decoration: const InputDecoration(labelText: '内容（カード名・バイト名など）')),
              TextField(controller: _amount, keyboardType: TextInputType.number, decoration: yenInput('金額')),
              PickField(
                label: '日付',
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
              if (_error != null) FormErrorLine(_error!),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('キャンセル')),
          FilledButton(onPressed: _save, child: const Text('記録する')),
        ],
      );
}
