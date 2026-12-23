import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../domain/rules/value_limits.dart' show rateText;
import '../../../../money_format.dart';
import '../../../../widgets/edit_check.dart';
import '../../../card_icon.dart';
import '../../../number_dialog.dart';
import '../view_models/card_rates_view_model.dart';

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
      decoration: const InputDecoration(labelText: '年率(%)', hintText: '例: 15.0'),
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
      body: ListView(
        children: [
          const Padding(
            padding: EdgeInsets.all(16),
            child: Text('分割払いに変換するときの手数料計算に使う年率です。',
                style: TextStyle(color: Colors.grey)),
          ),
          // 💡 設定で追加したカードも金利を設定できる（並びは支払い管理と同じ）
          ...rows.map((row) {
            final c = row.card;
            return Card(
              child: ListTile(
                leading: CardIcon(c, size: 28),
                title: Text(c),
                subtitle: Text(
                    '分割は¥${yenNum(row.minInstallment)}以上'
                    '${row.twoThreeFree ? ' / 2・3回は手数料無料' : ''}',
                    style: const TextStyle(fontSize: 12)),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('${rateText(row.rate)} %',
                        style: const TextStyle(fontSize: 16)),
                    const Icon(Icons.edit, size: 18),
                  ],
                ),
                onTap: () => _edit(context, ref, row),
              ),
            );
          }),
        ],
      ),
    );
  }
}
