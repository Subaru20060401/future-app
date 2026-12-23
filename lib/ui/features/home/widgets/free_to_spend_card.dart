// 💡 ホームの「自由に使える金額」と、その根拠・確保額の設定（Phase 7b）。
//   ⚠️ 計算しない。理由（cautions）があるときは「参考」と出し、数字を目立たせない（安心させる側に間違えない）
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../money_format.dart';
import '../../../../widgets/app_sheet.dart';
import '../../../../widgets/edit_check.dart';
import '../../../components.dart';
import '../../../number_dialog.dart';
import '../../../tokens.dart';
import '../view_models/free_to_spend_view_model.dart';
import 'spending_simulation_screen.dart';

String _day(DateTime d) => '${d.month}月${d.day}日';

class FreeToSpendCard extends ConsumerWidget {
  const FreeToSpendCard({super.key, required this.onShowLowPoint});

  /// いちばん少なくなる日までの内訳を開く
  final VoidCallback onShowLowPoint;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(freeToSpendProvider);
    return SectionCard(
      title: '自由に使える金額',
      icon: Icons.savings_outlined,
      subtitle: '翌々月末まで、残高が足りなくならない範囲',
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Semantics(
          button: true,
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () => showAppSheet<void>(context, (_) => _FreeToSpendDetail(onShowLowPoint: onShowLowPoint)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: AppSpace.s,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (s.isReference) const _ReferenceBadge(),
                    MoneyText(s.free,
                        style: s.isReference ? AppText.amount : AppText.amountHero,
                        color: s.isReference
                            ? AppColors.subtle
                            : s.shortage > 0
                                ? AppColors.warning
                                : AppColors.brand),
                  ],
                ),
                for (final c in s.cautions) Text(c, style: AppText.caption),
                if (s.shortage > 0) ...[
                  const SizedBox(height: AppSpace.xs),
                  StatusBanner(
                    kind: BannerKind.caution,
                    message: s.low.balance < 0
                        ? '${_day(s.low.date)}に、残高が ${yen(-s.low.balance)} 足りなくなる見込みです'
                        : '${_day(s.low.date)}に、確保しておきたい金額まで ${yen(s.shortage)} 足りない見込みです',
                  ),
                ],
                const SizedBox(height: AppSpace.xs),
                Text(
                  s.reserve > 0 ? '確保しておきたい ${yen(s.reserve)} を除いた額 ・ 根拠を見る ›' : '確保しておきたい金額を決められます ・ 根拠を見る ›',
                  style: AppText.caption,
                ),
              ],
            ),
          ),
        ),
        // 💡 入力がある画面なので viewRoute では開かない（開いている間は、ドライブの自動の取り込みを待つ）
        TextButton.icon(
          onPressed: () =>
              Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const SpendingSimulationScreen())),
          icon: const Icon(Icons.calculate_outlined, size: 18),
          label: const Text('買ったらどうなるか試す'),
        ),
      ]),
    );
  }
}

class _ReferenceBadge extends StatelessWidget {
  const _ReferenceBadge();

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
        decoration: BoxDecoration(border: Border.all(color: AppColors.subtle), borderRadius: BorderRadius.circular(6)),
        child: const Text('参考', style: TextStyle(fontSize: 12, color: AppColors.subtle, fontWeight: FontWeight.w600)),
      );
}

class _FreeToSpendDetail extends ConsumerWidget {
  const _FreeToSpendDetail({required this.onShowLowPoint});

  final VoidCallback onShowLowPoint;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(freeToSpendProvider);
    Widget row(String label, int amount, {bool signed = false, TextStyle style = AppText.body}) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(children: [
            Expanded(child: Text(label, style: style)),
            const SizedBox(width: AppSpace.s),
            MoneyText(amount, signed: signed, style: style.copyWith(fontWeight: FontWeight.bold)),
          ]),
        );
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('自由に使える金額の根拠', style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
          const SizedBox(height: AppSpace.xs),
          Text(
            '${s.hasExpected ? '予想に基づく目安です。' : ''}'
            'きょうから翌々月末までで、口座の残高がいちばん少なくなる日から数えています。'
            '同じ日は引き落としが先、入金が後として見ます。財布の現金は入れていません。',
            style: AppText.caption,
          ),
          for (final c in s.cautions) StatusBanner(kind: BannerKind.caution, message: c),
          const SizedBox(height: AppSpace.m),
          row('いちばん少ない残高（${_day(s.low.date)}）', s.low.balance),
          row('確保しておきたい金額', -s.reserve, signed: s.reserve > 0),
          const Divider(height: AppSpace.xl),
          row('= 自由に使える金額', s.free, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
          if (s.shortage > 0) Text('${yen(s.shortage)} 足りないので、0円にしています', style: AppText.caption),
          if (s.freeWithoutExpectedIncome != s.free)
            Text('まだ確かでない入金（給料の見込みなど）が入らなければ ${yen(s.freeWithoutExpectedIncome)}', style: AppText.caption),
          const SizedBox(height: AppSpace.m),
          Wrap(spacing: AppSpace.s, children: [
            OutlinedButton(
              onPressed: () => showNumberDialog(
                context,
                title: '確保しておきたい金額',
                initial: '${s.reserve}',
                decoration: const InputDecoration(suffixText: '円', labelText: '口座に残しておきたい額（0=確保しない）'),
                action: '保存',
                check: EditCheck.value(ref, (d) => d.reserveAmount),
                submit: ref.read(reserveActionsProvider).setReserve,
              ),
              child: const Text('確保する金額を変える'),
            ),
            TextButton(onPressed: onShowLowPoint, child: const Text('少なくなる日までの内訳')),
          ]),
        ],
      ),
    );
  }
}
