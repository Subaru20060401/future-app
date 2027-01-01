// 💡 カードの締め日・引き落とし日のシート（Phase 5-6b で設定の画面から分けた）。
//   カードごとの操作（締め日・引落日・アイコン／名前を変える・まとめる／一覧から外す）と、未確認の請求名・カードの追加。
//   ⚠️ 計算しない。並びと値は ViewModel（card_days_view_model.dart）、保存はその操作を通す。
//     画像の縮小は端末の中だけで行う（lib/ui/card_icon_image.dart。元の画像は保存しない）
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../widgets/app_sheet.dart';
import '../../../../widgets/edit_check.dart';
import '../../../card_icon.dart';
import '../../../card_icon_image.dart';
import '../../payments/widgets/billing_link_sheet.dart';
import '../../../../domain/rules/card_type.dart';
import '../view_models/card_days_view_model.dart';
import '../../../notice.dart';
import '../../../tokens.dart';
import '../../../form_parts.dart';
import '../../../components.dart';

Future<void> showCardDaysSheet(BuildContext context) => showAppSheet(context, (_) => const _CardDaysSheet());

class _CardDaysSheet extends ConsumerWidget {
  const _CardDaysSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // 💡 追加・変更・外すと取引でリビジョンが上がり、このシートは自分で描き直す（以前は setLocal で手で描き直していた）
    final s = ref.watch(cardDaysProvider);
    return SheetBody(
      title: 'カードの締め日・引き落とし日',
      children: [
          // 💡 説明は折りたたむ（カードの一覧を先に見せる）
          const ExpansionTile(
            tilePadding: EdgeInsets.zero,
            shape: Border(),
            collapsedShape: Border(),
            title: Text('締め日・引落日とは', style: AppText.caption),
            childrenPadding: EdgeInsets.only(bottom: AppSpace.s),
            children: [
              Text(
                  '締め日＝どこまでの利用が次の引き落としに入るか。'
                  '引き落とし日＝毎月何日に口座から引かれるか。\n'
                  '月末締めなら「前月1日〜前月末日」の利用が当月の引き落としになります。'
                  '15日締めなら「前々月16日〜前月15日」ぶんです'
                  '（銀行の事前お知らせメールが届いている場合は、そちらの金額を優先）。',
                  style: AppText.caption),
            ],
          ),
          for (final c in s.cards)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: CardIcon(c.name, size: 32),
              // 💡 名前を上、条件を下に。操作はメニューへ（UI改善計画 2026-10-14 の段階2）。
              //   以前は「変更・名前・×」が横に並び、名前と説明が押しつぶされていた。
              title: Text(c.name, style: AppText.bodyBold),
              subtitle: Text(c.type.hasBill
                  ? '締め日 ${c.monthEnd ? '月末' : '${c.closingDay}日'} ・ 引き落とし日 ${c.paymentDay}日'
                  : '${c.type.label}（${c.type.note}）'),
              trailing: PopupMenuButton<String>(
                tooltip: '操作',
                icon: const Icon(Icons.more_vert),
                onSelected: (action) async {
                  switch (action) {
                    case 'days':
                      await _editCardDays(context, c);
                    case 'rename':
                      // 💡 同じカードが2つに割れているとき（表記違いで別々に登録した等）、
                      //   名前を揃えれば1枚として扱える。
                      await _renameCard(context, c.name);
                    case 'remove':
                      final ok = await _confirm(context, '${c.name} を外す', 'カードの一覧から外します。登録済みの明細は消えません。');
                      if (ok != true || !context.mounted) return;
                      ProviderScope.containerOf(context, listen: false).read(cardDaysActionsProvider).remove(c.name);
                  }
                },
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'days', child: Text('支払い方・締め日・引落日・アイコンを変更')),
                  PopupMenuItem(value: 'rename', child: Text('名前を変える・まとめる')),
                  PopupMenuItem(value: 'remove', child: Text('一覧から外す')),
                ],
              ),
            ),
          // 💡 銀行の引落確定メールは請求元の表記でカード名をよこすため、
          //   自分が付けた名前と食い違って同じカードが2つに割れる。
          //   割れている候補をここに出して、1つにまとめられるようにする。
          if (s.unregistered.isNotEmpty) ...[
            const Divider(height: AppSpace.xl),
            const FieldLabel('未確認の請求名',
                caption: '銀行やカード会社のメールから、この名前で明細が入っています。'
                    '登録済みのカード・ローンと同じ支払いなら、対応を選んでください。'),
            for (final u in s.unregistered)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const IconBadge(Icons.help_outline, color: AppColors.caution, background: AppColors.cautionBg, size: 32),
                title: Text(u.name),
                subtitle: Text('明細 ${u.count}件'),
                trailing: TextButton(
                  child: const Text('対応を選ぶ'),
                  onPressed: () => showBillingLinkSheet(context),
                ),
              ),
          ],
          const SizedBox(height: AppSpace.s),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              icon: const Icon(Icons.add),
              label: const Text('カードを追加'),
              onPressed: () => showDialog<void>(context: context, builder: (_) => const _AddCardDialog()),
            ),
          ),
      ],
    );
  }
}

