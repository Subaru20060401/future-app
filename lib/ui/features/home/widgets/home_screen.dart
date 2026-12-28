// 💡 ホーム（Phase 5-6a で ViewModel へ。以前は lib/screens/income_screen.dart の IncomeScreen）。
//   読む順: 注意（いつも上）→ いまの残高 → 月末の見込み → 自由に使える金額 → 確認待ち → 引き落とし → 操作 → 予定 →「詳しく見る」。
//   並び・置き場所は端末ごとに変えられる（home_layout_view_model.dart）。
//   ⚠️ 計算しない。各カードは自分の Provider（home_view_model.dart など）を見て、値が変わったときだけ描き直す。
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../money_format.dart';
import '../../../../widgets/app_sheet.dart';
import '../../../../widgets/edit_check.dart';
import '../../../../widgets/status_banners.dart';
import '../../sync/widgets/sync_widgets.dart';
import '../../../components.dart';
import '../../../tokens.dart';
import '../../breakdown/view_models/breakdown_view_model.dart' show BreakdownKind;
import '../../breakdown/widgets/breakdown_screen.dart';
import '../../history/widgets/history_screen.dart';
import '../../history/widgets/trend_screen.dart';
import '../../shifts/widgets/shift_sheets.dart';
import '../../../core/routes.dart';
import '../view_models/home_guides_view_model.dart';
import '../view_models/home_layout_view_model.dart';
import '../view_models/home_view_model.dart';
import 'backup_hint_card.dart';
import 'free_to_spend_card.dart';
import 'home_cards.dart';
import 'home_guides.dart';
import 'home_layout_screen.dart';
import 'home_sections.dart';
import 'set_aside_card.dart';

/// 広い画面で右の列に置く項目
const _sideSections = {HomeSection.notices, HomeSection.draws, HomeSection.actions, HomeSection.schedule};

