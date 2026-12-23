// 💡 Phase 5-4b の ViewModel（カレンダー・シフトの入力・履歴から追加・繰り返しシフト）。期待値は手で計算した値。
//   今日＝2026-12-18（金）。カレンダーへの書き出しを伴う操作は偽物（RecordingCalendarActions）に差し替えて、渡した値を見る。
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/app/providers.dart';
import 'package:my_counter_app/app/undo.dart';
import '../../support/household_harness.dart';
import 'package:my_counter_app/ui/features/calendar/view_models/calendar_view_model.dart';
import 'package:my_counter_app/ui/features/shifts/view_models/recurring_shift_view_model.dart';
import 'package:my_counter_app/ui/features/shifts/view_models/shift_form_view_model.dart';
import 'package:my_counter_app/ui/features/shifts/view_models/shift_templates_view_model.dart';

import '../../support/recording_calendar_actions.dart';
import '../../support/test_app.dart';

final cafe = Workplace(id: 'w1', name: 'カフェ', colorValue: 0xFF123456, wagePeriods: [WagePeriod(hourlyWage: 1000)]);
final book = Workplace(
  id: 'w2',
  name: '本屋',
  colorValue: 0xFF654321,
  wagePeriods: [
    WagePeriod(hourlyWage: 1200),
    WagePeriod(hourlyWage: 1300, effectiveFrom: DateTime(2027, 1, 1)),
  ],
);

/// 架空の家計データ（今日＝2026-12-18）
Future<HouseholdHarness> data() async {
  final app = await fixedApp(kTestNow);
  app.shiftRepository.addWorkplace(cafe);
  app.shiftRepository.addWorkplace(book);
  // 12/3 カフェ 10:00〜15:00（休憩なし・時給 1,000）＝ 5 時間 × 1,000 ＝ 5,000 円
  addShift(app, shiftAt(cafe, DateTime(2026, 12, 3, 10), DateTime(2026, 12, 3, 15)));
  // カード A（26 日払い・月末締め）: 11 月の利用 6,000 ＋ 手入力 1,500 ＝ 12 月の請求 7,500。
  //   12/26 は土曜なので 12/28（月）に落ちる
  app.cardPaymentDays['A'] = 26;
  app.payments.addAll([
    usage('A', 6000, DateTime(2026, 11, 10, 12), id: 'a1', note: 'お店'),
    Payment(id: 'a2', cardName: 'A', amount: 1500, paymentDate: DateTime(2026, 11, 20), source: PaymentSource.manual),
  ]);
  // 12/18 の予定、12/20 の予定入金
  app.events['2026-12-18'] = [
    EventData(id: 'e1', title: '歯医者', start: DateTime(2026, 12, 18, 14), end: DateTime(2026, 12, 18, 15)),
  ];
  app.plannedIncomes.add(PlannedIncome(id: 'p1', title: 'お祝い', amount: 10000, date: DateTime(2026, 12, 20)));
  app.store.debugBumpRevision();
  return app;
}

ProviderContainer withActions(HouseholdHarness app, RecordingCalendarActions actions) {
  final c = ProviderContainer(
    retry: noAutomaticRetry,
    overrides: [householdSessionProvider.overrideWithValue(app.session), calendarLinkedActionsProvider.overrideWithValue(actions)],
  );
  addTearDown(c.dispose);
  return c;
}

