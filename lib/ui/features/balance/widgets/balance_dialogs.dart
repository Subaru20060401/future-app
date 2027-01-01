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
import '../../../notice.dart';
import '../../../form_parts.dart';

export '../view_models/balance_actions_view_model.dart' show PendingDraw, SalaryDue;

// 💡 ダイアログを閉じたあとにも使うので、根の ProviderScope から読む
BalanceActions _actions(BuildContext context) =>
    ProviderScope.containerOf(context, listen: false).read(balanceActionsProvider);

void _toast(BuildContext context, String message) {
  if (!context.mounted) return;
  showNotice(context, message);
}

// 💡 「振込入金のお知らせ」メールを受けて、金額を入力してもらうポップアップ。
//   メールに金額が載らないため、ユーザーに入力してもらって口座残高へ加算する。
//   給料日が一致する勤務先は自動で選ばれ、見込み額が金額欄に入る。
Future<void> showDepositDialog(BuildContext context, DepositNotice notice) async {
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
  String? _error;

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
        _error = null;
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
    final notify = noticesOf(context);
    Navigator.pop(context);
    if (message != null) notify(message);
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
    if (err != null) return setState(() => _error = err);
    _close(); // 足した額は「元に戻す」の帯に出る
  }

  @override
  Widget build(BuildContext context) {
    final notice = widget.notice;
    final transfer = _setup.transfer;
    return AlertDialog(
      title: const Text('入金がありました'),
      content: SingleChildScrollView(
        child: FormColumn(
          children: [
            Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 2, children: [
              Text('${DateFormat('M月d日').format(notice.date)} に振込入金のお知らせが届いています。'),
              Text(
                transfer != null
                    ? 'PayPayの出金（${transfer.acceptedAt.month}/${transfer.acceptedAt.day}受付）の着金と見られます。金額が違えば直してください。'
                    : 'メールに金額が無いため、入金額を入力してください。',
                style: AppText.caption,
              ),
            ]),
            TextField(
              controller: _amount,
              keyboardType: TextInputType.number,
              autofocus: true,
              onChanged: (_) {
                if (_error != null) setState(() => _error = null);
              },
              decoration: yenInput('入金額'),
            ),
            if (_setup.hasChoices) ...[
              const FieldLabel('どの入金ですか？'),
              _DepositTargetPicker(setup: _setup, target: _target, onChanged: _select),
            ],
            if (_error != null) FormErrorLine(_error!),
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
        FilledButton(onPressed: _save, child: const Text('残高に追加')),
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
          spacing: AppSpace.s,
          children: [
            if (transfer != null)
              ChoiceChip(
                avatar: const Icon(Icons.account_balance_wallet_outlined, size: 18),
                label: Text('PayPayの出金 ${yen(transfer.amount)}'),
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
                        child: Text('${w.name}の給料', overflow: TextOverflow.ellipsis)),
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
                label: const Text('一覧に無い給料'),
                selected: salary != null && workplace == null,
                onSelected: (_) => onChanged(const SalaryDeposit(workplaceId: null)),
              ),
            ChoiceChip(
              label: const Text('その他の入金'),
              selected: target is OtherDeposit,
              onSelected: (_) => onChanged(const OtherDeposit()),
            ),
          ],
        ),
        if (salary != null) ...[
          const SizedBox(height: AppSpace.s),
          if (workplace != null)
            Wrap(
              spacing: AppSpace.s,
              children: [
                for (final c in workplace.salaries)
                  ChoiceChip(
                    label: Text(c.amount > 0 ? '${c.label} ${yen(c.amount)}' : c.label, softWrap: true, maxLines: 2),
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
              decoration: const InputDecoration(labelText: 'どの給料ですか'),
              items: [
                for (final c in setup.others)
                  DropdownMenuItem(
                    value: c,
                    child: Text('${c.workplaceName} ${c.longLabel}', overflow: TextOverflow.ellipsis),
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
            style: AppText.caption,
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
        padding: const EdgeInsets.symmetric(horizontal: 6),
        decoration: BoxDecoration(color: AppColors.caution, borderRadius: BorderRadius.circular(AppRadius.s)),
        child: const Text('推奨', style: TextStyle(fontSize: 12, color: Colors.white, fontWeight: FontWeight.bold)),
      );
}

// 💡 手入力で口座に入金する（メール通知が無いときや現金入金用）
Future<void> showManualDepositDialog(BuildContext context) async {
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
  String? _error;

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
    final notify = noticesOf(context);
    final err = ref.read(balanceActionsProvider).addDeposit(_amount.text, target: _target);
    if (err != null && err != BalanceActions.alreadyReceived) return setState(() => _error = err);
    if (err != null) notify(err); // 開いている間に受け取り済みになっていた
    _closed = true;
    Navigator.pop(context); // 足した額は「元に戻す」の帯に出る
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('口座に入金'),
      content: SingleChildScrollView(
        child: FormColumn(
          children: [
            TextField(
              controller: _amount,
              keyboardType: TextInputType.number,
              autofocus: true,
              onChanged: (_) {
                if (_error != null) setState(() => _error = null);
              },
              decoration: yenInput('入金額', helper: '現在の口座残高に加算します'),
            ),
            if (_setup.hasChoices) ...[
              const FieldLabel('給料の場合は、どの給料かを選択'),
              _DepositTargetPicker(setup: _setup, target: _target, onChanged: (t) => setState(() {
                    _target = t;
                    _error = null;
                  })),
            ],
            if (_error != null) FormErrorLine(_error!),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('キャンセル')),
        FilledButton(onPressed: _save, child: const Text('入金する')),
      ],
    );
  }
}

BannerKind _bannerOf(DrawReflection r) => switch (r) {
      DrawReflection.maybeIncluded => BannerKind.info,
      DrawReflection.likelyNotIncluded => BannerKind.caution,
      DrawReflection.unknown || DrawReflection.maybeDrawn => BannerKind.caution,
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
              AmountRow(
                label: '${e.date.month}/${e.date.day}  ${e.label}',
                amount: -e.amount,
                signed: true,
                amountStyle: AppText.bodyBold,
                padding: const EdgeInsets.symmetric(vertical: 3),
              ),
            const Divider(height: AppSpace.xl),
            AmountRow(
                label: 'いまの残高',
                amount: before,
                amountStyle: AppText.body,
                padding: const EdgeInsets.symmetric(vertical: 3)),
            AmountRow(
                label: '引く金額',
                amount: -total,
                signed: true,
                amountStyle: AppText.body,
                padding: const EdgeInsets.symmetric(vertical: 3)),
            AmountRow(
                label: '引いた後の残高',
                amount: before - total,
                style: AppText.bodyBold,
                padding: const EdgeInsets.symmetric(vertical: 3)),
            const SizedBox(height: AppSpace.s),
            if (reflection != DrawReflection.likelyNotIncluded)
              StatusBanner(
                kind: BannerKind.caution,
                message: reflection == DrawReflection.maybeDrawn
                    ? '前に引いたものと同じ引き落としなら、二重に引くことになります'
                    : '入力した残高に含まれていると、二重に引くことになります',
                detail: '通帳やアプリの残高で、まだ引かれていないことを確かめてから引いてください',
              ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('やめる')),
        FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('引く')),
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
  final reflection = actions.reflectionOf(draw);
  final result = await showDialog<({bool subtract, int amount})>(
    context: context,
    builder: (_) => _DrawDialog(
        draw: draw,
        reflection: reflection,
        reflectionText: actions.reflectionTextOf(draw),
        formula: actions.differenceFormulaFor(draw)),
  );
  if (result == null || !context.mounted) return;
  if (!result.subtract) {
    if (!_actions(context).skipDraw(draw)) _toast(context, BalanceActions.drawChanged);
    return;
  }
  final ok = await confirmSubtract(context,
      items: [(label: draw.label, date: draw.date, amount: result.amount)], reflection: reflection);
  if (!ok || !context.mounted) return;
  if (!_actions(context).applyDraw(draw, result.amount, reflection: reflection)) _toast(context, BalanceActions.drawChanged);
}

class _DrawDialog extends StatefulWidget {
  const _DrawDialog({required this.draw, required this.reflection, required this.reflectionText, required this.formula});

  final PendingDraw draw;
  final DrawReflection reflection;
  final String reflectionText;
  final String? formula; // 確定との差額なら、その式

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
        child: FormColumn(
          children: [
            FieldLabel('${DateFormat('M月d日').format(draw.date)}  ${draw.label}',
                caption: widget.formula ?? (draw.label.contains('（予定）') ? '見込みの金額です。実際の引き落とし額に直せます' : null)),
            TextField(
              controller: _amount,
              keyboardType: TextInputType.number,
              onChanged: (_) {
                if (_error != null) setState(() => _error = null);
              },
              decoration: yenInput('引き落とし額', error: _error),
            ),
            StatusBanner(kind: _bannerOf(widget.reflection), message: widget.reflectionText),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('あとで')),
        if (notIncluded) ...[
          TextButton(onPressed: _keep, child: const Text('残高はそのまま')),
          FilledButton(onPressed: _subtract, child: const Text('残高から引く…')),
        ] else ...[
          TextButton(onPressed: _subtract, child: const Text('残高から引く…')),
          FilledButton(onPressed: _keep, child: const Text('残高はそのまま（確認した）')),
        ],
      ],
    );
  }
}

// 💡 多く引いた分を残高に戻す前の確認。戻す額・戻した後の残高を必ず見せる。
Future<void> _returnOverpaid(BuildContext context, DifferenceLine line) async {
  final actions = _actions(context), seen = line.overpaid!, before = actions.effectiveBalance;
  Widget row(String label, int amount, {bool signed = false, TextStyle style = AppText.body}) => AmountRow(
      label: label, amount: amount, signed: signed, style: style, amountStyle: AppText.body, padding: const EdgeInsets.symmetric(vertical: 3));
  final ok = await confirmAction(
    context,
    title: '残高に戻しますか？',
    action: '戻す',
    cancel: 'やめる',
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('${DateFormat('M/d').format(seen.date)}  ${seen.label}', style: AppText.bodyBold),
        Text(line.formula, style: AppText.caption),
        const Divider(height: AppSpace.xl),
        row('いまの残高', before),
        row('戻す金額', seen.amount, signed: true),
        row('戻した後の残高', before + seen.amount, style: AppText.bodyBold),
        if (seen.isUnsure) ...[
          const SizedBox(height: AppSpace.s),
          const StatusBanner(
            kind: BannerKind.caution,
            message: '入力し直した残高がもう合っていると、戻した分だけ多くなります',
            detail: '通帳やアプリの残高と比べてから戻してください',
          ),
        ],
      ],
    ),
  );
  if (!ok || !context.mounted) return;
  if (!actions.returnOverpaid(seen)) _toast(context, BalanceActions.drawChanged);
}

