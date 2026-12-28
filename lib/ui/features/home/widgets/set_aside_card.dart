// 💡 使わなかった控え（以前の版で保存する前の記録）を、戻すか・使わないか選んでもらう。どちらが正しいかは記録からは決められない
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../money_format.dart';
import '../../../components.dart';
import '../../../form_parts.dart';
import '../../../notice.dart';
import '../../../tokens.dart';
import '../view_models/set_aside_view_model.dart';

class SetAsideCard extends ConsumerWidget {
  const SetAsideCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final offer = ref.watch(setAsideOfferProvider);
    if (offer == null) return const SizedBox.shrink();
    return SectionCard(
      title: '使わずに取ってある記録があります',
      icon: Icons.inventory_2_outlined,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '以前の版のアプリで、別のデータに入れ替えたのか、続きで使っていたのか、分かりませんでした。前のデータにだけある記録は、足さずに取ってあります。\n${offer.summary}',
            style: AppText.body,
          ),
          const SizedBox(height: AppSpace.xs),
          Wrap(
            spacing: AppSpace.xs,
            children: [
              TextButton(onPressed: () => _restore(context, ref), child: const Text('戻したときの金額を見る')),
              TextButton(
                onPressed: () => _discard(context, ref),
                child: const Text('使わない', style: TextStyle(color: AppColors.subtle)),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _restore(BuildContext context, WidgetRef ref) async {
    final actions = ref.read(setAsideActionsProvider), change = actions.preview();
    if (change == null) return showNotice(context, 'この記録は、いまは読めません。何も変えていません。');
    final ok = await confirmAction(
      context,
      title: '取ってある記録を戻しますか？',
      message: 'いまの残高: ${yen(change.balance.now)} → ${yen(change.balance.restored)}\n'
          '今月末の見込み: ${yen(change.monthEnd.now)} → ${yen(change.monthEnd.restored)}\n\n'
          '以前の版で保存された中身に、取ってある記録を合わせて読み直します。そのあとでこの端末で変えた内容は、なくなります。\n'
          '別のバックアップに入れ替えていたのなら、戻さないでください。',
      action: '戻す',
      danger: true,
    );
    if (!ok) return;
    final done = await actions.restore();
    if (context.mounted) showNotice(context, done ? '取ってあった記録を戻しました' : '戻せませんでした。何も変えていません。');
  }

  Future<void> _discard(BuildContext context, WidgetRef ref) async {
    final ok = await confirmAction(
      context,
      title: '取ってある記録を使わない',
      message: 'いまの残高・明細は変わりません。取ってある記録は消えて、あとから戻せなくなります。',
      action: '使わない',
      danger: true,
    );
    if (ok) await ref.read(setAsideActionsProvider).discard();
  }
}
