// 💡 ホームに並べるカード（確認待ち・今日の予定）（Phase 5-6a で ViewModel へ。以前は lib/widgets/home_cards.dart）。
//   計算はしない。中身は ViewModel（home_notices_view_model.dart）が組み立てる。
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../../money_format.dart';
import '../../../../widgets/app_sheet.dart';
import '../../balance/widgets/balance_dialogs.dart';
import '../../planned/widgets/planned_income_sheet.dart';
import '../../shifts/widgets/shift_sheets.dart';
import '../../workplaces/widgets/workplace_list_screen.dart';
import '../../../components.dart';
import '../../../core/routes.dart';
import '../view_models/home_notices_view_model.dart';
import '../../../tokens.dart';
import '../view_models/home_view_model.dart';
import '../../../notice.dart';

// 💡 請求の月を判定できない銀行確定を、どの月の請求か選んでもらう。
//   ⚠️ 金額や名前だけで決めない（同じカード・同じ額でも別の請求のことがある）。
//   選ぶまでは日付の月の請求として数え、影響する予想に「要確認」を付けている。
Future<void> showBankBillMonthDialog(BuildContext context, BankBillChoice choice) async {
  final chosen = await showDialog<DateTime>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('どの月の請求ですか？'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('${choice.date.month}/${choice.date.day}  ${choice.cardName}  ${yen(choice.amount)}', style: AppText.title),
            const SizedBox(height: AppSpace.s),
            const Text(
              '銀行の引落確定の日付が、設定の引落日から計算した日と合いません'
              '（引落日の設定を変えた、いつもと違う日に引き落とされた、など）。'
              '選ぶまでは日付の月の請求として数え、関係する見込みに「要確認」を付けています。',
            ),
            const SizedBox(height: AppSpace.s),
            for (final c in choice.candidates)
              Text('・${c.month.month}月の請求なら、設定上の引落日は ${c.expectedDate.month}/${c.expectedDate.day}'),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('あとで')),
        for (final c in choice.candidates)
          TextButton(
            onPressed: () => Navigator.pop(context, c.month),
            child: Text('${c.month.month}月の請求'),
          ),
      ],
    ),
  );
  if (chosen == null || !context.mounted) return;
  final ok = ProviderScope.containerOf(context, listen: false)
      .read(homeActionsProvider)
      .setBankBillMonth(choice.paymentId, chosen);
  // 💡 開いている間に取り込み・削除で明細が無くなったときは、黙って閉じずに知らせる
  if (!ok && context.mounted) {
    showNotice(context, 'この引落確定は見つかりませんでした（削除・更新されています）');
  }
}

// 確認待ちを1件開く（種類ごとに既存の確認処理へ渡す）。
// 💡 開いただけでは残高を動かさない。反映・スキップの操作で解消する。
Future<void> openHomeNotice(BuildContext context, HomeNoticeRow notice) async {
  switch (notice.kind) {
    case HomeNoticeKind.draw || HomeNoticeKind.difference || HomeNoticeKind.unsureDifference:
      // 確定との差額は、まとめたもの・多く引いた分なら一覧で
      final draw = notice.draw;
      await (draw == null ? showDrawSheet(context) : showDrawDialog(context, draw));
    case HomeNoticeKind.deposit:
      // 引き落としの先確認は showDepositDialog の中で行う
      await showDepositDialog(context, notice.deposit!);
    case HomeNoticeKind.plannedIncome:
      await showPlannedIncomeSheet(context);
    case HomeNoticeKind.salary:
      await showSalaryDialog(context, notice.salary!);
    case HomeNoticeKind.salaryRecord:
      await showSalaryRecordDialog(context, notice.salaryRecord!);
    case HomeNoticeKind.straySalary:
      await showStraySalaryDialog(context, notice.straySalary!);
    case HomeNoticeKind.bankBillMonthUnknown:
      await showBankBillMonthDialog(context, notice.bankBill!);
    case HomeNoticeKind.unlinkedShifts:
      await Navigator.push(context, viewRoute<void>((_) => const WorkplaceListScreen()));
    case HomeNoticeKind.installmentWithoutCard:
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('分割払いのカードを設定'),
          content: const Text(
            '「支払い」→「分割」で、カードが空欄の分割払いを開き、'
            'どのカードの請求に入るかを選んでください。\n'
            '設定するまでは、銀行の引落確定メールが届いた月に予想から外れることがあります。',
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('閉じる')),
          ],
        ),
      );
  }
}

IconData _iconOf(HomeNoticeKind kind) => switch (kind) {
      HomeNoticeKind.draw || HomeNoticeKind.difference => Icons.north_east,
      HomeNoticeKind.unsureDifference => Icons.help_outline,
      HomeNoticeKind.deposit => Icons.south_west,
      HomeNoticeKind.plannedIncome => Icons.event_available,
      HomeNoticeKind.salary => Icons.payments_outlined,
      HomeNoticeKind.salaryRecord || HomeNoticeKind.straySalary => Icons.help_outline,
      HomeNoticeKind.unlinkedShifts => Icons.link_off,
      HomeNoticeKind.installmentWithoutCard => Icons.credit_card_off,
      HomeNoticeKind.bankBillMonthUnknown => Icons.help_outline,
    };

