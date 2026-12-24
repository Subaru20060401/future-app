// 💡 カレンダーの画面の ViewModel（Phase 5-4b）。
//   ・日の印（シフト・給料日と入金・引き落とし・予定）は、表示している月の前後の日だけをまとめて作る
//     （以前は 1 日の表示ごとに印を 2 回ずつ計算し、給料日は 1 日ごとに 6 か月分の給料を計算していた）
//   ・選んだ日の中身（給料日・予定入金・引き落とし・シフト・予定）と、引き落としの詳細（合計は見出しの額と一致。domain の
//     cardBillDetailOnDay）。額・日付の決まりは予想と同じ domain の計算から受け取る（画面は計算しない）
//   ・選んだ日・表示している日はここが持つ（家計データが変わっても選んだ日のまま）
//   ・シフト・予定を消すのはカレンダーにも書くので calendarLinkedActionsProvider
import 'package:flutter/foundation.dart' show immutable, listEquals, mapEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/providers.dart';
import '../../../../app/undo.dart';
import '../../../../domain/household/household_calc.dart';
import '../../../../domain/models/models.dart';
import '../../../../domain/rules/date_keys.dart';

/// 日の印の種類（並びは表示の順。色と形は View が決める）
enum DayMark { shift, income, draw, event }

/// 給料日の行
@immutable
class PaydayRow {
  const PaydayRow({
    required this.workplaceName,
    required this.colorValue,
    required this.amount,
    required this.date,
    required this.closingLabel,
    required this.paydayDay,
  });

  final String workplaceName;
  final int colorValue;
  final int amount;
  final DateTime date;

  /// 締め日（「月末」か「15日」）
  final String closingLabel;
  final int paydayDay;

  @override
  bool operator ==(Object other) =>
      other is PaydayRow &&
      other.workplaceName == workplaceName &&
      other.colorValue == colorValue &&
      other.amount == amount &&
      other.date == date &&
      other.closingLabel == closingLabel &&
      other.paydayDay == paydayDay;

  @override
  int get hashCode => Object.hash(workplaceName, colorValue, amount, date, closingLabel, paydayDay);
}

/// 予定入金の行
@immutable
class PlannedIncomeRow {
  const PlannedIncomeRow({required this.title, required this.amount, required this.monthly, required this.day});

  final String title;
  final int amount;
  final bool monthly;
  final int day;

  @override
  bool operator ==(Object other) =>
      other is PlannedIncomeRow &&
      other.title == title &&
      other.amount == amount &&
      other.monthly == monthly &&
      other.day == day;

  @override
  int get hashCode => Object.hash(title, amount, monthly, day);
}

/// 引き落とし（カードごと）の行
@immutable
class DrawRow {
  const DrawRow({required this.cardName, required this.amount, required this.isConfirmed});

  final String cardName;
  final int amount;
  final bool isConfirmed;

  @override
  bool operator ==(Object other) =>
      other is DrawRow && other.cardName == cardName && other.amount == amount && other.isConfirmed == isConfirmed;

  @override
  int get hashCode => Object.hash(cardName, amount, isConfirmed);
}

/// シフトの行（編集・削除は [id] で。⚠️ 「何番目か」で消すと、間に並びが変わったときに別のシフトを消す）
@immutable
class ShiftRow {
  const ShiftRow({
    required this.id,
    required this.workplace,
    required this.colorValue,
    required this.start,
    required this.end,
    required this.workHours,
    required this.breakMinutes,
    required this.earnings,
  });

  final String id;
  final String workplace;

  /// 勤務先の色。勤務先が無い（手動・消した）ときは null（色は View が決める）
  final int? colorValue;
  final DateTime start;
  final DateTime end;
  final double workHours;
  final int breakMinutes;
  final int earnings;

  @override
  bool operator ==(Object other) =>
      other is ShiftRow &&
      other.id == id &&
      other.workplace == workplace &&
      other.colorValue == colorValue &&
      other.start == start &&
      other.end == end &&
      other.workHours == workHours &&
      other.breakMinutes == breakMinutes &&
      other.earnings == earnings;

  @override
  int get hashCode => Object.hash(id, workplace, colorValue, start, end, workHours, breakMinutes, earnings);
}

/// 予定の行（その日の何番目か＝削除に使う。編集は ID で開く）
@immutable
class EventRow {
  const EventRow({
    required this.id,
    required this.title,
    required this.allDay,
    required this.start,
    required this.end,
    required this.location,
    required this.colorValue,
    required this.notifies,
  });

