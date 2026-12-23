// 💡 支払い管理の「定期」タブ（View。Phase 5-5b）。定期支払いの一覧・追加・支払い方法と開始月・終了月の変更。
//   状態と操作は SubscriptionsViewModel。ここは出すだけ（ダイアログの入力欄は画面の仕事）。
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../money_format.dart';
import '../../../../widgets/edit_check.dart';
import '../../../../widgets/month_picker_field.dart';
import '../../../../widgets/swipe_to_delete.dart';
import '../../../tokens.dart';
import '../view_models/subscriptions_view_model.dart';
import '../../../components.dart';

class SubscriptionsTab extends ConsumerWidget {
  const SubscriptionsTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(subscriptionsViewModelProvider);
    if (s.lines.isEmpty) {
      return const Center(child: Text('定期支払いはありません', style: TextStyle(color: AppColors.subtle)));
    }
    return ListView(
      children: [
        for (final sub in s.lines)
          SwipeToDelete(
            itemKey: Key(sub.id),
            onDelete: () => ref.read(subscriptionsViewModelProvider.notifier).remove(sub.id),
            child: Card(
              child: ListTile(
                leading: Icon(sub.ended ? Icons.event_busy : Icons.subscriptions,
                    color: sub.ended ? AppColors.subtle : Colors.purple),
                title: Text(sub.title, style: sub.ended ? const TextStyle(color: AppColors.subtle) : null),
                subtitle: Text([
                  if (sub.ended) '終了' else '毎月${sub.payDay}日',
                  sub.methodLabel,
                  if (_periodLabel(sub) case final period?) period,
                ].join(' ・ ')),
                trailing: Text(yen(sub.amount),
                    style: TextStyle(fontWeight: FontWeight.bold, color: sub.ended ? AppColors.subtle : null)),
                onTap: () => showDialog<void>(context: context, builder: (_) => _SubscriptionDialog(edit: sub)),
              ),
            ),
          ),
      ],
    );
  }
}

/// 「定期支払いを追加」（支払いの画面の ＋ から。定期のタブのとき）
Future<void> showAddSubscriptionDialog(BuildContext context) =>
    showDialog<void>(context: context, builder: (_) => const _SubscriptionDialog());

// 使う期間（どちらも決めていなければ null）
String? _periodLabel(SubscriptionLine sub) {
  final start = sub.startMonth, end = sub.endMonth;
  if (start != null && end != null) return '${yearMonthLabel(start)}〜${yearMonthLabel(end)}';
  if (start != null) return '${yearMonthLabel(start)}から';
  return end == null ? null : '${yearMonthLabel(end)}まで';
}

// 支払い方法の説明文
String _methodHint(String method) => switch (subscriptionMethodKindOf(method)) {
      SubscriptionMethodKind.account => '口座から自動で引かれます（引き落とし一覧に出ます）',
      SubscriptionMethodKind.manual => '自分で払います。払った月に一覧から記録すると残高に反映され、その月はもう聞かれません',
      SubscriptionMethodKind.card => 'カードの請求に含まれます（口座からは別途引きません）',
    };

// 💡 追加（[edit] が null）と、既存の支払い方法・開始月・終了月の変更を 1 つのダイアログで
class _SubscriptionDialog extends ConsumerStatefulWidget {
  const _SubscriptionDialog({this.edit});

  final SubscriptionLine? edit;

  @override
  ConsumerState<_SubscriptionDialog> createState() => _SubscriptionDialogState();
}

class _SubscriptionDialogState extends ConsumerState<_SubscriptionDialog> {
  final _title = TextEditingController();
  final _amount = TextEditingController();
  final _day = TextEditingController(text: '1');
  late String _method = widget.edit?.method ?? ''; // '' = 口座振替
  // 💡 新規は今月を初期値にする（未設定は以前の版のデータだけ）
  late DateTime? _startMonth = widget.edit == null ? ref.read(subscriptionsViewModelProvider).thisMonth : widget.edit!.startMonth;
  late DateTime? _endMonth = widget.edit?.endMonth; // null＝終了しない
  String? _error;
  late final EditCheck _check;

  @override
  void initState() {
    super.initState();
    _check = EditCheck(ref, EditedRow.subscription, widget.edit?.id);
  }