// 出金は赤系・入金は緑系・答えがほしいものは橙系（どれも、名前と印でも分かる）
(Color, Color) _colorsOf(HomeNoticeKind kind) => switch (kind) {
      HomeNoticeKind.draw || HomeNoticeKind.difference => (AppColors.expense, AppColors.expenseBg),
      HomeNoticeKind.deposit ||
      HomeNoticeKind.plannedIncome ||
      HomeNoticeKind.salary =>
        (AppColors.income, AppColors.incomeBg),
      HomeNoticeKind.unsureDifference ||
      HomeNoticeKind.salaryRecord ||
      HomeNoticeKind.straySalary ||
      HomeNoticeKind.unlinkedShifts ||
      HomeNoticeKind.installmentWithoutCard ||
      HomeNoticeKind.bankBillMonthUnknown =>
        (AppColors.caution, AppColors.cautionBg),
    };

class _NoticeTile extends StatelessWidget {
  const _NoticeTile(this.notice);

  final HomeNoticeRow notice;

  @override
  Widget build(BuildContext context) {
    final n = notice;
    final (color, background) = _colorsOf(n.kind);
    final amount = n.amount;
    return Semantics(
      button: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadius.m),
        onTap: () => openHomeNotice(context, n),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: AppSpace.s),
          child: Row(
            children: [
              IconBadge(_iconOf(n.kind), color: color, background: background),
              const SizedBox(width: AppSpace.m),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(n.title, style: AppText.bodyBold),
                    Text(n.detail, style: AppText.caption),
                  ],
                ),
              ),
              const SizedBox(width: AppSpace.s),
              if (amount != null)
                FitAmount(
                  maxFraction: 0.3,
                  child: MoneyText(n.isOutgoing ? -amount : amount, signed: true, style: AppText.bodyBold),
                ),
              const Icon(Icons.chevron_right, size: 20, color: AppColors.subtle),
            ],
          ),
        ),
      ),
    );
  }
}

// 確認待ちをすべて表示する（ホームには上位3件だけ出す）
Future<void> showAllNotices(BuildContext context) => showAppSheet<void>(context, (_) => const _AllNotices());

class _AllNotices extends ConsumerWidget {
  const _AllNotices();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // 💡 処理するたびに一覧から消える（開いたままでも最新を出す）
    final notices = ref.watch(homeNoticesProvider).rows;
    return SheetBody(
      title: '確認待ち（${notices.length}件）',
      caption: '上から順に処理すると、予想残高がずれません',
      children: [
        if (notices.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: AppSpace.l),
            child: Text('確認待ちはありません', style: AppText.body),
          ),
        for (final n in notices) _NoticeTile(n),
      ],
    );
  }
}

// 💡 ホームの「確認待ち」。重要な順に3件まで出し、残りは「すべて見る」から。
class HomeNoticesCard extends ConsumerWidget {
  const HomeNoticesCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final notices = ref.watch(homeNoticesProvider).rows;
    if (notices.isEmpty) return const SizedBox.shrink();
    return SectionCard(
      title: '確認待ち（${notices.length}件）',
      icon: Icons.notifications_active_outlined,
      trailing: notices.length > 3
          ? TextButton(onPressed: () => showAllNotices(context), child: const Text('すべて見る'))
          : null,
      child: Column(children: [for (final n in notices.take(3)) _NoticeTile(n)]),
    );
  }
}

// 💡 今日・直近の予定（承認済みのシフトと予定だけ）。
class UpcomingScheduleCard extends ConsumerWidget {
  const UpcomingScheduleCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(upcomingScheduleProvider);
    final items = s.items;
    final today = s.today;
    String dayLabel(DateTime d) {
      final diff = DateTime(d.year, d.month, d.day).difference(today).inDays;
      if (diff == 0) return '今日';
      if (diff == 1) return '明日';
      return DateFormat('M/d(E)', 'ja_JP').format(d);
    }

    String timeLabel(ScheduleItem e) {
      if (e.allDay) return '終日';
      final f = DateFormat('H:mm');
      final end = e.end;
      return end == null ? f.format(e.start) : '${f.format(e.start)}–${f.format(end)}';
    }

    return SectionCard(
      title: '今日・直近の予定',
      icon: Icons.today_outlined,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (items.isEmpty) const Text('3日以内の予定はありません', style: AppText.caption),
          for (final e in items.take(5))
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(
                children: [
                  Icon(e.isShift ? Icons.work_outline : Icons.event_outlined, size: 20, color: AppColors.brandDeep),
                  const SizedBox(width: AppSpace.m),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(e.title, style: AppText.body, overflow: TextOverflow.ellipsis),
                      Text('${dayLabel(e.start)}  ${timeLabel(e)}', style: AppText.caption),
                    ]),
                  ),
                ],
              ),
            ),
          if (items.length > 5) Text('ほか${items.length - 5}件（カレンダーで確認）', style: AppText.caption),
          const SizedBox(height: AppSpace.s),
          // 💡 カレンダーと同じ追加画面を開く。
          //   シフトの入力画面には日付の欄が無い（カレンダーで選んだ日に入る作り）ので、
          //   先に日付を選んでもらう。予定の画面は中で日付を変えられるので今日で開く。
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () async {
                    final day = await showDatePicker(
                      context: context,
                      initialDate: today,
                      firstDate: today.subtract(const Duration(days: 365)),
                      lastDate: today.add(const Duration(days: 365)),
                      helpText: 'シフトの日付',
                    );
                    if (day == null || !context.mounted) return;
                    showAddShiftSheet(context, day);
                  },
                  icon: const Icon(Icons.work_outline, size: 18),
                  label: const FittedBox(child: Text('シフト追加')), // 狭い幅で2行に折れないように
                ),
              ),
              const SizedBox(width: AppSpace.s),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => openAddEvent(context, today),
                  icon: const Icon(Icons.event_outlined, size: 18),
                  label: const FittedBox(child: Text('予定追加')),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
