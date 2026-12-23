// 💡 支払い管理の「カード」タブ（View。Phase 5-5a）。月・カード・検索で絞り込んだ明細と合計を出す。
//   状態と操作は CardPaymentsViewModel。ここは出すだけ（シート・ダイアログの入力は画面の仕事）。
//   ⚠️ タブを切り替えても絞り込みを覚えておくため、タブの中身を生かしておく（keep alive）。
//     以前は支払いの画面がまとめて持っていたので、タブを切り替えても消えなかった
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../../domain/models/money.dart' show PaymentSource;
import '../../../../domain/rules/value_limits.dart' show parseIntInput;
import '../../../../money_format.dart';
import '../../../../widgets/app_sheet.dart';
import '../../../../widgets/edit_check.dart';
import '../../../../widgets/swipe_to_delete.dart';
import '../../../card_icon.dart';
import '../../../tokens.dart';
import '../view_models/card_payments_view_model.dart';
import '../view_models/card_usage_form_view_model.dart';
import 'installment_plan_preview.dart';
import 'payment_row.dart';

/// 💡 支払いの種類。似た名前のカード（三井OLIVE と 三井OLIVE（デビット））を見分けるため
String cardKindLabel(String card) {
  if (card.contains('デビット')) return 'デビット（使った時点で口座から引かれる）';
  if (card.contains('ポイントペイ')) return 'プリペイド（チャージ済みの残高から払う）';
  return 'クレジット（あとで請求・引き落とし）';
}

String paymentSortLabel(PaymentSort m) => switch (m) {
      PaymentSort.dateAsc => '日付が古い順',
      PaymentSort.dateDesc => '日付が新しい順',
      PaymentSort.amountAsc => '金額が安い順',
      PaymentSort.amountDesc => '金額が高い順',
    };

class CardPaymentsTab extends ConsumerStatefulWidget {
  const CardPaymentsTab({super.key});

  @override
  ConsumerState<CardPaymentsTab> createState() => _CardPaymentsTabState();
}

class _CardPaymentsTabState extends ConsumerState<CardPaymentsTab> with AutomaticKeepAliveClientMixin {
  final _searchCtrl = TextEditingController();

  CardPaymentsViewModel get _vm => ref.read(cardPaymentsViewModelProvider.notifier);

