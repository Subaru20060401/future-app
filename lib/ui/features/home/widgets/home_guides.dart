// 💡 ホームの「目安」のカード: 扶養・社保の壁、目標貯金、固定費、月ごとの収入・支出への入口、年間サマリー。
//   ⚠️ 計算しない（home_guides_view_model.dart の値を出すだけ）。状態は色だけでなく、印と言葉でも示す。
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../money_format.dart';
import '../../../../widgets/edit_check.dart';
import '../../../components.dart';
import '../../../core/routes.dart';
import '../../../tokens.dart';
import '../../breakdown/view_models/breakdown_view_model.dart' show BreakdownKind;
import '../../breakdown/widgets/breakdown_screen.dart';
import '../view_models/home_guides_view_model.dart';
import '../view_models/home_view_model.dart';

/// 進み具合の棒。[label] は読み上げ用
class _Progress extends StatelessWidget {
  const _Progress({required this.value, required this.color, required this.label});

  final double value;
  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) => ClipRRect(
        borderRadius: BorderRadius.circular(AppRadius.s),
        child: LinearProgressIndicator(
          value: value,
          minHeight: 10,
          backgroundColor: AppColors.brandSoft,
          color: color,
          semanticsLabel: label,
        ),
      );
}

/// 印と文の 1 行（良い・注意）
class _Verdict extends StatelessWidget {
  const _Verdict({required this.icon, required this.color, required this.text});

  final IconData icon;
  final Color color;
  final String text;

  @override
  Widget build(BuildContext context) => Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(width: 6),
          Expanded(child: Text(text, style: AppText.body.copyWith(color: color, fontWeight: FontWeight.w600))),
        ],
      );
}

/// 目標貯金と達成の見込み
class GoalCard extends ConsumerWidget {
  const GoalCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final goal = ref.watch(goalProvider);
    final f = goal.forecast;
    if (f == null) {
      return Card(
        clipBehavior: Clip.antiAlias,
        child: ListTile(
          leading: const IconBadge(Icons.savings_outlined),
          title: const Text('目標貯金を設定'),
          subtitle: const Text('いつまでにいくら貯めるか'),
          trailing: const Icon(Icons.add),
          onTap: () => showGoalDialog(context, goal),
        ),
      );
    }
    return SectionCard(
      title: '目標貯金',
      icon: Icons.savings_outlined,
      subtitle: '${f.date.year}年${f.date.month}月までに ${yen(f.goal)}',
      trailing: IconButton(
        tooltip: '目標を変える',
        icon: const Icon(Icons.edit_outlined, size: 20),
        onPressed: () => showGoalDialog(context, goal),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _Progress(
            value: goal.ratio,
            color: f.achievable ? AppColors.income : AppColors.caution,
            label: 'いまの残高は目標の${(goal.ratio * 100).round()}パーセント',
          ),
          const SizedBox(height: AppSpace.s),
          f.achievable
              ? _Verdict(icon: Icons.check_circle_outline, color: AppColors.income, text: 'このペースなら届く見込み（${yen(f.projected)}）')
              : _Verdict(icon: Icons.error_outline, color: AppColors.caution, text: 'このペースでは足りない見込み（${yen(f.projected)}）'),
          const SizedBox(height: 2),
          Text(
            'いまのペース 月 ${yen(f.pace)}'
            '${f.monthsLeft > 0 ? '・残り${f.monthsLeft}か月で必要なのは 月 ${yen(f.requiredMonthly)}' : ''}',
            style: AppText.caption,
          ),
        ],
      ),
    );
  }
}

// 目標貯金の設定ダイアログ
Future<void> showGoalDialog(BuildContext context, GoalState goal) =>
    showDialog<void>(context: context, builder: (_) => _GoalDialog(goal: goal));

class _GoalDialog extends ConsumerStatefulWidget {
  const _GoalDialog({required this.goal});

  final GoalState goal;

  @override
  ConsumerState<_GoalDialog> createState() => _GoalDialogState();
}

class _GoalDialogState extends ConsumerState<_GoalDialog> {
  late final _amount = TextEditingController(text: widget.goal.hasGoal ? '${widget.goal.amount}' : '');
  late DateTime _date = widget.goal.date ?? DateTime(widget.goal.today.year, widget.goal.today.month + 6);
  late final EditCheck _check;
  String? _error;

  @override
  void initState() {
    super.initState();
    _check = EditCheck.value(ref, (d) => [d.goalAmount, d.goalDate?.toIso8601String()]);
  }

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!await _check.confirm(context) || !mounted) return;
    final err = ref.read(homeActionsProvider).setGoal(_amount.text, _date);
    if (err != null) {
      setState(() => _error = err);
      return;
    }
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final hasGoal = widget.goal.hasGoal;
    return AlertDialog(
      title: const Text('目標貯金の設定'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _amount,
            keyboardType: TextInputType.number,
            onChanged: (_) {
              if (_error != null) setState(() => _error = null);
            },
            decoration: InputDecoration(labelText: '目標額', suffixText: '円', errorText: _error),
          ),
          const SizedBox(height: 8),
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('目標の年月'),
            subtitle: Text('${_date.year}年${_date.month}月'),
            trailing: const Icon(Icons.calendar_month),
            onTap: () async {
              final picked = await showDatePicker(
                context: context,
                initialDate: _date,
                firstDate: DateTime(widget.goal.today.year - 1),
                lastDate: DateTime(2040, 12, 31),
                helpText: '目標の年月を選択',
              );
              if (picked != null) setState(() => _date = picked);
            },
          ),
        ],
      ),
      actions: [
        if (hasGoal)
          TextButton(
            onPressed: () {
              ref.read(homeActionsProvider).clearGoal();
              Navigator.pop(context);
            },
            child: const Text('目標を削除', style: TextStyle(color: AppColors.warning)),
          ),
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('キャンセル')),
        FilledButton(onPressed: _save, child: const Text('保存')),
      ],
    );
  }
}

