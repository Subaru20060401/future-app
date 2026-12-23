// 💡 口座の入金・引き落とし・給料の確認のダイアログ（Phase 5-5c で ViewModel へ。以前は lib/widgets/deposit_dialog.dart）。
//   操作と判定は BalanceActions（balance_actions_view_model.dart）。ここは入力を集めて渡し、結果を出すだけ。
//   ⚠️ 二重に引かない判定は BalanceRepository の取引の中（画面ではしない）。
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../../domain/models/money.dart' show DepositNotice;
import '../../../../domain/models/salary_receipt.dart';
import '../../../../money_format.dart';
import '../../../../widgets/app_sheet.dart';
import '../../../components.dart';
import '../../../tokens.dart';
import '../view_models/balance_actions_view_model.dart';

export '../view_models/balance_actions_view_model.dart' show PendingDraw, SalaryDue;

// 💡 続けて開くダイアログ（入金の前に引き落としを確かめる）から使うので、根の ProviderScope から読む
BalanceActions _actions(BuildContext context) =>
    ProviderScope.containerOf(context, listen: false).read(balanceActionsProvider);

void _toast(BuildContext context, String message) {
  if (!context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
}

// 💡 入金を反映する前に、日付の過ぎた未処理の引き落としを先に確認してもらう。
// ⚠️ 入金を反映すると残高の基準日が今日に進み、それより前の引き落としは
//   予想から外れる。未処理のまま進めると、口座からは出ていったのに予想にも
//   残高にも入らず、予想が実際より多く見える（画面は壊れないので気づけない）。
//   true＝入金の手続きへ進んでよい。
Future<bool> confirmDrawsBeforeDeposit(BuildContext context) async {
  final atRisk = _actions(context).drawsAtRisk();
  if (atRisk.isEmpty) return true;
  final choice = await showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('先に引き落としを確認してください'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'まだ残高に反映していない引き落としがあります。'
            'このまま入金を反映すると、これらは予想残高から外れます。',
            style: TextStyle(fontSize: 13),
          ),
          const SizedBox(height: 10),
          for (final d in atRisk.take(5))
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(
                children: [
                  Text('${d.date.month}/${d.date.day}  ', style: const TextStyle(fontSize: 13, color: Colors.black54)),
                  Expanded(child: Text(d.label, style: const TextStyle(fontSize: 13))),
                  Text('¥${yenNum(d.amount)}', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold)),
                ],
              ),
            ),
          if (atRisk.length > 5)
            Text('ほか${atRisk.length - 5}件', style: const TextStyle(fontSize: 12, color: Colors.black54)),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, 'cancel'), child: const Text('キャンセル')),
        TextButton(onPressed: () => Navigator.pop(context, 'proceed'), child: const Text('このまま入金')),
        ElevatedButton(onPressed: () => Navigator.pop(context, 'draws'), child: const Text('引き落としを先に確認')),
      ],
    ),
  );
  if (!context.mounted) return false;
  switch (choice) {
    case 'proceed':
      return true;
    case 'draws':
      // 古い順に1件ずつ聞く。「あとで」で閉じたら、そこで止める（入金にも進まない）
      for (final d in atRisk) {
        if (!context.mounted) return false;
        await showDrawDialog(context, d);
        if (!context.mounted) return false;
        if (_actions(context).isPending(d.id)) return false;
      }
      return context.mounted;
    default:
      return false;
  }
}

// 💡 「振込入金のお知らせ」メールを受けて、金額を入力してもらうポップアップ。
//   メールに金額が載らないため、ユーザーに入力してもらって口座残高へ加算する。
//   給料日が一致する勤務先は自動で選ばれ、見込み額が金額欄に入る。
Future<void> showDepositDialog(BuildContext context, DepositNotice notice) async {
  if (!await confirmDrawsBeforeDeposit(context)) return;
  if (!context.mounted) return;
  await showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _DepositDialog(notice: notice),
  );
}

class _DepositDialog extends ConsumerStatefulWidget {
  const _DepositDialog({required this.notice});

  final DepositNotice notice;

  @override
  ConsumerState<_DepositDialog> createState() => _DepositDialogState();
}

class _DepositDialogState extends ConsumerState<_DepositDialog> {
  late final DepositSetup _setup;
  final _amount = TextEditingController();
  int? _prefilled; // 金額欄に入れておいた見込みの額（利用者が直したかを、保存のときに見分ける）
  DepositTarget? _target; // null＝まだ選んでいない

