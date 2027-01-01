// 💡 カレンダーの画面（Phase 5-4b で ViewModel へ。lib/screens から移した）。
//   印・選んだ日の中身・引き落としの詳細は calendarViewModelProvider から受け取り、ここは並べるだけ（色・形・文言は View）。
//   💡 カレンダーと選んだ日の中身を 1 つの一覧で流す（文字を大きくした端末・縦の短い画面で、中身が見えなくならないように）。
//     広い画面（PC）では左右に並べる。
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:table_calendar/table_calendar.dart';

import '../../../../domain/rules/japanese_holidays.dart' show isJapaneseHoliday;
import '../../../../money_format.dart';
import '../../../../widgets/app_sheet.dart';
import '../../../../widgets/legend_dot.dart';
import '../../../../widgets/swipe_to_delete.dart';
import '../../../components.dart';
import '../../../form_parts.dart';
import '../../../tokens.dart';
import '../../events/widgets/event_edit_screen.dart';
import '../../shifts/widgets/shift_sheets.dart';
import '../view_models/calendar_view_model.dart';

const _weekdays = ['月', '火', '水', '木', '金', '土', '日'];

class CalendarScreen extends ConsumerStatefulWidget {
  const CalendarScreen({super.key});

  @override
  ConsumerState<CalendarScreen> createState() => _CalendarScreenState();
}

class _CalendarScreenState extends ConsumerState<CalendarScreen> {
  // 💡 表示の形（月・2 週間・週）はこの画面の中だけの状態。以前は切り替えのボタンが出ていても変わらなかった
  CalendarFormat _calendarFormat = CalendarFormat.month;

  void _showPaydayDetail(BuildContext context, PaydayRow e) {
    showAppSheet(
        context,
        (_) => SheetBody(
              title: '給料日',
              children: [
                ItemRow(
                  leading: ColorDot(e.colorValue),
                  title: e.workplaceName,
                  caption: '締め日 ${e.closingLabel} ・ 給料日 ${e.paydayDay}日',
                ),
                const Divider(height: AppSpace.l),
                AmountRow(label: '入金予定額', amount: e.amount, signed: true),
                DetailRow('入る日', '${e.date.year}年${e.date.month}月${e.date.day}日'),
              ],
            ));
  }

  // 💡 引き落としの中身。並べる明細の合計は見出しの額と一致する（domain の cardBillDetailOnDay）
  void _showCardPaymentDetail(BuildContext context, DrawRow summary, DateTime date) {
    final vm = ref.read(calendarViewModelProvider.notifier);
    final details = vm.drawDetailOf(summary.cardName);
    final subscriptions = vm.subscriptionsBeside(summary.cardName);
    showAppSheet(
        context,
        (_) => SheetBody(
              title: summary.cardName,
              caption: '${date.month}/${date.day} の引き落とし（${summary.isConfirmed ? '銀行確定' : '請求予定'}）',
              trailing: MoneyText(-summary.amount, signed: true, style: AppText.amountLarge),
              children: [
                if (details.isEmpty)
                  const EmptyState(icon: Icons.receipt_long_outlined, message: 'この請求に入る明細はまだありません')
                else
                  for (final (i, p) in details.indexed) ...[
                    if (i > 0) const Divider(),
                    AmountRow(
                      label: p.title,
                      caption: p.subtitle,
                      amount: -p.amount,
                      signed: true,
                      amountStyle: AppText.bodyBold,
                    ),
                  ],
                // 💡 カレンダーは定期を出さない。確認待ち・月末の見込みの額と違って見える理由を書く
                if (subscriptions > 0) ...[
                  const SizedBox(height: AppSpace.m),
                  Text('このカードで払う定期 ${yen(subscriptions)} も同じ日に落ちます（カレンダーには出していません）', style: AppText.caption),
                ],
              ],
            ));
  }

