// 💡 シフト・勤務先・予定・やることの Repository（Phase 4-6b）を AppState を通さずに試す。
//   ・家計データは Store の取引で変わる（保存の列・リビジョン・通知）。取り込み中は始める前に断り、何も変えない
//   ・保存するかどうかは以前の AppState と同じ（何も無い日を消しても保存する／位置が無い変更は保存しない）
//   ・カレンダーなどの外部の副作用はしない。何を消したかを戻り値で返す
//   AppState を通した動き（カレンダーへの書き出し）は calendar_sync_test・payday_calendar_test などにある。
import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/data/repositories/calendar_item_repository_local.dart';
import 'package:my_counter_app/data/repositories/shift_repository_local.dart';
import 'package:my_counter_app/data/stores/household_store.dart';
import 'package:my_counter_app/domain/household/household_state.dart';
import 'package:my_counter_app/domain/income/paydays.dart';
import 'package:my_counter_app/domain/income/salary_records.dart';
import 'package:my_counter_app/domain/models/models.dart';

import '../support/failing_prefs.dart';

final now = DateTime(2026, 12, 18, 10);

ShiftData shift(DateTime start, {String wp = 'カフェ', String? id, String? calId}) => ShiftData(
      id: id,
      workplace: wp,
      hourlyWage: 1200,
      start: start,
      end: start.add(const Duration(hours: 4)),
      calendarEventId: calId,
    );

var _wpSeq = 0;
// 💡 勤務先の ID と色は AppState から渡す（CSV の取り込みで新しい勤務先を作るとき）
ShiftRepositoryLocal _shiftRepo(HouseholdStore store) => ShiftRepositoryLocal(store,
    newWorkplaceId: () => 'wp-auto-${_wpSeq++}', workplacePalette: const [0xFF112233, 0xFF445566]);