  BalanceActions get _actions => ref.read(balanceActionsProvider);

  @override
  void initState() {
    super.initState();
    // 💡 開いたときの選択肢で固定する（入力中に一覧が入れ替わらない）
    _setup = _actions.depositSetupOf(widget.notice);
    _target = _setup.initialTarget;
    _prefill(BalanceActions.amountOf(_setup.initialAmountText));
  }

  void _prefill(int? amount) {
    _prefilled = amount;
    _amount.text = amount == null ? '' : '$amount';
  }

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  // 選んだものの見込みの額を金額欄に入れる。
  // 💡 見込みの無い給料なら、利用者が打った額は残し、入れておいた別の給料の見込みだけ消す
  void _select(DepositTarget target) => setState(() {
        _target = target;
        switch (target) {
          case TransferDeposit():
            _prefill(_setup.transfer?.amount);
          case SalaryDeposit(:final choice?):
            if (choice.amount > 0) {
              _prefill(choice.amount);
            } else if (_prefilled != null && _amount.text == '$_prefilled') {
              _prefill(null);
            }
          case SalaryDeposit() || OtherDeposit():
            break;
        }
      });

  // ⚠️ 閉じるアニメーションの間にもう一度押されても、2 回保存・2 回閉じるをしない（下の画面まで閉じてしまう）
  bool _closed = false;

  void _close([String? message]) {
    _closed = true;
    final messenger = ScaffoldMessenger.of(context);
    Navigator.pop(context);
    if (message != null) messenger.showSnackBar(SnackBar(content: Text(message)));
  }

  void _save() {
    if (_closed) return;
    final err = _actions.applyDeposit(
      widget.notice.sourceId,
      _amount.text,
      target: _target,
      prefilled: _prefilled,
    );
    if (err == BalanceActions.alreadyReceived) return _close(err);
    if (err != null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err)));
      return;
    }
    _close('¥${yenNum(BalanceActions.amountOf(_amount.text) ?? 0)} を口座残高に追加しました');
  }

  @override
  Widget build(BuildContext context) {
    final notice = widget.notice;
    final transfer = _setup.transfer;
    return AlertDialog(
      title: const Row(
        children: [
          Text('💰 ', style: TextStyle(fontSize: 22)),
          Expanded(child: Text('入金がありました', style: TextStyle(fontSize: 18))),
        ],
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${DateFormat('M月d日').format(notice.date)} に振込入金のお知らせが届いています。',
              style: const TextStyle(fontSize: 13, color: Colors.black87),
            ),
            const SizedBox(height: 2),
            Text(
              transfer != null
                  ? 'PayPayの出金（${transfer.acceptedAt.month}/${transfer.acceptedAt.day}受付）の着金と見られます。金額が違えば直してください。'
                  : 'メールに金額が無いため、入金額を入力してください。',
              style: const TextStyle(fontSize: 12, color: Colors.grey),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _amount,
              keyboardType: TextInputType.number,
              autofocus: true,
              decoration: const InputDecoration(
                labelText: '入金額',
                prefixText: '¥ ',
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
            if (_setup.hasChoices) ...[
              const SizedBox(height: 14),
              const Text('どの入金ですか？', style: TextStyle(fontSize: 12, color: Colors.grey)),
              const SizedBox(height: 4),
              _DepositTargetPicker(setup: _setup, target: _target, onChanged: _select),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () {
            if (_closed) return;
            _actions.skipDeposit(notice.sourceId);
            _close();
          },
          child: const Text('スキップ'),
        ),
        ElevatedButton(onPressed: _save, child: const Text('残高に追加')),
      ],
    );
  }
}

// 💡 何の入金か（PayPay の出金・給料・その他）を選ぶ。給料なら、どの給料日の分かまで選ぶ。
//   ⚠️ 入金した日から決めつけない（休日で隣の月にずれた給料・遅れて入れた給料が、別の月の給料になる。R4）
class _DepositTargetPicker extends StatelessWidget {
  const _DepositTargetPicker({required this.setup, required this.target, required this.onChanged});

  final DepositSetup setup;
  final DepositTarget? target;
  final ValueChanged<DepositTarget> onChanged;

