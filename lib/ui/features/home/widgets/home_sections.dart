// 💡 ホームの各まとまり（Phase 5-6a で ViewModel へ。以前は lib/widgets/home_sections.dart）。
//   読む順に「いまの残高 → 月末の見込み → 次の引き落とし → 確認待ち → 操作」。
//   ⚠️ どれも計算しない。金額・日付・確定／見込みは ViewModel（home_view_model.dart）から受け取ったものをそのまま出す。
//     月末の見込みとその根拠・収支の内訳は同じ予想の行から作られている。
//   保存・ドライブ同期の状態の知らせは lib/widgets/status_banners.dart（Phase 5-7 で移す）。
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../card_styles.dart';
import '../../../../money_format.dart';
import '../../../../widgets/animated_amount.dart';
import '../../../../widgets/app_sheet.dart';
import '../../../components.dart';
import '../../../tokens.dart';
import '../../balance/widgets/balance_dialogs.dart';
import '../../balance_history/widgets/balance_history_screen.dart';
import '../../planned/widgets/planned_expense_sheet.dart';
import '../../planned/widgets/planned_income_sheet.dart';
import '../../../core/routes.dart';
import '../view_models/home_view_model.dart';
import 'forecast_change_sheet.dart';

String _md(DateTime d) => '${d.month}/${d.day}';

/// いまの残高（口座・財布）と、いつ書いた残高か。
class BalanceCard extends ConsumerWidget {
  const BalanceCard({super.key, required this.onEditBalance, required this.onEditWallet});

  final VoidCallback onEditBalance;
  final VoidCallback onEditWallet;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(balanceCardProvider);
    final days = s.daysSinceUpdate;
    final at = s.updatedAt;
    final updated = at == null ? 'まだ入力していません' : '${_md(at)} に入力（${days == 0 ? '今日' : '$days日前'}）';
    return SectionCard(
      title: 'いまの残高',
      icon: Icons.account_balance_wallet_outlined,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _row(
            label: '口座',
            caption: updated,
            amount: AnimatedAmount(value: s.effectiveBalance, style: AppText.amountLarge),
            editLabel: '口座の残高を書き直す',
            onEdit: onEditBalance,
          ),
          if (s.debitsAfter != 0)
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpace.s),
              child: Text(
                s.debitsAfter > 0
                    ? '入力した ${yen(s.enteredBalance)} から、その後のデビット ${yen(-s.debitsAfter)} を引いています'
                    : '残高から引いたあとで消えた・減ったデビット ${yen(-s.debitsAfter)} を戻しています',
                style: AppText.caption,
              ),
            ),
          if (s.showWallet)
            _row(
              label: '財布',
              caption: '見込みには含めません',
              amount: MoneyText(s.walletCash, style: AppText.amount),
              editLabel: '財布の現金を書き直す',
              onEdit: onEditWallet,
            ),
          // 💡 古い残高のままだと予想もずれる。2週間を目安に知らせる
          if (s.stale)
            StatusBanner(
              kind: BannerKind.caution,
              message: '残高を$days日間書き直していません',
              detail: '通帳やアプリの残高に合わせると、見込みが正確になります',
              actionLabel: '書き直す',
              onAction: onEditBalance,
            ),
          if (at == null)
            StatusBanner(
              kind: BannerKind.info,
              message: '口座の残高を入れると、月末の見込みが出ます',
              actionLabel: '入力する',
              onAction: onEditBalance,
            ),
        ],
      ),
    );
  }

  Widget _row({
    required String label,
    required String caption,
    required Widget amount,
    required String editLabel,
    required VoidCallback onEdit,
  }) =>
      Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: AppText.bodyBold),
                Text(caption, style: AppText.caption),
              ],
            ),
          ),
          const SizedBox(width: AppSpace.s),
          // 💡 口座と財布の金額・えんぴつを縦にそろえる
          FitAmount(maxFraction: 0.45, child: amount),
          IconButton(tooltip: editLabel, icon: const Icon(Icons.edit_outlined, size: 20), onPressed: onEdit),
        ],
      );
}

/// 月末の見込み（今月・来月・翌々月）と、いちばん少なくなる日。
class ForecastCard extends ConsumerWidget {
  const ForecastCard({super.key, required this.onShowLowPoint});

