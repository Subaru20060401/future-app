// 💡 Phase 5-3 のフォームの ViewModel（勤務先の編集・予定の編集・やること）。
//   ・最初の値・入力の検査・保存の行き先（カレンダーへの書き出しを伴う操作は calendarLinkedActionsProvider）を確かめる
//   ・⚠️ 予定の編集で、書き出したカレンダーの予定の ID を引き継ぐ（以前は編集のたびにカレンダーに予定が増えていた）
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/app/calendar_linked_actions.dart';
import 'package:my_counter_app/app/providers.dart';
import 'package:my_counter_app/app_state.dart';
import 'package:my_counter_app/ui/features/events/view_models/event_edit_view_model.dart';
import 'package:my_counter_app/ui/features/todo/view_models/todo_view_model.dart';
import 'package:my_counter_app/ui/features/workplaces/view_models/workplace_edit_view_model.dart';

import '../../support/test_app.dart';

/// 呼ばれた操作を記録する（カレンダーへは何もしない）
class _RecordingActions implements CalendarLinkedActions {
  final calls = <String>[];
  final workplaces = <Workplace>[];
  final events = <EventData>[];

  @override
  void addWorkplace(Workplace w) {
    calls.add('addWorkplace');
    workplaces.add(w);
  }

  @override
  void updateWorkplace(Workplace w) {
    calls.add('updateWorkplace');
    workplaces.add(w);
  }

  @override
  void removeWorkplace(String id) => calls.add('removeWorkplace:$id');

  @override
  void upsertEvent(EventData event) {
    calls.add('upsertEvent');
    events.add(event);
  }
}

/// カレンダーへの書き出しを記録する（予定だけ）
class _FakeCalendar implements CalendarSyncHook {
  final upserted = <EventData>[];
  @override
  void upsertEvent(EventData event) => upserted.add(event);
  @override
  void deleteEvent(String calendarEventId) {}
  @override
  Future<bool> enableAndSyncAll() async => true;
  @override
  void upsertShift(DateTime date, ShiftData shift) {}
  @override
  Future<void> syncShiftNow(DateTime date, ShiftData shift) async {}
  @override
  Future<String?> upsertSpecialEvent({
    required String existingCalId,
    required String title,
    required DateTime date,
    required String description,
    bool remind = false,
    List<int>? reminderMinutes,
  }) async =>
      null;
}

ProviderContainer _withActions(AppState app, CalendarLinkedActions actions) => ProviderContainer(
      retry: noAutomaticRetry,
      overrides: [appStateProvider.overrideWithValue(app), calendarLinkedActionsProvider.overrideWithValue(actions)],
    );