// 💡 引き落としの一覧＋手入力。確認待ちの引き落としを1件ずつ、またはまとめて処理する。
//   ⚠️ 以前の「すべて引く」は、入力した残高に含まれている可能性があるものまで引いていた。
//     まとめて引けるのは「まだ入っていない見込み」のものだけにした。
Future<void> showDrawSheet(BuildContext context) async {
  await showAppSheet<void>(context, (_) => const _DrawSheet());
}

// まだ残高に入っていない見込みのもの [draws] を、確認してからまとめて引く
Future<void> _applyAll(BuildContext context, List<PendingDraw> draws) async {
  final ok = await confirmSubtract(context,
      items: [for (final d in draws) (label: d.label, date: d.date, amount: d.amount)], reflection: DrawReflection.likelyNotIncluded);
  if (!ok || !context.mounted) return;
  if (_actions(context).applyNotIncluded(draws) case final missed?) _toast(context, missed);
}

class _DrawSheet extends ConsumerWidget {
  const _DrawSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(drawSheetProvider);
    final actions = ref.read(balanceActionsProvider);
    final notIncluded = s.notIncluded;
    return SheetBody(
      title: '口座から引き落とし',
      caption: 'いまの残高 ${yen(s.balance)}',
      children: [
        if (s.isEmpty)
          const EmptyState(icon: Icons.task_alt, message: '確認待ちの引き落としはありません')
        else ...[
          if (s.lines.isNotEmpty) const Text('確認待ちの引き落とし', style: AppText.bodyBold),
          for (final l in s.lines) _SheetCard(child: _DrawRow(draw: l.draw, reflection: l.reflection, caption: l.reflectionText)),
          if (s.differences.isNotEmpty) ...[
            if (s.lines.isNotEmpty) const SizedBox(height: AppSpace.l),
            const FieldLabel('確定との差額', caption: '見込みで引いたあとに届いた、銀行の確定の額との差です'),
            for (final d in s.largeDifferences) _SheetCard(child: _DifferenceRow(d)),
            for (final small in s.smallDifferences) _SheetCard(child: _SmallDifferences(small)),
          ],
          const SizedBox(height: AppSpace.m),
          if (notIncluded.isNotEmpty)
            WideButton(
              'まだ入っていない見込みの${notIncluded.length}件を引く（${yen(-s.notIncludedTotal)}）…',
              onPressed: () => _applyAll(context, notIncluded),
            ),
          if (s.skippable case final skippable when skippable.isNotEmpty) Center(
            child: TextButton(
              onPressed: () async {
                final ok = await showDialog<bool>(
                  context: context,
                  builder: (c) => AlertDialog(
                    title: const Text('すべて確認済みにしますか？'),
                    content: Text('${skippable.length}件を、残高を変えずに確認済みにします。'),
                    actions: [
                      TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('やめる')),
                      FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('確認済みにする')),
                    ],
                  ),
                );
                if (ok != true || !context.mounted) return;
                if (actions.skipAll(skippable) case final missed?) _toast(context, missed);
              },
              child: const Text('すべて確認済みにする（残高はそのまま）'),
            ),
          ),
        ],
        const Divider(height: AppSpace.xl),
        // 手入力（通知に無い引き落とし・現金払いなど）
        const FieldLabel('手入力で引く', caption: 'お知らせに無い引き落としなど'),
        const SizedBox(height: AppSpace.m),
        const _ManualSubtractRow(),
      ],
    );
  }
}