  @override
  Widget build(BuildContext context) {
    final transfer = setup.transfer;
    final target = this.target;
    final salary = target is SalaryDeposit ? target : null;
    final workplace = salary == null ? null : setup.workplaces.where((w) => w.id == salary.workplaceId).firstOrNull;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 6,
          runSpacing: 4,
          children: [
            if (transfer != null)
              ChoiceChip(
                avatar: const Icon(Icons.account_balance_wallet, size: 14),
                label: Text('PayPayの出金 ¥${yenNum(transfer.amount)}', style: const TextStyle(fontSize: 12)),
                selected: target is TransferDeposit,
                onSelected: (_) => onChanged(TransferDeposit(transfer.id)),
              ),
            for (final w in setup.workplaces)
              ChoiceChip(
                avatar: CircleAvatar(backgroundColor: Color(w.colorValue), radius: 6),
                label: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // 名前が長い・文字が大きいときは、印を残して名前を省略する
                    Flexible(
                        child: Text('${w.name}の給料', style: const TextStyle(fontSize: 12), overflow: TextOverflow.ellipsis)),
                    // 給料日が入金日と近い勤務先には「推奨」マークを出す
                    if (w.recommended) ...const [SizedBox(width: 4), _RecommendedMark()],
                  ],
                ),
                selected: workplace?.id == w.id,
                onSelected: (_) => onChanged(workplace?.id == w.id
                    ? const OtherDeposit()
                    : SalaryDeposit(workplaceId: w.id, choice: w.suggested)),
              ),
            if (setup.others.isNotEmpty)
              ChoiceChip(
                label: const Text('一覧に無い給料', style: TextStyle(fontSize: 12)),
                selected: salary != null && workplace == null,
                onSelected: (_) => onChanged(const SalaryDeposit(workplaceId: null)),
              ),
            ChoiceChip(
              label: const Text('その他の入金', style: TextStyle(fontSize: 12)),
              selected: target is OtherDeposit,
              onSelected: (_) => onChanged(const OtherDeposit()),
            ),
          ],
        ),
        if (salary != null) ...[
          const SizedBox(height: 10),
          if (workplace != null)
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                for (final c in workplace.salaries)
                  ChoiceChip(
                    label: Text(c.amount > 0 ? '${c.label} ${yen(c.amount)}' : c.label,
                        style: const TextStyle(fontSize: 12), softWrap: true, maxLines: 2),
                    selected: salary.choice == c,
                    onSelected: (_) => onChanged(SalaryDeposit(workplaceId: workplace.id, choice: c)),
                  ),
              ],
            )
          else
            DropdownButtonFormField<SalaryChoice>(
              key: const Key('other-salary'),
              isExpanded: true,
              initialValue: salary.choice,
              decoration: const InputDecoration(labelText: 'どの給料ですか', border: OutlineInputBorder(), isDense: true),
              items: [
                for (final c in setup.others)
                  DropdownMenuItem(
                    value: c,
                    child: Text('${c.workplaceName} ${c.longLabel}',
                        style: const TextStyle(fontSize: 13), overflow: TextOverflow.ellipsis),
                  ),
              ],
              onChanged: (c) => onChanged(SalaryDeposit(workplaceId: null, choice: c)),
            ),
          const SizedBox(height: 6),
          Text(
            switch (salary.choice) {
              null => 'どの給料か選んでください',
              final c => '※ ${c.workMonth.month}月分の実給料としても記録します',
            },
            style: const TextStyle(fontSize: 12, color: AppColors.subtle),
          ),
        ],
      ],
    );
  }
}

class _RecommendedMark extends StatelessWidget {
  const _RecommendedMark();

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
        decoration: BoxDecoration(color: Colors.amber.shade700, borderRadius: BorderRadius.circular(6)),
        child: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.star, size: 9, color: Colors.white),
            SizedBox(width: 2),
            Text('推奨', style: TextStyle(fontSize: 9, color: Colors.white, fontWeight: FontWeight.bold)),
          ],
        ),
      );
}

// 💡 手入力で口座に入金する（メール通知が無いときや現金入金用）
Future<void> showManualDepositDialog(BuildContext context) async {
  if (!await confirmDrawsBeforeDeposit(context)) return;
  if (!context.mounted) return;
  await showDialog<void>(context: context, builder: (_) => const _ManualDepositDialog());
}

