// 💡 用途がはっきりした共通部品だけを置く（何でも入れない）。
//   MoneyText … 金額（符号・桁区切り・色・読み上げ）
//   CertaintyBadge … 確定／見込み（文字で示す。色だけにしない）
//   StatusBanner … 状態（情報・注意・失敗）と、次に押すボタン
//   SectionCard … 見出しつきのカード
//   AmountRow … 「名前 … 金額」の 1 行（金額は必ず右端。文字を大きくしたら縮めて収める）
//   Tag … 小さな札（確定・見込み・要確認・記録のみ など）
//   ItemRow／ItemCard … 一覧の 1 件（印・名前・補足・右端の金額・操作）。押すと開く。ItemCard はカードつき
//   SheetBody … 下から出るシートの中身（見出し・補足・余白）
//   PageList … 開いた画面の一覧（PC では幅を抑えて真ん中に）
//   CardGroup … 設定などの行をまとめたカード（見出し・区切り線つき）
//   EmptyState／LoadingState … 何も無いとき（次にすること）・読み込み中
//   IconBadge … 丸い下地の印　ColorDot … 勤務先・予定の色の丸（名前の横に添える）
//   FormErrorLine … ダイアログの入力の誤り（印と文字）
//   ⚠️ どれも計算しない。金額や状態は画面（ViewModel の状態）から受け取ったものをそのまま出す。
import 'package:flutter/material.dart';

import '../domain/forecast/forecast.dart' show Certainty, CertaintyLabel;
import '../money_format.dart';
import 'theme.dart' show BackdropColors, OnSurface;
import 'tokens.dart';

/// 金額。signed: true なら +/− を付け、入金は緑・出金は赤にする（記号も付くので色だけに頼らない）。
class MoneyText extends StatelessWidget {
  const MoneyText(
    this.amount, {
    super.key,
    this.signed = false,
    this.style = AppText.amount,
    this.color,
    this.textAlign,
  });

  final int amount;
  final bool signed;
  final TextStyle style;
  final Color? color;
  final TextAlign? textAlign;

  @override
  Widget build(BuildContext context) {
    final text = yen(amount, signed: signed);
    final c = color ??
        (signed
            ? (amount > 0 ? AppColors.income : (amount < 0 ? AppColors.expense : null))
            : (amount < 0 ? AppColors.warning : null));
    // 💡 読み上げでは「マイナス」「プラス」を言葉で伝える
    final spoken = yenSpoken(amount, signed: signed);
    return Semantics(
      label: spoken,
      excludeSemantics: true,
      child: Text(
        text,
        // 💡 数字の幅をそろえる（縦に並べたとき、桁の位置がずれないように）
        style: style.copyWith(color: c, fontFeatures: const [FontFeature.tabularFigures()]),
        textAlign: textAlign,
        softWrap: false,
      ),
    );
  }
}

/// 小さな札。意味は必ず文字で書く（色は添えるだけ）
class Tag extends StatelessWidget {
  const Tag(this.label, {super.key, this.color = AppColors.estimated, this.background});

  final String label;
  final Color color;
  final Color? background;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
        decoration: BoxDecoration(
          border: Border.all(color: color.withValues(alpha: 0.6)),
          borderRadius: BorderRadius.circular(AppRadius.s),
          color: background,
        ),
        child: Text(label, style: TextStyle(fontSize: 12, height: 1.35, color: color, fontWeight: FontWeight.w600)),
      );
}

/// 確定／見込み。画面では 2 段階（登録済みの予定は「見込み」に含める）。
class CertaintyBadge extends StatelessWidget {
  const CertaintyBadge(this.certainty, {super.key});
  final Certainty certainty;

  @override
  Widget build(BuildContext context) => certainty == Certainty.confirmed
      ? Tag(certainty.label, color: AppColors.confirmed, background: AppColors.confirmedBg)
      : Tag(certainty.label);
}

/// 要確認（請求の月を判定できない銀行確定が関わる行など）。文字で示す。
class ReviewBadge extends StatelessWidget {
  const ReviewBadge({super.key});

  @override
  Widget build(BuildContext context) => const Tag('要確認', color: AppColors.caution, background: AppColors.cautionBg);
}

/// 丸い下地の印（一覧の先頭・空の状態）
class IconBadge extends StatelessWidget {
  const IconBadge(this.icon, {super.key, this.color = AppColors.brandDeep, this.background, this.size = 36});

  final IconData icon;
  final Color color;
  final Color? background;
  final double size;

  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(color: background ?? AppColors.brandSoft, shape: BoxShape.circle),
        child: Icon(icon, size: size * 0.55, color: color),
      );
}