class _SheetCard extends StatelessWidget {
  const _SheetCard({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.only(top: AppSpace.s),
        padding: const EdgeInsets.symmetric(horizontal: AppSpace.m),
        decoration: BoxDecoration(color: AppColors.surfaceMuted, borderRadius: BorderRadius.circular(AppRadius.m)),
        child: child,
      );
}

/// 確認待ちの引き落とし 1 件と、その操作
class _DrawRow extends StatelessWidget {
  const _DrawRow({required this.draw, required this.reflection, required this.caption});

  final PendingDraw draw;
  final DrawReflection reflection;
  final String caption;

  @override
  Widget build(BuildContext context) {
    final actions = _actions(context);
    return _RowWithActions(
      title: '${DateFormat('M/d').format(draw.date)}  ${draw.label}',
      caption: caption,
      amount: -draw.amount,
      actions: [
        TextButton(
          onPressed: () {
            if (!actions.skipDraw(draw)) _toast(context, BalanceActions.drawChanged);
          },
          child: const Text('残高はそのまま'),
        ),
        TextButton(
          onPressed: () async {
            final ok = await confirmSubtract(context,
                items: [(label: draw.label, date: draw.date, amount: draw.amount)], reflection: reflection);
            if (!ok || !context.mounted) return;
            if (!actions.applyDraw(draw, draw.amount, reflection: reflection)) _toast(context, BalanceActions.drawChanged);
          },
          child: const Text('残高から引く…'),
        ),
      ],
    );
  }
}

/// 確定との差額 1 件（引く分か、多く引いた分）
class _DifferenceRow extends StatelessWidget {
  const _DifferenceRow(this.line);

