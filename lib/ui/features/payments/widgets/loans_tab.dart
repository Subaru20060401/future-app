// 💡 支払い管理の「ローン」タブ（View。Phase 5-5b）。ローンの一覧・追加・編集。
//   分割払いとの違いは「口座から直接引かれる」こと。返済日も個別。奨学金のように返済開始が先のものもあるので、開始年月を持つ。
//   状態と操作は LoansViewModel。ダイアログの見込み（月額・支払総額・完済予定）も ViewModel が保存後と同じ計算で出す
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../money_format.dart';
import '../../../../widgets/edit_check.dart';
import '../../../../widgets/swipe_to_delete.dart';
import '../../../tokens.dart';
import '../view_models/loans_view_model.dart';
import '../../../components.dart';
import '../../../form_parts.dart';

class LoansTab extends ConsumerWidget {
  const LoansTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(loansViewModelProvider);
    if (s.lines.isEmpty) {
      return const EmptyState(
        icon: Icons.account_balance_outlined,
        message: 'ローンはありません',
        detail: '右下の＋から、奨学金や車のローンを登録できます',
      );
    }
    return PageList(
      bottom: 88, // ＋ ボタンで最後の行が隠れないように
      children: [
        for (final l in s.lines)
          SwipeToDelete(
            itemKey: ValueKey('loan_${l.id}'),
            onDelete: () => ref.read(loansViewModelProvider.notifier).remove(l),
            child: ItemCard(
              leading: const IconBadge(Icons.account_balance_outlined),
              title: l.name,
              caption: [
                if (l.started) ...[
                  '毎月${l.payDay}日 ・ 残り${l.remainingCount}回 ・ ${l.isFromAccount ? '口座から' : l.method}',
                  '完済予定 ${l.finishMonth.year}年${l.finishMonth.month}月',
                ] else ...[
                  '${l.startMonth.year}年${l.startMonth.month}月から返済開始',
                  '全${l.totalCount}回 ・ ${l.isFromAccount ? '口座から' : l.method}',
                ],
                if (l.hasDownPayment) '頭金 ${yen(l.downPayment)}',
              ].join('\n'),
              trailing: MoneyText(l.thisMonthAmount),
              trailingCaption: '残債 ${yen(l.remainingAmount)}',
              onTap: () => showDialog<void>(context: context, builder: (_) => _LoanDialog(edit: l)),
            ),
          ),
      ],
    );
  }
}

/// 「ローンを追加」（支払いの画面の ＋ から。ローンのタブのとき）
Future<void> showAddLoanDialog(BuildContext context) =>
    showDialog<void>(context: context, builder: (_) => const _LoanDialog());

class _LoanDialog extends ConsumerStatefulWidget {
  const _LoanDialog({this.edit});

  final LoanLine? edit;

  @override
  ConsumerState<_LoanDialog> createState() => _LoanDialogState();
}

class _LoanDialogState extends ConsumerState<_LoanDialog> {
  // 💡 入力欄の初期値は開いたときに 1 回だけ（編集はそのローンの値、追加は ViewModel の既定値）
  late final LoanInput _initial = widget.edit?.input ?? ref.read(loansViewModelProvider.notifier).newInput();
  late final _name = TextEditingController(text: _initial.name);
  late final _principal = TextEditingController(text: _initial.principalText);
  late final _count = TextEditingController(text: _initial.countText);
  late final _rate = TextEditingController(text: _initial.rateText);
  late final _day = TextEditingController(text: _initial.payDayText);
  late final _monthly = TextEditingController(text: _initial.monthlyText);
  // 💡 ショッピングクレジットは初回だけ金額が違うことが多い
  late final _first = TextEditingController(text: _initial.firstText);
  late final _down = TextEditingController(text: _initial.downText);
  late DateTime _start = _initial.startMonth;
  late String _method = _initial.method;
  late DateTime? _downDate = _initial.downDate;
  late String _downMethod = _initial.downMethod;
  String? _error;
  late final EditCheck _check;

  @override
  void initState() {
    super.initState();
    _check = EditCheck(ref, EditedRow.loan, widget.edit?.id);
  }

  @override
  void dispose() {
    for (final c in [_name, _principal, _count, _rate, _day, _monthly, _first, _down]) {
      c.dispose();
    }
    super.dispose();
  }

  LoanInput get _input => LoanInput(
        name: _name.text,
        principalText: _principal.text,
        countText: _count.text,
        rateText: _rate.text,
        payDayText: _day.text,
        monthlyText: _monthly.text,
        firstText: _first.text,
        startMonth: _start,
        method: _method,
        downText: _down.text,
        downDate: _downDate,
        downMethod: _downMethod,
      );

  void _changed() => setState(() => _error = null);

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(loansViewModelProvider);
    final vm = ref.read(loansViewModelProvider.notifier);
    final edit = widget.edit;
    final p = vm.preview(_input);