/// カードを追加する。入力に問題があれば欄の下に理由を出して閉じない
class _AddCardDialog extends ConsumerStatefulWidget {
  const _AddCardDialog();

  @override
  ConsumerState<_AddCardDialog> createState() => _AddCardDialogState();
}

class _AddCardDialogState extends ConsumerState<_AddCardDialog> {
  final _name = TextEditingController();
  final _closing = TextEditingController(text: '31');
  final _payment = TextEditingController(text: '27');
  CardType? _type; // 選ぶまでは、名前から決まる既定
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _closing.dispose();
    _payment.dispose();
    super.dispose();
  }

  void _add() {
    final err = ref.read(cardDaysActionsProvider).addCard(_name.text, _closing.text, _payment.text, type: _type);
    if (err != null) {
      setState(() => _error = err);
      return;
    }
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final type = _type ?? ref.read(cardDaysActionsProvider).typeOf(_name.text);
    return AlertDialog(
      title: const Text('カードを追加'),
      content: SingleChildScrollView(
        child: FormColumn(
          children: [
            TextField(
                controller: _name, onChanged: (_) => setState(() {}), decoration: const InputDecoration(labelText: 'カード名')),
            _CardTypeField(value: type, onChanged: (t) => setState(() => _type = t)),
            if (type.hasBill) ...[
              TextField(
                  controller: _closing,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: '締め日（31＝月末締め）', suffixText: '日')),
              TextField(
                  controller: _payment,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: '引き落とし日', suffixText: '日')),
            ],
            if (_error != null) FormErrorLine(_error!),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('キャンセル')),
        FilledButton(onPressed: _add, child: const Text('追加')),
      ],
    );
  }
}

// 💡 カード1枚の「締め日」と「引き落とし日」とアイコンをまとめて編集する。
//   締め日は 31＝月末締め。引き落とし日が土日祝なら翌営業日にずれる（予想の計算でずらす）。
Future<void> _editCardDays(BuildContext context, CardDaysRow card) async {
  // 💡 アイコン: 戻り値は「保存を押した」ときの選んだ画像（null＝既定のマーク）。日は閉じる前に保存する
  final result = await showDialog<({String? icon})>(context: context, builder: (_) => _CardDaysDialog(card: card));
  if (result == null || result.icon == card.icon || !context.mounted) return;
  final saved = await ProviderScope.containerOf(context, listen: false)
      .read(cardDaysActionsProvider)
      .setIcon(card.name, result.icon);
  if (!saved && context.mounted) {
    showNotice(context, 'アイコンを保存できませんでした（容量不足など）。元のアイコンのままです');
  }
}

class _CardDaysDialog extends ConsumerStatefulWidget {
  const _CardDaysDialog({required this.card});

  final CardDaysRow card;

  @override
  ConsumerState<_CardDaysDialog> createState() => _CardDaysDialogState();
}

