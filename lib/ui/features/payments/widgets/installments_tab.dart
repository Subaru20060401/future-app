// 💡 支払い管理の「分割」タブ（View。Phase 5-5b）。分割払いの一覧・追加・編集。
//   状態と操作は InstallmentsViewModel。ここは出すだけ（ダイアログの入力欄は画面の仕事）。
//   💡 分割はカードの請求に含めて落ちるので、カードが決まっていないと引き落とし日も金額も決まらない。カードは必須
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../card_styles.dart';
import '../../../../domain/rules/value_limits.dart' show parseIntInput, rateText;
import '../../../../money_format.dart';
import '../../../../widgets/edit_check.dart';
import '../../../../widgets/swipe_to_delete.dart';
import '../../../tokens.dart';
import '../view_models/installments_view_model.dart';
import '../../../components.dart';
import 'installment_plan_preview.dart';

class InstallmentsTab extends ConsumerWidget {
  const InstallmentsTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(installmentsViewModelProvider);
    if (s.lines.isEmpty) {
      return const Center(child: Text('分割払いはありません', style: TextStyle(color: AppColors.subtle)));
    }
    return ListView(
      children: [
        for (final (index, i) in s.lines.indexed) _row(context, ref, index, i),
      ],
    );
  }

  Widget _row(BuildContext context, WidgetRef ref, int index, InstallmentLine i) {
    final style = i.cardName.isNotEmpty ? cardStyleOf(i.cardName) : null;
    return SwipeToDelete(
      itemKey: ValueKey('inst_${index}_${i.id}'),
      onDelete: () => ref.read(installmentsViewModelProvider.notifier).remove(i.id),
      child: Card(
        child: ListTile(
          leading: Icon(i.done ? Icons.check_circle : Icons.calendar_view_month,
              color: i.done ? Colors.green : (style?.color ?? Colors.deepOrange)),
          title: Text(i.name),
          subtitle: Text('総額¥${yenNum(i.totalAmount)} / ${i.count}回 / ${i.done ? '完済' : '残${i.remaining}回'}'
              '${i.interestRate > 0 ? '\n金利${rateText(i.interestRate)}% (手数料¥${yenNum(i.fee)})' : ''}'),
          isThreeLine: i.interestRate > 0,
          trailing: Text(i.done ? '完済' : '月¥${yenNum(i.monthly)}',
              style: TextStyle(fontWeight: FontWeight.bold, color: i.done ? Colors.green : null)),
          onTap: () => showDialog<void>(context: context, builder: (_) => _EditInstallmentDialog(line: i)),
        ),
      ),
    );
  }
}

/// 「分割払いを追加」（支払いの画面の ＋ から。分割のタブのとき）
Future<void> showAddInstallmentDialog(BuildContext context) =>
    showDialog<void>(context: context, builder: (_) => const _AddInstallmentDialog());

// 回数・カードを編集（金利込みで月額を計算し直す）
class _EditInstallmentDialog extends ConsumerStatefulWidget {
  const _EditInstallmentDialog({required this.line});

  final InstallmentLine line;

  @override
  ConsumerState<_EditInstallmentDialog> createState() => _EditInstallmentDialogState();
}

class _EditInstallmentDialogState extends ConsumerState<_EditInstallmentDialog> {
  late final _count = TextEditingController(text: widget.line.count.toString());
  late String? _card = ref.read(installmentsViewModelProvider.notifier).initialCardOf(widget.line);
  late bool _free = ref.read(installmentsViewModelProvider.notifier).initialInterestFreeOf(widget.line);
  String? _error;
  late final EditCheck _check;

  @override
  void initState() {
    super.initState();
    _check = EditCheck(ref, EditedRow.installment, widget.line.id);
  }