void main() {
  group('勤務先の編集', () {
    test('新規: 最初の値は以前の画面と同じ。名前が空なら保存しない', () async {
      final app = await fixedApp(kTestNow);
      final actions = _RecordingActions();
      final c = _withActions(app, actions);
      addTearDown(c.dispose);
      final s = c.read(workplaceEditViewModelProvider(null));
      expect((s.isNew, s.exists), (true, true));
      expect(s.initial, WorkplaceDraft.initial());
      expect((s.initial.closingDay, s.initial.paydayMonthOffset, s.initial.paydayDay, s.initial.paydayAdjust),
          (31, 1, 25, PaydayAdjust.before));
      expect(s.initial.periods.single.hourlyWage, 1000);

      final vm = c.read(workplaceEditViewModelProvider(null).notifier);
      final blank = WorkplaceDraft(
        name: '  ',
        location: '',
        colorValue: 0xFF42A5F5,
        genre: '',
        closingDay: 31,
        paydayMonthOffset: 1,
        paydayDay: 25,
        paydayAdjust: PaydayAdjust.before,
        periods: [WagePeriod(hourlyWage: 1200)],
      );
      expect(vm.save(blank), '勤務先名を入力してください');
      expect(actions.calls, isEmpty);
    });

    test('新規の保存は、カレンダーへの書き出しを伴う操作で足す（ID は勤務先の採番・前後の空白は除く）', () async {
      final app = await fixedApp(kTestNow);
      final actions = _RecordingActions();
      final c = _withActions(app, actions);
      addTearDown(c.dispose);
      final vm = c.read(workplaceEditViewModelProvider(null).notifier);
      final d = WorkplaceDraft.initial();
      expect(
          vm.save(WorkplaceDraft(
            name: ' カフェ ',
            location: ' 駅前 ',
            colorValue: d.colorValue,
            genre: '飲食',
            closingDay: 15,
            paydayMonthOffset: 1,
            paydayDay: 10,
            paydayAdjust: PaydayAdjust.after,
            periods: [WagePeriod(hourlyWage: 1200)],
          )),
          isNull);
      expect(actions.calls, ['addWorkplace']);
      final w = actions.workplaces.single;
      expect((w.id.startsWith('wp-'), w.name, w.location, w.closingDay, w.paydayDay, w.paydayAdjust),
          (true, 'カフェ', '駅前', 15, 10, PaydayAdjust.after));
    });

    test('編集: 最初の値は保存されている値（給料の区間は開始日の順）。保存・削除', () async {
      final app = await fixedApp(kTestNow);
      final w = Workplace(id: 'w1', name: 'カフェ', closingDay: 15, wagePeriods: [
        WagePeriod(effectiveFrom: DateTime(2026, 4, 16), hourlyWage: 1200),
        WagePeriod(hourlyWage: 1000),
      ]);
      app.workplaces.add(w);
      final actions = _RecordingActions();
      final c = _withActions(app, actions);
      addTearDown(c.dispose);
      final s = c.read(workplaceEditViewModelProvider('w1'));
      expect((s.isNew, s.exists, s.initial.name, s.initial.closingDay), (false, true, 'カフェ', 15));
      expect([for (final p in s.initial.periods) p.hourlyWage], [1000, 1200]); // null（最古）が先頭

      final vm = c.read(workplaceEditViewModelProvider('w1').notifier);
      vm.save(s.initial);
      expect(actions.calls, ['updateWorkplace']);
      expect(actions.workplaces.single.id, 'w1');
      expect(identical(actions.workplaces.single, w), isFalse); // 保存されている勤務先は書き換えない（新しく作って置き換える）
      vm.delete();
      expect(actions.calls.last, 'removeWorkplace:w1');
    });

    test('編集中に勤務先が消えたら exists が false', () async {
      final app = await fixedApp(kTestNow);
      final c = containerFor(app);
      addTearDown(c.dispose);
      expect(c.read(workplaceEditViewModelProvider('nope')).exists, isFalse);
    });

    test('給料の区間を足す: 締め日で区切った期間の始まりにそろえ、直近の時給を引き継ぐ（同じ開始日は置き換え）', () {
      final periods = [WagePeriod(hourlyWage: 1000), WagePeriod(effectiveFrom: DateTime(2026, 3, 16), hourlyWage: 1100)];
      // 15 日締め: 4/20 は 4/16〜5/15 の期間 → 4/16 から
      final a = WorkplaceEditViewModel.addPeriod(periods, 15, DateTime(2026, 4, 20));
      expect([for (final p in a) (p.effectiveFrom, p.hourlyWage)],
          [(null, 1000), (DateTime(2026, 3, 16), 1100), (DateTime(2026, 4, 16), 1100)]);
      // 15 日締め: 3/10 は 2/16〜3/15 の期間 → 2/16 から（並びは開始日の順）
      final b = WorkplaceEditViewModel.addPeriod(periods, 15, DateTime(2026, 3, 10));
      expect([for (final p in b) p.effectiveFrom], [null, DateTime(2026, 2, 16), DateTime(2026, 3, 16)]);
      // 同じ開始日（3/16〜4/15 の期間の 3/20）は置き換え（時給は直近の 1,100 を引き継ぐ）
      final c = WorkplaceEditViewModel.addPeriod(periods, 15, DateTime(2026, 3, 20));
      expect([for (final p in c) (p.effectiveFrom, p.hourlyWage)], [(null, 1000), (DateTime(2026, 3, 16), 1100)]);
      // 月末締め: その月の 1 日から
      expect(WorkplaceEditViewModel.periodStartFor(31, DateTime(2026, 4, 20)), DateTime(2026, 4, 1));
    });
  });

  group('予定の編集', () {
    test('新規: その日の 9:00〜10:00。タイトルが空なら保存しない。保存はカレンダーへの書き出しを伴う操作', () async {
      final app = await fixedApp(kTestNow);
      final actions = _RecordingActions();
      final c = _withActions(app, actions);
      addTearDown(c.dispose);
      final args = (eventId: null, day: DateTime(2026, 12, 24, 15));
      final s = c.read(eventEditViewModelProvider(args));
      expect((s.isNew, s.initial.start, s.initial.end, s.initial.allDay, s.initial.notifyMinutesBefore),
          (true, DateTime(2026, 12, 24, 9), DateTime(2026, 12, 24, 10), false, null));
      final vm = c.read(eventEditViewModelProvider(args).notifier);
      expect(vm.save(s.initial), 'タイトルを入力してください');
      expect(actions.calls, isEmpty);
      final d = s.initial;
      expect(
          vm.save(EventDraft(
            title: ' 面接 ',
            location: ' 本社 ',
            url: '',
            memo: '',
            colorValue: d.colorValue,
            allDay: false,
            start: d.start,
            end: d.end,
            notifyMinutesBefore: 30,
          )),
          isNull);
      final e = actions.events.single;
      expect((e.id.startsWith('ev-'), e.title, e.location, e.notifyMinutesBefore, e.calendarEventId),
          (true, '面接', '本社', 30, null));
    });

    test('⚠️ 編集しても、書き出したカレンダーの予定の ID を引き継ぐ（カレンダーに予定を増やさない）', () async {
      final app = await fixedApp(kTestNow);
      final cal = _FakeCalendar();
      app.calendarSync = cal;
      app.calendarAutoSync = true;
      app.events['2026-12-24'] = [
        EventData(id: 'ev-1', title: '面接', start: DateTime(2026, 12, 24, 13), calendarEventId: 'cal-1'),
      ];
      final c = containerFor(app); // 💡 実際の段取り（AppState）を通す
      addTearDown(c.dispose);
      final args = (eventId: 'ev-1', day: DateTime(2026, 12, 24));
      final s = c.read(eventEditViewModelProvider(args));
      expect((s.isNew, s.initial.title, s.initial.start), (false, '面接', DateTime(2026, 12, 24, 13)));
      final d = s.initial;
      c.read(eventEditViewModelProvider(args).notifier).save(EventDraft(
            title: '二次面接',
            location: d.location,
            url: d.url,
            memo: d.memo,
            colorValue: d.colorValue,
            allDay: d.allDay,
            start: d.start,
            end: d.end,
            notifyMinutesBefore: d.notifyMinutesBefore,
          ));
      expect([for (final e in cal.upserted) (e.title, e.calendarEventId)], [('二次面接', 'cal-1')]);
      final saved = app.events['2026-12-24']!.single;
      expect((saved.id, saved.title, saved.calendarEventId), ('ev-1', '二次面接', 'cal-1'));
      await settle();
    });
  });

  group('やること', () {
    Future<AppState> build() async {
      final app = await fixedApp(kTestNow);
      final repo = app.calendarItemRepository;
      repo.addTodo(TodoData(id: 't1', title: '振込', deadline: DateTime(2026, 12, 25), label: 'バイト'));
      repo.addTodo(TodoData(id: 't2', title: 'レポート', deadline: DateTime(2026, 12, 20), label: '学校'));
      repo.addTodo(TodoData(id: 't3', title: '買い物', deadline: DateTime(2026, 12, 22)));
      return app;
    }

    test('期限の順に並べ、使われているラベル（名前順）で絞り込める', () async {
      final app = await build();
      final c = containerFor(app);
      addTearDown(c.dispose);
      final s = c.read(todoViewModelProvider);
      expect([for (final t in s.todos) t.id], ['t2', 't3', 't1']);
      expect(s.labels, ['バイト', '学校']);
      expect([for (final t in s.filtered('学校')) t.id], ['t2']);
      expect(s.filtered('').length, 3);
      expect(s.todos.first.dateKey, '2026-12-20');
      await settle();
    });

    test('足す: タイトルが空なら足さない。通知は早い順に並べ、ラベルの前後の空白は除く', () async {
      final app = await fixedApp(kTestNow);
      final c = containerFor(app);
      addTearDown(c.dispose);
      final vm = c.read(todoViewModelProvider.notifier);
      final init = vm.newDraft();
      expect((init.deadline, init.hasTime, init.priority), (kTestNow, false, Priority.middle));
      expect(init.reminderDaysBefore, {1, 0});
      expect(vm.save(null, init), isFalse);
      expect(app.todos, isEmpty);
      expect(
          vm.save(
              null,
              TodoDraft(
                title: '振込',
                description: '',
                deadline: DateTime(2026, 12, 25),
                hasTime: false,
                priority: Priority.high,
                repeatType: RepeatType.none,
                label: ' バイト ',
                reminderDaysBefore: {0, 3, 1},
              )),
          isTrue);
      final t = c.read(todoViewModelProvider).todos.single;
      expect((t.title, t.label, t.priority, t.dateKey), ('振込', 'バイト', Priority.high, '2026-12-25'));
      expect(t.reminderDaysBefore, [3, 1, 0]);
      expect(t.id, isNotEmpty);
      await settle();
    });

    test('変える（期限を移すと日も移る）・済みの切り替え・消す', () async {
      final app = await build();
      final c = containerFor(app);
      addTearDown(c.dispose);
      final vm = c.read(todoViewModelProvider.notifier);
      final t1 = c.read(todoViewModelProvider).todos.singleWhere((t) => t.id == 't1');
      final d = t1.draft;
      vm.save(
          t1,
          TodoDraft(
            title: '家賃の振込',
            description: d.description,
            deadline: DateTime(2026, 12, 19),
            hasTime: d.hasTime,
            priority: d.priority,
            repeatType: d.repeatType,
            label: d.label,
            reminderDaysBefore: d.reminderDaysBefore,
          ));
      var s = c.read(todoViewModelProvider);
      expect([for (final t in s.todos) (t.id, t.title)], [('t1', '家賃の振込'), ('t2', 'レポート'), ('t3', '買い物')]);
      expect(app.todos.containsKey('2026-12-25'), isFalse);
      expect(s.todos.first.dateKey, '2026-12-19');

      vm.toggle('t2');
      expect(c.read(todoViewModelProvider).todos.singleWhere((t) => t.id == 't2').completed, isTrue);
      vm.remove(c.read(todoViewModelProvider).todos.first);
      s = c.read(todoViewModelProvider);
      expect([for (final t in s.todos) t.id], ['t2', 't3']);
      await settle();
    });
  });
}