/// 固定費（定期支払い）の見直し
class FixedCostsCard extends ConsumerWidget {
  const FixedCostsCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (:monthly, subs: RowsState(rows: subs)) = ref.watch(fixedCostsProvider);
    if (subs.isEmpty) return const SizedBox.shrink();
    return SectionCard(
      title: '固定費の見直し',
      icon: Icons.autorenew,
      subtitle: '毎月の定期支払い。使っていないものは解約を考えましょう',
      child: Column(
        children: [
          AmountRow(
            label: 'ひと月の合計',
            caption: '1年で ${yen(monthly * 12)}',
            amount: monthly,
            style: AppText.bodyBold,
            amountStyle: AppText.amountLarge,
          ),
          const Divider(),
          for (final s in subs)
            AmountRow(
              label: s.title,
              caption: '1年で ${yen(s.amount * 12)}',
              amount: s.amount,
              padding: const EdgeInsets.symmetric(vertical: 4),
            ),
        ],
      ),
    );
  }
}

/// 扶養・社保の「壁」までの進み具合
class IncomeWallCard extends ConsumerWidget {
  const IncomeWallCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final st = ref.watch(incomeWallProvider);
    if (st == null) return const SizedBox.shrink();
    final wall = st.nextWall;
    // 壁の手前 5 万円以内は注意、すべて超えていれば赤（どちらも言葉でも出す）
    final (color, icon) = wall == null
        ? (AppColors.warning, Icons.warning_amber)
        : st.near
            ? (AppColors.caution, Icons.error_outline)
            : (AppColors.income, Icons.check_circle_outline);
    return SectionCard(
      title: '扶養・社保の壁',
      icon: Icons.flag_outlined,
      subtitle: '${st.year}年の給料（1〜12月の合計）',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AmountRow(
            label: 'シフトからの見込み',
            amount: st.estimated,
            padding: const EdgeInsets.only(bottom: 4),
          ),
          if (st.actual != null)
            AmountRow(
              label: '入力した実給料',
              amount: st.actual!,
              color: AppColors.confirmed,
              padding: const EdgeInsets.only(bottom: 4),
            ),
          const SizedBox(height: AppSpace.xs),
          _Progress(
            value: st.ratio,
            color: color,
            label: wall == null ? 'すべての壁を超えています' : '${wall.label}の壁の${(st.ratio * 100).round()}パーセント',
          ),
          const SizedBox(height: AppSpace.s),
          _Verdict(
            icon: icon,
            color: color,
            text: wall == null
                ? 'すべての壁（〜150万）を超えています'
                : st.near
                    ? '${wall.label}の壁まで、あと ${yen(st.remaining)}。もうすぐ届きます'
                    : '次は${wall.label}の壁。あと ${yen(st.remaining)}',
          ),
        ],
      ),
    );
  }
}

/// 月ごとの収入／支出の詳細（円グラフ）へ
class MonthlyDetailButtons extends StatelessWidget {
  const MonthlyDetailButtons({super.key});

  @override
  Widget build(BuildContext context) => CardGroup(
        children: [
          for (final (icon, label, kind) in const [
            (Icons.south_west, '月ごとの収入', BreakdownKind.income),
            (Icons.north_east, '月ごとの支出', BreakdownKind.expense),
          ])
            ListTile(
              leading: IconBadge(
                icon,
                color: kind == BreakdownKind.income ? AppColors.income : AppColors.expense,
                background: kind == BreakdownKind.income ? AppColors.incomeBg : AppColors.expenseBg,
              ),
              title: Text(label),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.push(context, viewRoute((_) => BreakdownScreen(kind: kind))),
            ),
        ],
      );
}

/// 年間サマリー（年収の見込み・実績と、年間支出）
class YearSummaryCard extends ConsumerWidget {
  const YearSummaryCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final years = ref.watch(yearSummaryProvider).rows;
    if (years.isEmpty) return const SizedBox.shrink();
    const pad = EdgeInsets.symmetric(vertical: 3);
    return SectionCard(
      title: '年間サマリー',
      icon: Icons.calendar_today_outlined,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final (i, y) in years.indexed) ...[
            if (i > 0) const Divider(),
            Text('${y.year}年', style: AppText.bodyBold),
            AmountRow(label: '年収（見込み）', amount: y.estimatedSalary, color: AppColors.income, padding: pad),
            if (y.actualSalary != null)
              AmountRow(label: '年収（実績）', amount: y.actualSalary!, color: AppColors.confirmed, padding: pad),
            AmountRow(
              label: '年間支出',
              caption: y.fromSettings > 0 ? 'うち設定から計算 ${yen(y.fromSettings)}（定期・分割・ローン）' : null,
              amount: y.spending,
              padding: pad,
            ),
          ],
        ],
      ),
    );
  }
}