  @override
  void dispose() {
    _count.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(installmentsViewModelProvider);
    final vm = ref.read(installmentsViewModelProvider.notifier);
    final line = widget.line;
    final card = _card;
    final count = parseIntInput(_count.text) ?? 0;
    final problem = InstallmentsViewModel.countProblemOf(count);
    final valid = problem == null && card != null;
    return AlertDialog(
      title: const Text('分割払いを編集'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('${line.name}  元金¥${yenNum(line.totalAmount)}'),
          const SizedBox(height: 8),
          const Text('どのカードで組んだか（必須）', style: TextStyle(fontSize: 12, color: AppColors.subtle)),
          DropdownButton<String>(
            value: card,
            isExpanded: true,
            hint: const Text('カードを選ぶ'),
            items: [for (final c in s.cards) DropdownMenuItem(value: c, child: Text(c))],
            onChanged: (v) => setState(() => _card = v),
          ),
          if (card == null) const Text('カードを選ぶまで保存できません', style: TextStyle(color: Colors.red, fontSize: 12)),
          const SizedBox(height: 8),
          TextField(
            controller: _count,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(labelText: '分割回数（2回以上）'),
            onChanged: (_) => setState(() {}),
          ),
          _InterestFreeSwitch(value: _free, onChanged: (v) => setState(() => _free = v)),
          if (problem != null)
            Text(problem, style: const TextStyle(color: Colors.red, fontSize: 12))
          else if (card != null)
            // 💡 選び直したカードで見込みを出す。保存も同じカードで計算する
            InstallmentPlanPreview(
                plan: vm.planOf(card, line.totalAmount, count, interestFree: _free),
                cardName: card,
                count: count,
                interestFree: _free),
          if (_error != null) FormErrorLine(_error!),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('キャンセル')),
        ElevatedButton(
          onPressed: valid
              ? () async {
                  if (!await _check.confirm(context) || !context.mounted) return;
                  final err = vm.edit(line.id, count: count, card: card, interestFree: _free);
                  if (err != null) return setState(() => _error = err);
                  Navigator.pop(context);
                }
              : null,
          child: const Text('保存'),
        ),
      ],
    );
  }
}

class _AddInstallmentDialog extends ConsumerStatefulWidget {
  const _AddInstallmentDialog();

  @override
  ConsumerState<_AddInstallmentDialog> createState() => _AddInstallmentDialogState();
}

class _AddInstallmentDialogState extends ConsumerState<_AddInstallmentDialog> {
  final _name = TextEditingController();
  final _total = TextEditingController();
  final _count = TextEditingController(text: '12');
  String? _card;
  bool _cardPicked = false;
  bool _free = false; // この買い物は手数料なし（店の無金利の分割など）
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _total.dispose();
    _count.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(installmentsViewModelProvider);
    final vm = ref.read(installmentsViewModelProvider.notifier);
    // 💡 最初は一覧の先頭のカードを選んでおく（以前と同じ）
    final card = _cardPicked && s.cards.contains(_card) ? _card : (s.cards.isNotEmpty ? s.cards.first : null);
    final plan = card == null ? null : vm.planOfInput(card, _total.text, _count.text, interestFree: _free);
    // 💡 入力が変わったら、エラーを消して月額の見込みも出し直す
    void clearError() => setState(() => _error = null);

    return AlertDialog(
      title: const Text('分割払いを追加'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
                controller: _name,
                decoration: const InputDecoration(labelText: '品名'),
                onChanged: (_) => clearError()),
            TextField(
                controller: _total,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: '総額(円)'),
                onChanged: (_) => clearError()),
            TextField(
                controller: _count,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: '回数'),
                onChanged: (_) => clearError()),
            const SizedBox(height: 12),
            const Text('どのカードで組んだか（必須）', style: TextStyle(fontSize: 12, color: AppColors.subtle)),
            DropdownButton<String>(
              value: card,
              isExpanded: true,
              hint: const Text('カードを選ぶ'),
              items: [for (final c in s.cards) DropdownMenuItem(value: c, child: Text(c))],
              onChanged: (v) => setState(() {
                _card = v;
                _cardPicked = true;
              }),
            ),
            const Text('選んだカードの引き落とし日に、この月額が含まれて落ちます。',
                style: TextStyle(fontSize: 12, color: AppColors.subtle)),
            _InterestFreeSwitch(value: _free, onChanged: (v) => setState(() => _free = v)),
            if (plan != null)
              InstallmentPlanPreview(
                  plan: plan, cardName: card!, count: int.parse(_count.text.trim()), interestFree: _free),
            if (_error != null) FormErrorLine(_error!),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('キャンセル')),
        ElevatedButton(
          onPressed: card == null
              ? null
              : () {
                  final err = vm.add(
                      name: _name.text, totalText: _total.text, countText: _count.text, card: card, interestFree: _free);
                  if (err != null) return setState(() => _error = err);
                  Navigator.pop(context);
                },
          child: const Text('保存'),
        ),
      ],
    );
  }
}

/// 「この買い物は手数料なし」。💡 金利はふつうカードの設定から決まる。店の無金利の分割だけ、ここで 0% にする
class _InterestFreeSwitch extends StatelessWidget {
  const _InterestFreeSwitch({required this.value, required this.onChanged});

  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) => CheckboxListTile(
        contentPadding: EdgeInsets.zero,
        dense: true,
        controlAffinity: ListTileControlAffinity.leading,
        value: value,
        onChanged: (v) => onChanged(v ?? false),
        title: const Text('手数料なし（金利0%）', style: AppText.body),
        subtitle: const Text('外すと、カードの設定の金利で計算します', style: AppText.caption),
      );
}