  final VoidCallback onShowLowPoint;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(forecastCardProvider);
    final months = s.months;
    final low = s.low;
    final thisMonth = months.first;
    return SectionCard(
      title: '月末の見込み',
      icon: Icons.trending_up,
      subtitle: '残高を書いた日より後の入金・引き落としから計算',
      child: Column(
        children: [
          Semantics(
            button: true,
            label: '${thisMonth.month.month}月末の見込み。根拠を見る',
            child: InkWell(
              borderRadius: BorderRadius.circular(AppRadius.m),
              onTap: () => showForecastDetail(context, 0),
              child: SizedBox(
                width: double.infinity,
                child: Column(
                  children: [
                    Text('${thisMonth.month.month}月末', style: AppText.bodyBold),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: AnimatedAmount(
                        value: thisMonth.end,
                        alignment: CrossAxisAlignment.center,
                        style: AppText.amountHero.copyWith(color: thisMonth.end < 0 ? AppColors.warning : AppColors.brand),
                      ),
                    ),
                    Text('根拠を見る ›', style: AppText.caption.copyWith(color: AppColors.brandDeep)),
                    const SizedBox(height: AppSpace.xs),
                  ],
                ),
              ),
            ),
          ),
          if (thisMonth.end < 0)
            const StatusBanner(
              kind: BannerKind.error,
              message: '今月末に残高がマイナスになる見込みです',
              detail: '入金を早めるか、支払いを分ける必要があります',
            ),
          const SizedBox(height: AppSpace.s),
          Row(
            children: [
              for (var i = 1; i < months.length; i++) ...[
                if (i > 1) const SizedBox(width: AppSpace.s),
                Expanded(child: _smallTile(context, months[i], i)),
              ],
            ],
          ),
          const ForecastChangeLine(),
          if (low != null) ...[
            const Divider(height: AppSpace.l),
            Semantics(
              button: true,
              child: InkWell(
                borderRadius: BorderRadius.circular(AppRadius.m),
                onTap: onShowLowPoint,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: AppSpace.minTap),
                  child: Row(
                    children: [
                      Icon(low.balance < 0 ? Icons.warning_amber : Icons.south_east,
                          color: low.balance < 0 ? AppColors.warning : AppColors.subtle, size: 20),
                      const SizedBox(width: AppSpace.s),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              low.balance < 0 ? 'いちばん少なくなる日（引き落としに足りません）' : 'いちばん少なくなる日',
                              style: AppText.body.copyWith(color: low.balance < 0 ? AppColors.warning : null),
                            ),
                            Text('${low.date.month}月${low.date.day}日 ・ 内訳を見る ›', style: AppText.caption),
                          ],
                        ),
                      ),
                      const SizedBox(width: AppSpace.s),
                      FitAmount(maxFraction: 0.35, child: MoneyText(low.balance, style: AppText.amount)),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _smallTile(BuildContext context, MonthEnd f, int offset) => Semantics(
        button: true,
        label: '${f.month.month}月末の見込み。根拠を見る',
        child: Material(
          color: AppColors.surfaceMuted,
          shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppRadius.m), side: const BorderSide(color: AppColors.line)),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => showForecastDetail(context, offset),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: AppSpace.s, horizontal: AppSpace.s),
              child: Column(
                children: [
                  Text('${f.month.month}月末', style: AppText.caption),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: MoneyText(f.end,
                        style: AppText.amount, color: f.end < 0 ? AppColors.warning : AppColors.brandDeep),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
}

/// 月末の見込みの根拠。起点 → 入金 → 引き落とし → 一度きり → 月末。行の合計が月末の金額に一致する。
Future<void> showForecastDetail(BuildContext context, int offset) =>
    showAppSheet(context, (_) => _ForecastDetail(offset: offset));

class _ForecastDetail extends ConsumerWidget {
  const _ForecastDetail({required this.offset});

  final int offset;

  Widget _lineRow(ForecastRow l) => AmountRow(
        leading: SizedBox(width: 48, child: Text(_md(l.date), style: AppText.caption)),
        label: l.label,
        tags: [CertaintyBadge(l.certainty), if (l.needsReview) const ReviewBadge()],
        amount: l.amount,
        signed: true,
        amountStyle: AppText.bodyBold,
      );

  Widget _head(String text, Color color) => Padding(
        padding: const EdgeInsets.only(bottom: AppSpace.xs),
        child: Text(text, style: AppText.title.copyWith(color: color)),
      );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final f = ref.watch(forecastDetailProvider(offset));
    return SheetBody(
      title: '${f.month.month}月末の見込みの根拠',
      caption: '残高を書いた日より後の動きだけを足し引きしています。'
          '「確定」は銀行の引落確定・入力した実給料、「見込み」はシフト・利用通知・登録した予定からの計算です。',
      children: [
        if (f.previousMonth == null) ...[
          AmountRow(label: '口座の残高', amount: f.enteredBalance),
          if (f.debitsAfter != 0) AmountRow(label: 'その後のデビット', amount: -f.debitsAfter, signed: true),
        ] else
          AmountRow(label: '${f.previousMonth!.month}月末の見込み', amount: f.start),
        const Divider(height: AppSpace.xl),
        _head('入金', AppColors.income),
        if (f.incomes.isEmpty) const Text('なし', style: AppText.caption),
        ...f.incomes.map(_lineRow),
        const SizedBox(height: AppSpace.l),
        _head('引き落とし・支払い', AppColors.expense),
        if (f.outgoes.isEmpty) const Text('なし', style: AppText.caption),
        ...f.outgoes.map(_lineRow),
        // 💡 分割払いは各カードの請求に含まれて落ちる。参考表示で、合計には足さない
        if (f.installmentPart > 0)
          Padding(
            padding: const EdgeInsets.only(top: AppSpace.xs),
            child: Text('※ カードの金額のうち分割払い ${yen(f.installmentPart)}（合計には足していません）', style: AppText.caption),
          ),
        const Divider(height: AppSpace.xl),
        AmountRow(
          label: '= ${f.month.month}月末の見込み',
          amount: f.end,
          style: AppText.title,
          amountStyle: AppText.amountLarge,
        ),
      ],
    );
  }
}

/// 次の引き落とし（30日以内）。日付・名前・金額・確定／見込み。
class UpcomingDrawsCard extends ConsumerWidget {
  const UpcomingDrawsCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final rows = ref.watch(upcomingDrawsProvider).rows;
    return SectionCard(
      title: '次の引き落とし',
      icon: Icons.event_note,
      subtitle: '今日から30日以内',
      child: rows.isEmpty
          ? const Text('30日以内の引き落とし・支払いの予定はありません', style: AppText.caption)
          : Column(
              children: [
                for (final r in rows.take(8))
                  AmountRow(
                    leading: Row(children: [
                      SizedBox(width: 44, child: Text(_md(r.line.date), style: AppText.bodyBold)),
                      _Dot(cardColorOf(r.line.label)),
                    ]),
                    label: r.line.label,
                    tags: [
                      CertaintyBadge(r.line.certainty),
                      if (r.line.needsReview) const ReviewBadge(),
                      if (r.short) const Tag('残高が足りない日', color: AppColors.warning, background: AppColors.warningBg),
                    ],
                    amount: r.line.amount,
                    signed: true,
                    amountStyle: AppText.bodyBold,
                  ),
                if (rows.length > 8)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text('ほか${rows.length - 8}件（月末の見込みの根拠で見られます）', style: AppText.caption),
                  ),
              ],
            ),
    );
  }
}