/// 勤務先・予定の色の丸。⚠️ 色だけで区別しない（必ず名前の横に置く）
class ColorDot extends StatelessWidget {
  const ColorDot(this.colorValue, {super.key, this.size = 14});

  /// 勤務先の色が無いとき（手入力・消した勤務先）の色
  static const int noWorkplace = 0xFF42A5F5;

  final int? colorValue;
  final double size;

  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(color: Color(colorValue ?? noWorkplace), shape: BoxShape.circle),
      );
}

/// 「名前 … 金額」の 1 行。金額は右端にそろえ、名前が長いときは名前の方を折り返す
class AmountRow extends StatelessWidget {
  const AmountRow({
    super.key,
    required this.label,
    required this.amount,
    this.signed = false,
    this.caption,
    this.tags = const [],
    this.leading,
    this.trailing,
    this.style = AppText.body,
    this.amountStyle = AppText.amount,
    this.color,
    this.padding = const EdgeInsets.symmetric(vertical: 6),
  });

  final String label;
  final int amount;
  final bool signed;
  final String? caption;

  /// 名前のあとに置く札（確定・見込みなど）
  final List<Widget> tags;
  final Widget? leading;
  final Widget? trailing;
  final TextStyle style;
  final TextStyle amountStyle;
  final Color? color;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) => Padding(
        padding: padding,
        child: Row(
          children: [
            ?leading,
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 6,
                    runSpacing: 2,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [Text(label, style: style), ...tags],
                  ),
                  if (caption != null) Text(caption!, style: AppText.caption),
                ],
              ),
            ),
            const SizedBox(width: AppSpace.s),
            FitAmount(child: MoneyText(amount, signed: signed, style: amountStyle, color: color)),
            ?trailing,
          ],
        ),
      );
}

/// 一覧の 1 件。左に印、真ん中に名前と補足、右に金額（[trailing]）と操作（[action]）。
///   💡 補足が長くても金額は動かず、文字を大きくしたときは金額を縮めて収める
class ItemRow extends StatelessWidget {
  const ItemRow({
    super.key,
    required this.title,
    this.leading,
    this.caption,
    this.tags = const [],
    this.trailing,
    this.trailingCaption,
    this.action,
    this.onTap,
    this.muted = false,
    this.padding = const EdgeInsets.symmetric(vertical: AppSpace.s),
  });

  final Widget? leading;
  final String title;
  final String? caption;
  final List<Widget> tags;
  final Widget? trailing;
  final String? trailingCaption;

  /// 右端のボタン（削除・︙ など）
  final Widget? action;
  final VoidCallback? onTap;

  /// 終わったもの（文字を薄くする。何が終わったのかは札や補足の言葉で示す）
  final bool muted;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final row = Padding(
      padding: padding,
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: onTap == null ? 0 : AppSpace.minTap - padding.vertical),
        child: Row(
          children: [
            if (leading != null) ...[leading!, const SizedBox(width: AppSpace.m)],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 6,
                    runSpacing: 2,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(title, style: AppText.bodyBold.copyWith(color: muted ? AppColors.subtle : null)),
                      ...tags,
                    ],
                  ),
                  if (caption != null)
                    Padding(padding: const EdgeInsets.only(top: 2), child: Text(caption!, style: AppText.caption)),
                ],
              ),
            ),
            if (trailing != null) ...[
              const SizedBox(width: AppSpace.s),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  FitAmount(maxFraction: 0.4, child: trailing!),
                  if (trailingCaption != null)
                    FitAmount(maxFraction: 0.4, child: Text(trailingCaption!, style: AppText.caption)),
                ],
              ),
            ],
            ?action,
          ],
        ),
      ),
    );
    if (onTap == null) return row;
    // 💡 押せる行は独立したノードにする（まわりの見出し・説明とまとまると、読み上げでボタンと分からない）
    return Semantics(
      container: true,
      child: InkWell(onTap: onTap, borderRadius: BorderRadius.circular(AppRadius.s), child: row),
    );
  }
}

class ItemCard extends StatelessWidget {
  const ItemCard({
    super.key,
    required this.title,
    this.leading,
    this.caption,
    this.tags = const [],
    this.trailing,
    this.trailingCaption,
    this.action,
    this.onTap,
    this.muted = false,
  });

  final Widget? leading;
  final String title;
  final String? caption;
  final List<Widget> tags;
  final Widget? trailing;
  final String? trailingCaption;
  final Widget? action;
  final VoidCallback? onTap;
  final bool muted;

  @override
  Widget build(BuildContext context) => Card(
        clipBehavior: Clip.antiAlias,
        child: ItemRow(
          title: title,
          leading: leading,
          caption: caption,
          tags: tags,
          trailing: trailing,
          trailingCaption: trailingCaption,
          action: action,
          onTap: onTap,
          muted: muted,
          padding: EdgeInsets.fromLTRB(AppSpace.l, AppSpace.m, action == null ? AppSpace.l : AppSpace.xs, AppSpace.m),
        ),
      );
}