class _CardDaysDialogState extends ConsumerState<_CardDaysDialog> {
  late final _closing = TextEditingController(text: '${widget.card.closingDay}');
  late final _payment = TextEditingController(text: '${widget.card.paymentDay}');
  // 💡 current＝いま保存されている画像（null＝既定のマーク）、pending＝この画面で選んだもの
  late final String? _current = widget.card.icon;
  late String? _pending = widget.card.icon;
  late CardType _type = widget.card.type;
  String? _iconError;
  String? _error;
  var _busy = false;
  late final EditCheck _check;

  @override
  void initState() {
    super.initState();
    final name = widget.card.name;
    _check = EditCheck.value(ref, (d) => [d.cardTypes[name], d.cardClosingDays[name], d.cardPaymentDays[name], d.cardIcons[name]]);
  }

  @override
  void dispose() {
    _closing.dispose();
    _payment.dispose();
    super.dispose();
  }

  Future<void> _pick() async {
    setState(() {
      _busy = true;
      _iconError = null;
    });
    final r = await _pickCardIcon();
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (r.error != null) _iconError = r.error;
      if (r.png != null) _pending = r.png;
    });
  }

  Future<void> _save() async {
    if (!await _check.confirm(context) || !mounted) return;
    final err = ref.read(cardDaysActionsProvider).saveDays(widget.card.name, _closing.text, _payment.text, type: _type);
    if (err != null) {
      setState(() => _error = err);
      return;
    }
    Navigator.pop(context, (icon: _pending));
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.card.name),
      content: SingleChildScrollView(
        child: FormColumn(
          children: [
            _CardIconEditor(
              cardName: widget.card.name,
              pending: _pending,
              changed: _pending != _current,
              busy: _busy,
              error: _iconError,
              onPick: _pick,
              onUndo: () => setState(() {
                _pending = _current;
                _iconError = null;
              }),
              onDefault: () => setState(() {
                _pending = null;
                _iconError = null;
              }),
            ),
            _CardTypeField(value: _type, onChanged: (t) => setState(() => _type = t)),
            if (_type.hasBill) ...[
              TextField(
                controller: _closing,
                keyboardType: TextInputType.number,
                autofocus: true,
                decoration: const InputDecoration(
                  labelText: '締め日（1〜31、31＝月末締め）',
                  suffixText: '日',
                  helperText: 'ここまでの利用が次の引き落としに入ります',
                ),
              ),
              TextField(
                controller: _payment,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: '引き落とし日（1〜31）',
                  suffixText: '日',
                  helperText: '土日祝なら翌営業日にずれます',
                ),
              ),
            ],
            if (_error != null) FormErrorLine(_error!),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('キャンセル')),
        FilledButton(onPressed: _busy ? null : _save, child: const Text('保存')),
      ],
    );
  }
}

// 💡 支払い方（クレジット・デビットなど）。名前とは別に決める（名前を変えても引かれ方は変わらない）
class _CardTypeField extends StatelessWidget {
  const _CardTypeField({required this.value, required this.onChanged});

  final CardType value;
  final ValueChanged<CardType> onChanged;

  @override
  Widget build(BuildContext context) => DropdownButtonFormField<CardType>(
        key: ValueKey(value),
        initialValue: value,
        isExpanded: true,
        decoration: InputDecoration(labelText: '支払い方', helperText: value.note, helperMaxLines: 2),
        items: [for (final t in CardType.values) DropdownMenuItem(value: t, child: Text(t.label))],
        onChanged: (t) => t == null ? null : onChanged(t),
      );
}

// 画像を選んで、アイコン用に縮小する（端末の中だけで行う。元の画像は保存しない）
Future<({String? png, String? error})> _pickCardIcon() async {
  try {
    final r = await FilePicker.platform.pickFiles(type: FileType.image, withData: true);
    if (r == null || r.files.isEmpty) return (png: null, error: null); // 選ばなかった
    final bytes = r.files.single.bytes;
    if (bytes == null) return (png: null, error: '画像を読み込めませんでした');
    return (png: await makeCardIconPng(bytes), error: null);
  } on CardIconImageError catch (e) {
    return (png: null, error: e.message);
  } catch (_) {
    return (png: null, error: '画像を選べませんでした');
  }
}