  final String id;
  final String title;
  final bool allDay;
  final DateTime? start;
  final DateTime? end;
  final String location;
  final int colorValue;
  final bool notifies;

  @override
  bool operator ==(Object other) =>
      other is EventRow &&
      other.id == id &&
      other.title == title &&
      other.allDay == allDay &&
      other.start == start &&
      other.end == end &&
      other.location == location &&
      other.colorValue == colorValue &&
      other.notifies == notifies;

  @override
  int get hashCode => Object.hash(id, title, allDay, start, end, location, colorValue, notifies);
}

/// 引き落としの詳細の 1 行
typedef DrawDetailRow = ({String title, String subtitle, int amount});

@immutable
class CalendarState {
  const CalendarState({
    required this.focusedDay,
    required this.selectedDay,
    required this.isToday,
    required this.marks,
    required this.paydays,
    required this.planned,
    required this.draws,
    required this.shifts,
    required this.events,
  });

  final DateTime focusedDay;
  final DateTime selectedDay;

  /// 今日を選んで、今日の月を表示している（「今日へ戻る」を出さない）
  final bool isToday;

  /// 表示している月の前後の日の印（キーは日のキー "yyyy-MM-dd"。印の無い日は入れない）
  final Map<String, List<DayMark>> marks;

  // 選んだ日の中身
  final List<PaydayRow> paydays;
  final List<PlannedIncomeRow> planned;
  final List<DrawRow> draws;
  final List<ShiftRow> shifts;
  final List<EventRow> events;

  bool get dayIsEmpty =>
      paydays.isEmpty && planned.isEmpty && draws.isEmpty && shifts.isEmpty && events.isEmpty;

  List<DayMark> marksOf(DateTime day) => marks[dayKey(day)] ?? const [];

  @override
  bool operator ==(Object other) =>
      other is CalendarState &&
      other.focusedDay == focusedDay &&
      other.selectedDay == selectedDay &&
      other.isToday == isToday &&
      mapEquals(other.marks.map((k, v) => MapEntry(k, v.join(','))), marks.map((k, v) => MapEntry(k, v.join(',')))) &&
      listEquals(other.paydays, paydays) &&
      listEquals(other.planned, planned) &&
      listEquals(other.draws, draws) &&
      listEquals(other.shifts, shifts) &&
      listEquals(other.events, events);

  @override
  int get hashCode => Object.hash(
        focusedDay,
        selectedDay,
        isToday,
        Object.hashAll(marks.keys),
        Object.hashAll(paydays),
        Object.hashAll(planned),
        Object.hashAll(draws),
        Object.hashAll(shifts),
        Object.hashAll(events),
      );
}

/// 画面を閉じたら捨てる（選んだ日は開き直すと今日に戻る。以前の画面と同じ）
final calendarViewModelProvider =
    NotifierProvider.autoDispose<CalendarViewModel, CalendarState>(CalendarViewModel.new);

class CalendarViewModel extends Notifier<CalendarState> {
  // 💡 家計データが変わって build が走り直しても、選んだ日・表示している日は保つ（Notifier は作り直されない）
  DateTime? _focused;
  DateTime? _selected;

  static DateTime _dayOf(DateTime d) => DateTime(d.year, d.month, d.day);

  @override
  CalendarState build() {
    final calc = ref.watch(householdCalcProvider);
    _focused ??= _dayOf(calc.now);
    _selected ??= _focused;
    return _stateOf(calc);
  }

  /// 日を選ぶ（表示している日も合わせる）
  void select(DateTime day, {DateTime? focused}) {
    _selected = _dayOf(day);
    _focused = _dayOf(focused ?? day);
    state = _stateOf(ref.read(householdCalcProvider));
  }

  /// 今日を選び、今日の月に戻す
  void selectToday() => select(ref.read(householdCalcProvider).now);

  /// 表示している月（ページ）を変えた。印をその前後の日で作り直す
  void focus(DateTime focused) {
    final f = _dayOf(focused);
    if (f == _focused) return;
    _focused = f;
    state = _stateOf(ref.read(householdCalcProvider));
  }

  /// 選んだ日の、そのカードの引き落としの中身（合計は見出しの額と一致）
  List<DrawDetailRow> drawDetailOf(String cardName) =>
      ref.read(householdCalcProvider).forecast.cardBillDetailOnDay(cardName, _selected!);