/// 金額を右端に寄せ、文字を大きくしたとき・桁が多いときは縮めて収める（はみ出して隠れないように）
class FitAmount extends StatelessWidget {
  const FitAmount({super.key, required this.child, this.maxFraction = 0.5});

  final Widget child;

  /// 画面の幅のうち、金額が使ってよい割合
  final double maxFraction;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
        constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * maxFraction),
        child: FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerRight, child: child),
      );
}

enum BannerKind { info, caution, error }

/// 状態と、次にすること。アイコン＋文で示す（色だけにしない）。
class StatusBanner extends StatelessWidget {
  const StatusBanner({
    super.key,
    required this.kind,
    required this.message,
    this.detail,
    this.actionLabel,
    this.onAction,
  });

  final BannerKind kind;
  final String message;
  final String? detail;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final (bg, fg, icon) = switch (kind) {
      BannerKind.info => (AppColors.infoBg, AppColors.info, Icons.info_outline),
      BannerKind.caution => (AppColors.cautionBg, AppColors.caution, Icons.error_outline),
      BannerKind.error => (AppColors.warningBg, AppColors.warning, Icons.warning_amber),
    };
    final action = actionLabel == null || onAction == null
        ? null
        : TextButton(
            style: TextButton.styleFrom(
              foregroundColor: fg,
              minimumSize: const Size(AppSpace.minTap, AppSpace.minTap),
            ),
            onPressed: onAction,
            child: Text(actionLabel!),
          );
    final body = Row(
      children: [
        Icon(icon, color: fg, size: 20),
        const SizedBox(width: AppSpace.s),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(message, style: AppText.body.copyWith(color: fg, fontWeight: FontWeight.w600)),
              if (detail != null) Text(detail!, style: AppText.caption.copyWith(color: fg)),
            ],
          ),
        ),
      ],
    );
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.symmetric(vertical: AppSpace.xs),
      padding: const EdgeInsets.fromLTRB(AppSpace.m, AppSpace.s, AppSpace.s, AppSpace.s),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(AppRadius.m)),
      // 💡 狭い画面では、ボタンを横に置くと文が細く折り返して読みにくい。下に置く。
      //   ⚠️ LayoutBuilder は使わない（ダイアログの中では大きさを決められず例外になる）
      child: action == null
          ? body
          : MediaQuery.sizeOf(context).width < 480
              ? Column(crossAxisAlignment: CrossAxisAlignment.end, children: [body, action])
              : Row(children: [Expanded(child: body), action]),
    );
  }
}

/// 見出しつきのカード。
///   ⚠️ 見出し・補足・中身は、読み上げで別々のノードにする（`container: true`）。[Card] は中身を 1 つのノードに
///     まとめるので、押せる行が 1 つだけだと、その行まで見出しに入って Web ではボタンが無くなる（2 つ以上なら
///     まとめられずに分かれる）。見出しだけ分けても足りない（行がカードとまとまって見出しを子に持ち、ボタンにならない）
class SectionCard extends StatelessWidget {
  const SectionCard({
    super.key,
    required this.title,
    required this.child,
    this.icon,
    this.trailing,
    this.subtitle,
  });

  final String title;
  final String? subtitle;
  final IconData? icon;
  final Widget? trailing;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(AppSpace.l, AppSpace.m, AppSpace.l, AppSpace.m),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                if (icon != null) ...[
                  Icon(icon, size: 20, color: AppColors.brandDeep),
                  const SizedBox(width: AppSpace.s),
                ],
                Expanded(
                  child: Semantics(container: true, header: true, child: Text(title, style: AppText.title)),
                ),
                ?trailing,
              ],
            ),
            if (subtitle != null)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Semantics(container: true, child: Text(subtitle!, style: AppText.caption)),
              ),
            const SizedBox(height: AppSpace.s),
            Semantics(container: true, child: child),
          ],
        ),
      ),
    );
  }
}

/// 下から出るシートの中身。見出し・補足・余白をそろえる
class SheetBody extends StatelessWidget {
  const SheetBody({super.key, required this.title, this.caption, required this.children, this.trailing});

  final String title;
  final String? caption;
  final Widget? trailing;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => OnSurface(
        child: Padding(
        // 💡 キーボードが出ている間は、その分だけ下を空ける（入力欄・保存ボタンが隠れないように）
        padding: EdgeInsets.fromLTRB(20, 0, 20, AppSpace.xxl + MediaQuery.viewInsetsOf(context).bottom),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Expanded(child: Semantics(header: true, child: Text(title, style: AppText.sheetTitle))),
              ?trailing,
            ]),
            if (caption != null)
              Padding(padding: const EdgeInsets.only(top: AppSpace.xs), child: Text(caption!, style: AppText.caption)),
            const SizedBox(height: AppSpace.m),
            ...children,
          ],
        ),
      ));
}