  @override
  bool get wantKeepAlive => true;

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final s = ref.watch(cardPaymentsViewModelProvider);
    return Column(
      children: [
        // 月の切り替え。何の日付で振り分けているかを添える（一律に「請求」と呼ばない）
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
          child: Row(
            children: [
              IconButton(
                tooltip: '前の月',
                icon: const Icon(Icons.chevron_left),
                onPressed: _vm.previousMonth,
              ),
              Expanded(
                child: Column(
                  children: [
                    Text('${s.month.year}年${s.month.month}月', style: const TextStyle(fontWeight: FontWeight.bold)),
                    Text('利用日・支払日が${s.month.month}月の明細',
                        style: const TextStyle(fontSize: 12, color: Colors.black54)),
                  ],
                ),
              ),
              IconButton(
                tooltip: '次の月',
                icon: const Icon(Icons.chevron_right),
                onPressed: _vm.nextMonth,
              ),
            ],
          ),
        ),
        // 🔍 検索（利用先・カード・金額）
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
          child: TextField(
            controller: _searchCtrl,
            decoration: InputDecoration(
              hintText: '利用先・カード・金額',
              prefixIcon: const Icon(Icons.search, size: 20),
              suffixIcon: s.search.isEmpty
                  ? null
                  : IconButton(
                      tooltip: '検索をやめる',
                      icon: const Icon(Icons.clear, size: 18),
                      onPressed: () {
                        _searchCtrl.clear();
                        _vm.setSearch('');
                      },
                    ),
              isDense: true,
              filled: true,
              fillColor: Colors.white.withValues(alpha: 0.7),
              contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide.none,
              ),
            ),
            onChanged: _vm.setSearch,
          ),
        ),
        // 💡 絞り込み・並び・表示対象を、選んでいる状態が文字で読めるボタンにする
        //   （以前は横スクロールのチップで長いカード名が切れ、並びと銀行確定はアイコンだけだった）
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
          child: Wrap(
            spacing: 6,
            runSpacing: 4,
            children: [
              ActionChip(
                avatar: s.filterCard == null
                    ? const Icon(Icons.credit_card, size: 16)
                    : CardIcon(s.filterCard!, size: 18),
                label: Text(
                  'カード：${s.filterCard ?? 'すべて'} ▾',
                  overflow: TextOverflow.ellipsis,
                ),
                onPressed: () => _pickCardFilter(s),
              ),
              PopupMenuButton<PaymentSort>(
                tooltip: '並べ替え',
                initialValue: s.sort,
                onSelected: _vm.setSort,
                itemBuilder: (_) => [
                  for (final m in PaymentSort.values) PopupMenuItem(value: m, child: Text(paymentSortLabel(m))),
                ],
                child: Chip(
                  avatar: const Icon(Icons.swap_vert, size: 16),
                  label: Text('並び：${paymentSortLabel(s.sort)} ▾'),
                ),
              ),
              FilterChip(
                label: const Text('引落確定も表示'),
                selected: s.showBank,
                onSelected: _vm.setShowBank,
              ),
            ],
          ),
        ),
        // 💡 合計・件数・分割の内数を別々の行にする（長いカード名と合計を同じ行に詰めない）
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 2, 16, 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Text('合計 ${formatYen(s.total)}',
                      style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Colors.red[700])),
                  const Spacer(),
                  Text('${s.rows.length}件', style: const TextStyle(fontSize: 12, color: Colors.black54)),
                ],
              ),
              // 💡 分割払いは各カードの請求に含めて落ちる。上の合計に入っている「内数」。
              //   警告色にはしない（不足や失敗ではないので）。説明はⓘから。
              if (s.installmentPart > 0)
                Row(
                  children: [
                    Text('うち分割 ${formatYen(s.installmentPart)}（合計に含む）',
                        style: const TextStyle(fontSize: 12, color: Colors.black87)),
                    IconButton(
                      tooltip: '分割の内訳について',
                      visualDensity: VisualDensity.compact,
                      iconSize: 16,
                      icon: const Icon(Icons.info_outline),
                      onPressed: () => showDialog<void>(
                        context: context,
                        builder: (context) => AlertDialog(
                          title: const Text('うち分割'),
                          content: const Text('分割払いは、組んだカードの毎月の請求に含まれて口座から引かれます。'
                              'そのため上の合計に入っています。別に足すと二重に数えることになります。'),
                          actions: [
                            TextButton(onPressed: () => Navigator.pop(context), child: const Text('閉じる')),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
            ],
          ),
        ),
        Expanded(
          child: s.rows.isEmpty
              ? const Center(child: Text('この月の請求はありません', style: TextStyle(color: AppColors.subtle)))
              : ListView(
                  children: [
                    for (var i = 0; i < s.rows.length; i++)
                      SwipeToDelete(
                        // 重複IDが残っていても衝突しないよう index を併用
                        itemKey: ValueKey('pay_${i}_${s.rows[i].id}'),
                        onDelete: () => _vm.remove(s.rows[i].id),
                        // 💡 本文と金額・操作を分けた行（狭い幅では金額を下段へ）
                        child: PaymentRow(
                          payment: s.rows[i],
                          actions: _actionsFor(s.rows[i]),
                          onTap: () => _showDetail(s.rows[i]),
                        ),
                      ),
                  ],
                ),
        ),
      ],
    );
  }

  // 💡 カードの絞り込み。横スクロールのチップでは長い名前が切れていたので、
  //   全名称と支払いの種類が読める一覧から選ぶ。
  Future<void> _pickCardFilter(CardPaymentsState s) async {
    const all = '\u0000all'; // 「すべて」を表す値（カード名と被らない）
    final picked = await showAppSheet<String>(
        context,
        (ctx) => SafeArea(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 12, 8, 4),
                    child: Row(
                      children: [
                        const Expanded(
                          child: Text('カードで絞り込む', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                        ),
                        IconButton(
                          tooltip: '閉じる',
                          icon: const Icon(Icons.close),
                          onPressed: () => Navigator.pop(ctx),
                        ),
                      ],
                    ),
                  ),
                  ListTile(
                    leading: const Icon(Icons.all_inclusive),
                    title: const Text('すべてのカード'),
                    trailing: s.filterCard == null ? const Icon(Icons.check, color: Colors.pink) : null,
                    onTap: () => Navigator.pop(ctx, all),
                  ),
                  for (final c in s.cards)
                    ListTile(
                      leading: CardIcon(c, size: 28),
                      title: Text(c), // 全名称（切らない）
                      subtitle: Text(cardKindLabel(c), style: const TextStyle(fontSize: 12)),
                      trailing: s.filterCard == c ? const Icon(Icons.check, color: Colors.pink) : null,
                      onTap: () => Navigator.pop(ctx, c),
                    ),
                  if (s.cards.isEmpty)
                    const Padding(
                      padding: EdgeInsets.all(16),
                      child: Text('この月の明細はまだありません', style: TextStyle(color: Colors.black54)),
                    ),
                  const SizedBox(height: 8),
                ],
              ),
            ));
    if (picked == null || !mounted) return;
    _vm.setFilterCard(picked == all ? null : picked);
  }

  // 明細ごとにできる操作。対象外のもの（Amazon以外のカード付け替え、分割できない金額）は出さない。
  PaymentActions _actionsFor(PaymentLine p) => PaymentActions(
        onEditNote: () => _editNote(p),
        onTogglePaid: () => _vm.togglePaid(p.id),
        onDelete: () => _confirmDelete(p),
        onMoveCard: p.canMoveCard ? () => _moveAmazon(p) : null,
        onInstallment: p.canInstallment ? () => _convertToInstallment(p) : null,
      );

  Future<void> _confirmDelete(PaymentLine p) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('この明細を削除'),
        content: Text('${p.cardName}  ${formatYen(p.amount)}\n'
            'ゴミ箱に移します（右上のゴミ箱から戻せます）。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('キャンセル')),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('削除', style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );
    if (ok == true && mounted) _vm.remove(p.id);
  }

  // 💡 行をタップしたときの詳細。省略された名前・利用先の全文と、状態の意味、操作を出す。
  //   （以前は行タップ＝利用先の編集だった。編集は詳細の中のボタンから）
  void _showDetail(PaymentLine p) {
    final actions = _actionsFor(p);
    final status = p.statusLabel;
    final draw = _vm.drawOf(p);
    Widget row(String label, String value) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 72,
                child: Text(label, style: const TextStyle(fontSize: 13, color: Colors.black54)),
              ),
              Expanded(child: Text(value, style: const TextStyle(fontSize: 14))),
            ],
          ),
        );
    void run(VoidCallback f) {
      Navigator.pop(context);
      f();
    }

    showAppSheet(
        context,
        (_) => Padding(
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Expanded(
                        child: Text('明細の詳細', style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
                      ),
                      IconButton(
                        tooltip: '閉じる',
                        icon: const Icon(Icons.close),
                        onPressed: () => Navigator.pop(context),
                      ),
                    ],
                  ),
                  row('カード', p.cardName),
                  row('金額', formatYen(p.amount)),
                  row('種別', paymentSourceLabel(p.source)),
                  row(p.source == PaymentSource.usage ? '利用日' : '支払日',
                      DateFormat('yyyy/M/d HH:mm').format(p.paymentDate)),
                  row('利用先', p.note.isEmpty ? '未入力' : p.note),
                  // 💡 どの引き落としに数えているか（手入力の日付がずれていないか確かめられる）
                  if (draw != null)
                    row(
                        '引落予定',
                        draw.drawDate == null
                            ? '締め日・引落日が未登録のカード'
                            : '${draw.drawDate!.month}月${draw.drawDate!.day}日（${draw.closingLabel}）'),
                  if (status != null) row('状態', status),
                  if (p.infoOnly)
                    const Padding(
                      padding: EdgeInsets.only(top: 4),
                      child: Text('他のカードで計上済みのため、合計にも予想残高にも入れていません。',
                          style: TextStyle(fontSize: 12, color: Colors.black54)),
                    ),
                  if (p.paid && !p.infoOnly)
                    const Padding(
                      padding: EdgeInsets.only(top: 4),
                      child: Text('支払済みの目印です。「カード請求（未払い）」の集計から外れます。'
                          '予想残高の計算は変わりません。',
                          style: TextStyle(fontSize: 12, color: Colors.black54)),
                    ),
                  const Divider(height: 24),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      OutlinedButton(onPressed: () => run(actions.onEditNote), child: const Text('利用先を編集')),
                      if (actions.onMoveCard != null)
                        OutlinedButton(onPressed: () => run(actions.onMoveCard!), child: const Text('支払いカードを変更')),
                      if (actions.onInstallment != null)
                        OutlinedButton(onPressed: () => run(actions.onInstallment!), child: const Text('分割払いへ変更')),
                      OutlinedButton(
                          onPressed: () => run(actions.onTogglePaid), child: Text(p.paid ? '未払いに戻す' : '支払済みにする')),
                      TextButton(
                          onPressed: () => run(actions.onDelete),
                          child: const Text('削除', style: TextStyle(color: Colors.red))),
                    ],
                  ),
                ],
              ),
            ));
  }

  // 💡 Amazonの明細を、実際に使ったカードへ付け替える。
  //   既にカード会社の通知で同じ日・同じ金額が入っていれば二重になるので付け替えない。
  Future<void> _moveAmazon(PaymentLine p) async {
    final cards = _vm.amazonTargets();
    final check = EditCheck(ref, EditedRow.payment, p.id);
    final picked = await showAppSheet<String>(
      context,
      (_) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 18, 20, 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('どのカードで払いましたか？', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                  const SizedBox(height: 4),
                  Text('${DateFormat('M/d').format(p.paymentDate)}・¥${yenNum(p.amount)}',
                      style: const TextStyle(fontSize: 12, color: AppColors.subtle)),
                  const SizedBox(height: 4),
                  const Text(
                    'Amazonのメールには支払いカードが載らないため、既定は Amazonマスター として'
                    '計上しています。別のカードで払ったなら選び直してください。',
                    style: TextStyle(fontSize: 12, color: AppColors.subtle),
                  ),
                ],
              ),
            ),
            const Divider(),
            for (final c in cards)
              ListTile(
                leading: CardIcon(c, size: 28),
                title: Text(c),
                onTap: () => Navigator.pop(context, c),
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (picked == null || !mounted || !await check.confirm(context) || !mounted) return;
    final ok = _vm.moveAmazon(p.id, picked);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(ok ? '$picked の支出に計上しました' : '$picked に同じ日・同じ金額の明細があるため、記録のみに戻しました'),
    ));
  }

  // 💡 「これ何の支払いだっけ」を後から書けるように。
  //   メール由来の明細に書いたメモも、次の取り込みで消えないようにしてある。
  Future<void> _editNote(PaymentLine p) => showDialog<void>(context: context, builder: (_) => _NoteDialog(p));

  // 💡 カード請求を分割払いへ変換（回数を入力、金利はカード規則で自動判定）
  Future<void> _convertToInstallment(PaymentLine p) => showDialog<void>(context: context, builder: (_) => _ConvertDialog(p));
}