class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final frame = ref.watch(homeFrameProvider);

    // 💡 保存データを読み終えるまでは金額を出さない。
    //   初期値の0円を出してから実際の金額に切り替わると、一瞬ちらついて見えるうえ、
    //   金額の動き（AnimatedAmount）が「0円からの増加」として動いてしまう。
    if (!frame.loaded) {
      return Scaffold(
        appBar: AppBar(title: const Text('ホーム')),
        body: const LoadingState(),
      );
    }

    // 💡 欄には、画面に出ている残高（その後のデビットを引いたあと）を入れておく。⚠️ 以前は引く前の額で、そのまま保存を押すと
    //   引いたデビットが戻っていた（保存した額は「いまの口座の額」として扱い、それまでのデビットは入っているとみなすため）
    void editBalance() => showAmountEditDialog(context, '口座の残高', ref.read(balanceCardProvider).effectiveBalance,
        ref.read(homeActionsProvider).updateBalance,
        check: EditCheck.value(ref, (d) => d.currentBalance));
    void editWallet() => showAmountEditDialog(context, '財布の現金', ref.read(balanceCardProvider).walletCash,
        ref.read(homeActionsProvider).updateWalletCash,
        check: EditCheck.value(ref, (d) => d.walletCash));

    final layout = ref.watch(homeLayoutProvider);
    Widget card(HomeSection section) => switch (section) {
          HomeSection.balance => BalanceCard(onEditBalance: editBalance, onEditWallet: editWallet),
          HomeSection.forecast => ForecastCard(onShowLowPoint: () => showLowPointDetail(context)),
          HomeSection.freeToSpend => frame.isEmpty
              ? const SizedBox.shrink()
              : FreeToSpendCard(onShowLowPoint: () => showLowPointDetail(context)),
          // 💡 確認待ち（入出金の反映待ちなど）。起動時に順番に聞くのをやめ、ここに集める。
          HomeSection.notices => const HomeNoticesCard(),
          HomeSection.draws => const UpcomingDrawsCard(),
          HomeSection.actions => MoneyActionsCard(onEditWallet: editWallet),
          HomeSection.schedule => const UpcomingScheduleCard(),
          HomeSection.monthly => const MonthlyDetailButtons(),
          // 💡 収支の内訳は月末の見込みと同じ行から作る（合計と内訳が食い違わない）
          HomeSection.monthFlow => const MonthFlowCard(),
          HomeSection.wall => const IncomeWallCard(),
          HomeSection.goal => const GoalCard(),
          HomeSection.fixedCosts => const FixedCostsCard(),
          HomeSection.years => const YearSummaryCard(),
        };
    final shown = layout.at(HomePlace.shown);
    final tail = <Widget>[
      const _OverBudgetBanner(),
      _MoreSections(layout: layout, card: card),
      const BackupHintCard(),
      TextButton.icon(
        onPressed: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const HomeLayoutScreen())),
        icon: const Icon(Icons.tune, size: 18),
        label: const Text('ホームの並びと表示を変える'),
      ),
    ];

    return Scaffold(
      appBar: AppBar(
        title: const Text('ホーム'),
        actions: [
          // 💡 確認待ちの件数。開いても件数は減らない（反映・スキップで解消する）
          IconButton(
            tooltip: '確認待ち',
            onPressed: () => showAllNotices(context),
            icon: Badge(
              isLabelVisible: frame.noticeCount > 0,
              label: Text('${frame.noticeCount}'),
              child: const Icon(Icons.notifications_none),
            ),
          ),
          const _ReportMenu(),
          const SyncIndicator(),
          const SizedBox(width: AppSpace.xs),
        ],
      ),
      body: LayoutBuilder(builder: (context, c) {
        final wide = c.maxWidth >= kWideLayoutWidth;
        final head = <Widget>[
          // 💡 同期の状態（一行。失敗・競合・連携切れなら、次にする操作を出す）
          const SyncStatusLine(),
          // 💡 保存の失敗・回復待ち（端末の保存が整っていない間は、ここで知らせる）
          const StorageStatusBanner(),
          // 💡 同じ家計の続きと確かめられず、使わなかった記録（隠せないように、いつも上に出す）
          const SetAsideCard(),
          // 💡 引き落としで残高が足りなくなる日。どのカードで割るかまで出す
          const _ShortfallCard(),
          const _HiddenDecisionsBanner(),
          if (frame.isEmpty) _HomeEmptyGuide(onEditBalance: editBalance),
        ];
        final side = [for (final s in shown) if (_sideSections.contains(s)) s];
        if (!wide || side.isEmpty || side.length == shown.length) {
          return ListView(
            padding: EdgeInsets.symmetric(vertical: 4, horizontal: wide ? (c.maxWidth - kWideLayoutWidth) / 2 : 4)
                .copyWith(bottom: 32),
            children: [...head, for (final s in shown) card(s), ...tail],
          );
        }
        // 💡 PCの広い画面: 左に残高と見込み、右に引き落とし・確認待ち・操作（それぞれの中は、選んだ並びの順）
        return SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(8, 4, 8, 32),
          child: Column(
            children: [
              ...head,
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(children: [
                      for (final s in shown)
                        if (!side.contains(s)) card(s),
                      ...tail,
                    ]),
                  ),
                  Expanded(child: Column(children: [for (final s in side) card(s)])),
                ],
              ),
            ],
          ),
        );
      }),
    );
  }
}

/// 記録を見る画面（グラフ・一覧）。見出しの印が並びすぎないように、1 つにまとめて言葉で選ぶ
class _ReportMenu extends StatelessWidget {
  const _ReportMenu();

  @override
  Widget build(BuildContext context) => PopupMenuButton<Widget>(
        tooltip: 'グラフ・一覧',
        icon: const Icon(Icons.insert_chart_outlined),
        onSelected: (screen) => Navigator.push(context, viewRoute((_) => screen)),
        itemBuilder: (_) => [
          for (final (icon, label, screen) in const [
            (Icons.south_west, '月ごとの収入', BreakdownScreen(kind: BreakdownKind.income)),
            (Icons.north_east, '月ごとの支出', BreakdownScreen(kind: BreakdownKind.expense)),
            (Icons.show_chart, '収入・支出の推移', TrendScreen()),
            (Icons.bar_chart, '収支の履歴', HistoryScreen()),
          ])
            PopupMenuItem<Widget>(
              value: screen,
              child: Row(children: [
                Icon(icon, size: 20, color: AppColors.brandDeep),
                const SizedBox(width: AppSpace.m),
                Text(label),
              ]),
            ),
        ],
      );
}