class _ManualDepositDialog extends ConsumerStatefulWidget {
  const _ManualDepositDialog();

  @override
  ConsumerState<_ManualDepositDialog> createState() => _ManualDepositDialogState();
}

class _ManualDepositDialogState extends ConsumerState<_ManualDepositDialog> {
  late final DepositSetup _setup;
  final _amount = TextEditingController();
  DepositTarget? _target;

  @override
  void initState() {
    super.initState();
    _setup = ref.read(balanceActionsProvider).manualDepositSetup();
    _target = _setup.initialTarget;
  }

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  // ⚠️ 手入力の入金には「同じ入金か」を見分ける印が無い（同じ額の別の入金もある）ので、1 回開いたら 1 回だけ保存する
  bool _closed = false;

  void _save() {
    if (_closed) return;
    final messenger = ScaffoldMessenger.of(context);
    final err = ref.read(balanceActionsProvider).addDeposit(_amount.text, target: _target);
    if (err != null) {
      messenger.showSnackBar(SnackBar(content: Text(err)));
      if (err != BalanceActions.alreadyReceived) return;
      _closed = true;
      Navigator.pop(context);
      return;
    }
    _closed = true;
    Navigator.pop(context);
    messenger.showSnackBar(
      SnackBar(content: Text('¥${yenNum(BalanceActions.amountOf(_amount.text) ?? 0)} を口座残高に追加しました')),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('口座に入金'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('現在の口座残高に加算します。', style: TextStyle(fontSize: 12, color: Colors.grey)),
            const SizedBox(height: 10),
            TextField(
              controller: _amount,
              keyboardType: TextInputType.number,
              autofocus: true,
              decoration: const InputDecoration(
                labelText: '入金額',
                prefixText: '¥ ',
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
            if (_setup.hasChoices) ...[
              const SizedBox(height: 12),
              const Text('給料の場合は、どの給料かを選択', style: TextStyle(fontSize: 12, color: Colors.grey)),
              const SizedBox(height: 4),
              _DepositTargetPicker(setup: _setup, target: _target, onChanged: (t) => setState(() => _target = t)),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('キャンセル')),
        ElevatedButton(onPressed: _save, child: const Text('入金する')),
      ],
    );
  }
}

BannerKind _bannerOf(DrawReflection r) => switch (r) {
      DrawReflection.maybeIncluded => BannerKind.info,
      DrawReflection.likelyNotIncluded => BannerKind.caution,
      DrawReflection.unknown => BannerKind.caution,
    };

// 💡 残高から引く前の最終確認。対象・金額・変更後の残高を必ず見せる。
//   含まれている可能性がある／判断できないときは、二重に引くおそれを書く。
Future<bool> confirmSubtract(
  BuildContext context, {
  required List<({String label, DateTime date, int amount})> items,
  required DrawReflection reflection,
}) async {
  final total = items.fold<int>(0, (s, e) => s + e.amount);
  final before = _actions(context).effectiveBalance;
  final ok = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('残高から引きますか？'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final e in items)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Row(
                  children: [
                    Expanded(child: Text('${e.date.month}/${e.date.day}  ${e.label}', style: AppText.body)),
                    MoneyText(-e.amount, signed: true, style: AppText.body),
                  ],
                ),
              ),
            const Divider(height: 20),
            Row(children: [
              const Expanded(child: Text('いまの残高', style: AppText.body)),
              MoneyText(before, style: AppText.body),
            ]),
            Row(children: [
              const Expanded(child: Text('引く金額', style: AppText.body)),
              MoneyText(-total, signed: true, style: AppText.body),
            ]),
            Row(children: [
              const Expanded(
                  child: Text('引いた後の残高', style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold))),
              MoneyText(before - total, style: AppText.amount),
            ]),
            if (reflection != DrawReflection.likelyNotIncluded)
              const StatusBanner(
                kind: BannerKind.caution,
                message: '入力した残高に含まれていると、二重に引くことになります',
                detail: '通帳やアプリの残高で、まだ引かれていないことを確かめてから引いてください',
              ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('やめる')),
        ElevatedButton(onPressed: () => Navigator.pop(context, true), child: const Text('引く')),
      ],
    ),
  );
  return ok == true;
}

