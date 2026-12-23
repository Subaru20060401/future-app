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
import '../../../core/routes.dart';
import '../view_models/home_notices_view_model.dart';
import '../view_models/home_view_model.dart';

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
            Text('${choice.date.month}/${choice.date.day}  ${choice.cardName}  ¥${yenNum(choice.amount)}',
                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
            const SizedBox(height: 6),
            const Text(
              '銀行の引落確定の日付が、設定の引落日から計算した日と合いません'
              '（引落日の設定を変えた、いつもと違う日に引き落とされた、など）。'
              '選ぶまでは日付の月の請求として数え、関係する見込みに「要確認」を付けています。',
              style: TextStyle(fontSize: 12),
            ),
            const SizedBox(height: 8),
            for (final c in choice.candidates)
              Text('・${c.month.month}月の請求なら、設定上の引落日は ${c.expectedDate.month}/${c.expectedDate.day}',
                  style: const TextStyle(fontSize: 12)),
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
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('この引落確定は見つかりませんでした（削除・更新されています）')));
  }
}

// 確認待ちを1件開く（種類ごとに既存の確認処理へ渡す）。
// 💡 開いただけでは残高を動かさない。反映・スキップの操作で解消する。
Future<void> openHomeNotice(BuildContext context, HomeNoticeRow notice) async {
  switch (notice.kind) {
    case HomeNoticeKind.draw:
      await showDrawDialog(context, notice.draw!);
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
            style: TextStyle(fontSize: 13),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('閉じる')),
          ],
        ),
      );
  }
}

IconData _iconOf(HomeNoticeKind kind) => switch (kind) {
      HomeNoticeKind.draw => Icons.north_east,
      HomeNoticeKind.deposit => Icons.south_west,
      HomeNoticeKind.plannedIncome => Icons.event_available,
      HomeNoticeKind.salary => Icons.payments_outlined,
      HomeNoticeKind.salaryRecord || HomeNoticeKind.straySalary => Icons.help_outline,
      HomeNoticeKind.unlinkedShifts => Icons.link_off,
      HomeNoticeKind.installmentWithoutCard => Icons.credit_card_off,
      HomeNoticeKind.bankBillMonthUnknown => Icons.help_outline,
    };

Color _colorOf(HomeNoticeKind kind) => switch (kind) {
      HomeNoticeKind.draw => Colors.red,
      HomeNoticeKind.deposit => Colors.green,
      HomeNoticeKind.plannedIncome => Colors.teal,
      HomeNoticeKind.salary => Colors.green,
      HomeNoticeKind.salaryRecord || HomeNoticeKind.straySalary => Colors.orange,
      HomeNoticeKind.unlinkedShifts => Colors.orange,
      HomeNoticeKind.installmentWithoutCard => Colors.orange,
      HomeNoticeKind.bankBillMonthUnknown => Colors.orange,
    };

Widget _noticeTile(BuildContext context, HomeNoticeRow n) {
  final color = _colorOf(n.kind);
  final amount = n.amount;
  return ListTile(
    contentPadding: EdgeInsets.zero,
    dense: true,
    leading: CircleAvatar(
      radius: 16,
      backgroundColor: color.withValues(alpha: 0.12),
      child: Icon(_iconOf(n.kind), color: color, size: 16),
    ),
    title: Text(n.title, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
    subtitle: Text(n.detail, style: const TextStyle(fontSize: 12)),
    trailing: amount == null
        ? const Icon(Icons.chevron_right)
        : Text(
            '${n.kind == HomeNoticeKind.draw ? '-' : '+'}¥${yenNum(amount)}',
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: color),
          ),
    onTap: () => openHomeNotice(context, n),
  );
}

// 確認待ちをすべて表示する（ホームには上位3件だけ出す）
Future<void> showAllNotices(BuildContext context) => showAppSheet<void>(context, (_) => const _AllNotices());

class _AllNotices extends ConsumerWidget {
  const _AllNotices();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // 💡 処理するたびに一覧から消える（開いたままでも最新を出す）
    final notices = ref.watch(homeNoticesProvider).rows;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('確認待ち（${notices.length}件）', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
          const SizedBox(height: 4),
          const Text('上から順に処理すると、予想残高がずれません', style: TextStyle(fontSize: 12, color: Colors.black54)),
          const SizedBox(height: 8),
          if (notices.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 16),
              child: Text('確認待ちはありません'),
            ),
          for (final n in notices) _noticeTile(context, n),
        ],
      ),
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
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 8, 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.notifications_active, size: 18, color: Colors.pink),
                const SizedBox(width: 6),
                Expanded(
                  child: Text('確認待ち（${notices.length}件）', style: const TextStyle(fontWeight: FontWeight.bold)),
                ),
                if (notices.length > 3)
                  TextButton(
                    onPressed: () => showAllNotices(context),
                    child: const Text('すべて見る'),
                  ),
              ],
            ),
            for (final n in notices.take(3)) _noticeTile(context, n),
          ],
        ),
      ),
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

    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Row(
              children: [
                Icon(Icons.today, size: 18, color: Colors.pink),
                SizedBox(width: 6),
                Text('今日・直近の予定', style: TextStyle(fontWeight: FontWeight.bold)),
              ],
            ),
            const SizedBox(height: 6),
            if (items.isEmpty) const Text('3日以内の予定はありません', style: TextStyle(fontSize: 13, color: Colors.black54)),
            for (final e in items.take(5))
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(
                  children: [
                    SizedBox(
                      width: 64,
                      child: Text(dayLabel(e.start), style: const TextStyle(fontSize: 13, color: Colors.black54)),
                    ),
                    SizedBox(
                      width: 92,
                      child: Text(timeLabel(e), style: const TextStyle(fontSize: 13)),
                    ),
                    Icon(e.isShift ? Icons.work_outline : Icons.event,
                        size: 15, color: e.isShift ? Colors.indigo : Colors.orange),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Text(e.title, style: const TextStyle(fontSize: 13), overflow: TextOverflow.ellipsis),
                    ),
                  ],
                ),
              ),
            if (items.length > 5)
              Text('ほか${items.length - 5}件（カレンダーで確認）', style: const TextStyle(fontSize: 12, color: Colors.black54)),
            const SizedBox(height: 8),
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
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => openAddEvent(context, today),
                    icon: const Icon(Icons.event, size: 18),
                    label: const FittedBox(child: Text('予定追加')),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