void main() {
  group('カレンダー', () {
    test('最初は今日を選び、表示している月の前後の日に印を付ける', () async {
      final app = await data();
      final c = withActions(app, RecordingCalendarActions());
      c.listen(calendarViewModelProvider, (_, _) {});
      final s = c.read(calendarViewModelProvider);
      expect(s.selectedDay, DateTime(2026, 12, 18));
      expect(s.focusedDay, DateTime(2026, 12, 18));
      // 印: 11/26 引き落とし日（10 月の利用は無いので 0 円。設定したカードは引落日だけでも出す）、12/3 シフト、
      // 12/18 予定、12/20 予定入金、12/28 引き落とし。それ以外の日は入れない
      // （カフェの 12 月の給料日は 1/25、A の 1 月の引落は 1/26。どちらも表示している 11/24〜1/14 の外）
      expect(s.marks, {
        '2026-11-26': [DayMark.draw],
        '2026-12-03': [DayMark.shift],
        '2026-12-18': [DayMark.event],
        '2026-12-20': [DayMark.income],
        '2026-12-28': [DayMark.draw],
      });
      // 選んだ日（12/18）の中身は予定だけ
      expect(s.events.single.title, '歯医者');
      expect(s.events.single.notifies, isFalse);
      expect(s.shifts, isEmpty);
      expect(s.draws, isEmpty);
      expect(s.dayIsEmpty, isFalse);
    });

    test('日を選ぶと中身が変わり、引き落としの詳細の合計は見出しの額と同じ', () async {
      final app = await data();
      final c = withActions(app, RecordingCalendarActions());
      c.listen(calendarViewModelProvider, (_, _) {});
      final vm = c.read(calendarViewModelProvider.notifier);

      vm.select(DateTime.utc(2026, 12, 3)); // TableCalendar は UTC の日を渡す
      var s = c.read(calendarViewModelProvider);
      expect(s.selectedDay, DateTime(2026, 12, 3));
      final shift = s.shifts.single;
      expect((shift.id, shift.workplace, shift.colorValue, shift.workHours, shift.earnings),
          (app.shifts['2026-12-03']!.single.id, 'カフェ', 0xFF123456, 5.0, 5000));

      vm.select(DateTime(2026, 12, 28));
      s = c.read(calendarViewModelProvider);
      expect(s.draws, [const DrawRow(cardName: 'A', amount: 7500, isConfirmed: false)]);
      // 明細: 利用 6,000（メモ「お店」）＋ 手動 1,500 ＝ 7,500（大きい順）
      expect([for (final d in vm.drawDetailOf('A')) (d.title, d.amount)], [('お店', 6000), ('手動', 1500)]);

      vm.select(DateTime(2026, 12, 20));
      s = c.read(calendarViewModelProvider);
      expect(s.planned, [const PlannedIncomeRow(title: 'お祝い', amount: 10000, monthly: false, day: 20)]);

      vm.select(DateTime(2026, 12, 19));
      expect(c.read(calendarViewModelProvider).dayIsEmpty, isTrue);
    });

    test('ページを変えると、その月の前後で印を作り直す（選んだ日はそのまま）', () async {
      final app = await data();
      final c = withActions(app, RecordingCalendarActions());
      c.listen(calendarViewModelProvider, (_, _) {});
      c.read(calendarViewModelProvider.notifier).focus(DateTime(2027, 1, 1));
      final s = c.read(calendarViewModelProvider);
      expect(s.selectedDay, DateTime(2026, 12, 18));
      // 1 月の表示（12/25〜2/14）: 12/28 の引き落とし、1/25（月）にカフェの 12 月分の給料 5,000
      expect(s.marks['2027-01-25'], [DayMark.income]);
      expect(s.marks['2026-12-28'], [DayMark.draw]);
      expect(s.marks.containsKey('2026-12-03'), isFalse); // 表示の外
      c.read(calendarViewModelProvider.notifier).select(DateTime(2027, 1, 25));
      final p = c.read(calendarViewModelProvider).paydays.single;
      expect((p.workplaceName, p.amount, p.date, p.closingLabel, p.paydayDay), ('カフェ', 5000, DateTime(2027, 1, 25), '月末', 25));
    });

    test('家計データが変わっても選んだ日のまま。消すのはカレンダーにも書く窓口を通す', () async {
      final app = await data();
      final actions = RecordingCalendarActions();
      final c = withActions(app, actions);
      c.listen(calendarViewModelProvider, (_, _) {});
      final vm = c.read(calendarViewModelProvider.notifier);
      vm.select(DateTime(2026, 12, 3));
      app.shiftRepository.addShift(DateTime(2026, 12, 3), shiftAt(book, DateTime(2026, 12, 3, 18), DateTime(2026, 12, 3, 20)));
      final s = c.read(calendarViewModelProvider);
      expect(s.selectedDay, DateTime(2026, 12, 3));
      expect([for (final r in s.shifts) r.workplace], ['カフェ', '本屋']);
      app.calendarItemRepository.upsertEvent(EventData(id: 'e2', title: '面接', start: DateTime(2026, 12, 3, 9), end: DateTime(2026, 12, 3, 10)));
      vm.removeShift(s.shifts[1].id);
      vm.removeEvent('e2');
      expect(actions.calls, ['removeShift:2026-12-03:1', 'removeEvent:2026-12-03:0']);
    });

    // ⚠️ 以前は「何番目か」で消していた。左へずらして「削除」を出している間に取り込みで並びが変わると、別のシフトを消していた
    test('「削除」を出している間に並びが変わっても、出していたものを消す。もう無ければ何も消さない', () async {
      final app = await data();
      final actions = RecordingCalendarActions();
      final c = withActions(app, actions);
      c.listen(calendarViewModelProvider, (_, _) {});
      final vm = c.read(calendarViewModelProvider.notifier)..select(DateTime(2026, 12, 3));
      final opened = c.read(calendarViewModelProvider).shifts.single.id;
      app.store.transact('取り込み', (tx) {
        tx.data.shifts['2026-12-03'] = [shiftAt(book, DateTime(2026, 12, 3, 8), DateTime(2026, 12, 3, 9)), ...tx.data.shifts['2026-12-03']!];
      });
      vm.removeShift(opened);
      expect(actions.calls, ['removeShift:2026-12-03:1']);
      app.store.transact('取り込み', (tx) => tx.data.shifts['2026-12-03']!.removeLast());
      vm.removeShift(opened);
      vm.removeEvent('無い');
      expect(actions.calls, hasLength(1));
    });
  });

  group('シフトの入力', () {
    test('新規の最初の値・勤務先を選び直したときの時給（その日の給料の期間）', () async {
      final app = await data();
      final c = withActions(app, RecordingCalendarActions());
      final args = (day: DateTime(2026, 12, 31), id: null);
      c.listen(shiftFormViewModelProvider(args), (_, _) {});
      final s = c.read(shiftFormViewModelProvider(args));
      expect(s.isNew, isTrue);
      expect(s.initial, const ShiftDraft(
        workplaceId: 'w1',
        manualName: 'バイト',
        hourlyWage: 1000,
        breakMinutes: 60,
        start: (hour: 9, minute: 0),
        end: (hour: 17, minute: 0),
      ));
      final vm = c.read(shiftFormViewModelProvider(args).notifier);
      expect(vm.wageFor('w2'), 1200); // 12/31 はまだ 1,300 円の期間（1/1〜）の前
      expect(vm.wageFor(null), isNull);
      final jan = (day: DateTime(2027, 1, 4), id: null);
      c.listen(shiftFormViewModelProvider(jan), (_, _) {});
      expect(c.read(shiftFormViewModelProvider(jan).notifier).wageFor('w2'), 1300);
    });

    test('編集するシフトがもう無ければ保存しない', () async {
      final app = await data();
      final actions = RecordingCalendarActions();
      final c = withActions(app, actions);
      final args = (day: DateTime(2026, 12, 3), id: '無い');
      c.listen(shiftFormViewModelProvider(args), (_, _) {});
      expect(c.read(shiftFormViewModelProvider(args)).found, isFalse);
      c.read(shiftFormViewModelProvider(args).notifier).save(c.read(shiftFormViewModelProvider(args)).initial);
      expect(actions.calls, isEmpty);
    });

    // 💡 GPT 再レビュー R2 の横断確認で見つけた: 以前は「何番目か」だけで書き換えていて、同じ番目に来た別のシフトを上書きした
    test('編集を開いている間に並びが変わっても、開いたシフトを書き換える。消えていたら何もせず理由を返す', () async {
      final app = await data();
      final day = DateTime(2026, 12, 14);
      ShiftData at(String name, int hour) => ShiftData(
          workplace: name, hourlyWage: 1000, start: DateTime(2026, 12, 14, hour), end: DateTime(2026, 12, 14, hour + 3));
      final morning = at('朝', 8), night = at('夜', 18);
      app.store.transact('2 件', (tx) => tx.data.shifts['2026-12-14'] = [morning, night]);
      final actions = RecordingCalendarActions();
      final c = withActions(app, actions);
      final args = (day: day, id: night.id); // 夜のシフトを開いた
      c.listen(shiftFormViewModelProvider(args), (_, _) {});
      final vm = c.read(shiftFormViewModelProvider(args).notifier);
      final draft = c.read(shiftFormViewModelProvider(args)).initial;
      expect(draft.manualName, '夜');

      app.store.transact('取り込みで並びが変わった', (tx) => tx.data.shifts['2026-12-14'] = [night, morning]);
      expect(c.read(shiftFormViewModelProvider(args)).initial.manualName, '夜');
      expect(vm.save(draft), isNull);
      expect(actions.calls, ['updateShift:2026-12-14:0'], reason: '朝ではなく、夜のシフトの今の番目');

      app.store.transact('夜が消えた', (tx) => tx.data.shifts['2026-12-14'] = [at('別', 12), morning]);
      expect(c.read(shiftFormViewModelProvider(args)).found, isFalse);
      expect(vm.save(draft), 'このシフトは削除されています');
      expect(actions.calls, hasLength(1));
    });

    test('履歴から追加: 新しい順に重複なく出し、押すとその日に足す（日をまたぐ定型は翌日まで）', () async {
      final app = await data();
      addShift(app, ShiftData(
        workplace: '本屋',
        workplaceId: 'w2',
        hourlyWage: 1250,
        start: DateTime(2026, 12, 10, 22),
        end: DateTime(2026, 12, 11, 2),
        breakMinutes: 15,
      ));
      addShift(app, ShiftData(
        workplace: '単発',
        hourlyWage: 900,
        start: DateTime(2026, 12, 1, 9),
        end: DateTime(2026, 12, 1, 12),
      ));
      app.store.debugBumpRevision();
      final actions = RecordingCalendarActions();
      final c = withActions(app, actions);
      c.listen(shiftTemplatesViewModelProvider, (_, _) {});
      final rows = c.read(shiftTemplatesViewModelProvider);
      // 日の新しい順: 12/10 本屋 → 12/3 カフェ → 12/1 単発（勤務先なし＝色なし）
      expect([for (final r in rows) (r.workplace, r.colorValue, r.hourlyWage)],
          [('本屋', 0xFF654321, 1250), ('カフェ', 0xFF123456, 1000), ('単発', null, 900)]);

      c.read(shiftTemplatesViewModelProvider.notifier).addFrom(rows.first, DateTime.utc(2026, 12, 24));
      final added = actions.shifts.single;
      expect(added.dateKey, '2026-12-24');
      // 時給は定型のまま（1,250）。終わりは翌日 2:00
      expect((added.shift.workplaceId, added.shift.hourlyWage, added.shift.start, added.shift.end, added.shift.breakMinutes),
          ('w2', 1250, DateTime(2026, 12, 24, 22), DateTime(2026, 12, 25, 2), 15));
    });

    test('繰り返し: 期間の中の選んだ曜日に足す。曜日が無ければ足さない', () async {
      final app = await data();
      final actions = RecordingCalendarActions();
      final c = withActions(app, actions);
      final day = DateTime(2026, 12, 1); // 火
      c.listen(recurringShiftViewModelProvider(day), (_, _) {});
      final s = c.read(recurringShiftViewModelProvider(day));
      expect((s.rangeStart, s.rangeEnd), (DateTime(2026, 12, 1), DateTime(2027, 1, 1)));
      expect(s.weekdays, {DateTime.tuesday});
      final vm = c.read(recurringShiftViewModelProvider(day).notifier);

      final none = vm.add(s.initial, weekdays: {}, rangeStart: DateTime(2026, 12, 1), rangeEnd: DateTime(2026, 12, 14));
      expect(none, '曜日を選んでください');
      expect(actions.calls, isEmpty);

      // 12/1（火）〜12/14（月）の月・水: 12/2（水）・12/7（月）・12/9（水）・12/14（月）の 4 件（終わりの日も含む）
      final r = vm.add(
        const ShiftDraft(
          workplaceId: 'w2',
          manualName: '',
          hourlyWage: 1200,
          breakMinutes: 30,
          start: (hour: 17, minute: 0),
          end: (hour: 21, minute: 0),
        ),
        weekdays: {DateTime.monday, DateTime.wednesday},
        rangeStart: DateTime(2026, 12, 1),
        rangeEnd: DateTime(2026, 12, 14),
      );
      expect(r, isNull);
      expect(c.read(undoProvider), isNull, reason: 'この偽物は家計データを変えないので、案内も出さない');
      expect(actions.calls, ['addShiftsBulk:4']);
      expect([for (final a in actions.shifts) a.dateKey], ['2026-12-02', '2026-12-07', '2026-12-09', '2026-12-14']);
      expect(actions.shifts.first.shift.start, DateTime(2026, 12, 2, 17));
      expect(vm.wageFor('w2', DateTime(2027, 1, 5)), 1300);
    });
  });
}