/// 金額を書き直すダイアログ（口座の残高・財布の現金）。[onSave] は入力に問題があれば理由を返す（保存しない）
/// ⚠️ 以前は読めない入力（空・桁区切り）が 0 円として保存された
Future<void> showAmountEditDialog(
        BuildContext context, String title, int current, String? Function(String) onSave,
        {EditCheck? check}) =>
    showDialog<void>(
      context: context,
      builder: (_) => _AmountEditDialog(title: title, current: current, onSave: onSave, check: check),
    );

class _AmountEditDialog extends StatefulWidget {
  const _AmountEditDialog({required this.title, required this.current, required this.onSave, this.check});

  final String title;
  final int current;
  final String? Function(String) onSave;
  final EditCheck? check;

  @override
  State<_AmountEditDialog> createState() => _AmountEditDialogState();
}

class _AmountEditDialogState extends State<_AmountEditDialog> {
  late final _ctrl = TextEditingController(text: '${widget.current}');
  String? _error;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (widget.check case final check?) {
      if (!await check.confirm(context) || !mounted) return;
    }
    final err = widget.onSave(_ctrl.text);
    if (err != null) {
      setState(() => _error = err);
      return;
    }
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('${widget.title}を編集'),
      content: TextField(
        controller: _ctrl,
        keyboardType: TextInputType.number,
        onChanged: (_) {
          if (_error != null) setState(() => _error = null);
        },
        decoration: InputDecoration(labelText: '金額', suffixText: '円', errorText: _error),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('キャンセル')),
        FilledButton(onPressed: _save, child: const Text('保存')),
      ],
    );
  }
}

// 💡 まだ何も入っていないときの案内（空のグラフの代わり）
class _HomeEmptyGuide extends ConsumerWidget {
  const _HomeEmptyGuide({required this.onEditBalance});

  final VoidCallback onEditBalance;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return SectionCard(
      title: 'はじめに',
      icon: Icons.waving_hand_outlined,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('いまの口座の残高を入れると、月末の見込みが出ます。', style: AppText.body),
          const SizedBox(height: AppSpace.xs),
          const Text('シフトを入れると給料が、Gmail とつなぐとカードの引き落としが、見込みに入ります。', style: AppText.caption),
          const SizedBox(height: AppSpace.m),
          Wrap(
            spacing: AppSpace.s,
            runSpacing: AppSpace.s,
            children: [
              FilledButton.icon(
                onPressed: onEditBalance,
                icon: const Icon(Icons.account_balance_wallet_outlined, size: 18),
                label: const Text('残高を入力'),
              ),
              OutlinedButton.icon(
                onPressed: () => showAddShiftSheet(context, ref.read(homeFrameProvider).today),
                icon: const Icon(Icons.event_available, size: 18),
                label: const Text('シフトを追加'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

// 💡 引き落としで足りなくなる日の一覧。日付・カード名・そのときの残高を出す。
class _ShortfallCard extends ConsumerWidget {
  const _ShortfallCard();

  static const _shown = 5;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final days = ref.watch(shortfallProvider).days;
    if (days.isEmpty) return const SizedBox.shrink();
    final body = AppText.body.copyWith(color: AppColors.warning);
    return Card(
      color: AppColors.warningBg,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.card),
        side: BorderSide(color: AppColors.warning.withValues(alpha: 0.35)),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(AppSpace.l, AppSpace.m, AppSpace.l, AppSpace.m),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.warning_amber, color: AppColors.warning, size: 22),
                const SizedBox(width: AppSpace.s),
                Expanded(
                  child: Semantics(
                    header: true,
                    child: Text('引き落としに足りない日', style: AppText.title.copyWith(color: AppColors.warning)),
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpace.xs),
            for (final e in days.take(_shown))
              AmountRow(
                label: '${e.date.month}/${e.date.day}　${e.labels.isEmpty ? '引き落とし' : e.labels.join('・')}',
                amount: e.balance,
                style: body,
                color: AppColors.warning,
                padding: const EdgeInsets.symmetric(vertical: 3),
              ),
            if (days.length > _shown) Text('ほか${days.length - _shown}日', style: body),
            const SizedBox(height: AppSpace.xs),
            const Text('その日の引き落とし後の残高です。入金を早めるか、支払いを分ける必要があります', style: AppText.caption),
          ],
        ),
      ),
    );
  }
}

// 谷までの内訳（いつ・何で減って、どこで底を打つか）
void showLowPointDetail(BuildContext context) {
  showAppSheet(context, (_) => const _LowPointDetail());
}

class _LowPointDetail extends ConsumerWidget {
  const _LowPointDetail();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final d = ref.watch(lowPointDetailProvider);
    if (d == null) {
      return const SheetBody(
        title: 'いちばん少なくなる日',
        children: [Text('いちばん少なくなる日はありません', style: AppText.caption)],
      );
    }
    final low = d.low;
    Widget date(String text) =>
        ConstrainedBox(constraints: const BoxConstraints(minWidth: 52), child: Text(text, style: AppText.caption));
    return SheetBody(
      title: '最低残高までの内訳',
      caption: '${low.date.month}月${low.date.day}日が、いちばん残高が少なくなる日です。月末の見込みだけでは見えません',
      children: [
        AmountRow(label: 'いまの残高', amount: d.start, leading: date('')),
        const Divider(),
        for (final e in d.events)
          AmountRow(label: e.label, amount: e.amount, signed: true, leading: date('${e.date.month}/${e.date.day}')),
        const Divider(),
        AmountRow(
          label: '${low.date.month}月${low.date.day}日の残高',
          amount: low.balance,
          style: AppText.title,
          amountStyle: AppText.amountLarge,
        ),
      ],
    );
  }
}

