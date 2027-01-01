import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../card_styles.dart';
import '../../../../domain/rules/value_limits.dart';
import '../../../../money_format.dart';
import '../../../../widgets/edit_check.dart';
import '../../../number_dialog.dart';
import '../view_models/budget_view_model.dart';
import '../../../tokens.dart';
import '../../../components.dart';
import '../../../form_parts.dart';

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
      decoration: yenInput('予算（0=未設定）'),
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
          ? const EmptyState(
              icon: Icons.savings_outlined,
              message: '今月の支出データがありません',
              detail: '支払いを登録すると、カードや定期支払いごとに予算を決められます',
            )
          : PageList(
              children: [
                const PageNote('押すと、ひと月の予算を決められます。今月使った額と比べます'),
                CardGroup(
                  indent: AppSpace.l,
                  children: [for (final row in rows) _row(context, ref, row)],
                ),
              ],
            ),
    );
  }

  Widget _row(BuildContext context, WidgetRef ref, BudgetRow row) {
    final color = row.over ? AppColors.warning : AppColors.income;
    return InkWell(
      onTap: () => _edit(context, ref, row),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: AppSpace.l, vertical: AppSpace.xs),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ItemRow(
              leading: ColorDot(cardColorOf(row.label).toARGB32()),
              title: row.label,
              tags: [
                if (row.over) const Tag('超過', color: AppColors.warning, background: AppColors.warningBg),
              ],
              caption: row.hasBudget
                  ? '${yen(row.spent)} / ${yen(row.budget)}'
                  : '実績 ${yen(row.spent)} ・予算未設定',
              action: const Icon(Icons.edit_outlined, size: 20, color: AppColors.subtle),
            ),
            if (row.hasBudget)
              Padding(
                padding: const EdgeInsets.only(bottom: AppSpace.s),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    value: row.ratio,
                    minHeight: 8,
                    backgroundColor: AppColors.line,
                    color: color,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