/// 収支の内訳（今月）。月末の見込みと同じ行から、入金・出金の合計と内訳を出す。
class MonthFlowCard extends ConsumerWidget {
  const MonthFlowCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final f = ref.watch(monthFlowProvider);
    final total = f.outgoTotal;
    return SectionCard(
      title: '収支の内訳（${f.month.month}月）',
      icon: Icons.stacked_bar_chart,
      subtitle: '月末の見込みと同じ計算です',
      child: Column(
        children: [
          AmountRow(label: 'いまの口座残高', amount: f.start), // 💡 財布は口座の予想に入れない（2026-11）
          AmountRow(label: '入金', amount: f.incomeTotal, signed: true),
          AmountRow(label: '出金', amount: -total, signed: true),
          const Divider(height: AppSpace.l),
          AmountRow(
              label: '= ${f.month.month}月末', amount: f.end, style: AppText.bodyBold, amountStyle: AppText.amountLarge),
          if (total > 0) ...[
            const SizedBox(height: AppSpace.m),
            // 出金の割合（帯）。色に加えて下に名前と金額を並べる（色だけで区別しない）
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: SizedBox(
                height: 12,
                child: Row(
                  spacing: 2, // 似た色のカードが並んでも、境目が分かるように
                  children: [
                    for (final g in f.outGroups)
                      Expanded(
                        flex: (-g.amount * 1000 ~/ total).clamp(1, 1000),
                        child: Container(color: cardColorOf(g.group)),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: AppSpace.s),
            for (final g in f.outGroups)
              AmountRow(
                leading: _Dot(cardColorOf(g.group)),
                label: g.group,
                amount: g.amount,
                signed: true,
                amountStyle: AppText.body,
                padding: const EdgeInsets.symmetric(vertical: 3),
              ),
          ],
        ],
      ),
    );
  }
}

/// カードの色の点（色だけで区別しないよう、必ず名前と並べる）
class _Dot extends StatelessWidget {
  const _Dot(this.color);

  final Color color;

  @override
  Widget build(BuildContext context) => Container(
        width: 10,
        height: 10,
        margin: const EdgeInsets.only(right: AppSpace.s),
        decoration: BoxDecoration(color: color, shape: BoxShape.circle),
      );
}

/// お金の操作（入金・引き落としの反映・予定・履歴・財布）。以前ホームに縦に並んでいた項目をまとめた。
class MoneyActionsCard extends ConsumerWidget {
  const MoneyActionsCard({super.key, required this.onEditWallet});

  final VoidCallback onEditWallet;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(moneyActionsProvider);
    final pending = s.pendingDraws;
    final dueIncome = s.dueIncomes;
    final actions = <_Action>[
      (
        icon: Icons.savings_outlined,
        label: '口座に入金',
        badge: null,
        onTap: () => showManualDepositDialog(context),
      ),
      (
        icon: Icons.money_off,
        label: '引き落としを反映',
        badge: pending > 0 ? '$pending' : null,
        onTap: () => showDrawSheet(context),
      ),
      (
        icon: Icons.event_available,
        label: '予定の入金',
        badge: dueIncome > 0 ? '$dueIncome' : null,
        onTap: () => showPlannedIncomeSheet(context),
      ),
      (
        icon: Icons.event_busy,
        label: '予定の支出',
        badge: null,
        onTap: () => showPlannedExpenseSheet(context),
      ),
      (
        icon: Icons.receipt_long,
        label: '入出金の履歴',
        badge: null,
        onTap: () => Navigator.push(context, viewRoute((_) => const BalanceHistoryScreen())),
      ),
      if (s.showWallet) (icon: Icons.wallet, label: '財布の現金', badge: null, onTap: onEditWallet),
    ];
    return SectionCard(
      title: 'お金の操作',
      icon: Icons.touch_app_outlined,
      child: LayoutBuilder(builder: (context, c) {
        const cols = 3;
        // 💡 端数で最後の 1 つが次の段に落ちないように切り捨てる
        final w = ((c.maxWidth - AppSpace.s * (cols - 1)) / cols).floorToDouble();
        return Wrap(
          spacing: AppSpace.s,
          runSpacing: AppSpace.s,
          children: [for (final a in actions) SizedBox(width: w, child: _ActionTile(a))],
        );
      }),
    );
  }
}

typedef _Action = ({IconData icon, String label, String? badge, VoidCallback onTap});

/// 印と名前を縦に並べたボタン（件数があれば印の右上に出し、読み上げでは「◯件」と言う）
class _ActionTile extends StatelessWidget {
  const _ActionTile(this.action);

  final _Action action;

  @override
  Widget build(BuildContext context) {
    final a = action;
    return Semantics(
      button: true,
      label: a.badge == null ? a.label : '${a.label}（${a.badge}件）',
      onTap: a.onTap,
      excludeSemantics: true,
      child: Material(
        color: AppColors.surfaceMuted,
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadius.m), side: const BorderSide(color: AppColors.line)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: a.onTap,
          child: Container(
            constraints: const BoxConstraints(minHeight: 76),
            padding: const EdgeInsets.symmetric(horizontal: 2, vertical: AppSpace.s),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              spacing: 6,
              children: [
                Badge(
                  isLabelVisible: a.badge != null,
                  label: Text(a.badge ?? ''),
                  child: Icon(a.icon, color: AppColors.brandDeep),
                ),
                Text(a.label,
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 12, height: 1.25, fontWeight: FontWeight.w600, color: AppColors.text)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
