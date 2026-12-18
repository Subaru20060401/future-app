// 💡 カレンダーの画面（Phase 5-4b で ViewModel へ。lib/screens から移した）。
//   印・選んだ日の中身・引き落としの詳細は calendarViewModelProvider から受け取り、ここは並べるだけ（色・形・文言は View）。
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:table_calendar/table_calendar.dart';

import '../../../../domain/rules/date_keys.dart';
import '../../../../money_format.dart';
import '../../../../widgets/app_sheet.dart';
import '../../../../widgets/legend_dot.dart';
import '../../../../widgets/swipe_to_delete.dart';
import '../../../tokens.dart';
import '../../events/widgets/event_edit_screen.dart';
import '../../shifts/widgets/shift_sheets.dart';
import '../view_models/calendar_view_model.dart';

// 勤務先の色が無いとき（手動・消した勤務先）の色
const int _kNoWorkplaceColor = 0xFF42A5F5;

class CalendarScreen extends ConsumerStatefulWidget {
  const CalendarScreen({super.key});

  @override
  ConsumerState<CalendarScreen> createState() => _CalendarScreenState();
}

class _CalendarScreenState extends ConsumerState<CalendarScreen> {
  // 💡 表示の形（月・2 週間・週）はこの画面の中だけの状態。以前は切り替えのボタンが出ていても変わらなかった
  CalendarFormat _calendarFormat = CalendarFormat.month;

