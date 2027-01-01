// 💡 入力の共通部品。ダイアログ・編集画面の形をそろえる。
//   FormColumn … 入力欄の縦並び（間隔をそろえる。以前は欄どうしがくっつき、見出しが上の欄の枠に重なっていた）
//   PickField … 押して選ぶ欄（日付・時刻・年月・一覧）。文字の入力欄と同じ形にして、押せることが分かるようにする
//   MonthStepper … ‹ 2026年11月 › の切り替え
//   DetailRow … 「見出し　値」の 1 行（詳細のシート）
//   ColorChoice … 勤務先・予定の色を選ぶ（色の丸を並べ、選んだものに印と名前を出す）
//   FormCard … 入力の画面の、欄のまとまり
//   confirmAction … 実行の前の確認（やめる／実行。危ない操作は赤いボタン）
//   WideButton … 画面の下の「保存する」など、幅いっぱいの主ボタン
//   dangerButton … 消す・置き換えるなど、取り返しのつきにくい操作のボタンの色
//   yenInput … 金額の入力欄の飾り（単位は右に「円」）
import 'package:flutter/material.dart';

import 'theme.dart' show BackdropColors;
import 'tokens.dart';
import '../workplace_styles.dart';

InputDecoration yenInput(String label, {String? error, String? helper, String? hint}) => InputDecoration(
      labelText: label,
      suffixText: '円',
      errorText: error,
      errorMaxLines: 3,
      helperText: helper,
      helperMaxLines: 3,
      hintText: hint,
    );

/// 背景の上（アプリバー・カードの外）に置く文字のボタン。背景が「ナイト」のとき、明るい文字にする
ButtonStyle backdropButton(BuildContext context) =>
    TextButton.styleFrom(foregroundColor: BackdropColors.of(context).title);

/// 取り返しのつきにくい操作（取り消す・消す・置き換える）
ButtonStyle dangerButton() => FilledButton.styleFrom(backgroundColor: AppColors.warning, foregroundColor: Colors.white);

class WideButton extends StatelessWidget {
  const WideButton(this.label, {super.key, required this.onPressed, this.icon});

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;

  @override
  Widget build(BuildContext context) => SizedBox(
        width: double.infinity,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 52),
          child: icon == null
              ? FilledButton(onPressed: onPressed, child: Text(label))
              : FilledButton.icon(onPressed: onPressed, icon: Icon(icon), label: Text(label)),
        ),
      );
}

class FormColumn extends StatelessWidget {
  const FormColumn({super.key, required this.children, this.spacing = AppSpace.m});

  final List<Widget> children;
  final double spacing;

  @override
  Widget build(BuildContext context) => Padding(
        // 💡 いちばん上の欄の見出しは枠の上にはみ出すので、その分を空ける（スクロールの端で切れないように）
        padding: const EdgeInsets.only(top: 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: spacing,
          children: children,
        ),
      );
}

/// 入力欄のまとまりの見出し（「支払い方法」「頭金」など）
class FieldLabel extends StatelessWidget {
  const FieldLabel(this.text, {super.key, this.caption});

  final String text;
  final String? caption;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(text, style: AppText.bodyBold),
          if (caption != null) Text(caption!, style: AppText.caption),
        ],
      );
}

class PickField extends StatelessWidget {
  const PickField({
    super.key,
    required this.label,
    required this.value,
    required this.onTap,
    this.icon = Icons.calendar_today_outlined,
    this.helper,
    this.onClear,
  });

  final String label;
  final String value;
  final VoidCallback? onTap;
  final IconData icon;
  final String? helper;

  /// 選んだものを外す（外せるときだけ）
  final VoidCallback? onClear;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(AppRadius.m),
          child: InputDecorator(
            decoration: InputDecoration(
              labelText: label,
              helperText: helper,
              helperMaxLines: 3,
              suffixIcon: onClear == null
                  ? Icon(icon, size: 20)
                  : IconButton(tooltip: '$labelを外す', icon: const Icon(Icons.close, size: 20), onPressed: onClear),
            ),
            child: Text(value, style: Theme.of(context).textTheme.bodyLarge),
          ),
        ),
      );
}

class MonthStepper extends StatelessWidget {
  const MonthStepper({
    super.key,
    required this.label,
    required this.onPrevious,
    required this.onNext,
    this.caption,
    this.onTap,
    this.onBackdrop = true,
    this.previousTooltip = '前の月',
    this.nextTooltip = '次の月',
  });

  final String label;
  final String? caption;
  final VoidCallback? onPrevious;
  final VoidCallback? onNext;
  final VoidCallback? onTap;