/// 開いた画面の一覧。PC・タブレットでは幅を抑えて真ん中に置く
class PageList extends StatelessWidget {
  const PageList(
      {super.key, required this.children, this.maxWidth = AppWidth.form, this.controller, this.bottom = AppSpace.xxl});

  final List<Widget> children;
  final double maxWidth;
  final ScrollController? controller;

  /// 下の空き（＋ ボタンのある画面では、最後の行が隠れないように広げる）
  final double bottom;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, c) {
          final side = c.maxWidth > maxWidth ? (c.maxWidth - maxWidth) / 2 : 0.0;
          return ListView(
            controller: controller,
            // 💡 余白の上でも、マウスのホイールで動くように、一覧そのものは画面いっぱいにする
            padding: EdgeInsets.fromLTRB(side, AppSpace.xs, side, bottom),
            children: children,
          );
        },
      );
}

/// 画面の上に直接置く小見出し（カードの外）
class GroupHeader extends StatelessWidget {
  const GroupHeader(this.title, {super.key, this.caption, this.trailing});

  final String title;
  final String? caption;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final colors = BackdropColors.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(AppSpace.xl, AppSpace.l, AppSpace.l, AppSpace.xs),
      child: Row(
        children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Semantics(header: true, child: Text(title, style: AppText.bodyBold.copyWith(color: colors.title))),
              if (caption != null) Text(caption!, style: AppText.caption.copyWith(color: colors.subtle)),
            ]),
          ),
          ?trailing,
        ],
      ),
    );
  }
}

/// カードの外に直接置く説明文
class PageNote extends StatelessWidget {
  const PageNote(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: AppSpace.xl, vertical: AppSpace.xs),
        child: Text(text, style: AppText.caption.copyWith(color: BackdropColors.of(context).subtle)),
      );
}

/// 行（ListTile など）をまとめたカード。行の間に区切り線を入れる
class CardGroup extends StatelessWidget {
  const CardGroup({super.key, required this.children, this.title, this.caption, this.indent = 56});

  final String? title;
  final String? caption;
  final List<Widget> children;

  /// 区切り線の左の空き（先頭の印の幅）
  final double indent;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (title != null) GroupHeader(title!, caption: caption),
          Card(
            clipBehavior: Clip.antiAlias, // 押したときの色が角からはみ出さないように
            child: Column(
              children: [
                for (final (i, child) in children.indexed) ...[
                  if (i > 0) Divider(indent: indent, endIndent: AppSpace.l),
                  child,
                ],
              ],
            ),
          ),
        ],
      );
}

/// 何も無いとき。次にすることを添える（空白のまま放っておかない）
class EmptyState extends StatelessWidget {
  const EmptyState({super.key, required this.icon, required this.message, this.detail, this.actionLabel, this.onAction});

  final IconData icon;
  final String message;
  final String? detail;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final colors = BackdropColors.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(AppSpace.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconBadge(icon, size: 64),
            const SizedBox(height: AppSpace.m),
            Text(message, style: AppText.bodyBold.copyWith(color: colors.text), textAlign: TextAlign.center),
            if (detail != null)
              Padding(
                padding: const EdgeInsets.only(top: AppSpace.xs),
                child: Text(detail!, style: AppText.caption.copyWith(color: colors.subtle), textAlign: TextAlign.center),
              ),
            if (actionLabel != null && onAction != null) ...[
              const SizedBox(height: AppSpace.l),
              FilledButton(onPressed: onAction, child: Text(actionLabel!)),
            ],
          ],
        ),
      ),
    );
  }
}

/// 読み込み中（何をしているかを言葉でも出す）
class LoadingState extends StatelessWidget {
  const LoadingState([this.message = '読み込んでいます', Key? key]) : super(key: key);

  final String message;

  @override
  Widget build(BuildContext context) => Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const CircularProgressIndicator(),
          const SizedBox(height: AppSpace.m),
          Text(message, style: AppText.caption.copyWith(color: BackdropColors.of(context).subtle)),
        ]),
      );
}

/// ダイアログの入力の誤りを 1 行で出す（色だけに頼らず、印と文字で伝える）
class FormErrorLine extends StatelessWidget {
  const FormErrorLine(this.message, {super.key});

  final String message;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Icons.error_outline, size: 16, color: Theme.of(context).colorScheme.error),
            const SizedBox(width: 4),
            Expanded(
              child: Text(message, style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.error)),
            ),
          ],
        ),
      );
}
