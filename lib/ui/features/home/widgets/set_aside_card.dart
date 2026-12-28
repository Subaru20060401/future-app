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
            '以前の版のアプリで、別のデータや前のバックアップに入れ替えたのか、続きで使っていたのか、分かりませんでした。前のデータにだけある記録は、足さずに取ってあります。\n${offer.summary}'
            '${offer.isStored ? '' : '\n⚠️ この端末に保存できませんでした。アプリを閉じると、この記録はなくなります。'}',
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

  static const _changed = '確認している間に中身が変わったので、止めました。もう一度、金額を確かめてください。';

  Future<void> _restore(BuildContext context, WidgetRef ref) async {
    final actions = ref.read(setAsideActionsProvider), seen = actions.see();
    if (seen == null) return;
    final change = actions.preview(seen);
    if (change == null) return showNotice(context, 'この記録は、いまは読めません。何も変えていません。');
    final at = switch (seen.records.at) { final at? => '${at.month}月${at.day}日 ${at.hour}時${at.minute}分', _ => '以前の版で最後に保存した' };
    final ok = await confirmAction(
      context,
      title: '取ってある記録を戻しますか？',
      message: 'いまの残高: ${yen(change.balance.now)} → ${yen(change.balance.restored)}\n'
          '今月末の見込み: ${yen(change.monthEnd.now)} → ${yen(change.monthEnd.restored)}\n\n'
          'この端末の家計全体を、$at時点のデータと、取ってある記録で置き換えます。それ以降に追加・変更した明細やシフトは失われます。'
          '同期していれば、ほかの端末にも反映されます。\n'
          'いまの中身を残したいときは、先に設定の「バックアップ」で書き出してください。\n'
          '別のバックアップに入れ替えていたのなら、戻さないでください。',
      action: '戻す',
      danger: true,
    );
    if (!ok) return;
    final result = await actions.restore(seen);
    if (!context.mounted) return;
    showNotice(context, switch (result) {
      SetAsideResult.done => '取ってあった記録を戻しました',
      SetAsideResult.changed => _changed,
      SetAsideResult.failed => '戻せませんでした。何も変えていません。',
    });
  }

  Future<void> _discard(BuildContext context, WidgetRef ref) async {
    final actions = ref.read(setAsideActionsProvider), seen = actions.see();
    if (seen == null) return;
    final ok = await confirmAction(
      context,
      title: '取ってある記録を使わない',
      message: 'いまの残高・明細は変わりません。取ってある記録は消えて、あとから戻せなくなります。',
      action: '使わない',
      danger: true,
    );
    if (!ok) return;
    final result = await actions.discard(seen);
    if (context.mounted && result == SetAsideResult.changed) showNotice(context, _changed);
  }
}