/// 「利用先を編集」。⚠️ 入力欄はダイアログが持つ（開いた側で片付けると、閉じる動きの途中で使えなくなる）
class _NoteDialog extends ConsumerStatefulWidget {
  const _NoteDialog(this.payment);

  final PaymentLine payment;

  @override
  ConsumerState<_NoteDialog> createState() => _NoteDialogState();
}

class _NoteDialogState extends ConsumerState<_NoteDialog> {
  late final _ctrl = TextEditingController(text: widget.payment.note);
  late final EditCheck _check;

  @override
  void initState() {
    super.initState();
    _check = EditCheck(ref, EditedRow.payment, widget.payment.id);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!await _check.confirm(context) || !mounted) return;
    ref.read(cardPaymentsViewModelProvider.notifier).setNote(widget.payment.id, _ctrl.text);
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text('${widget.payment.cardName} ¥${yenNum(widget.payment.amount)}'),
        content: TextField(
          controller: _ctrl,
          autofocus: true,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(labelText: '利用先', hintText: '例: Amazonで購入'),
          onSubmitted: (_) => _save(),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('キャンセル')),
          ElevatedButton(onPressed: _save, child: const Text('保存')),
        ],
      );
}

/// 「分割払いへ変更」
class _ConvertDialog extends ConsumerStatefulWidget {
  const _ConvertDialog(this.payment);