// 💡 確認待ちの引き落とし（ホームの確認待ちから開く）。
//   基本の操作は「残高はそのまま（確認した）」。まだ入っていない見込みのときだけ「引く」を主にする。
//   どちらも BalanceRepository の取引の中で一度だけ反映する（処理済みなら何もしない）。
Future<void> showDrawDialog(BuildContext context, PendingDraw draw) async {
  final actions = _actions(context);
  final reflection = actions.reflectionOf(draw.date);
  final result = await showDialog<({bool subtract, int amount})>(
    context: context,
    builder: (_) => _DrawDialog(draw: draw, reflection: reflection, reflectionText: actions.reflectionText(reflection)),
  );
  if (result == null || !context.mounted) return;
  if (!result.subtract) {
    if (!_actions(context).skipDraw(draw)) _toast(context, BalanceActions.drawChanged);
    return;
  }
  final ok = await confirmSubtract(context,
      items: [(label: draw.label, date: draw.date, amount: result.amount)], reflection: reflection);
  if (!ok || !context.mounted) return;
  if (_actions(context).applyDraw(draw, result.amount, reflection: reflection)) {
    _toast(context, '¥${yenNum(result.amount)} を口座残高から引きました');
  } else {
    _toast(context, BalanceActions.drawChanged);
  }
}

class _DrawDialog extends StatefulWidget {
  const _DrawDialog({required this.draw, required this.reflection, required this.reflectionText});

  final PendingDraw draw;
  final DrawReflection reflection;
  final String reflectionText;

  @override
  State<_DrawDialog> createState() => _DrawDialogState();
}

class _DrawDialogState extends State<_DrawDialog> {
  late final _amount = TextEditingController(text: '${widget.draw.amount}');
  String? _error;

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  void _keep() => Navigator.pop(context, (subtract: false, amount: widget.draw.amount));

  // 💡 以前は負の額も受け付け、「引く」と残高が増えた。空なら見込みの額のまま
  void _subtract() {
    final amount = BalanceActions.drawAmountOf(_amount.text, fallback: widget.draw.amount);
    if (amount == null) {
      setState(() => _error = '引き落とし額を正しく入力してください');
      return;
    }
    Navigator.pop(context, (subtract: true, amount: amount));
  }

  @override
  Widget build(BuildContext context) {
    final draw = widget.draw;
    final notIncluded = widget.reflection == DrawReflection.likelyNotIncluded;
    return AlertDialog(
      title: const Text('引き落としの確認'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('${DateFormat('M月d日').format(draw.date)}  ${draw.label}',
                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
            if (draw.label.contains('（予定）')) const Text('見込みの金額です。実際の引き落とし額に直せます', style: AppText.caption),
            const SizedBox(height: 12),
            TextField(
              controller: _amount,
              keyboardType: TextInputType.number,
              onChanged: (_) {
                if (_error != null) setState(() => _error = null);
              },
              decoration: InputDecoration(
                labelText: '引き落とし額',
                prefixText: '¥ ',
                border: const OutlineInputBorder(),
                isDense: true,
                errorText: _error,
              ),
            ),
            const SizedBox(height: 8),
            StatusBanner(kind: _bannerOf(widget.reflection), message: widget.reflectionText),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('あとで')),
        if (notIncluded) ...[
          TextButton(onPressed: _keep, child: const Text('残高はそのまま')),
          ElevatedButton(onPressed: _subtract, child: const Text('残高から引く…')),
        ] else ...[
          TextButton(onPressed: _subtract, child: const Text('残高から引く…')),
          ElevatedButton(onPressed: _keep, child: const Text('残高はそのまま（確認した）')),
        ],
      ],
    );
  }
}

// 💡 引き落としの一覧＋手入力。確認待ちの引き落としを1件ずつ、またはまとめて処理する。
//   ⚠️ 以前の「すべて引く」は、入力した残高に含まれている可能性があるものまで引いていた。
//     まとめて引けるのは「まだ入っていない見込み」のものだけにした。
Future<void> showDrawSheet(BuildContext context) async {
  await showAppSheet<void>(context, (_) => const _DrawSheet());
}