  // 種類ごとの色・形・読み上げ（色だけで区別しない。凡例と同じ）
  static ({Color color, MarkShape shape, String label}) _markStyle(DayMark m) => switch (m) {
        DayMark.shift => (color: AppColors.confirmed, shape: MarkShape.circle, label: 'シフト'),
        DayMark.income => (color: AppColors.income, shape: MarkShape.triangle, label: '給料日・入金'),
        DayMark.draw => (color: AppColors.expense, shape: MarkShape.square, label: '引き落とし'),
        DayMark.event => (color: AppColors.caution, shape: MarkShape.diamond, label: '予定'),
      };

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(calendarViewModelProvider);
    final vm = ref.read(calendarViewModelProvider.notifier);
    return Scaffold(
      appBar: AppBar(
        title: const Text('カレンダー'),
        actions: [
          if (!s.isToday) TextButton(style: backdropButton(context), onPressed: vm.selectToday, child: const Text('今日へ')),
          const SizedBox(width: AppSpace.xs),
        ],
      ),
      body: LayoutBuilder(builder: (context, c) {
        const bottom = EdgeInsets.only(bottom: 96); // ＋ ボタンで最後の行が隠れないように
        final calendar = _calendarCard(s, vm);
        final day = _dayContents(context, s, vm);
        if (c.maxWidth >= kWideLayoutWidth) {
          return Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1200),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(flex: 6, child: SingleChildScrollView(padding: bottom, child: calendar)),
                  Expanded(flex: 5, child: ListView(padding: bottom, children: day)),
                ],
              ),
            ),
          );
        }
        return ListView(padding: bottom, children: [calendar, ...day]);
      }),
      floatingActionButton: FloatingActionButton(
        heroTag: 'calendar_fab',
        tooltip: '追加',
        onPressed: () => showAddEntrySheet(context, s.selectedDay),
        child: const Icon(Icons.add),
      ),
    );
  }

  // ────── カレンダー ──────
  Widget _calendarCard(CalendarState s, CalendarViewModel vm) {
    // 💡 文字を大きくしたら、日の枠も高くする（印が数字に重ならないように）
    final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
    final rowHeight = 50.0 + (scale > 1 ? (scale - 1) * 24 : 0);
    Widget number(DateTime d, {Color? color, BoxDecoration? decoration, bool bold = false}) => Container(
          margin: const EdgeInsets.fromLTRB(4, 3, 4, 9),
          alignment: Alignment.center,
          decoration: decoration,
          child: Text('${d.day}',
              style: TextStyle(fontSize: 14, color: color, fontWeight: bold ? FontWeight.bold : FontWeight.normal)),
        );
    // 日曜・祝日は赤、土曜は青（曜日の見出しも同じ）
    Color colorOf(DateTime d) => d.weekday == DateTime.sunday || isJapaneseHoliday(d)
        ? AppColors.expense
        : d.weekday == DateTime.saturday
            ? AppColors.confirmed
            : AppColors.text;
    return Card(
      margin: const EdgeInsets.fromLTRB(AppSpace.m, 0, AppSpace.m, AppSpace.s),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(AppSpace.xs, 0, AppSpace.xs, AppSpace.m),
        child: Column(
          children: [
            TableCalendar(
              locale: 'ja_JP',
              firstDay: DateTime.utc(2020, 1, 1),
              lastDay: DateTime.utc(2030, 12, 31),
              focusedDay: s.focusedDay,
              calendarFormat: _calendarFormat,
              rowHeight: rowHeight,
              daysOfWeekHeight: 22 * (scale > 1 ? scale : 1),
              // 💡 縦の動きは画面全体のスクロールに渡す（横に払うと月が変わる）
              availableGestures: AvailableGestures.horizontalSwipe,
              // 💡 表示切替のボタンが英語（2 weeks など）だったので日本語にそろえる
              availableCalendarFormats: const {
                CalendarFormat.month: '月',
                CalendarFormat.twoWeeks: '2週間',
                CalendarFormat.week: '週',
              },
              onFormatChanged: (f) => setState(() => _calendarFormat = f),
              selectedDayPredicate: (d) => isSameDay(s.selectedDay, d),
              onDaySelected: (selectedDay, focusedDay) => vm.select(selectedDay, focused: focusedDay),
              // 💡 ページを変えたら表示している日を覚える（印をその月の前後で作り直す。家計データが変わっても元の月に戻らない）
              onPageChanged: vm.focus,
              // 💡 種類ごとに色を変えたポチ（ドット）を表示するため eventLoader は件数だけ返す
              eventLoader: (d) => s.marksOf(d).isEmpty ? const [] : const [true],
              headerStyle: HeaderStyle(
                titleTextStyle: AppText.title,
                leftChevronIcon: const Icon(Icons.chevron_left, color: AppColors.brandDeep, semanticLabel: '前へ'),
                rightChevronIcon: const Icon(Icons.chevron_right, color: AppColors.brandDeep, semanticLabel: '次へ'),
                formatButtonTextStyle: const TextStyle(fontSize: 13, color: AppColors.brandDeep),
                formatButtonDecoration: BoxDecoration(
                  border: Border.all(color: AppColors.outline),
                  borderRadius: BorderRadius.circular(AppRadius.m),
                ),
              ),
              calendarBuilders: CalendarBuilders(
                dowBuilder: (_, d) => Center(
                  child: ExcludeSemantics(
                    child: Text(_weekdays[d.weekday - 1],
                        style: TextStyle(
                            fontSize: 12,
                            color: switch (d.weekday) {
                              DateTime.sunday => AppColors.expense,
                              DateTime.saturday => AppColors.confirmed,
                              _ => AppColors.subtle,
                            })),
                  ),
                ),
                defaultBuilder: (_, d, _) => number(d, color: colorOf(d)),
                outsideBuilder: (_, d, _) => number(d, color: AppColors.subtle),
                todayBuilder: (_, d, _) => number(d,
                    color: AppColors.brandDeep,
                    bold: true,
                    decoration:
                        BoxDecoration(shape: BoxShape.circle, border: Border.all(color: AppColors.brand, width: 1.5))),
                selectedBuilder: (_, d, _) => number(d,
                    color: Colors.white,
                    bold: true,
                    decoration: const BoxDecoration(shape: BoxShape.circle, color: AppColors.brand)),
                markerBuilder: (context, d, events) {
                  final marks = [for (final m in s.marksOf(d)) _markStyle(m)];
                  if (marks.isEmpty) return null;
                  return Positioned(
                    bottom: 1,
                    child: Semantics(
                      label: '${d.month}月${d.day}日: ${marks.map((m) => m.label).join('・')}あり',
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          for (final m in marks)
                            Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 1),
                              child: Mark(color: m.color, shape: m.shape, size: 7),
                            ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
            const SizedBox(height: AppSpace.s),
            // 印の凡例
            Wrap(
              spacing: AppSpace.m,
              runSpacing: 2,
              alignment: WrapAlignment.center,
              children: [
                for (final m in DayMark.values)
                  LegendDot(
                      color: _markStyle(m).color, label: _markStyle(m).label, compact: true, shape: _markStyle(m).shape),
              ],
            ),
          ],
        ),
      ),
    );
  }

  // ────── 選んだ日 ──────
  List<Widget> _dayContents(BuildContext context, CalendarState s, CalendarViewModel vm) {
    final day = s.selectedDay;
    String time(DateTime t) => TimeOfDay.fromDateTime(t).format(context);
    return [
      GroupHeader(
        '${day.month}月${day.day}日（${_weekdays[day.weekday - 1]}）',
        caption: isJapaneseHoliday(day) ? '祝日' : null,
      ),
      if (s.dayIsEmpty)
        // 💡 空のときは、次にできることを出す
        EmptyState(
          icon: Icons.event_available_outlined,
          message: 'この日の予定はありません',
          actionLabel: 'この日に追加',
          onAction: () => showAddEntrySheet(context, day),
        ),
      for (final e in s.paydays)
        ItemCard(
          leading: const IconBadge(Icons.payments_outlined, color: AppColors.income, background: AppColors.incomeBg),
          title: e.workplaceName,
          caption: '給料日',
          trailing: MoneyText(e.amount, signed: true),
          onTap: () => _showPaydayDetail(context, e),
        ),
      for (final p in s.planned)
        ItemCard(
          leading: const IconBadge(Icons.savings_outlined, color: AppColors.income, background: AppColors.incomeBg),
          title: p.title,
          caption: p.monthly ? '予定入金 ・ 毎月${p.day}日' : '予定入金',
          trailing: MoneyText(p.amount, signed: true),
        ),
      for (final p in s.draws)
        ItemCard(
          leading: const IconBadge(Icons.credit_card, color: AppColors.expense, background: AppColors.expenseBg),
          title: p.cardName,
          caption: p.amount > 0
              ? '引き落とし（${p.isConfirmed ? '銀行確定' : '請求予定'}）'
              : p.isConfirmed
                  ? '引き落とし（銀行確定）'
                  : '引き落とし日（金額はまだ未確定）',
          trailing: p.amount > 0 ? MoneyText(-p.amount, signed: true) : null,
          onTap: () => _showCardPaymentDetail(context, p, day),
        ),
      for (final r in s.shifts)
        SwipeToDelete(
          itemKey: Key('shift_${r.id}'),
          onDelete: () => vm.removeShift(r.id),
          child: ItemCard(
            leading: SizedBox(width: 36, child: Center(child: ColorDot(r.colorValue))),
            title: r.workplace,
            caption: 'シフト ・ ${time(r.start)}〜${time(r.end)}\n${r.workHours.toStringAsFixed(1)}時間（休憩 ${r.breakMinutes}分）',
            trailing: MoneyText(r.earnings),
            // シフト編集ダイアログ（入力フォームは追加と共通）
            onTap: () => showShiftFormDialog(context, day: day, id: r.id),
          ),
        ),
      for (final e in s.events)
        SwipeToDelete(
          itemKey: Key('event_${e.id}'),
          onDelete: () => vm.removeEvent(e.id),
          child: ItemCard(
            leading: SizedBox(width: 36, child: Center(child: ColorDot(e.colorValue))),
            title: e.title,
            caption: [
              '予定',
              if (e.allDay)
                '終日'
              else if (e.start != null)
                '${time(e.start!)}〜${e.end != null ? time(e.end!) : ''}',
              if (e.location.isNotEmpty) e.location,
            ].join(' ・ '),
            action: e.notifies
                ? const Padding(
                    padding: EdgeInsets.only(right: AppSpace.m),
                    child: Icon(Icons.notifications_active_outlined,
                        size: 18, color: AppColors.subtle, semanticLabel: 'お知らせあり'),
                  )
                : null,
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => EventEditScreen(day: e.start ?? day, eventId: e.id)),
            ),
          ),
        ),
    ];
  }
}