  final PaymentLine payment;

  @override
  ConsumerState<_ConvertDialog> createState() => _ConvertDialogState();
}

class _ConvertDialogState extends ConsumerState<_ConvertDialog> {
  final _count = TextEditingController(text: '3');
  late final EditCheck _check;

  @override
  void initState() {
    super.initState();
    _check = EditCheck(ref, EditedRow.payment, widget.payment.id);
  }

  @override
  void dispose() {
    _count.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.payment;
    final vm = ref.read(cardPaymentsViewModelProvider.notifier);
    final count = parseIntInput(_count.text) ?? 0;
    final problem = CardPaymentsViewModel.countProblemOf(count);
    return AlertDialog(
      title: const Text('分割に変換'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('${p.cardName}  ¥${yenNum(p.amount)}'),
          Text('分割可能: ¥${yenNum(vm.minInstallmentAmountOf(p.cardName))}以上',
              style: const TextStyle(fontSize: 12, color: AppColors.subtle)),
          const SizedBox(height: 8),
          TextField(
            controller: _count,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(labelText: '分割回数（2回以上）'),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 8),
          if (problem != null)
            Text(problem, style: const TextStyle(color: Colors.red, fontSize: 12))
          else
            InstallmentPlanPreview(
                plan: vm.installmentPlanOf(p.cardName, p.amount, count), cardName: p.cardName, count: count),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('キャンセル')),
        ElevatedButton(
          onPressed: problem != null
              ? null
              : () async {
                  if (!await _check.confirm(context) || !context.mounted) return;
                  vm.convertToInstallment(p.id, count);
                  Navigator.pop(context);
                },
          child: const Text('分割にする'),
        ),
      ],
    );
  }
}