class _DrawSheet extends ConsumerWidget {
  const _DrawSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(drawSheetProvider);
    final actions = ref.read(balanceActionsProvider);
    final notIncluded = s.notIncluded;
    return Padding(
      padding: EdgeInsets.only(left: 20, right: 20, top: 20, bottom: MediaQuery.of(context).viewInsets.bottom + 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('口座から引き落とし', style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
          const SizedBox(height: 2),
          Text('いまの残高 ¥${yenNum(s.balance)}', style: AppText.caption),
          const SizedBox(height: 12),
          if (s.lines.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: Text('確認待ちの引き落としはありません', style: AppText.caption),
            )
          else ...[
            const Text('確認待ちの引き落とし', style: AppText.caption),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 320),
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final l in s.lines)
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(12, 8, 4, 4),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text('${DateFormat('M/d').format(l.draw.date)}  ${l.draw.label}',
                                      style: AppText.body.copyWith(fontWeight: FontWeight.w600)),
                                ),
                                MoneyText(-l.draw.amount, signed: true, style: AppText.body),
                              ],
                            ),
                            Text(l.reflectionText, style: AppText.caption),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.end,
                              children: [
                                TextButton(
                                  onPressed: () {
                                    if (!actions.skipDraw(l.draw)) _toast(context, BalanceActions.drawChanged);
                                  },
                                  child: const Text('残高はそのまま'),
                                ),
                                TextButton(
                                  onPressed: () async {
                                    final ok = await confirmSubtract(context,
                                        items: [(label: l.draw.label, date: l.draw.date, amount: l.draw.amount)],
                                        reflection: l.reflection);
                                    if (!ok || !context.mounted) return;
                                    if (!actions.applyDraw(l.draw, l.draw.amount, reflection: l.reflection)) {
                                      _toast(context, BalanceActions.drawChanged);
                                    }
                                  },
                                  child: const Text('残高から引く…'),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            if (notIncluded.isNotEmpty)
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: () async {
                    final ok = await confirmSubtract(context,
                        items: [for (final d in notIncluded) (label: d.label, date: d.date, amount: d.amount)],
                        reflection: DrawReflection.likelyNotIncluded);
                    if (!ok || !context.mounted) return;
                    if (actions.applyNotIncluded(notIncluded) case final missed?) _toast(context, missed);
                  },
                  child: Text('まだ入っていない見込みの${notIncluded.length}件を引く（−¥${yenNum(s.notIncludedTotal)}）…'),
                ),
              ),
            TextButton(
              onPressed: () async {
                final ok = await showDialog<bool>(
                  context: context,
                  builder: (c) => AlertDialog(
                    title: const Text('すべて確認済みにしますか？'),
                    content: Text('${s.lines.length}件を、残高を変えずに確認済みにします。'),
                    actions: [
                      TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('やめる')),
                      ElevatedButton(onPressed: () => Navigator.pop(c, true), child: const Text('確認済みにする')),
                    ],
                  ),
                );
                if (ok != true || !context.mounted) return;
                if (actions.skipAll([for (final l in s.lines) l.draw]) case final missed?) _toast(context, missed);
              },
              child: const Text('すべて確認済みにする（残高はそのまま）'),
            ),
          ],
          const Divider(height: 24),
          // 手入力（通知に無い引き落とし・現金払いなど）
          const Text('手入力で引く', style: AppText.caption),
          const SizedBox(height: 6),
          const _ManualSubtractRow(),
        ],
      ),
    );
  }
}

class _ManualSubtractRow extends ConsumerStatefulWidget {
  const _ManualSubtractRow();

  @override
  ConsumerState<_ManualSubtractRow> createState() => _ManualSubtractRowState();
}

class _ManualSubtractRowState extends ConsumerState<_ManualSubtractRow> {
  final _ctrl = TextEditingController();

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _subtract() {
    final messenger = ScaffoldMessenger.of(context);
    final amount = BalanceActions.amountOf(_ctrl.text) ?? 0;
    final err = ref.read(balanceActionsProvider).subtract(_ctrl.text);
    if (err != null) {
      messenger.showSnackBar(SnackBar(content: Text(err)));
      return;
    }
    _ctrl.clear();
    messenger.showSnackBar(SnackBar(content: Text('¥${yenNum(amount)} を口座残高から引きました')));
  }

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: TextField(
            controller: _ctrl,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(
              labelText: '金額',
              prefixText: '¥ ',
              border: OutlineInputBorder(),
              isDense: true,
            ),
          ),
        ),
        const SizedBox(width: 8),
        ElevatedButton(onPressed: _subtract, child: const Text('引く')),
      ],
    );
  }
}

