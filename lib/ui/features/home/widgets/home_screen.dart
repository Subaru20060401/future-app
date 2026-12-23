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
import 'home_layout_screen.dart';
import 'home_sections.dart';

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
        body: const Center(child: CircularProgressIndicator()),
      );
    }

    void editBalance() => showAmountEditDialog(context, '口座の残高', ref.read(balanceCardProvider).enteredBalance,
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
          HomeSection.monthly => const _DetailButtons(),
          // 💡 収支の内訳は月末の見込みと同じ行から作る（合計と内訳が食い違わない）
          HomeSection.monthFlow => const MonthFlowCard(),
          HomeSection.wall => const _FuyouWallCard(),
          HomeSection.goal => const _GoalCard(),
          HomeSection.fixedCosts => const _SubscriptionReviewCard(),
          HomeSection.years => const _YearSummary(),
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
          IconButton(
            tooltip: '収入・支出の推移',
            icon: const Icon(Icons.show_chart),
            onPressed: () => Navigator.push(context, viewRoute((_) => const TrendScreen())),
          ),
          IconButton(
            tooltip: '収支の履歴',
            icon: const Icon(Icons.bar_chart),
            onPressed: () => Navigator.push(context, viewRoute((_) => const HistoryScreen())),
          ),
          const SyncIndicator(),
        ],
      ),
      body: LayoutBuilder(builder: (context, c) {
        final wide = c.maxWidth >= kWideLayoutWidth;
        final head = <Widget>[
          // 💡 同期の状態（一行。失敗・競合・連携切れなら、次にする操作を出す）
          const SyncStatusLine(),
          // 💡 保存の失敗・回復待ち（端末の保存が整っていない間は、ここで知らせる）
          const StorageStatusBanner(),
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
      title: Text('${widget.title} を編集'),
      content: TextField(
        controller: _ctrl,
        keyboardType: TextInputType.number,
        onChanged: (_) {
          if (_error != null) setState(() => _error = null);
        },
        decoration: InputDecoration(labelText: '金額(円)', errorText: _error),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('キャンセル')),
        ElevatedButton(onPressed: _save, child: const Text('保存')),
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
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('はじめに', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
            const SizedBox(height: 6),
            const Text(
              '今の口座残高を入れると、月末の予想残高が出ます。'
              'シフトを入れると給料の見込みが、カードを連携すると引き落としが入ります。',
              style: TextStyle(fontSize: 13, color: Colors.black87),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                FilledButton.tonal(onPressed: onEditBalance, child: const Text('残高を入力')),
                OutlinedButton(
                  onPressed: () => showAddShiftSheet(context, ref.read(homeFrameProvider).today),
                  child: const Text('シフトを追加'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

// 💡 引き落としで足りなくなる日の一覧。日付・カード名・そのときの残高を出す。
class _ShortfallCard extends ConsumerWidget {
  const _ShortfallCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final days = ref.watch(shortfallProvider).days;
    if (days.isEmpty) return const SizedBox.shrink();
    return Card(
      color: Colors.red[50],
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Row(
              children: [
                Icon(Icons.warning_amber, color: Colors.red, size: 20),
                SizedBox(width: 6),
                Text('引き落としに足りない日', style: TextStyle(fontWeight: FontWeight.bold, color: Colors.red)),
              ],
            ),
            const SizedBox(height: 6),
            for (final e in days.take(5))
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: 52,
                      child: Text('${e.date.month}/${e.date.day}',
                          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: Colors.red)),
                    ),
                    Expanded(
                      child: Text(e.labels.isEmpty ? '引き落とし' : e.labels.join('・'),
                          style: const TextStyle(fontSize: 13, color: Colors.red)),
                    ),
                    Text('¥${yenNum(e.balance)}',
                        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: Colors.red)),
                  ],
                ),
              ),
            if (days.length > 5)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text('ほか${days.length - 5}日', style: const TextStyle(fontSize: 12, color: Colors.red)),
              ),
            const SizedBox(height: 4),
            const Text('その日の引き落とし後の残高です。入金を早めるか、支払いを分ける必要があります',
                style: TextStyle(fontSize: 12, color: Colors.black54)),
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

  Widget _row(String label, int value, {String? date, bool bold = false}) {
    final color = value > 0 ? Colors.green[700]! : (value < 0 ? Colors.red : Colors.black54);
    final sign = value > 0 ? '+' : '';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          SizedBox(width: 58, child: Text(date ?? '', style: const TextStyle(fontSize: 12, color: Colors.black45))),
          Expanded(child: Text(label, style: const TextStyle(fontSize: 14))),
          Text('$sign¥${yenNum(value)}',
              style: TextStyle(fontWeight: bold ? FontWeight.bold : FontWeight.w600, color: color, fontSize: 14)),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final d = ref.watch(lowPointDetailProvider);
    if (d == null) {
      return const Padding(
        padding: EdgeInsets.fromLTRB(20, 20, 20, 32),
        child: Text('いちばん少なくなる日はありません', style: AppText.caption),
      );
    }
    final low = d.low;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('最低残高までの内訳', style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
          const SizedBox(height: 4),
          Text(
            '${low.date.month}月${low.date.day}日が、いちばん残高が少なくなる日です。'
            '月末の予想だけでは見えません',
            style: const TextStyle(fontSize: 12, color: Colors.black54),
          ),
          const SizedBox(height: 12),
          _row('現在の残高', d.start),
          for (final e in d.events) _row(e.label, e.amount, date: '${e.date.month}/${e.date.day}'),
          const Divider(height: 20),
          Row(
            children: [
              Expanded(
                child: Text('= ${low.date.month}月${low.date.day}日の残高',
                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
              ),
              Text('¥${yenNum(low.balance)}',
                  style: TextStyle(
                      fontSize: 20, fontWeight: FontWeight.bold, color: low.balance < 0 ? Colors.red : Colors.pink)),
            ],
          ),
        ],
      ),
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

// 目標貯金と達成予測カード
class _GoalCard extends ConsumerWidget {
  const _GoalCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final goal = ref.watch(goalProvider);
    final f = goal.forecast;
    if (f == null) {
      return Card(
        child: ListTile(
          leading: const Icon(Icons.savings, color: Colors.pink),
          title: const Text('目標貯金を設定'),
          subtitle: const Text('いつまでにいくら貯めるか'),
          trailing: const Icon(Icons.add),
          onTap: () => showGoalDialog(context, goal),
        ),
      );
    }
    final ok = f.achievable;
    final color = ok ? Colors.green : Colors.orange[800]!;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.savings, color: Colors.pink, size: 20),
                const SizedBox(width: 6),
                Text('${f.date.year}年${f.date.month}月までに ¥${yenNum(f.goal)}',
                    style: const TextStyle(fontWeight: FontWeight.bold)),
                const Spacer(),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.edit, size: 18),
                  onPressed: () => showGoalDialog(context, goal),
                ),
              ],
            ),
            const SizedBox(height: 4),
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: LinearProgressIndicator(
                value: goal.ratio,
                minHeight: 8,
                backgroundColor: Colors.grey[200],
                color: color,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              ok
                  ? '✅ このペース（月 ¥${yenNum(f.pace)}）なら達成見込み（予測 ¥${yenNum(f.projected)}）'
                  : '⚠ このペース（月 ¥${yenNum(f.pace)}）では不足（予測 ¥${yenNum(f.projected)}）',
              style: TextStyle(fontSize: 13, color: color),
            ),
            if (f.monthsLeft > 0)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text('残り${f.monthsLeft}か月・必要月額 ¥${yenNum(f.requiredMonthly)}',
                    style: const TextStyle(fontSize: 12, color: Colors.grey)),
              ),
          ],
        ),
      ),
    );
  }
}