  final DifferenceLine line;

  @override
  Widget build(BuildContext context) {
    final caption = '${line.formula}\n${line.reflectionText}';
    if (line.draw case final draw?) return _DrawRow(draw: draw, reflection: line.reflection, caption: caption);
    final over = line.overpaid!;
    return _RowWithActions(
      title: '${DateFormat('M/d').format(over.date)}  ${over.label}',
      caption: caption,
      amount: over.amount,
      actions: [
        TextButton(
          onPressed: () {
            if (!_actions(context).keepOverpaid(over)) _toast(context, BalanceActions.drawChanged);
          },
          child: const Text('残高はそのまま'),
        ),
        TextButton(onPressed: () => _returnOverpaid(context, line), child: const Text('残高に戻す…')),
      ],
    );
  }
}

/// 小さな差額をまとめた 1 行（まとめて処理するか、開いて 1 件ずつ）。⚠️ 残高に入っているか分からないもの・多く引いた分は、まとめて処理しない
class _SmallDifferences extends StatelessWidget {
  const _SmallDifferences(this.lines);

  final List<DifferenceLine> lines;

  @override
  Widget build(BuildContext context) {
    if (lines.length == 1) return _DifferenceRow(lines.single);
    final due = lines.first.draw != null, total = lines.fold<int>(0, (s, l) => s + l.amount);
    final sure = [for (final l in lines) if (l.draw case final draw? when l.reflection == DrawReflection.likelyNotIncluded) draw];
    return Column(
      children: [
        ExpansionTile(
          tilePadding: EdgeInsets.zero,
          shape: const Border(),
          collapsedShape: const Border(),
          title: Text('${due ? '小さな差額' : '少し多く引いた分'}　${lines.length}件・合計 ${yen(total)}', style: AppText.bodyBold),
          subtitle: Text('${yen(kSmallDifference)} 未満のものをまとめています', style: AppText.caption),
          children: [for (final l in lines) _DifferenceRow(l)],
        ),
        if (sure.length > 1)
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(
                onPressed: () {
                  if (_actions(context).skipAll(sure) case final missed?) _toast(context, missed);
                },
                child: Text('${sure.length}件ともそのまま'),
              ),
              TextButton(onPressed: () => _applyAll(context, sure), child: Text('${sure.length}件を引く…')),
            ],
          ),
      ],
    );
  }
}