// 💡 給料の入金確認（確認待ちから）。給料日が過ぎて、まだ受け取っていない給料。
//   ・受け取った → 金額（見込みが入っている。実際の額に直せる）を残高に足し、受け取り済みにする
//   ・もう残高に入っている → 残高は変えず、受け取り済みにする（予想でも二重に足さない）
//   ⚠️ 受け取ると残高の基準日が進むので、先に未処理の引き落としを確かめる（confirmDrawsBeforeDeposit）。
Future<void> showSalaryDialog(BuildContext context, SalaryDue salary) async {
  final result = await showDialog<({bool included, int amount})>(
    context: context,
    builder: (_) => _SalaryDialog(salary: salary),
  );
  if (result == null || !context.mounted) return;
  if (result.included) {
    if (!_actions(context).markSalaryIncluded(salary)) _toast(context, BalanceActions.alreadyReceived);
    return;
  }
  if (!await confirmDrawsBeforeDeposit(context)) return;
  if (!context.mounted) return;
  if (!_actions(context).receiveSalary(salary, result.amount)) {
    _toast(context, BalanceActions.alreadyReceived);
  }
}

class _SalaryDialog extends StatefulWidget {
  const _SalaryDialog({required this.salary});

  final SalaryDue salary;

  @override
  State<_SalaryDialog> createState() => _SalaryDialogState();
}

class _SalaryDialogState extends State<_SalaryDialog> {
  late final _amount = TextEditingController(text: '${widget.salary.amount}');
  String? _error;

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  // 💡 以前は空・0 のまま押せ、残高は増えずに給料が予想から消えた（もう入っているなら下のボタン）
  void _receive() {
    final amount = BalanceActions.salaryAmountOf(_amount.text);
    if (amount == null) {
      setState(() => _error = '受け取った金額を入力してください');
      return;
    }
    Navigator.pop(context, (included: false, amount: amount));
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.salary;
    return AlertDialog(
      title: Text('給料の入金：${s.workplaceName}'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('${DateFormat('M/d').format(s.payDate)} の給料日です。見込みは ${yen(s.amount)}（シフトからの計算）。',
              style: const TextStyle(fontSize: 13)),
          const SizedBox(height: 8),
          TextField(
            key: const Key('salary-amount'),
            controller: _amount,
            keyboardType: TextInputType.number,
            onChanged: (_) {
              if (_error != null) setState(() => _error = null);
            },
            decoration: InputDecoration(labelText: '受け取った金額', suffixText: '円', errorText: _error),
          ),
          const SizedBox(height: 8),
          const Text('残高をすでに書き直していて、この給料が入っているなら「もう残高に入っている」を選んでください。',
              style: TextStyle(fontSize: 12, color: AppColors.subtle)),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('あとで')),
        TextButton(
          onPressed: () => Navigator.pop(context, (included: true, amount: 0)),
          child: const Text('もう残高に入っている'),
        ),
        FilledButton(onPressed: _receive, child: const Text('受け取った（残高に足す）')),
      ],
    );
  }
}

// ════════════ 以前の版の給料の記録（docs/salary-month-design.md §4） ════════════

// 💡 どの給料か決められない以前の記録を、本人に選んでもらう。残高・履歴は変えない。
//   選ばなかった給料は、まだ受け取っていない給料として予想・確認待ちに戻る
Future<void> showSalaryRecordDialog(BuildContext context, UnresolvedReceipt record) async {
  final question = _actions(context).recordQuestionOf(record);
  if (question == null) return _toast(context, BalanceActions.recordChanged);
  final chosen = await showDialog<List<SalaryChoice>>(
    context: context,
    builder: (_) => _SalaryRecordDialog(question: question),
  );
  if (chosen == null || !context.mounted) return;
  if (_actions(context).settleRecord(question, chosen) case final problem?) _toast(context, problem);
}

class _SalaryRecordDialog extends StatefulWidget {
  const _SalaryRecordDialog({required this.question});

  final SalaryRecordQuestion question;

  @override
  State<_SalaryRecordDialog> createState() => _SalaryRecordDialogState();
}

class _SalaryRecordDialogState extends State<_SalaryRecordDialog> {
  final _chosen = <SalaryChoice>{};