// 目標貯金の設定ダイアログ
Future<void> showGoalDialog(BuildContext context, GoalState goal) =>
    showDialog<void>(context: context, builder: (_) => _GoalDialog(goal: goal));

class _GoalDialog extends ConsumerStatefulWidget {
  const _GoalDialog({required this.goal});

  final GoalState goal;

  @override
  ConsumerState<_GoalDialog> createState() => _GoalDialogState();
}

class _GoalDialogState extends ConsumerState<_GoalDialog> {
  late final _amount = TextEditingController(text: widget.goal.hasGoal ? '${widget.goal.amount}' : '');
  late DateTime _date = widget.goal.date ?? DateTime(widget.goal.today.year, widget.goal.today.month + 6);
  String? _error;

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  void _save() {
    final err = ref.read(homeActionsProvider).setGoal(_amount.text, _date);
    if (err != null) {
      setState(() => _error = err);
      return;
    }
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final hasGoal = widget.goal.hasGoal;
    return AlertDialog(
      title: const Text('目標貯金の設定'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _amount,
            keyboardType: TextInputType.number,
            onChanged: (_) {
              if (_error != null) setState(() => _error = null);
            },
            decoration: InputDecoration(labelText: '目標額', suffixText: '円', errorText: _error),
          ),
          const SizedBox(height: 8),
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('目標の年月'),
            subtitle: Text('${_date.year}年${_date.month}月'),
            trailing: const Icon(Icons.calendar_month),
            onTap: () async {
              final picked = await showDatePicker(
                context: context,
                initialDate: _date,
                firstDate: DateTime(widget.goal.today.year - 1),
                lastDate: DateTime(2040, 12, 31),
                helpText: '目標の年月を選択',
              );
              if (picked != null) setState(() => _date = picked);
            },
          ),
        ],
      ),
      actions: [
        if (hasGoal)
          TextButton(
            onPressed: () {
              ref.read(homeActionsProvider).clearGoal();
              Navigator.pop(context);
            },
            child: const Text('目標を削除', style: TextStyle(color: Colors.red)),
          ),
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('キャンセル')),
        ElevatedButton(onPressed: _save, child: const Text('保存')),
      ],
    );
  }
}

