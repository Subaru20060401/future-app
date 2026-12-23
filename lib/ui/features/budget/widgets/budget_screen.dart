import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../card_styles.dart';
import '../../../../domain/rules/value_limits.dart';
import '../../../../money_format.dart';
import '../../../../widgets/edit_check.dart';
import '../../../number_dialog.dart';
import '../view_models/budget_view_model.dart';

// カテゴリ別の月予算を設定し、今月の実績と比較する画面（ViewModel: budget_view_model.dart）。
class BudgetScreen extends ConsumerWidget {
  const BudgetScreen({super.key});

  void _edit(BuildContext context, WidgetRef ref, BudgetRow row) {
    // 💡 操作の窓口は開く前に取る（⚠️ 開いている間に画面が閉じると、その後の ref は使えない）
    final vm = ref.read(budgetViewModelProvider.notifier);
    showNumberDialog(
      context,
      title: '${row.label} の月予算',
      initial: row.hasBudget ? '${row.budget}' : '',
      decoration: const InputDecoration(suffixText: '円', labelText: '予算（0=未設定）'),
      check: EditCheck.value(ref, (d) => d.budgets[row.label]),
      submit: (text) {
        final r = readYenInput(text, label: '予算', empty: 0);
        if (r.value case final v?) vm.setBudget(row.label, v);
        return r.problem;
      },
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final rows = ref.watch(budgetViewModelProvider).rows;

    return Scaffold(
      appBar: AppBar(title: const Text('予算の設定')),
      body: rows.isEmpty
          ? const Center(
              child: Text('今月の支出データがありません', style: TextStyle(color: Colors.grey)))
          : ListView(
              padding: const EdgeInsets.all(8),
              children: [
                const Padding(
                  padding: EdgeInsets.all(8),
                  child: Text('カテゴリをタップして月予算を設定。今月の実績と比較します。',
                      style: TextStyle(fontSize: 12, color: Colors.grey)),
                ),
                ...rows.map((row) {
                  final label = row.label;
                  final spent = row.spent;
                  final budget = row.budget;
                  final over = row.over;
                  final color = over ? Colors.red : Colors.green;
                  return Card(
                    child: ListTile(
                      onTap: () => _edit(context, ref, row),
                      leading: Container(
                          width: 12,
                          height: 12,
                          decoration: BoxDecoration(
                              color: cardColorOf(label), shape: BoxShape.circle)),
                      title: Text(label),
                      subtitle: row.hasBudget
                          ? Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const SizedBox(height: 4),
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(4),
                                  child: LinearProgressIndicator(
                                    value: row.ratio,
                                    minHeight: 6,
                                    backgroundColor: Colors.grey[200],
                                    color: color,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text('¥${yenNum(spent)} / ¥${yenNum(budget)}${over ? '  ⚠ 超過' : ''}',
                                    style: TextStyle(fontSize: 12, color: color)),
                              ],
                            )
                          : Text('実績 ¥${yenNum(spent)} ・予算未設定',
                              style: const TextStyle(fontSize: 12, color: Colors.grey)),
                      trailing: const Icon(Icons.edit, size: 18),
                    ),
                  );
                }),
              ],
            ),
    );
  }
}