  void _showPaydayDetail(BuildContext context, PaydayRow e) {
    showAppSheet(context, (_) => Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('💰 給料日 詳細', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
            const SizedBox(height: 16),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Container(
                  width: 14,
                  height: 14,
                  decoration: BoxDecoration(color: Color(e.colorValue), shape: BoxShape.circle)),
              title: Text(e.workplaceName, style: const TextStyle(fontWeight: FontWeight.bold)),
              subtitle: Text('締日: ${e.closingLabel} / 給料日: ${e.paydayDay}日'),
            ),
            const Divider(),
            _detailRow('入金予定額', yen(e.amount), Colors.green),
            _detailRow('給料日', '${e.date.year}年${e.date.month}月${e.date.day}日', Colors.black87),
          ],
        ),
      ),
    );
  }

  // 💡 引き落としの中身。並べる明細の合計は見出しの額と一致する（domain の cardBillDetailOnDay）
  void _showCardPaymentDetail(BuildContext context, DrawRow summary, DateTime date) {
    final details = ref.read(calendarViewModelProvider.notifier).drawDetailOf(summary.cardName);
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (_) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.5,
        maxChildSize: 0.85,
        builder: (_, scrollCtrl) => Padding(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(child: Text('💳 ${summary.cardName}',
                      style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold))),
                  Text(yen(-(summary.amount)),
                      style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Colors.red)),
                ],
              ),
              Text(summary.isConfirmed ? '銀行確定  ${date.month}/${date.day}' : '請求予定  ${date.month}/${date.day}引き落とし',
                  style: const TextStyle(color: Colors.black54, fontSize: 13)),
              const Divider(height: 16),
              Expanded(
                child: details.isEmpty
                    ? const Padding(
                        padding: EdgeInsets.only(top: 8),
                        child: Text('この請求に入る明細はまだありません',
                            style: TextStyle(color: AppColors.subtle, fontSize: 13)),
                      )
                    : ListView.builder(
                        controller: scrollCtrl,
                        itemCount: details.length,
                        itemBuilder: (_, i) {
                          final p = details[i];
                          return ListTile(
                            contentPadding: EdgeInsets.zero,
                            dense: true,
                            title: Text(p.title, style: const TextStyle(fontSize: 13)),
                            subtitle: Text(p.subtitle,
                                style: const TextStyle(fontSize: 11, color: AppColors.subtle)),
                            trailing: Text(yen(-(p.amount)),
                                style: const TextStyle(color: Colors.red, fontSize: 13, fontWeight: FontWeight.bold)),
                          );
                        },
                      ),
              ),
              const SizedBox(height: 16),
            ],
          ),
        ),
      ),
    );
  }

  Widget _detailRow(String label, String value, Color color) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Expanded(child: Text(label, style: const TextStyle(color: Colors.black54))),
          Text(value, style: TextStyle(fontWeight: FontWeight.bold, color: color)),
        ],
      ),
    );
  }

  // 種類ごとの色・形・読み上げ（色だけで区別しない。凡例と同じ）
  static ({Color color, MarkShape shape, String label}) _markStyle(DayMark m) => switch (m) {
        DayMark.shift => (color: Colors.blueAccent, shape: MarkShape.circle, label: 'シフト'),
        DayMark.income => (color: const Color(0xFF2E9E5B), shape: MarkShape.triangle, label: '給料日・入金'),
        DayMark.draw => (color: Colors.redAccent, shape: MarkShape.square, label: '引き落とし'),
        DayMark.event => (color: Colors.orange, shape: MarkShape.diamond, label: '予定'),
      };

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(calendarViewModelProvider);
    final vm = ref.read(calendarViewModelProvider.notifier);
    final day = s.selectedDay;
    final selectedKey = dayKey(day);

    return Scaffold(
      appBar: AppBar(title: const Text('カレンダー')),
      body: Column(
        children: [
          TableCalendar(
            locale: 'ja_JP',
            firstDay: DateTime.utc(2020, 1, 1),
            lastDay: DateTime.utc(2030, 12, 31),
            focusedDay: s.focusedDay,
            calendarFormat: _calendarFormat,
            // 💡 表示切替のボタンが英語（2 weeks など）だったので日本語にそろえる
            availableCalendarFormats: const {
              CalendarFormat.month: '月',
              CalendarFormat.twoWeeks: '2週間',
              CalendarFormat.week: '週',
            },
            onFormatChanged: (f) => setState(() => _calendarFormat = f),
            selectedDayPredicate: (d) => isSameDay(day, d),
            onDaySelected: (selectedDay, focusedDay) => vm.select(selectedDay, focused: focusedDay),
            // 💡 ページを変えたら表示している日を覚える（印をその月の前後で作り直す。家計データが変わっても元の月に戻らない）
            onPageChanged: vm.focus,
            // 💡 種類ごとに色を変えたポチ（ドット）を表示するため eventLoader は件数だけ返す
            eventLoader: (d) => s.marksOf(d).isEmpty ? const [] : const [true],
            calendarBuilders: CalendarBuilders(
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
                            padding: const EdgeInsets.symmetric(horizontal: 0.8),
                            child: Mark(color: m.color, shape: m.shape),
                          ),
                      ],
                    ),
                  ),
                );
              },
            ),
            calendarStyle: const CalendarStyle(
              selectedDecoration: BoxDecoration(color: Colors.pink, shape: BoxShape.circle),
              todayDecoration: BoxDecoration(color: Colors.pinkAccent, shape: BoxShape.circle),
            ),
          ),
          // ドットの凡例
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            child: Wrap(
              spacing: 12,
              runSpacing: 2,
              alignment: WrapAlignment.center,
              children: const [
                LegendDot(color: Colors.blueAccent, label: 'シフト', compact: true),
                LegendDot(
                    color: Color(0xFF2E9E5B), label: '給料日', compact: true, shape: MarkShape.triangle),
                LegendDot(
                    color: Colors.redAccent, label: '引き落とし', compact: true, shape: MarkShape.square),
                LegendDot(color: Colors.orange, label: '予定', compact: true, shape: MarkShape.diamond),
              ],
            ),
          ),
          const Divider(),
          Expanded(
            child: s.dayIsEmpty
                // 💡 空のときは、次にできることを出す
                ? Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          '${day.month}月${day.day}日の予定はありません',
                          style: const TextStyle(color: Colors.black54),
                        ),
                        const SizedBox(height: 8),
                        OutlinedButton.icon(
                          onPressed: () => showAddEntrySheet(context, day),
                          icon: const Icon(Icons.add, size: 18),
                          label: const Text('この日に追加'),
                        ),
                      ],
                    ),
                  )
                : ListView(
                    padding: const EdgeInsets.all(10),
                    children: [
                      // ── 給料日 ──
                      if (s.paydays.isNotEmpty) ...[
                        const Text('💰 給料日', style: TextStyle(fontWeight: FontWeight.bold, color: Colors.green)),
                        ...s.paydays.map((e) => Card(
                              color: Colors.green[50],
                              child: ListTile(
                                leading: Container(
                                  width: 12,
                                  height: 12,
                                  decoration: BoxDecoration(color: Color(e.colorValue), shape: BoxShape.circle),
                                ),
                                title: Text(e.workplaceName),
                                subtitle: const Text('給料日'),
                                trailing: Text(yen(e.amount),
                                    style: const TextStyle(color: Colors.green, fontWeight: FontWeight.bold)),
                                onTap: () => _showPaydayDetail(context, e),
                              ),
                            )),
                        const SizedBox(height: 6),
                      ],
                      // ── 予定入金 ──
                      if (s.planned.isNotEmpty) ...[
                        const Text('📥 予定入金', style: TextStyle(fontWeight: FontWeight.bold, color: Colors.green)),
                        ...s.planned.map((p) => Card(
                              color: Colors.green[50],
                              child: ListTile(
                                leading: const Icon(Icons.event_available, color: Colors.green, size: 18),
                                title: Text(p.title),
                                subtitle: Text(p.monthly ? '毎月${p.day}日' : '入金予定'),
                                trailing: Text(yen(p.amount, signed: true),
                                    style: const TextStyle(color: Colors.green, fontWeight: FontWeight.bold)),
                              ),
                            )),
                        const SizedBox(height: 6),
                      ],
                      // ── 引き落とし日（カード別集約） ──
                      if (s.draws.isNotEmpty) ...[
                        const Text('💳 引き落とし', style: TextStyle(fontWeight: FontWeight.bold, color: Colors.red)),
                        ...s.draws.map((p) => Card(
                              color: Colors.red[50],
                              child: ListTile(
                                leading: const Icon(Icons.credit_card, color: Colors.red, size: 18),
                                title: Text(p.cardName),
                                subtitle: Text(p.isConfirmed
                                    ? '銀行確定'
                                    : p.amount > 0
                                        ? '請求予定'
                                        : '引き落とし日（金額はまだ未確定）'),
                                trailing: p.amount > 0
                                    ? Text(yen(-(p.amount)),
                                        style: const TextStyle(color: Colors.red, fontWeight: FontWeight.bold))
                                    : const Text('—', style: TextStyle(color: AppColors.subtle)),
                                onTap: () => _showCardPaymentDetail(context, p, day),
                              ),
                            )),
                        const SizedBox(height: 6),
                      ],
                      if (s.shifts.isNotEmpty)
                        const Text('💼 シフト', style: TextStyle(fontWeight: FontWeight.bold, color: Colors.blue)),
                      for (final r in s.shifts)
                        SwipeToDelete(
                          itemKey: Key('shift_${selectedKey}_${r.index}'),
                          onDelete: () => vm.removeShift(r.index),
                          child: Card(
                            child: ListTile(
                              leading: Container(
                                width: 12,
                                height: 12,
                                decoration: BoxDecoration(
                                  color: Color(r.colorValue ?? _kNoWorkplaceColor),
                                  shape: BoxShape.circle,
                                ),
                              ),
                              title: Text(r.workplace),
                              subtitle: Text(
                                  '${TimeOfDay.fromDateTime(r.start).format(context)}〜${TimeOfDay.fromDateTime(r.end).format(context)}  (${r.workHours.toStringAsFixed(1)}h / 休憩${r.breakMinutes}分)'),
                              trailing: Text(yen(r.earnings)),
                              // シフト編集ダイアログ（入力フォームは追加と共通）
                              onTap: () => showShiftFormDialog(context, day: day, index: r.index),
                            ),
                          ),
                        ),
                      const SizedBox(height: 10),
                      if (s.events.isNotEmpty)
                        const Text('📅 予定', style: TextStyle(fontWeight: FontWeight.bold, color: Colors.orange)),
                      for (final e in s.events) _eventTile(context, e, selectedKey, day),
                    ],
                  ),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton(
        heroTag: 'calendar_fab',
        onPressed: () => showAddEntrySheet(context, day),
        backgroundColor: Colors.pink,
        child: const Icon(Icons.add, color: Colors.white),
      ),
    );
  }

  Widget _eventTile(BuildContext context, EventRow e, String selectedKey, DateTime day) {
    final timeText = e.allDay
        ? '終日'
        : (e.start != null
            ? '${TimeOfDay.fromDateTime(e.start!).format(context)}'
                '〜${e.end != null ? TimeOfDay.fromDateTime(e.end!).format(context) : ''}'
            : '');
    final sub = [
      if (timeText.isNotEmpty) timeText,
      if (e.location.isNotEmpty) e.location,
    ].join('  ');
    return SwipeToDelete(
      itemKey: Key('event_${selectedKey}_${e.index}'),
      onDelete: () => ref.read(calendarViewModelProvider.notifier).removeEvent(e.index),
      child: Card(
        child: ListTile(
          leading: Container(
            width: 12,
            height: 12,
            decoration: BoxDecoration(color: Color(e.colorValue), shape: BoxShape.circle),
          ),
          title: Text(e.title),
          subtitle: sub.isNotEmpty ? Text(sub) : null,
          trailing: e.notifies ? const Icon(Icons.notifications_active, size: 16, color: Colors.grey) : null,
          onTap: () => Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => EventEditScreen(day: e.start ?? day, eventId: e.id)),
          ),
        ),
      ),
    );
  }
}
