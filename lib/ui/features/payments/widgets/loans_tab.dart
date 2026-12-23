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

class LoansTab extends ConsumerWidget {
  const LoansTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(loansViewModelProvider);
    if (s.lines.isEmpty) {
      return const Center(
          child: Text('ローンはありません\n奨学金や車のローンを登録できます', style: TextStyle(color: AppColors.subtle)));
    }
    return ListView(
      children: [
        for (final l in s.lines)
          SwipeToDelete(
            itemKey: ValueKey('loan_${l.id}'),
            onDelete: () => ref.read(loansViewModelProvider.notifier).remove(l.id),
            child: Card(
              child: ListTile(
                leading: const Icon(Icons.account_balance, color: Colors.indigo),
                title: Text(l.name),
                subtitle: Text(
                  l.started
                      ? '毎月${l.payDay}日 ・ 残り${l.remainingCount}回 ・ ${l.isFromAccount ? '口座から' : l.method}\n'
                          '完済予定 ${l.finishMonth.year}年${l.finishMonth.month}月'
                      : '${l.startMonth.year}年${l.startMonth.month}月から返済開始\n'
                          '全${l.totalCount}回 ・ ${l.isFromAccount ? '口座から' : l.method}',
                  style: const TextStyle(fontSize: 12),
                ),
                isThreeLine: true,
                trailing: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(yen(l.thisMonthAmount),
                        style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.indigo)),
                    Text('残債 ¥${yenNum(l.remainingAmount)}',
                        style: const TextStyle(fontSize: 12, color: AppColors.subtle)),
                    if (l.hasDownPayment)
                      Text('頭金 ¥${yenNum(l.downPayment)}', style: const TextStyle(fontSize: 12, color: Colors.indigo)),
                  ],
                ),
                onTap: () => showDialog<void>(context: context, builder: (_) => _LoanDialog(edit: l)),
              ),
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
          spacing: 6,
          children: [
            ChoiceChip(
              label: const Text('口座から', style: TextStyle(fontSize: 12)),
              selected: selected.isEmpty,
              onSelected: (_) => onSelected(''),
            ),
            for (final c in s.cards)
              ChoiceChip(
                label: Text(c, style: const TextStyle(fontSize: 12)),
                selected: selected == c,
                onSelected: (_) => onSelected(c),
              ),
          ],
        );

    return AlertDialog(
      title: Text(edit == null ? 'ローンを追加' : 'ローンを編集'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: _name,
              decoration: const InputDecoration(labelText: '名前', hintText: '例: 奨学金、車のローン'),
              onChanged: (_) => _changed(),
            ),
            TextField(
              controller: _principal,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: '借入総額(円)'),
              onChanged: (_) => _changed(),
            ),
            TextField(
              controller: _count,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: '返済回数（月）'),
              onChanged: (_) => _changed(),
            ),
            TextField(
              controller: _rate,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(labelText: '年利(%)', hintText: '無利息なら 0'),
              onChanged: (_) => _changed(),
            ),
            TextField(
              controller: _day,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: '返済日（毎月）'),
            ),
            const SizedBox(height: 8),
            // 💡 奨学金のように「卒業後から返済」があるので開始年月を持つ
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('返済開始', style: TextStyle(fontSize: 14)),
              subtitle: const Text('この月から予想残高に反映されます', style: TextStyle(fontSize: 12, color: AppColors.subtle)),
              trailing: Text('${_start.year}年${_start.month}月'),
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
            const Text('引き落とし方法', style: TextStyle(fontSize: 12, color: AppColors.subtle)),
            methodChips(_method, (m) => setState(() => _method = m)),
            const SizedBox(height: 8),
            TextField(
              controller: _first,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: '初回だけ違う金額（任意）', hintText: '例: 第1回 9800円'),
              onChanged: (_) => _changed(),
            ),
            TextField(
              controller: _monthly,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: '2回目以降の返済額を指定（任意）', hintText: '空欄なら残りを回数で割って計算'),
              onChanged: (_) => _changed(),
            ),
            const Divider(height: 24),
            const Text('頭金（任意）', style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold)),
            const Text('最初にまとめて払うぶん。借入額には含みません。', style: TextStyle(fontSize: 12, color: AppColors.subtle)),
            TextField(
              controller: _down,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: '頭金(円)'),
              onChanged: (_) => _changed(),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('支払日', style: TextStyle(fontSize: 14)),
              trailing: Text(
                  _downDate == null ? '未設定' : '${_downDate!.year}/${_downDate!.month}/${_downDate!.day}'),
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
            const SizedBox(height: 10),
            if (p.first > 0)
              Text('初回 ¥${yenNum(p.first)} ＋ 2回目以降 ¥${yenNum(p.monthly)} × ${p.count - 1}回',
                  style: const TextStyle(fontWeight: FontWeight.bold))
            else
              Text('毎月 ¥${yenNum(p.monthly)} × ${p.count}回', style: const TextStyle(fontWeight: FontWeight.bold)),
            if (p.count > 0)
              Text('支払総額 ¥${yenNum(p.totalRepayment)}', style: const TextStyle(fontSize: 12, color: AppColors.subtle)),
            if (p.downPayment > 0)
              Text(
                '総額 ¥${yenNum(p.totalPrice)}（頭金 ¥${yenNum(p.downPayment)} ＋ 借入 ¥${yenNum(p.principal)}）',
                style: const TextStyle(fontSize: 12, color: AppColors.subtle),
              ),
            if (p.finishMonth != null)
              Text('完済予定 ${p.finishMonth!.year}年${p.finishMonth!.month}月',
                  style: const TextStyle(fontSize: 12, color: AppColors.subtle)),
            if (_error != null) FormErrorLine(_error!),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('キャンセル')),
        ElevatedButton(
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