void main() {
  late CountingPrefsStore prefs;
  late HouseholdStore store;
  late int notified;
  setUp(() async {
    prefs = await useCountingStore({});
    notified = 0;
    store = HouseholdStore(clock: () => now, onChanged: () => notified++)..markLoaded();
  });

  Future<bool> saved() async {
    await store.drain();
    return (await prefs.getAll()).containsKey('flutter.saved_shifts');
  }

  group('シフト', () {
    test('足すと日付のキーに入り、保存・通知・リビジョン', () async {
      final repo = _shiftRepo(store);
      final s = shift(DateTime(2026, 12, 20, 9));
      repo.addShift(DateTime(2026, 12, 20), s);
      expect(store.state.shifts['2026-12-20'], [s]);
      expect(store.revision, 1);
      expect(notified, 1);
      expect(await saved(), isTrue);
    });

    test('まとめて足す: 保存は 1 回、足したものを返す。空なら何もしない', () async {
      final repo = _shiftRepo(store);
      final a = shift(DateTime(2026, 12, 20, 9));
      final b = shift(DateTime(2026, 12, 21, 9));
      final added = repo.addShifts([(date: DateTime(2026, 12, 20), shift: a), (date: DateTime(2026, 12, 21), shift: b)]);
      expect(added.map((e) => e.dateKey), ['2026-12-20', '2026-12-21']);
      expect(store.revision, 1);
      expect(repo.addShifts(const []), isEmpty);
      expect(store.revision, 1);
      expect(notified, 1);
    });

    test('まとめて足したものの取り消しは、そのシフト自体で探す（同じ中身の元からあるシフトを巻き込まない）', () async {
      final repo = _shiftRepo(store);
      final day = DateTime(2026, 12, 20);
      final original = shift(DateTime(2026, 12, 20, 9), id: 'same');
      repo.addShift(day, original);
      final twin = shift(DateTime(2026, 12, 20, 9), id: 'same', calId: 'cal-1');
      final added = repo.addShifts([(date: day, shift: twin)]);
      final removed = repo.removeAddedShifts(added);
      expect(removed, [same(twin)]);
      expect(store.state.shifts['2026-12-20'], [same(original)]);
      // もう無い → 何もしない（保存もしない）
      final r = store.revision;
      expect(repo.removeAddedShifts(added), isEmpty);
      expect(store.revision, r);
    });

    test('消す: 消したシフトを返し、その日が空になればキーも消す', () {
      final repo = _shiftRepo(store);
      final s = shift(DateTime(2026, 12, 20, 9), calId: 'cal-9');
      repo.addShift(DateTime(2026, 12, 20), s);
      expect(repo.removeShift('2026-12-20', 0), same(s));
      expect(store.state.shifts.containsKey('2026-12-20'), isFalse);
    });

    test('シフトの無い日を消しても保存する（以前の HouseholdHarness と同じ）', () {
      final repo = _shiftRepo(store);
      expect(repo.removeShift('2026-12-25', 0), isNull);
      expect(store.revision, 1);
    });

    test('変更: カレンダーの予定 ID とシフトの ID を引き継ぐ。位置が無ければ何もしない（保存もしない）', () {
      final repo = _shiftRepo(store);
      repo.addShift(DateTime(2026, 12, 20), shift(DateTime(2026, 12, 20, 9), id: 'sh-1', calId: 'cal-1'));
      final r = store.revision;
      // 💡 渡した物は書き換えず、入れた物を返す（モデルは不変。GPT 第 2 回レビュー A2）
      final next = repo.updateShift('2026-12-20', 0, shift(DateTime(2026, 12, 20, 13)))!;
      expect(next.id, 'sh-1');
      expect(next.calendarEventId, 'cal-1');
      expect(next.start, DateTime(2026, 12, 20, 13));
      expect(store.state.shifts['2026-12-20'], [same(next)]);
      expect(store.revision, r + 1);
      expect(repo.updateShift('2026-12-20', 5, shift(DateTime(2026, 12, 20, 13))), isNull);
      expect(repo.updateShift('2026-12-30', 0, shift(DateTime(2026, 12, 30, 13))), isNull);
      expect(store.revision, r + 1);
    });
  });

  group('勤務先', () {
    // ⚠️ 以前は、実給料・受け取り済みの記録も一緒に消していた（まだ受け取っていない給料は予想から消えた）
    test('完全に削除: 関係するデータが 1 件でもあれば消さない（保存もしない）。無くなれば消し、給料日の予定の記録を返す', () {
      final repo = _shiftRepo(store);
      repo.addWorkplace(Workplace(id: 'wp-1', name: 'カフェ'));
      repo.addWorkplace(Workplace(id: 'wp-10', name: '本屋')); // ID の前方が同じ。巻き込まない
      final day = DateTime(2026, 11, 5);
      final related = <String, ({void Function(HouseholdState s) add, void Function(HouseholdState s) clear})>{
        'シフト': (
          add: (s) => s.shifts['2026-11-05'] = [
                ShiftData(workplace: 'カフェ', workplaceId: 'wp-1', hourlyWage: 1000, start: day, end: day.add(const Duration(hours: 5)))
              ],
          clear: (s) => s.shifts.clear(),
        ),
        '実給料': (
          add: (s) => s.actualSalariesByWp['2026-11|wp-1'] = 50000,
          clear: (s) => s.actualSalariesByWp.clear(),
        ),
        '受け取りの記録': (
          add: (s) => addSalaryReceipt(s, paydayOf(s.workplaces.first, DateTime(2026, 11)), SalaryReceiptKind.received),
          clear: (s) => replaceSalaryReceipt(s, s.salaryReceipts.single, const []),
        ),
        '履歴': (
          add: (s) => s.balanceHistory.add(BalanceEntry(
              id: 'b1', kind: BalanceEntryKind.deposit, label: 'カフェ', amount: 1, at: day, balanceAfter: 1, workplaceId: 'wp-1')),
          clear: (s) => s.balanceHistory.clear(),
        ),
      };
      for (final MapEntry(key: name, value: r) in related.entries) {
        r.add(store.debugMutableState);
        final before = store.revision;
        expect(repo.removeWorkplace('wp-1'), isNull, reason: name);
        expect(store.state.workplaces, hasLength(2), reason: name);
        expect(store.revision, before, reason: name);
        r.clear(store.debugMutableState);
      }

      final s = store.debugMutableState;
      s.actualSalariesByWp['2026-11|wp-10'] = 30000;
      s.specialCalendarIds.addAll({'payday_wp-1_202612': 'c1', 'payday_wp-10_202612': 'c10', 'shortfall_20261220': 'cs'});
      s.specialCalendarSigs.addAll({'payday_wp-1_202612': '2026-12-25|給料', 'payday_wp-10_202612': '2026-12-25|給料'});
      expect(repo.removeWorkplace('wp-1'), [(calendarId: 'c1', sig: '2026-12-25|給料')]);
      final after = store.state;
      expect(after.workplaces.map((w) => w.id), ['wp-10']);
      expect(after.actualSalariesByWp.keys, ['2026-11|wp-10']);
      expect(after.specialCalendarIds.keys.toSet(), {'payday_wp-10_202612', 'shortfall_20261220'});
      expect(after.specialCalendarSigs.keys, ['payday_wp-10_202612']);
      expect(repo.removeWorkplace('wp-1'), isNull); // もう無い
    });

    test('退職済みにする・勤務中に戻す: 印だけを変える。同じ状態・無い勤務先なら何もしない（保存もしない）', () {
      final repo = _shiftRepo(store);
      final w = Workplace(id: 'wp-1', name: 'カフェ', closingDay: 15, paydayDay: 10, wagePeriods: [WagePeriod(hourlyWage: 1200)]);
      repo.addWorkplace(w);
      final active = store.state.workplaces.single.toJson();
      expect(repo.restoreWorkplace('wp-1'), isFalse);
      expect(repo.retireWorkplace('nope', DateTime(2026, 12, 20)), isFalse);
      expect(store.revision, 1);

      expect(repo.retireWorkplace('wp-1', DateTime(2026, 12, 20, 23, 59)), isTrue);
      expect(store.state.workplaces.single.toJson(), {...active, 'retiredOn': '2026-12-20'});
      expect(repo.retireWorkplace('wp-1', DateTime(2026, 12, 25)), isFalse); // 最初の日のまま
      expect(store.state.workplaces.single.retiredOn, DateTime(2026, 12, 20));

      // 開いたままの編集画面から保存しても、勤務中に戻らない（画面は退職済みかどうかを知らない）
      expect(repo.updateWorkplace(w.copyWith(name: 'カフェ本店')), isTrue);
      expect(store.state.workplaces.single.name, 'カフェ本店');
      expect(store.state.workplaces.single.retiredOn, DateTime(2026, 12, 20));

      expect(repo.restoreWorkplace('wp-1'), isTrue);
      expect(store.state.workplaces.single.toJson(), {...active, 'name': 'カフェ本店'});
    });

    test('シフトをつなぐ: 勤務先がもう無いシフトだけ。名前・時給は変えず、実給料は上書きしないで移す', () {
      final repo = _shiftRepo(store);
      repo
        ..addWorkplace(Workplace(id: 'wp-1', name: 'カフェ新'))
        ..addWorkplace(Workplace(id: 'wp-2', name: '本屋'));
      final s = store.debugMutableState;
      ShiftData at(int d, String? id) => ShiftData(
          id: 's$d', workplace: 'カフェ', workplaceId: id, hourlyWage: 900, start: DateTime(2026, 11, d, 9), end: DateTime(2026, 11, d, 12));
      s.shifts.addAll({
        '2026-11-01': [at(1, 'gone'), at(2, 'other')],
        '2026-11-03': [at(3, null), at(4, 'gone'), at(5, 'wp-2')],
      });
      s.actualSalariesByWp.addAll({'2026-10|gone': 100, '2026-11|gone': 200, '2026-11|wp-1': 300});
      final before = store.revision;
      expect(repo.linkShifts('wp-2', 'wp-1'), 0); // 勤務先があるシフトは動かさない
      expect(repo.linkShifts('gone', 'nope'), 0); // つなぐ先が無い
      expect(repo.linkShifts('unknown', 'wp-1'), 0);
      expect(store.revision, before);

      expect(repo.linkShifts('gone', 'wp-1'), 2);
      expect([for (final x in store.state.shifts.values.expand((e) => e)) (x.id, x.workplaceId, x.workplace, x.hourlyWage)], [
        ('s1', 'wp-1', 'カフェ', 900),
        ('s2', 'other', 'カフェ', 900),
        ('s3', null, 'カフェ', 900),
        ('s4', 'wp-1', 'カフェ', 900),
        ('s5', 'wp-2', 'カフェ', 900),
      ]);
      expect(store.state.actualSalariesByWp, {'2026-10|wp-1': 100, '2026-11|gone': 200, '2026-11|wp-1': 300});
    });

    test('変更: 同じ ID が無ければ何もしない。足す・変えるときは給料の区間を日付順に並べる', () {
      final repo = _shiftRepo(store);
      expect(repo.updateWorkplace(Workplace(id: 'nope', name: 'x')), isFalse);
      expect(store.revision, 0);
      final w = Workplace(id: 'wp-1', name: 'カフェ', wagePeriods: [
        WagePeriod(effectiveFrom: DateTime(2026, 10), hourlyWage: 1300),
        WagePeriod(effectiveFrom: DateTime(2026, 4), hourlyWage: 1200),
      ]);
      repo.addWorkplace(w);
      expect(store.state.workplaces.single.wagePeriods.map((p) => p.hourlyWage), [1200, 1300]);
      expect(repo.updateWorkplace(Workplace(id: 'wp-1', name: 'カフェ（新）')), isTrue);
      expect(store.state.workplaces.single.name, 'カフェ（新）');
    });
  });

  group('予定・やること', () {
    test('予定は ID で置き換え、開始日が変われば入れる日も移す。開始日が無ければ今日', () {
      final repo = CalendarItemRepositoryLocal(store);
      final e = EventData(id: 'ev-1', title: '歯医者', start: DateTime(2026, 12, 20, 10));
      repo.upsertEvent(e);
      final moved = EventData(id: 'ev-1', title: '歯医者', start: DateTime(2026, 12, 22, 10));
      repo.upsertEvent(moved);
      expect(store.state.events.keys, ['2026-12-22']);
      expect(store.state.events['2026-12-22'], [same(moved)]);
      repo.upsertEvent(EventData(id: 'ev-2', title: '日付なし'));
      expect(store.state.events['2026-12-18']!.single.id, 'ev-2');
      expect(repo.removeEvent('2026-12-22', 0), same(moved));
      expect(store.state.events.containsKey('2026-12-22'), isFalse);
    });

    test('やることの期限を変えると、前の日から新しい日へ移す（保存は 1 回）', () {
      final repo = CalendarItemRepositoryLocal(store);
      final t = TodoData(id: 'td-1', title: '振込', deadline: DateTime(2026, 12, 20));
      repo.addTodo(t);
      final r = store.revision;
      repo.updateTodo('2026-12-20', 'td-1', (t) => t.copyWith(title: '家賃の振込', deadline: DateTime(2026, 12, 24)));
      expect(store.revision, r + 1);
      expect(store.state.todos.keys, ['2026-12-24']);
      final moved = store.state.todos['2026-12-24']!.single;
      expect((moved.id, moved.title), ('td-1', '家賃の振込'));
      // 💡 モデルは不変（GPT 第 2 回レビュー A2）。以前は「同じ物を書き換えた」ことを見ていたが、
      //   今は渡した元の物が書き換わらないことを見る
      expect((t.title, t.deadline), ('振込', DateTime(2026, 12, 20)));
      // 無いやること（取り込みで置き換わった・消された）には書き換えを当てず、保存もしない
      var called = false;
      repo.updateTodo('2026-12-20', 'td-1', (t) {
        called = true;
        return t;
      });
      expect(called, isFalse);
      expect(store.revision, r + 1);
      repo.toggleTodo('td-1');
      expect(store.state.todos['2026-12-24']!.single.completed, isTrue);
      expect(store.revision, r + 2);
      repo.toggleTodo('nope'); // 無いやることは何もしない（保存しない）
      expect(store.revision, r + 2);
      repo.removeTodo('2026-12-24', 'td-1');
      expect(store.state.todos, isEmpty);
    });
  });

  group('シフトの CSV の取り込み', () {
    const header = '日付,勤務先,開始,終了,休憩(分),時給,給与';

    test('シフトと新しい勤務先を 1 回の取引で足す（保存 1 回・勤務先の ID と色は渡したもの）', () async {
      final repo = _shiftRepo(store);
      final r = store.revision;
      // 時給1000・4時間 → 4000 + 交通費500 = 4500（交通費は給与の列から逆算する）
      final result = repo.importShiftsCsv([
        header,
        '2026-12-01,本屋,2026-12-01T09:00:00.000,2026-12-01T13:00:00.000,0,1000,4500',
        '2026-12-02,本屋,2026-12-02T09:00:00.000,2026-12-02T12:00:00.000,0,1000,3500',
        'こわれた行',
      ].join('\n'));
      expect((result.imported, result.skipped, result.failed, result.mismatched), (2, 0, 1, 0));
      expect(store.revision, r + 1);
      expect(notified, 1);
      final wp = store.state.workplaces.single;
      expect(wp.name, '本屋');
      expect(wp.id, startsWith('wp-auto-'));
      expect(wp.colorValue, 0xFF112233); // 勤務先 0 件 → 色の 0 番目
      expect(wp.wagePeriods.single.transportPerDay, 500);
      expect(store.state.shifts['2026-12-01']!.single.workplaceId, wp.id);
      expect(store.state.shifts['2026-12-01']!.single.earnings, 4500);
      expect(await saved(), isTrue);
    });

    test('同じシフトは足さない。全部が重複でも保存する（以前と同じ）', () async {
      final repo = _shiftRepo(store);
      const csv = '$header\n2026-12-01,本屋,2026-12-01T09:00:00.000,2026-12-01T13:00:00.000,0,1000,4000';
      repo.importShiftsCsv(csv);
      final r = store.revision;
      final second = repo.importShiftsCsv(csv);
      expect((second.imported, second.skipped), (0, 1));
      expect(store.state.shifts['2026-12-01'], hasLength(1));
      expect(store.state.workplaces, hasLength(1)); // 同じ名前の勤務先は作らない
      expect(store.revision, r + 1);
    });

    test('置き換えは今のシフトを消してから足す', () {
      final repo = _shiftRepo(store);
      repo.addShift(DateTime(2026, 11, 3), shift(DateTime(2026, 11, 3, 9)));
      final result = repo.importShiftsCsv(
          '$header\n2026-12-01,本屋,2026-12-01T09:00:00.000,2026-12-01T13:00:00.000,0,1000,4000',
          replace: true);
      expect(result.imported, 1);
      expect(store.state.shifts.keys, ['2026-12-01']);
    });

    test('1 行も読めなければ何も変えない（保存・通知・リビジョンなし）', () async {
      final repo = _shiftRepo(store);
      final r = store.revision;
      expect(repo.importShiftsCsv('').failed, 0);
      final bad = repo.importShiftsCsv('$header\n2026-12-01,本屋,開始が無い,2026-12-01T13:00:00.000,0,1000,4000');
      expect((bad.imported, bad.failed), (0, 1));
      expect(store.revision, r);
      expect(notified, 0);
      expect(store.state.workplaces, isEmpty);
      expect(await saved(), isFalse);
    });
  });

  group('カレンダーの記録（書き出した予定の ID・自動書き出しの ON/OFF）', () {
    test('自動書き出しの ON/OFF は同じ値でも保存する（以前と同じ）', () {
      final items = CalendarItemRepositoryLocal(store);
      items.setCalendarAutoSync(true);
      expect(store.state.calendarAutoSync, isTrue);
      items.setCalendarAutoSync(true);
      expect(store.revision, 2);
    });

    test('シフト・予定の ID は、そのもの（identical）がデータにあるときだけ記録する', () {
      final items = CalendarItemRepositoryLocal(store);
      final s = shift(DateTime(2026, 12, 20, 9));
      _shiftRepo(store).addShift(DateTime(2026, 12, 20), s);
      final r = store.revision;
      // 同じ中身の別のシフト（取り消し・取り込みで置き換わった）には付けない
      final copy = shift(DateTime(2026, 12, 20, 9));
      expect(items.recordShiftCalendarId(copy, 'cal-1'), isFalse);
      expect(copy.calendarEventId, isNull);
      expect(store.revision, r);
      expect(items.recordShiftCalendarId(s, 'cal-1'), isTrue);
      expect(store.state.shifts['2026-12-20']!.single.calendarEventId, 'cal-1');
      expect(store.revision, r + 1);

      final e = EventData(id: 'ev-1', title: '面談', start: DateTime(2026, 12, 21, 15));
      expect(items.recordEventCalendarId(e, 'cal-2'), isFalse);
      expect(store.revision, r + 1);
      items.upsertEvent(e);
      expect(items.recordEventCalendarId(e, 'cal-2'), isTrue);
      expect(store.state.events['2026-12-21']!.single.calendarEventId, 'cal-2');
    });

    test('給料日などの記録: 内容が null なら内容の記録を消す。消すものが無ければ保存しない', () {
      final items = CalendarItemRepositoryLocal(store);
      items.recordSpecialEvent('payday_wp-1_202612', 'cal-1', '2026-12-25|💰 給料日|12月分');
      expect(store.state.specialCalendarSigs['payday_wp-1_202612'], startsWith('2026-12-25'));
      items.recordSpecialEvent('payday_wp-1_202612', 'cal-2', null);
      expect(store.state.specialCalendarIds, {'payday_wp-1_202612': 'cal-2'});
      expect(store.state.specialCalendarSigs, isEmpty);
      final r = store.revision;
      items.forgetSpecialEvents(['shortfall_20261230']);
      expect(store.revision, r);
      items.forgetSpecialEvents(['payday_wp-1_202612']);
      expect(store.state.specialCalendarIds, isEmpty);
      expect(store.revision, r + 1);
    });
  });

  test('取り込み中はどの変更も始める前に断る（何も変えない・保存しない）', () async {
    final shifts = _shiftRepo(store);
    final items = CalendarItemRepositoryLocal(store);
    final s = shift(DateTime(2026, 12, 20, 9));
    shifts.addShift(DateTime(2026, 12, 20), s);
    final w = Workplace(id: 'wp-1', name: 'カフェ');
    shifts.addWorkplace(w);
    final todo = TodoData(id: 'td-1', title: '振込', deadline: DateTime(2026, 12, 20));
    items.addTodo(todo);
    await store.drain();
    final before = await prefs.getAll();
    final r = store.revision;
    store.gate.acquire('取り込み');
    final calls = <String, void Function()>{
      'addShift': () => shifts.addShift(DateTime(2026, 12, 21), shift(DateTime(2026, 12, 21, 9))),
      'addShifts': () => shifts.addShifts([(date: DateTime(2026, 12, 21), shift: shift(DateTime(2026, 12, 21, 9)))]),
      'removeAddedShifts': () => shifts.removeAddedShifts([(dateKey: '2026-12-20', shift: s)]),
      'removeShift': () => shifts.removeShift('2026-12-20', 0),
      'updateShift': () => shifts.updateShift('2026-12-20', 0, shift(DateTime(2026, 12, 20, 13))),
      'addWorkplace': () => shifts.addWorkplace(Workplace(id: 'wp-2', name: '本屋')),
      'updateWorkplace': () => shifts.updateWorkplace(Workplace(id: 'wp-1', name: '変更')),
      'removeWorkplace': () => shifts.removeWorkplace('wp-1'),
      // ⚠️ 読めない CSV でも、読む前に断る（以前と同じ）
      'importShiftsCsv': () => shifts.importShiftsCsv('日付,勤務先,開始,終了,休憩(分),時給,給与\n'
          '2026-12-22,本屋,2026-12-22T09:00:00.000,2026-12-22T13:00:00.000,0,1000,4000'),
      'importShiftsCsv(空)': () => shifts.importShiftsCsv(''),
      'upsertEvent': () => items.upsertEvent(EventData(id: 'ev-1', title: 'x', start: DateTime(2026, 12, 20))),
      'removeEvent': () => items.removeEvent('2026-12-20', 0),
      'addTodo': () => items.addTodo(TodoData(id: 'td-2', title: 'x', deadline: DateTime(2026, 12, 20))),
      'toggleTodo': () => items.toggleTodo('td-1'),
      'updateTodo': () => items.updateTodo('2026-12-20', 'td-1', (t) => t.copyWith(title: 'y')),
      'removeTodo': () => items.removeTodo('2026-12-20', 'td-1'),
      'setCalendarAutoSync': () => items.setCalendarAutoSync(true),
      'recordShiftCalendarId': () => items.recordShiftCalendarId(s, 'cal-x'),
      'recordEventCalendarId': () => items.recordEventCalendarId(EventData(id: 'ev-9', title: 'x'), 'cal-x'),
      'recordSpecialEvent': () => items.recordSpecialEvent('payday_wp-1_202612', 'cal-x', 'sig'),
      'forgetSpecialEvents': () => items.forgetSpecialEvents(['payday_wp-1_202612']),
    };
    for (final c in calls.entries) {
      expect(c.value, throwsA(isA<DataLockedException>()), reason: c.key);
    }
    expect(store.revision, r);
    expect(store.state.shifts['2026-12-20'], [same(s)]);
    expect(store.state.workplaces.single.name, 'カフェ');
    expect(store.state.events, isEmpty);
    expect(todo.completed, isFalse);
    expect(store.state.todos['2026-12-20'], [same(todo)]);
    expect(s.calendarEventId, isNull);
    expect(store.state.calendarAutoSync, isFalse);
    expect(store.state.specialCalendarIds, isEmpty);
    await store.drain();
    expect(await prefs.getAll(), before);
  });
}