  @override
  void dispose() {
    _title.dispose();
    _amount.dispose();
    _day.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(subscriptionsViewModelProvider);
    final vm = ref.read(subscriptionsViewModelProvider.notifier);
    final edit = widget.edit;
    void clearError() {
      if (_error != null) setState(() => _error = null);
    }

    return AlertDialog(
      title: Text(edit == null ? '定期支払いを追加' : '${edit.title} の設定'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (edit == null) ...[
              TextField(
                  controller: _title,
                  decoration: const InputDecoration(labelText: 'サービス名'),
                  onChanged: (_) => clearError()),
              TextField(
                  controller: _amount,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: '金額(円)'),
                  onChanged: (_) => clearError()),
              TextField(
                  controller: _day,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: '支払日(日)'),
                  onChanged: (_) => clearError()),
              const SizedBox(height: 12),
            ],
            const Text('支払い方法', style: TextStyle(fontSize: 12, color: AppColors.subtle)),
            const SizedBox(height: 4),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                ChoiceChip(
                  label: const Text('口座振替', style: TextStyle(fontSize: 12)),
                  selected: _method.isEmpty,
                  onSelected: (_) => setState(() => _method = ''),
                ),
                ChoiceChip(
                  label: const Text('手動で払う', style: TextStyle(fontSize: 12)),
                  selected: _method == manualPayMethod,
                  onSelected: (_) => setState(() => _method = manualPayMethod),
                ),
                for (final c in s.cards)
                  ChoiceChip(
                    label: Text(c, style: const TextStyle(fontSize: 12)),
                    selected: _method == c,
                    onSelected: (_) => setState(() => _method = c),
                  ),
              ],
            ),
            SizedBox(height: edit == null ? 6 : 8),
            Text(_methodHint(_method), style: const TextStyle(fontSize: 12, color: AppColors.subtle)),
            const SizedBox(height: 12),
            MonthPickerField(
              label: '開始月（最初に使う月）',
              value: _startMonth,
              fallback: s.thisMonth,
              // 💡 既存の定期だけ「未設定」に戻せる（以前の版のデータ用）
              allowUnset: edit != null,
              unsetHint: edit != null ? '未設定です。これまでどおり、どの月の支出にも載せます' : '',
              onChanged: (m) => setState(() => _startMonth = m),
            ),
            _firstDrawHint(vm),
            const SizedBox(height: 12),
            MonthPickerField(
              label: '終了月（最後に使う月）',
              value: _endMonth,
              fallback: _startMonth != null && _startMonth!.isAfter(s.thisMonth) ? _startMonth : s.thisMonth,
              first: _startMonth,
              allowUnset: true,
              unsetLabel: '指定しない',
              unsetAction: '終了月を外す',
              // 💡 削除すると、払っていた月の支出からも消える
              unsetHint: edit == null ? '' : '解約したときは、削除せずに終了月を選ぶと、これまでの支出の記録が残ります',
              onChanged: (m) => setState(() {
                _endMonth = m;
                _error = null;
              }),
            ),
            _lastDrawHint(vm),
            if (_error != null) FormErrorLine(_error!),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('キャンセル')),
        ElevatedButton(
          onPressed: () async {
            if (!await _check.confirm(context) || !context.mounted) return;
            final err = edit != null
                ? vm.edit(edit.id, method: _method, startMonth: _startMonth, endMonth: _endMonth)
                : vm.add(
                    title: _title.text,
                    amountText: _amount.text,
                    payDayText: _day.text,
                    method: _method,
                    startMonth: _startMonth,
                    endMonth: _endMonth,
                  );
            if (err != null) return setState(() => _error = err);
            Navigator.pop(context);
          },
          child: const Text('保存'),
        ),
      ],
    );
  }

  // 最初に口座から落ちる月の説明（開始月と支払い方法から。計算は ViewModel → 請求の規則）
  Widget _firstDrawHint(SubscriptionsViewModel vm) {
    final first = vm.drawMonthOf(_method, _startMonth);
    if (first == null) return const SizedBox.shrink();
    return Text(
      '${yearMonthLabel(_startMonth)}の利用から支出に載せます。'
      '口座から最初に落ちるのは${yearMonthLabel(first)}$_cardNote',
      style: const TextStyle(fontSize: 12, color: AppColors.subtle),
    );
  }

  // 最後に口座から落ちる月の説明
  Widget _lastDrawHint(SubscriptionsViewModel vm) {
    final last = vm.drawMonthOf(_method, _endMonth);
    if (last == null) return const SizedBox.shrink();
    return Text(
      '${yearMonthLabel(_endMonth)}の利用まで支出に載せます。'
      '口座から最後に落ちるのは${yearMonthLabel(last)}$_cardNote',
      style: const TextStyle(fontSize: 12, color: AppColors.subtle),
    );
  }

  String get _cardNote =>
      subscriptionMethodKindOf(_method) == SubscriptionMethodKind.card ? '（カードの引き落とし日）です' : 'です';
}