  /// カードの外（背景の上）に置くか
  final bool onBackdrop;
  final String previousTooltip;
  final String nextTooltip;

  @override
  Widget build(BuildContext context) {
    final colors = onBackdrop ? BackdropColors.of(context) : BackdropColors.light;
    final text = Column(
      children: [
        Text(label, style: AppText.title.copyWith(color: colors.text), textAlign: TextAlign.center),
        if (caption != null)
          Text(caption!, style: AppText.caption.copyWith(color: colors.subtle), textAlign: TextAlign.center),
      ],
    );
    return Row(
      children: [
        IconButton(tooltip: previousTooltip, color: colors.title, icon: const Icon(Icons.chevron_left), onPressed: onPrevious),
        Expanded(
          child: onTap == null
              ? text
              : InkWell(
                  onTap: onTap,
                  borderRadius: BorderRadius.circular(AppRadius.m),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: AppSpace.minTap),
                    child: Center(child: text),
                  ),
                ),
        ),
        IconButton(tooltip: nextTooltip, color: colors.title, icon: const Icon(Icons.chevron_right), onPressed: onNext),
      ],
    );
  }
}

class DetailRow extends StatelessWidget {
  const DetailRow(this.label, this.value, {super.key, this.color, this.alignEnd = false});

  final String label;
  final String value;
  final Color? color;

  /// 値を右にそろえる（数を縦に並べて比べるとき）
  final bool alignEnd;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 84),
              child: Text(label, style: AppText.body.copyWith(color: AppColors.subtle)),
            ),
            const SizedBox(width: AppSpace.s),
            Expanded(
              child: Text(
                value,
                textAlign: alignEnd ? TextAlign.end : null,
                style: color == null && !alignEnd ? AppText.body : AppText.bodyBold.copyWith(color: color),
              ),
            ),
          ],
        ),
      );
}

/// 実行の前に確認する。続けるなら true。[danger] は元に戻せない・消える操作（赤いボタン）
Future<bool> confirmAction(
  BuildContext context, {
  required String title,
  String? message,
  Widget? content,
  required String action,
  String cancel = 'キャンセル',
  bool danger = false,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: SingleChildScrollView(child: content ?? Text(message!, style: AppText.body)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(cancel)),
          FilledButton(
            style: danger ? dangerButton() : null,
            onPressed: () => Navigator.pop(context, true),
            child: Text(action),
          ),
        ],
      ),
    ) ??
    false;

/// 色を選ぶ。💡 以前は一覧を別に開いていた。8 色しか無いので、その場に並べる
class ColorChoice extends StatelessWidget {
  const ColorChoice({super.key, required this.value, required this.onChanged, this.label = '色'});

  final int value;
  final ValueChanged<int> onChanged;
  final String label;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          FieldLabel('$label：${workplaceColorName(value)}'),
          const SizedBox(height: AppSpace.xs),
          Wrap(
            children: [
              for (final o in workplaceColorOptions)
                Semantics(
                  button: true,
                  selected: o.color.toARGB32() == value,
                  label: o.name,
                  child: Tooltip(
                    message: o.name,
                    excludeFromSemantics: true,
                    child: InkResponse(
                      radius: 24,
                      onTap: () => onChanged(o.color.toARGB32()),
                      child: SizedBox(
                        width: AppSpace.minTap,
                        height: AppSpace.minTap,
                        child: Center(
                          child: Container(
                            width: 32,
                            height: 32,
                            decoration: BoxDecoration(
                              color: o.color,
                              shape: BoxShape.circle,
                              border: o.color.toARGB32() == value ? Border.all(color: AppColors.text, width: 2) : null,
                            ),
                            child: o.color.toARGB32() == value
                                ? const Icon(Icons.check, size: 20, color: AppColors.text)
                                : null,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      );
}

/// 入力の画面の、欄のまとまり（白いカードに、欄を縦に並べる）。読み上げのノードの分け方は SectionCard と同じ
class FormCard extends StatelessWidget {
  const FormCard({super.key, this.title, this.caption, required this.children});

  final String? title;
  final String? caption;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Card(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(AppSpace.l, AppSpace.m, AppSpace.l, AppSpace.l),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (title != null) Semantics(container: true, header: true, child: Text(title!, style: AppText.title)),
              if (caption != null) Semantics(container: true, child: Text(caption!, style: AppText.caption)),
              if (title != null || caption != null) const SizedBox(height: AppSpace.xs),
              Semantics(container: true, child: FormColumn(children: children)),
            ],
          ),
        ),
      );
}