/// 「カードの利用を追加」（支払いの画面の ＋ から。カードのタブのとき）
Future<void> showAddCardUsageDialog(BuildContext context) => showDialog<void>(
      context: context,
      builder: (_) => const _AddCardUsageDialog(),
    );

class _AddCardUsageDialog extends ConsumerStatefulWidget {
  const _AddCardUsageDialog();

  @override
  ConsumerState<_AddCardUsageDialog> createState() => _AddCardUsageDialogState();
}

class _AddCardUsageDialogState extends ConsumerState<_AddCardUsageDialog> {
  final _amount = TextEditingController();
  final _note = TextEditingController(); // 何に使ったか（例: Amazonで購入）
  String? _card;
  DateTime? _date;
  String? _error;

  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(cardUsageFormViewModelProvider);
    final vm = ref.read(cardUsageFormViewModelProvider.notifier);
    // 💡 設定で追加したカードも選べるように、一覧は ViewModel（請求の規則）から取る
    final card = (_card != null && s.cards.contains(_card)) ? _card! : s.cards.first;
    final date = _date ?? s.initialDate;
    final draw = vm.drawOf(card, date);
    // ⚠️ 以前は「カード請求を追加／請求額／支払日」で、引き落とし日を入れる画面に見えた。
    //   ところが計算はこの日付を「利用日」として扱う（締め日で、どの月の引き落としに
    //   入るかを決める）。引き落とし日（例: 11/10）を入れると翌月（12月）にずれていた。
    //   利用日を入れてもらい、どの引き落としに入るかをその場で見せる。
    return AlertDialog(
      title: const Text('カードの利用を追加'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            DropdownButton<String>(
              value: card,
              isExpanded: true,
              items: [for (final c in s.cards) DropdownMenuItem(value: c, child: Text(c))],
              onChanged: (v) => setState(() => _card = v),
            ),
            TextField(
              controller: _amount,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(labelText: '利用額(円)', errorText: _error),
              onChanged: (_) {
                if (_error != null) setState(() => _error = null);
              },
            ),
            TextField(
              controller: _note,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(labelText: '利用先（任意）', hintText: '例: Amazonで購入'),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('利用日（カードを使った日）'),
              trailing: Text(DateFormat('M/d').format(date)),
              onTap: () async {
                final d = await showDatePicker(
                    context: context, initialDate: date, firstDate: DateTime(2020), lastDate: DateTime(2030));
                if (d != null && mounted) setState(() => _date = d);
              },
            ),
            Text(
              draw.drawDate == null
                  ? 'このカードは締め日・引き落とし日が未登録です。設定の「カードの締め日・引き落とし日」で登録すると、正しい月の引き落としに入ります。'
                  : '→ ${draw.drawDate!.month}月${draw.drawDate!.day}日の引き落としに入ります'
                      '（${draw.closingLabel}）',
              style: TextStyle(fontSize: 12, color: draw.drawDate == null ? Colors.orange[900] : Colors.black87),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('キャンセル')),
        ElevatedButton(
          onPressed: () {
            final err = vm.add(card: card, amountText: _amount.text, date: date, note: _note.text);
            if (err != null) {
              setState(() => _error = err);
              return;
            }
            Navigator.pop(context);
          },
          child: const Text('保存'),
        ),
      ],
    );
  }
}