// 💡 カード名を変える。既にあるカード名を入れると、その1枚にまとまる。
//   明細・分割・定期・ローン・予算・重複防止の記録もまとめて付け替わる。
Future<void> _renameCard(BuildContext context, String card) async {
  final ctrl = TextEditingController(text: card);
  final ok = await showDialog<bool>(
    context: context,
    builder: (_) => AlertDialog(
      title: const Text('カード名を変える'),
      content: FormColumn(
        children: [
          TextField(controller: ctrl, autofocus: true, decoration: const InputDecoration(labelText: 'カード名')),
          const Text(
              '既にあるカード名を入れると、その1枚にまとまります。'
              '明細・分割払い・定期支払い・ローン・予算もすべて付け替わります。',
              style: AppText.caption),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('キャンセル')),
        FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('保存')),
      ],
    ),
  );
  // ⚠️ ctrl は捨てない（閉じる動きの間も入力欄が使っている）
  final to = ctrl.text;
  if (ok != true || !context.mounted) return;
  final actions = ProviderScope.containerOf(context, listen: false).read(cardDaysActionsProvider);
  switch (actions.renameKindOf(card, to)) {
    case CardRenameKind.nothing:
      return;
    case CardRenameKind.rename:
      break;
    case CardRenameKind.merge:
      // まとめる（＝既存のカードへ寄せる）ときは、取り消しにくいので一度確認する
      final target = to.trim();
      final merge = await _confirm(context, '$card を $target にまとめる',
          '$card の明細・分割払い・定期支払い・ローン・予算が $target に移り、$card は一覧から消えます。');
      if (merge != true || !context.mounted) return;
  }
  if (actions.rename(card, to) case final reason?) showNotice(context, reason);
}

// 取り返しがつかない操作の確認
Future<bool?> _confirm(BuildContext context, String title, String body) {
  return showDialog<bool>(
    context: context,
    builder: (_) => AlertDialog(
      title: Text(title),
      content: Text(body),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('キャンセル')),
        FilledButton(
          style: dangerButton(),
          onPressed: () => Navigator.pop(context, true),
          child: const Text('実行する'),
        ),
      ],
    ),
  );
}

// 💡 カード編集画面の「アイコン」欄。いまのアイコン（または選んだ画像）のプレビューと、
//   画像を選ぶ・取り消し（保存されているものに戻す）・既定に戻す の操作。保存は「保存」を押したとき。
class _CardIconEditor extends StatelessWidget {
  const _CardIconEditor({
    required this.cardName,
    required this.pending,
    required this.changed,
    required this.busy,
    required this.error,
    required this.onPick,
    required this.onUndo,
    required this.onDefault,
  });

  final String cardName;
  final String? pending; // null＝既定のマーク
  final bool changed;
  final bool busy;
  final String? error;
  final VoidCallback onPick;
  final VoidCallback onUndo;
  final VoidCallback onDefault;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('アイコン', style: AppText.caption),
        const SizedBox(height: 6),
        Row(
          children: [
            CardIcon(cardName,
                key: const Key('card-icon-preview'), size: 56, imageBase64: pending, useDefault: pending == null),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(cardName, style: const TextStyle(fontWeight: FontWeight.w600)),
                  Text(
                    busy
                        ? '画像を縮小しています…'
                        : pending == null
                            ? '既定のマーク'
                            : changed
                                ? '選んだ画像（保存すると変わります）'
                                : '自分の画像',
                    style: AppText.caption,
                  ),
                ],
              ),
            ),
          ],
        ),
        Wrap(
          spacing: 4,
          children: [
            TextButton.icon(
              onPressed: busy ? null : onPick,
              icon: const Icon(Icons.image_outlined, size: 18),
              label: const Text('画像を選ぶ'),
            ),
            if (changed) TextButton(onPressed: busy ? null : onUndo, child: const Text('取り消し')),
            if (pending != null) TextButton(onPressed: busy ? null : onDefault, child: const Text('既定に戻す')),
          ],
        ),
        if (error != null) FormErrorLine(error!),
      ],
    );
  }
}
