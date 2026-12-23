// 💡 支払い管理の「ATM」タブ（View。Phase 5-5b）。ATM の引き出しの一覧・追加。
//   状態と操作は WithdrawalsViewModel。引き出し＝口座のお金が財布へ移る（消すと元に戻る）
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../../money_format.dart';
import '../../../../widgets/swipe_to_delete.dart';
import '../../../tokens.dart';
import '../view_models/withdrawals_view_model.dart';
import '../../../components.dart';

class WithdrawalsTab extends ConsumerWidget {
  const WithdrawalsTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(withdrawalsViewModelProvider);
    if (s.lines.isEmpty) {
      return const Center(child: Text('引き出し履歴はありません', style: TextStyle(color: AppColors.subtle)));
    }
    return ListView(
      children: [
        for (final w in s.lines)
          SwipeToDelete(
            itemKey: Key(w.id),
            onDelete: () => ref.read(withdrawalsViewModelProvider.notifier).remove(w.id),
            child: Card(
              child: ListTile(
                leading: const Icon(Icons.atm, color: Colors.brown),
                title: Text(yen(w.amount)),
                subtitle: Text('${DateFormat('M/d').format(w.date)}${w.memo.isNotEmpty ? ' / ${w.memo}' : ''}'),
              ),
            ),
          ),
      ],
    );
  }
}

/// 「ATM引き出しを追加」（支払いの画面の ＋ から。ATM のタブのとき）
Future<void> showAddWithdrawalDialog(BuildContext context) =>
    showDialog<void>(context: context, builder: (_) => const _AddWithdrawalDialog());

class _AddWithdrawalDialog extends ConsumerStatefulWidget {
  const _AddWithdrawalDialog();

  @override
  ConsumerState<_AddWithdrawalDialog> createState() => _AddWithdrawalDialogState();
}

class _AddWithdrawalDialogState extends ConsumerState<_AddWithdrawalDialog> {
  final _amount = TextEditingController();
  final _memo = TextEditingController();
  DateTime? _date;
  String? _error;
  bool _saved = false;

  @override
  void dispose() {
    _amount.dispose();
    _memo.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(withdrawalsViewModelProvider);
    final vm = ref.read(withdrawalsViewModelProvider.notifier);
    final date = _date ?? s.today;
    return AlertDialog(
      title: const Text('ATM引き出しを追加'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _amount,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: '金額(円)'),
              onChanged: (_) {
                if (_error != null) setState(() => _error = null);
              },
            ),
            TextField(controller: _memo, decoration: const InputDecoration(labelText: 'メモ')),
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: Text('保存すると、口座の残高から引いて財布の現金に足します（消すと元に戻ります）',
                  style: TextStyle(fontSize: 12, color: AppColors.subtle)),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('日付'),
              trailing: Text(DateFormat('M/d').format(date)),
              onTap: () async {
                final d = await showDatePicker(
                    context: context, initialDate: date, firstDate: DateTime(2020), lastDate: DateTime(2030));
                if (d != null && mounted) setState(() => _date = d);
              },
            ),
            if (_error != null) FormErrorLine(_error!),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('キャンセル')),
        ElevatedButton(
          onPressed: () {
            if (_saved) return; // ⚠️ 閉じるまでの間にもう一度押されても、口座から 2 回引かない
            final err = vm.add(date: date, amountText: _amount.text, memo: _memo.text);
            if (err != null) return setState(() => _error = err);
            _saved = true;
            Navigator.pop(context);
          },
          child: const Text('保存'),
        ),
      ],
    );
  }
}
