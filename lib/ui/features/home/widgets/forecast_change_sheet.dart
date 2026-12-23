// 💡 「見込みが変わった理由」の入口（月末の見込みのカードの中）と、理由の一覧（Phase 7c）。
//   ⚠️ 計算しない。理由の合計は、必ず前回との差と同じになる（lib/domain/forecast/forecast_change.dart）
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../money_format.dart';
import '../../../../widgets/app_sheet.dart';
import '../../../components.dart';
import '../../../tokens.dart';
import '../view_models/forecast_change_view_model.dart';

String _day(DateTime d) => '${d.month}月${d.day}日';

/// 前回の確認から変わったときだけ出す 1 行。押すと理由の一覧
class ForecastChangeLine extends ConsumerWidget {
  const ForecastChangeLine({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(forecastChangeProvider);
    if (s == null || s.changed.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: AppSpace.m),
      child: Semantics(
        button: true,
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => showAppSheet<void>(context, (_) => const ForecastChangeSheet()),
          child: Container(
            constraints: const BoxConstraints(minHeight: AppSpace.minTap),
            padding: const EdgeInsets.symmetric(vertical: AppSpace.s, horizontal: AppSpace.m),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.6),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                const Icon(Icons.compare_arrows, size: 20, color: AppColors.subtle),
                const SizedBox(width: AppSpace.s),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('前回の確認（${_day(s.since)}）から変わりました', style: AppText.body),
                      Text(
                        '${[for (final m in s.changed) '${m.month.month}月末 ${yen(m.amount, signed: true)}'].join(' ・ ')} ・ 理由を見る ›',
                        style: AppText.caption,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class ForecastChangeSheet extends ConsumerWidget {
  const ForecastChangeSheet({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(forecastChangeProvider);
    if (s == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('見込みが変わった理由', style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
          const SizedBox(height: AppSpace.xs),
          Text(
            '前回の確認（${_day(s.since)}）の見込みと比べています。予定どおりの入金・引き落としは、見込みを変えないので出しません。',
            style: AppText.caption,
          ),
          for (final m in s.months) _MonthSection(m),
          const SizedBox(height: AppSpace.l),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: () async {
                final messenger = ScaffoldMessenger.of(context);
                final navigator = Navigator.of(context);
                final problem = await ref.read(forecastChangeActionsProvider).confirm(s);
                if (problem == null) {
                  if (navigator.mounted && context.mounted) navigator.pop();
                } else {
                  messenger.showSnackBar(SnackBar(content: Text(problem)));
                }
              },
              child: const Text('確認した'),
            ),
          ),
          const SizedBox(height: AppSpace.xs),
          const Text('押すと、次からはいまの見込みと比べます。家計のデータは変わりません。', style: AppText.caption),
        ],
      ),
    );
  }
}

class _MonthSection extends StatelessWidget {
  const _MonthSection(this.m);

  final MonthChangeState m;

  @override
  Widget build(BuildContext context) {
    final before = m.before;
    return Padding(
      padding: const EdgeInsets.only(top: AppSpace.l),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Expanded(child: Text('${m.month.month}月末', style: AppText.body.copyWith(fontWeight: FontWeight.bold))),
            if (before != null) MoneyText(m.amount, signed: true, style: AppText.amount),
          ]),
          Text(
            before == null
                ? '前回の記録に、この月はありません（いまの見込み ${yen(m.after)}）'
                : '前回 ${yen(before)} → いま ${yen(m.after)}',
            style: AppText.caption,
          ),
          if (before != null && m.rows.isEmpty) const Text('変わっていません', style: AppText.caption),
          for (final r in m.rows)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(r.title, style: AppText.body),
                    Text(r.detail, style: AppText.caption),
                  ]),
                ),
                const SizedBox(width: AppSpace.s),
                MoneyText(r.amount, signed: true, style: AppText.body.copyWith(fontWeight: FontWeight.bold)),
              ]),
            ),
        ],
      ),
    );
  }
}