    Widget methodChips(String selected, ValueChanged<String> onSelected) => Wrap(
          spacing: AppSpace.s,
          children: [
            ChoiceChip(
              label: const Text('口座から'),
              selected: selected.isEmpty,
              onSelected: (_) => onSelected(''),
            ),
            for (final c in s.cards)
              ChoiceChip(
                label: Text(c),
                selected: selected == c,
                onSelected: (_) => onSelected(c),
              ),
          ],
        );

    return AlertDialog(
      title: Text(edit == null ? 'ローンを追加' : 'ローンを編集'),
      content: SingleChildScrollView(
        child: FormColumn(
          children: [
            TextField(
              controller: _name,
              decoration: const InputDecoration(labelText: '名前', hintText: '例: 奨学金、車のローン'),
              onChanged: (_) => _changed(),
            ),
            TextField(
              controller: _principal,
              keyboardType: TextInputType.number,
              decoration: yenInput('借入総額'),
              onChanged: (_) => _changed(),
            ),
            TextField(
              controller: _count,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: '返済回数（月）', suffixText: '回'),
              onChanged: (_) => _changed(),
            ),
            TextField(
              controller: _rate,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(labelText: '年利', hintText: '無利息なら 0', suffixText: '%'),
              onChanged: (_) => _changed(),
            ),
            TextField(
              controller: _day,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: '返済日（毎月）', suffixText: '日'),
            ),
            // 💡 奨学金のように「卒業後から返済」があるので開始年月を持つ
            PickField(
              label: '返済開始',
              helper: '最初の引き落としは、この月の翌月です',
              value: '${_start.year}年${_start.month}月',
              onTap: () async {
                final picked = await showDatePicker(
                  context: context,
                  initialDate: _start,
                  firstDate: DateTime(2020),
                  lastDate: DateTime(2060),
                  helpText: '返済開始の月を選ぶ',
                );
                if (picked != null && mounted) setState(() => _start = DateTime(picked.year, picked.month));
              },
            ),
            const FieldLabel('引き落とし方法'),
            methodChips(_method, (m) => setState(() => _method = m)),
            TextField(
              controller: _first,
              keyboardType: TextInputType.number,
              decoration: yenInput('初回だけ違う金額（任意）', hint: '例: 9800'),
              onChanged: (_) => _changed(),
            ),
            TextField(
              controller: _monthly,
              keyboardType: TextInputType.number,
              decoration: yenInput('2回目以降の返済額（任意）', helper: '空欄なら、残りを回数で割って計算します'),
              onChanged: (_) => _changed(),
            ),
            const Divider(),
            const FieldLabel('頭金（任意）', caption: '最初にまとめて払うぶん。借入額には含みません。'),
            TextField(
              controller: _down,
              keyboardType: TextInputType.number,
              decoration: yenInput('頭金'),
              onChanged: (_) => _changed(),
            ),
            PickField(
              label: '頭金の支払日',
              value: _downDate == null ? '未設定' : '${_downDate!.year}/${_downDate!.month}/${_downDate!.day}',
              onTap: () async {
                final picked = await showDatePicker(
                  context: context,
                  initialDate: _downDate ?? s.today,
                  firstDate: DateTime(2020),
                  lastDate: DateTime(2060),
                  helpText: '頭金を払う日',
                );
                if (picked != null && mounted) setState(() => _downDate = picked);
              },
            ),
            methodChips(_downMethod, (m) => setState(() => _downMethod = m)),
            const Divider(),
            Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 2, children: [
              Text(
                  p.first > 0
                      ? '初回 ${yen(p.first)} ＋ 2回目以降 ${yen(p.monthly)} × ${p.count - 1}回'
                      : '毎月 ${yen(p.monthly)} × ${p.count}回',
                  style: AppText.bodyBold),
              if (p.count > 0) Text('支払総額 ${yen(p.totalRepayment)}', style: AppText.caption),
              if (p.downPayment > 0)
                Text('総額 ${yen(p.totalPrice)}（頭金 ${yen(p.downPayment)} ＋ 借入 ${yen(p.principal)}）', style: AppText.caption),
              if (p.finishMonth != null)
                Text('完済予定 ${p.finishMonth!.year}年${p.finishMonth!.month}月', style: AppText.caption),
            ]),
            if (_error != null) FormErrorLine(_error!),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('キャンセル')),
        FilledButton(
          onPressed: !p.valid
              ? null
              : () async {
                  if (!await _check.confirm(context) || !context.mounted) return;
                  final err = vm.save(edit?.id, _input);
                  if (err != null) return setState(() => _error = err);
                  Navigator.pop(context);
                },
          child: const Text('保存'),
        ),
      ],
    );
  }
}