  /// 同じ日に一緒に落ちるが、カレンダーの額には入れていないカード払いの定期（無ければ 0）
  int subscriptionsBeside(String cardName) =>
      ref.read(householdCalcProvider).forecast.cardSubscriptionsBesideBillOnDay(cardName, _selected!);

  /// 選んだ日のシフトを消す（カレンダーの予定も消す）
  void removeShift(String id) {
    final day = dayKey(_selected!);
    final list = ref.read(householdCalcProvider).shifts[day] ?? const <ShiftData>[];
    final i = list.indexWhere((s) => s.id == id);
    if (i < 0) return;
    ref.read(undoProvider.notifier).offer('「${list[i].workplace}」のシフトを削除しました',
        () => ref.read(calendarLinkedActionsProvider).removeShift(day, i));
  }

  /// 選んだ日の予定を消す（カレンダーの予定も消す）
  void removeEvent(String id) {
    final day = dayKey(_selected!);
    final list = ref.read(householdCalcProvider).events[day] ?? const <EventData>[];
    final i = list.indexWhere((e) => e.id == id);
    if (i < 0) return;
    ref.read(undoProvider.notifier).offer(
        '「${list[i].title}」を削除しました', () => ref.read(calendarLinkedActionsProvider).removeEvent(day, i));
  }

  CalendarState _stateOf(HouseholdCalc calc) {
    final focused = _focused!;
    final selected = _selected!;
    return CalendarState(
      focusedDay: focused,
      selectedDay: selected,
      isToday: selected == _dayOf(calc.now) && focused.year == calc.now.year && focused.month == calc.now.month,
      marks: _marksAround(calc, focused),
      paydays: [
        for (final e in calc.income.paydaysOnDay(selected))
          PaydayRow(
            workplaceName: e.workplace.name,
            colorValue: e.workplace.colorValue,
            amount: e.amount,
            date: e.date,
            closingLabel: e.workplace.isEndOfMonthClosing ? '月末' : '${e.workplace.closingDay}日',
            paydayDay: e.workplace.paydayDay,
          ),
      ],
      planned: [
        for (final p in calc.income.plannedIncomesOnDay(selected))
          PlannedIncomeRow(title: p.title, amount: p.amount, monthly: p.monthly, day: p.date.day),
      ],
      draws: [
        for (final d in calc.forecast.cardPaymentSummaryOnDay(selected))
          DrawRow(cardName: d.cardName, amount: d.amount, isConfirmed: d.isConfirmed),
      ],
      shifts: [
        for (final s in calc.shifts[dayKey(selected)] ?? const <ShiftData>[])
          ShiftRow(
            id: s.id,
            workplace: s.workplace,
            colorValue: calc.income.workplaceById(s.workplaceId)?.colorValue,
            start: s.start,
            end: s.end,
            workHours: s.workHours,
            breakMinutes: s.breakMinutes,
            earnings: s.earnings,
          ),
      ],
      events: [
        for (final e in calc.events[dayKey(selected)] ?? const <EventData>[])
          EventRow(
            id: e.id,
            title: e.title,
            allDay: e.allDay,
            start: e.start,
            end: e.end,
            location: e.location,
            colorValue: e.colorValue,
            notifies: e.notifyMinutesBefore != null,
          ),
      ],
    );
  }

  // 💡 表示している月の 7 日前〜月末の 14 日後（週・2 週の表示と、月の表示の前後の週を含む）
  Map<String, List<DayMark>> _marksAround(HouseholdCalc calc, DateTime focused) {
    final first = DateTime(focused.year, focused.month, 1);
    final last = DateTime(focused.year, focused.month + 1, 0);
    final days = [
      for (var d = DateTime(first.year, first.month, first.day - 7);
          !d.isAfter(DateTime(last.year, last.month, last.day + 14));
          d = DateTime(d.year, d.month, d.day + 1))
        d,
    ];
    final paydays = calc.income.paydaysOnDays(days);
    final out = <String, List<DayMark>>{};
    for (final d in days) {
      final key = dayKey(d);
      final marks = [
        if ((calc.shifts[key] ?? const []).isNotEmpty) DayMark.shift,
        if (paydays[d]!.isNotEmpty || calc.income.plannedIncomesOnDay(d).isNotEmpty) DayMark.income,
        if (calc.forecast.cardPaymentSummaryOnDay(d).isNotEmpty) DayMark.draw,
        if ((calc.events[key] ?? const []).isNotEmpty) DayMark.event,
      ];
      if (marks.isNotEmpty) out[key] = marks;
    }
    return out;
  }
}
