import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../domain/rules/value_limits.dart' show rateText;
import '../../../../money_format.dart';
import '../../../../widgets/edit_check.dart';
import '../../../card_icon.dart';
import '../../../number_dialog.dart';
import '../view_models/card_rates_view_model.dart';
import '../../../tokens.dart';
import '../../../components.dart';

// 💡 各クレカの分割金利（年率%）を設定。分割変換時にこの値を使う。ViewModel: card_rates_view_model.dart
class CardSettingsScreen extends ConsumerWidget {
  const CardSettingsScreen({super.key});

  void _edit(BuildContext context, WidgetRef ref, CardRateRow row) {
    // 💡 操作の窓口は開く前に取る（⚠️ 開いている間に画面が作り直されると、その後の ref は使えない）
    final vm = ref.read(cardRatesViewModelProvider.notifier);
    showNumberDialog(
      context,
      title: '${row.card} の分割金利',
      initial: rateText(row.rate), // ⚠️ 丸めない（開いて保存しただけで金利が変わる）
      decoration: const InputDecoration(labelText: '年率', suffixText: '%', hintText: '例: 15.0'),
      decimal: true,
      action: '保存',
      check: EditCheck.value(ref, (d) => d.cardInterestRates[row.card]),
      submit: (text) => vm.setRate(row.card, text),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final rows = ref.watch(cardRatesViewModelProvider).rows;
    return Scaffold(
      appBar: AppBar(title: const Text('カードの金利設定')),
      body: PageList(
        children: [
          const PageNote('分割払いに変換するときの手数料の計算に使う年率です'),
          // 💡 設定で追加したカードも金利を設定できる（並びは支払い管理と同じ）
          CardGroup(
            indent: AppSpace.l,
            children: [
              for (final row in rows)
                InkWell(
                  onTap: () => _edit(context, ref, row),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: AppSpace.l, vertical: AppSpace.xs),
                    child: ItemRow(
                      leading: CardIcon(row.card, size: 28),
                      title: row.card,
                      caption: '分割は${yen(row.minInstallment)}以上${row.twoThreeFree ? ' ・ 2回と3回は手数料無料' : ''}',
                      trailing: Text('${rateText(row.rate)} %', style: AppText.amount),
                      action: const Padding(
                        padding: EdgeInsets.only(left: AppSpace.s),
                        child: Icon(Icons.edit_outlined, size: 20, color: AppColors.subtle),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