  @override
  Widget build(BuildContext context) {
    final q = widget.question;
    return AlertDialog(
      title: Text('どの給料を受け取りましたか：${q.workplaceName}'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(q.reasonText, style: const TextStyle(fontSize: 13)),
            const SizedBox(height: 4),
            for (final c in q.choices)
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                controlAffinity: ListTileControlAffinity.leading,
                title: Text(c.longLabel),
                subtitle: c.amount > 0 ? Text(yen(c.amount)) : null,
                value: _chosen.contains(c),
                onChanged: (v) => setState(() => v! ? _chosen.add(c) : _chosen.remove(c)),
              ),
            const SizedBox(height: 4),
            const Text('受け取ったものすべてに印を付けてください。残高は変わりません。印を付けなかった給料は、まだ受け取っていない給料として予想と確認待ちに戻ります。',
                style: TextStyle(fontSize: 12, color: AppColors.subtle)),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('あとで')),
        if (q.mayBeNone)
          TextButton(
            onPressed: _chosen.isEmpty ? () => Navigator.pop(context, const <SalaryChoice>[]) : null,
            child: const Text('受け取っていない'),
          ),
        FilledButton(
          onPressed: _chosen.isEmpty ? null : () => Navigator.pop(context, _chosen.toList()),
          child: const Text('印を付けた給料を受け取った'),
        ),
      ],
    );
  }
}

// 💡 以前の版が別の月に書いた実給料を、本人に確かめてもらう（自動では直さない）
Future<void> showStraySalaryDialog(BuildContext context, SettledReceipt receipt) async {
  final question = _actions(context).strayQuestionOf(receipt);
  if (question == null) return _toast(context, BalanceActions.recordChanged);
  await showDialog<void>(context: context, builder: (_) => _StraySalaryDialog(question: question));
}

class _StraySalaryDialog extends ConsumerStatefulWidget {
  const _StraySalaryDialog({required this.question});

  final StraySalaryQuestion question;

  @override
  ConsumerState<_StraySalaryDialog> createState() => _StraySalaryDialogState();
}

class _StraySalaryDialogState extends ConsumerState<_StraySalaryDialog> {
  final _correct = TextEditingController();
  bool _closed = false; // ⚠️ 閉じるアニメーションの間の 2 回目を受け付けない
  String? _error;

  @override
  void dispose() {
    _correct.dispose();
    super.dispose();
  }

  void _finish(String? problem) {
    if (problem != null && problem != BalanceActions.recordChanged) return setState(() => _error = problem);
    _closed = true;
    final messenger = ScaffoldMessenger.of(context);
    Navigator.pop(context);
    if (problem != null) messenger.showSnackBar(SnackBar(content: Text(problem)));
  }

  @override
  Widget build(BuildContext context) {
    final q = widget.question;
    final wrong = q.writtenMonth.month, right = q.rightMonth.month;
    final actions = ref.read(balanceActionsProvider);
    return AlertDialog(
      title: Text('実給料の月の確認：${q.workplaceName}'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '$wrong月分の実給料が ${yen(q.amount)} になっています。以前の版で $right月分の給料を受け取ったとき、'
              '間違えて$wrong月分に書いた額かもしれません。',
              style: const TextStyle(fontSize: 13),
            ),
            const SizedBox(height: 10),
            TextField(
              key: const Key('stray-correct'),
              controller: _correct,
              keyboardType: TextInputType.number,
              onChanged: (_) {
                if (_error != null) setState(() => _error = null);
              },
              decoration: InputDecoration(
                labelText: '$wrong月分の正しい額',
                helperMaxLines: 3,
                helperText: q.canMove ? '空欄なら、$wrong月分はシフトからの見込みに戻します' : null,
                suffixText: '円',
                errorText: _error,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              q.canMove ? '残高は変わりません。' : '$right月分にはもう実給料が入っているので、$wrong月分だけを直します。残高は変わりません。',
              style: const TextStyle(fontSize: 12, color: AppColors.subtle),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('あとで')),
        TextButton(
          onPressed: () => _closed ? null : _finish(actions.keepStray(q)),
          child: Text('$wrong月分のままで正しい'),
        ),
        FilledButton(
          onPressed: () => _closed ? null : _finish(actions.moveStray(q, correctText: _correct.text)),
          child: Text(q.canMove ? '$right月分に移す' : '$wrong月分を直す'),
        ),
      ],
    );
  }
}