// 固定費（サブスク）の見直しサジェストカード
class _SubscriptionReviewCard extends ConsumerWidget {
  const _SubscriptionReviewCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (:monthly, subs: RowsState(rows: subs)) = ref.watch(fixedCostsProvider);
    if (subs.isEmpty) return const SizedBox.shrink();
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Row(
              children: [
                Icon(Icons.subscriptions, color: Colors.purple, size: 20),
                SizedBox(width: 6),
                Expanded(child: Text('固定費（サブスク）の見直し', style: TextStyle(fontWeight: FontWeight.bold))),
              ],
            ),
            const SizedBox(height: 6),
            Text('月 ¥${yenNum(monthly)} ・ 年 ¥${yenNum(monthly * 12)}',
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Colors.purple)),
            const SizedBox(height: 6),
            for (final s in subs)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Row(
                  children: [
                    Expanded(child: Text(s.title, style: const TextStyle(fontSize: 13))),
                    Flexible(
                      child: Text('¥${yenNum(s.amount)}/月（年¥${yenNum(s.amount * 12)}）',
                          textAlign: TextAlign.end, style: const TextStyle(fontSize: 12, color: Colors.black54)),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: 4),
            const Text('使っていないものは解約を検討しましょう。', style: TextStyle(fontSize: 12, color: Colors.grey)),
          ],
        ),
      ),
    );
  }
}

// 扶養・社保の「壁」までの進捗カード
class _FuyouWallCard extends ConsumerWidget {
  const _FuyouWallCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final st = ref.watch(incomeWallProvider);
    if (st == null) return const SizedBox.shrink();
    final wall = st.nextWall;
    // 壁の手前5万円以内で警告色（オレンジ）、超過直前/超過はさらに強調
    final color = wall == null
        ? Colors.red
        : st.near
            ? Colors.orange[800]!
            : Colors.teal;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.flag, color: color, size: 20),
                const SizedBox(width: 6),
                // 💡 スマホ幅（375px前後）で右の金額とぶつかってはみ出していたので、
                //   見出しの方を縮める（金額は削らない）
                Expanded(
                  child: Text('扶養・社保の壁（${st.year}年）',
                      style: const TextStyle(fontWeight: FontWeight.bold), overflow: TextOverflow.ellipsis),
                ),
                const SizedBox(width: 6),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text('見込み ¥${yenNum(st.estimated)}',
                        style: TextStyle(fontWeight: FontWeight.bold, color: color, fontSize: 13)),
                    if (st.actual != null)
                      Text('実 ¥${yenNum(st.actual!)}',
                          style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.blue, fontSize: 13)),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: LinearProgressIndicator(
                value: st.ratio,
                minHeight: 8,
                backgroundColor: Colors.grey[200],
                color: color,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              wall == null
                  ? 'すべての壁（〜150万）を超えています'
                  : '次の壁: ${wall.label} まで あと ¥${yenNum(st.remaining)}${st.near ? ' ⚠ もうすぐ到達！' : ''}',
              style: TextStyle(fontSize: 13, color: color),
            ),
          ],
        ),
      ),
    );
  }
}

// 月ごとの収入／支出の詳細（円グラフ）へ
class _DetailButtons extends StatelessWidget {
  const _DetailButtons();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      child: Row(
        children: [
          Expanded(
            child: OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                foregroundColor: AppColors.income,
                minimumSize: const Size.fromHeight(AppSpace.minTap),
              ),
              icon: const Icon(Icons.pie_chart),
              label: const Text('月ごとの収入'),
              onPressed: () => Navigator.push(
                context,
                viewRoute((_) => const BreakdownScreen(kind: BreakdownKind.income)),
              ),
            ),
          ),
          const SizedBox(width: AppSpace.m),
          Expanded(
            child: OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                foregroundColor: AppColors.expense,
                minimumSize: const Size.fromHeight(AppSpace.minTap),
              ),
              icon: const Icon(Icons.pie_chart),
              label: const Text('月ごとの支出'),
              onPressed: () => Navigator.push(
                context,
                viewRoute((_) => const BreakdownScreen(kind: BreakdownKind.expense)),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// 💡 年間サマリー（年収の見込み・実績と、年間支出）
class _YearSummary extends ConsumerWidget {
  const _YearSummary();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final years = ref.watch(yearSummaryProvider).rows;
    if (years.isEmpty) return const SizedBox.shrink();
    return SectionCard(
      title: '年間サマリー',
      icon: Icons.calendar_today_outlined,
      child: Column(
        children: [
          for (final y in years)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: AppSpace.xs),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('${y.year}年', style: AppText.title),
                        Text('年間支出 ¥${yenNum(y.spending)}', style: AppText.body),
                        if (y.fromSettings > 0)
                          Text('うち設定から計算 ¥${yenNum(y.fromSettings)}（定期・分割・ローン）', style: AppText.caption),
                      ],
                    ),
                  ),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      const Text('年収（見込み）', style: AppText.caption),
                      Text('¥${yenNum(y.estimatedSalary)}', style: AppText.amount.copyWith(color: AppColors.income)),
                      if (y.actualSalary != null) ...[
                        const Text('年収（実績）', style: AppText.caption),
                        Text('¥${yenNum(y.actualSalary!)}', style: AppText.amount.copyWith(color: AppColors.confirmed)),
                      ],
                    ],
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