class _RowWithActions extends StatelessWidget {
  const _RowWithActions({required this.title, required this.caption, required this.amount, required this.actions});

  final String title;
  final String caption;
  final int amount;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) => Column(
        children: [
          ItemRow(title: title, caption: caption, trailing: MoneyText(amount, signed: true)),
          Row(mainAxisAlignment: MainAxisAlignment.end, children: actions),
        ],
      );
}

class _ManualSubtractRow extends ConsumerStatefulWidget {
  const _ManualSubtractRow();

  @override
  ConsumerState<_ManualSubtractRow> createState() => _ManualSubtractRowState();
}

class _ManualSubtractRowState extends ConsumerState<_ManualSubtractRow> {
  final _ctrl = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _subtract() {
    final err = ref.read(balanceActionsProvider).subtract(_ctrl.text);
    setState(() => _error = err);
    if (err != null) return;
    _ctrl.clear(); // 引いた額は「元に戻す」の帯に出る
  }

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: TextField(
            controller: _ctrl,
            keyboardType: TextInputType.number,
            onChanged: (_) {
              if (_error != null) setState(() => _error = null);
            },
            decoration: yenInput('金額', error: _error),
          ),
        ),
        const SizedBox(width: AppSpace.s),
        FilledButton(onPressed: _subtract, child: const Text('引く')),
      ],
    );
  }
}

// 💡 給料の入金確認（確認待ちから）。給料日が過ぎて、まだ受け取っていない給料。
//   ・受け取った → 金額（見込みが入っている。実際の額に直せる）を残高に足し、受け取り済みにする
//   ・もう残高に入っている → 残高は変えず、受け取り済みにする（予想でも二重に足さない）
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
      content: SingleChildScrollView(
          child: FormColumn(
        children: [
          Text('${DateFormat('M/d').format(s.payDate)} の給料日です。見込みは ${yen(s.amount)}（シフトからの計算）。'),
          TextField(
            key: const Key('salary-amount'),
            controller: _amount,
            keyboardType: TextInputType.number,
            onChanged: (_) {
              if (_error != null) setState(() => _error = null);
            },
            decoration: yenInput('受け取った金額', error: _error),
          ),
          const Text('残高をすでに書き直していて、この給料が入っているなら「もう残高に入っている」を選んでください。', style: AppText.caption),
        ],
      )),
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
            Text(q.reasonText),
            const SizedBox(height: 4),
            for (final c in q.choices)
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                title: Text(c.longLabel),
                subtitle: c.amount > 0 ? Text(yen(c.amount)) : null,
                value: _chosen.contains(c),
                onChanged: (v) => setState(() => v! ? _chosen.add(c) : _chosen.remove(c)),
              ),
            const SizedBox(height: 4),
            const Text('受け取ったものすべてに印を付けてください。残高は変わりません。印を付けなかった給料は、まだ受け取っていない給料として見込みと確認待ちに戻ります。',
                style: AppText.caption),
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
    final notify = noticesOf(context);
    Navigator.pop(context);
    if (problem != null) notify(problem);
  }

  @override
  Widget build(BuildContext context) {
    final q = widget.question;
    final wrong = q.writtenMonth.month, right = q.rightMonth.month;
    final actions = ref.read(balanceActionsProvider);
    return AlertDialog(
      title: Text('実給料の月の確認：${q.workplaceName}'),
      content: SingleChildScrollView(
        child: FormColumn(
          children: [
            Text(
              '$wrong月分の実給料が ${yen(q.amount)} になっています。以前の版で $right月分の給料を受け取ったとき、'
              '間違えて$wrong月分に書いた額かもしれません。',
            ),
            TextField(
              key: const Key('stray-correct'),
              controller: _correct,
              keyboardType: TextInputType.number,
              onChanged: (_) {
                if (_error != null) setState(() => _error = null);
              },
              decoration: yenInput('$wrong月分の正しい額',
                  helper: q.canMove ? '空欄なら、$wrong月分はシフトからの見込みに戻します' : null, error: _error),
            ),
            Text(
              q.canMove ? '残高は変わりません。' : '$right月分にはもう実給料が入っているので、$wrong月分だけを直します。残高は変わりません。',
              style: AppText.caption,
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