/// 「詳しく見る」にたたむ項目。たたんでいる間は作らない（計算もしない）
class _MoreSections extends ConsumerStatefulWidget {
  const _MoreSections({required this.layout, required this.card});

  final HomeLayout layout;
  final Widget Function(HomeSection section) card;

  @override
  ConsumerState<_MoreSections> createState() => _MoreSectionsState();
}

class _MoreSectionsState extends ConsumerState<_MoreSections> {
  late bool _open = widget.layout.moreOpen;

  @override
  void didUpdateWidget(_MoreSections old) {
    super.didUpdateWidget(old);
    if (old.layout.moreOpen != widget.layout.moreOpen) _open = widget.layout.moreOpen;
  }

  @override
  Widget build(BuildContext context) {
    final sections = widget.layout.at(HomePlace.more);
    if (sections.isEmpty) return const SizedBox.shrink();
    // 💡 たたんでいても、扶養の壁が近い・超えているときだけは知らせる
    final wall = sections.contains(HomeSection.wall) && !_open ? ref.watch(incomeWallProvider) : null;
    return Column(
      children: [
        Card(
          child: ListTile(
            title: Text(_open ? '詳しい内容をたたむ' : '詳しく見る', style: AppText.title),
            subtitle: _open
                ? null
                : Text(
                    [
                      sections.map((s) => s.label).join('・'),
                      if (wall != null && wall.nextWall == null) '扶養・社保の壁をすべて超えています',
                      if (wall != null && wall.near) '${wall.nextWall!.label}の壁まで、あと ${yen(wall.remaining)}',
                    ].join('\n'),
                    style: AppText.caption,
                  ),
            trailing: Icon(_open ? Icons.expand_less : Icons.expand_more),
            onTap: () => setState(() => _open = !_open),
          ),
        ),
        if (_open)
          for (final s in sections) widget.card(s),
      ],
    );
  }
}

/// 確認待ちを並びで隠しているときの、答えないと見込みが正しくならないもの
class _HiddenDecisionsBanner extends ConsumerWidget {
  const _HiddenDecisionsBanner();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final count = ref.watch(hiddenDecisionsProvider);
    if (count == 0) return const SizedBox.shrink();
    return StatusBanner(
      kind: BannerKind.caution,
      message: '見込みの金額に関わる確認待ちが$count件あります',
      actionLabel: '見る',
      onAction: () => showAllNotices(context),
    );
  }
}

/// 今月の予算オーバー（自分で決めた予算なので、たたまずに知らせる）
class _OverBudgetBanner extends ConsumerWidget {
  const _OverBudgetBanner();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final over = ref.watch(overBudgetProvider).rows;
    if (over.isEmpty) return const SizedBox.shrink();
    return StatusBanner(
      kind: BannerKind.caution,
      message: '予算オーバー',
      detail: over
          .map((e) => '${e.label}: ${yen(e.spent)} / ${yen(e.budget)}（${yen(e.spent - e.budget, signed: true)}）')
          .join('\n'),
    );
  }
}
