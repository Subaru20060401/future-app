// 💡 勤務先の退職済み（docs/workplace-archive-proposal.md。2026-12-23 に本人が承認）。
//   ・退職済みにしても、金額は 1 円も変わらない（予想・確認待ち・推移・カレンダー・実給料）。変わるのは選ぶ一覧だけ
//   ・関係するデータがある勤務先は削除できない。勤務先の ID を持つシフトから、勤務先を勝手に作り直さない
//   ・以前の版で削除した勤務先のシフトは、本人が選んだ勤務先につなぐ（推測でつながない）
@Timeout(Duration(minutes: 5)) // 乱数の家計をたくさん計算する。遅い端末（Windows で並列など）では既定の 30 秒に収まらない
library;

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:my_counter_app/app/providers.dart';
import 'package:my_counter_app/domain/pending/pending.dart' show HomeNoticeKind;
import 'package:my_counter_app/ui/features/shifts/view_models/recurring_shift_view_model.dart';
import 'package:my_counter_app/ui/features/shifts/view_models/shift_form_view_model.dart';
import 'package:my_counter_app/ui/features/shifts/view_models/shift_image_import_view_model.dart';
import 'package:my_counter_app/ui/features/shifts/view_models/shift_templates_view_model.dart';
import 'package:my_counter_app/ui/features/workplaces/view_models/workplace_edit_view_model.dart';
import 'package:my_counter_app/ui/features/workplaces/view_models/workplace_list_view_model.dart';
import 'package:my_counter_app/ui/features/workplaces/widgets/workplace_edit_screen.dart';
import 'package:my_counter_app/ui/features/workplaces/widgets/workplace_list_screen.dart';

import 'support/fake_shift_image_reader.dart';
import 'support/household_harness.dart';
import 'support/random_household.dart';
import 'support/snapshot.dart';
import 'support/test_app.dart';

// 給料日 15 日・休みでもずらさない・時給 1,000 円
Workplace _job(String id, {String? name}) => Workplace(
    id: id, name: name ?? id, colorValue: 0xFF112233, paydayDay: 15, paydayAdjust: PaydayAdjust.none, wagePeriods: [WagePeriod(hourlyWage: 1000)]);

ShiftData _shift(DateTime day, {String? id, String name = 'カフェ', int hours = 5}) => ShiftData(
    workplace: name, workplaceId: id, hourlyWage: 1000,
    start: DateTime(day.year, day.month, day.day, 9), end: DateTime(day.year, day.month, day.day, 9 + hours));

/// 比べる出力。退職後の月に、シフトも実給料も無い勤務先の行（0 円）を出さなくなるところ（一覧と、入金の候補の 0 円の行）だけ除く
String _money(HouseholdHarness app) {
  final snap = jsonDecode(jsonEncode(paritySnapshotOf(app))) as Map<String, dynamic>;
  final income = snap['xIncome'] as Map<String, dynamic>;
  income.remove('near');
  for (final m in income.values.whereType<Map<String, dynamic>>()) {
    if (m['byWorkplace'] case final List rows) rows.removeWhere((r) => (r as String).contains('|0|null|0.0000|'));
  }
  return const JsonEncoder.withIndent(' ').convert(snap);
}

void main() {
  group('金額は変わらない', () {
    // 💡 1 つのテストに 24 件まとめると、CI の遅い機械で 30 秒を超える。6 件ずつに分ける（件数は同じ）
    for (var part = 0; part < 4; part++) {
      test('乱数の家計データで、全部の勤務先を退職済みにしても、予想・確認待ち・推移・カレンダーが同じ（${part * 6}〜${part * 6 + 5} 件目）', () async {
        for (var seed = part * 6; seed < part * 6 + 6; seed++) {
          final app = await randomHousehold(seed);
          final before = _money(app);
          for (final w in app.workplaces.toList()) {
            expect(app.retireWorkplace(w.id, app.clockNow()), isTrue);
          }
          expect(_money(app), before, reason: 'seed $seed');
        }
      });
    }

    test('上の 24 件は、勤務先の無いデータばかりではない（見落としの確認）', () async {
      var workplaces = 0;
      for (var seed = 0; seed < 24; seed++) {
        workplaces += (await randomHousehold(seed)).workplaces.length;
      }
      expect(workplaces, greaterThan(24));
    });

    test('退職した後も、最後の給料は給料日まで予想に入り、過ぎたら確認待ちに出て、受け取れる', () async {
      var now = DateTime(2026, 12, 10, 9);
      final app = await clockApp(() => now);
      app.addWorkplace(_job('w', name: 'カフェ'));
      app.shiftRepository.addShift(DateTime(2026, 11, 5), _shift(DateTime(2026, 11, 5), id: 'w')); // 5,000 円（12/15 払い）
      app.shiftRepository.addShift(DateTime(2026, 12, 3), _shift(DateTime(2026, 12, 3), id: 'w', hours: 3)); // 3,000 円（1/15 払い）
      app.balanceRepository.updateBalance(10000);
      app.retireWorkplace('w', now);
      expect([for (final m in app.forecastMonths()) m.end], [15000, 18000, 18000]);

      now = DateTime(2026, 12, 16, 9);
      final due = app.dueSalaries.single;
      expect((due.workplace.id, due.amount), ('w', 5000));
      expect(app.receiveSalary('w', DateTime(2026, 12, 15), 5000), isTrue);
      expect(app.currentBalance, 15000);
      expect(app.dueSalaries, isEmpty);
      expect([for (final m in app.forecastMonths()) m.end], [15000, 18000, 18000]);
    });

    test('書き出し→取り込みで退職済みのまま。退職済みの日を知らない版を通ると勤務中に戻るが、金額は同じ', () async {
      final app = await randomHousehold(3);
      for (final w in app.workplaces.toList()) {
        app.retireWorkplace(w.id, DateTime(2026, 12, 1));
      }
      final json = app.exportJson();
      final before = _money(app);
      await app.importJson(json);
      expect(app.workplaces.map((w) => w.retiredOn).toSet(), {DateTime(2026, 12, 1)});
      expect(_money(app), before);

      final old = jsonDecode(json) as Map<String, dynamic>;
      for (final w in old['workplaces'] as List) {
        (w as Map).remove('retiredOn');
      }
      await app.importJson(jsonEncode(old));
      expect(app.workplaces.every((w) => !w.isRetired), isTrue);
      expect(_money(app), before);
    });

    test('勤務先のほかの項目を変えても（copyWith）、退職済みの印は残る', () {
      final w = _job('w').withRetiredOn(DateTime(2026, 12, 1)).copyWith(name: '別の名前');
      expect((w.name, w.retiredOn), ('別の名前', DateTime(2026, 12, 1)));
      expect(w.withRetiredOn(null).isRetired, isFalse);
    });

    test('再起動しても退職済みのまま（端末の保存）', () async {
      final app = await fixedApp(kTestNow);
      app.addWorkplace(_job('w'));
      app.retireWorkplace('w', DateTime(2026, 12, 18, 10));
      await app.store.drain();
      SharedPreferences.resetStatic();
      final again = await reloadApp(kTestNow);
      expect(again.workplaces.single.retiredOn, DateTime(2026, 12, 18));
    });
  });

  group('選ぶ一覧', () {
    // カフェ（退職済み）と本屋（勤務中）。カフェの方が先に登録されている
    Future<HouseholdHarness> cafeAndBooks() async {
      final app = await fixedApp(kTestNow); // 2026-12-18
      app.addWorkplace(_job('cafe', name: 'カフェ'));
      app.addWorkplace(_job('book', name: '本屋'));
      app.shiftRepository.addShift(DateTime(2026, 11, 5), _shift(DateTime(2026, 11, 5), id: 'cafe'));
      app.shiftRepository.addShift(DateTime(2026, 11, 6), _shift(DateTime(2026, 11, 6), id: 'book', name: '本屋', hours: 4));
      app.retireWorkplace('cafe', DateTime(2026, 11, 30));
      return app;
    }

    test('シフトの追加・繰り返し・履歴から・画像の読み取りには出さず、最初に選ぶのは勤務中の勤務先', () async {
      final app = await cafeAndBooks();
      final reader = FakeShiftImageReader();
      final c = containerFor(app, overrides: [shiftImageReaderProvider.overrideWithValue(reader)]);
      addTearDown(c.dispose);
      final day = DateTime(2026, 12, 20);
      final form = c.read(shiftFormViewModelProvider((day: day, id: null)));
      expect([for (final w in form.workplaces) w.name], ['本屋']);
      expect(form.initial.workplaceId, 'book');
      final recurring = c.read(recurringShiftViewModelProvider(day));
      expect([for (final w in recurring.workplaces) w.name], ['本屋']);
      expect(recurring.initial.workplaceId, 'book');
      expect([for (final t in c.read(shiftTemplatesViewModelProvider)) t.workplaceId], ['book']);
      final image = c.read(shiftImageImportViewModelProvider(null));
      expect([for (final w in image.workplaces) w.name], ['本屋']);
      expect(image.workplaceId, 'book');
      await settle();
    });

    test('過去のシフトの編集では、その勤務先のまま開く（手動に変わらない）。保存しても勤務先と金額が変わらない', () async {
      final app = await cafeAndBooks();
      final c = containerFor(app);
      addTearDown(c.dispose);
      final provider = shiftFormViewModelProvider((day: DateTime(2026, 11, 5), id: app.shifts['2026-11-05']!.single.id));
      c.listen(provider, (_, _) {});
      final s = c.read(provider);
      expect([for (final w in s.workplaces) w.name], ['カフェ（退職済み）', '本屋']);
      expect(s.initial.workplaceId, 'cafe');
      expect(c.read(provider.notifier).save(s.initial), isNull);
      final saved = app.shifts['2026-11-05']!.single;
      expect((saved.workplaceId, saved.workplace, saved.earnings), ('cafe', 'カフェ', 5000));
    });

    test('入金の選択肢: 受け取っていない給料がある間だけ出す。無くなっても「その他の給料」からは選べる', () async {
      final app = await cafeAndBooks();
      List<String> ids(DateTime d) => [for (final s in app.session.calc.income.salariesForDeposit(d)) s.payday.workplace.id];
      final day = DateTime(2026, 12, 15); // 給料日
      expect(ids(day), ['cafe', 'book']);
      expect(app.addDeposit(5000, salary: app.paydayOn('cafe', day)), isTrue);
      expect(ids(day), ['book']);
      // 見込みの無い給料日（1/15）: 勤務中の勤務先だけ出す
      app.store.debugMutableState.shifts.clear();
      expect(ids(DateTime(2027, 1, 15)).toSet(), {'book'});
      expect([for (final s in app.session.calc.income.otherSalariesFor(DateTime(2027, 1, 15))) s.payday.workplace.id], contains('cafe'));
    });

    test('収入の内訳: 退職した後の月には、シフトも実給料も無い勤務先を出さない。退職した月までと、実給料を入れた月は出す', () async {
      final app = await cafeAndBooks();
      app.setActualSalaryOfWorkplace(DateTime(2027, 1), 'cafe', 700);
      List<String> names(DateTime m) => [for (final w in app.session.calc.income.incomeByWorkplaceOf(m)) w.name];
      expect(names(DateTime(2026, 10)), unorderedEquals(['カフェ', '本屋']));
      expect(names(DateTime(2026, 11)), unorderedEquals(['カフェ', '本屋']));
      expect(names(DateTime(2026, 12)), ['本屋']);
      expect(names(DateTime(2027, 1)), unorderedEquals(['カフェ', '本屋']));
    });

    test('CSV: 同じ名前の退職済みの勤務先につなぐ（作らない・勤務中に戻さない）。件数を知らせる。勤務中の同じ名前があればそちら', () async {
      const csv = '日付,勤務先,開始,終了,休憩(分),時給,給与\n'
          '2026-10-01,カフェ,2026-10-01T09:00:00.000,2026-10-01T12:00:00.000,0,1000,3000\n'
          '2026-10-02,本屋,2026-10-02T09:00:00.000,2026-10-02T12:00:00.000,0,1000,3000\n';
      final app = await cafeAndBooks();
      final r = app.importShiftsCsv(csv);
      expect((r.imported, r.retired), (2, 1));
      expect([for (final w in app.workplaces) (w.id, w.isRetired)], [('cafe', true), ('book', false)]);
      expect(app.shifts['2026-10-01']!.single.workplaceId, 'cafe');

      final again = await cafeAndBooks();
      again.addWorkplace(_job('cafe2', name: 'カフェ')); // 同じ名前で入り直した
      expect(again.importShiftsCsv(csv).retired, 0);
      expect(again.shifts['2026-10-01']!.single.workplaceId, 'cafe2');
    });
  });

  group('以前の版で削除した勤務先のシフト', () {
    // 「カフェ」を削除した後のデータ: シフトは古い ID のまま。本屋は残っている。残高は 12/1 に 0 円
    Future<HouseholdHarness> orphans({bool withBooks = true}) async {
      final app = await fixedApp(DateTime(2026, 12, 10, 9));
      if (withBooks) app.addWorkplace(_job('book', name: '本屋'));
      app.store.debugMutableState
        ..currentBalance = 0
        ..balanceUpdatedAt = DateTime(2026, 12, 1);
      addShift(app, _shift(DateTime(2026, 11, 5), id: 'gone'));
      addShift(app, _shift(DateTime(2026, 11, 6), id: 'gone', hours: 3));
      await app.saveData();
      return app;
    }

    test('再起動しても勤務先を勝手に作らない。ID の無い昔のシフトからは、今までどおり作る', () async {
      final app = await orphans();
      addShift(app, _shift(DateTime(2026, 11, 7), name: '倉庫'));
      await app.saveData();
      SharedPreferences.resetStatic();
      final again = await reloadApp(DateTime(2026, 12, 10, 9));
      expect([for (final w in again.workplaces) w.name], ['本屋', '倉庫']);
      expect(again.shifts['2026-11-05']!.single.workplaceId, 'gone');
    });

    test('ID の無い昔のシフトは、同じ名前の退職済みの勤務先につながる（新しく作らない）', () async {
      final app = await orphans();
      app.addWorkplace(_job('old', name: '倉庫'));
      app.retireWorkplace('old', DateTime(2026, 11, 30));
      addShift(app, _shift(DateTime(2026, 11, 7), name: '倉庫'));
      await app.saveData();
      SharedPreferences.resetStatic();
      final again = await reloadApp(DateTime(2026, 12, 10, 9));
      expect([for (final w in again.workplaces) w.id], ['book', 'old']);
      expect(again.shifts['2026-11-07']!.single.workplaceId, 'old');
    });

    test('つなぐまで給料は予想に入らないので確認待ちに出す。選んだ勤務先につなぐと、その給料日で予想に入る', () async {
      final app = await orphans();
      expect(app.forecastMonths().first.end, 0);
      final u = app.session.calc.income.unlinkedShifts.single;
      expect((u.missingId, u.name, u.count, u.first, u.last),
          ('gone', 'カフェ', 2, DateTime(2026, 11, 5, 9), DateTime(2026, 11, 6, 9)));
      final notice = app.homeNotices.singleWhere((n) => n.kind == HomeNoticeKind.unlinkedShifts);
      expect(notice.title, contains('カフェ'));

      app.addWorkplace(_job('new', name: 'カフェ'));
      expect(app.shiftRepository.linkShifts('gone', 'new'), 2);
      expect(app.forecastMonths().first.end, 8000); // 5 時間＋3 時間（12/15 払い）
      expect(app.session.calc.income.unlinkedShifts, isEmpty);
      expect(app.homeNotices.where((n) => n.kind == HomeNoticeKind.unlinkedShifts), isEmpty);
    });

    test('昔のシフトだけなら確認待ちには出さない（勤務先の一覧には出す）', () async {
      final app = await fixedApp(DateTime(2027, 2, 10, 9));
      addShift(app, _shift(DateTime(2026, 11, 30), id: 'gone'));
      await app.saveData();
      expect(app.session.calc.income.unlinkedShifts, hasLength(1));
      expect(app.homeNotices.where((n) => n.kind == HomeNoticeKind.unlinkedShifts), isEmpty);
      addShift(app, _shift(DateTime(2026, 12, 1), id: 'gone'));
      await app.saveData();
      expect(app.homeNotices.where((n) => n.kind == HomeNoticeKind.unlinkedShifts), hasLength(1));
    });
  });

  // ⚠️ 勤務先が 1 つも無いと、給料は「前の月の合計を 25 日に」足す。以前はこの経路だけ、残高を書いた日を見ていなかった
  group('勤務先が無いときの給料も、残高を書いた日より後の分だけ予想に入れる', () {
    for (final (written, end, forecast) in [
      (DateTime(2026, 12, 24, 20), 15000, 5000), // 給料日（12/25）の前に書いた → これから入る
      (DateTime(2026, 12, 25, 20), 10000, 0), // 給料日に書いた → 残高に入っている（勤務先があるときと同じ規則）
      (DateTime(2026, 12, 26, 9), 10000, 0), // 入った後に書いた → もう足さない（以前は 15,000 円になっていた）
    ]) {
      test('${written.month}/${written.day} に 10,000 円と書いた', () async {
        final app = await fixedApp(DateTime(2026, 12, 26, 10));
        addShift(app, _shift(DateTime(2026, 11, 5))); // 5,000 円
        app.store.debugMutableState
          ..currentBalance = 10000
          ..balanceUpdatedAt = written;
        await app.saveData();
        expect(app.forecastMonths().first.end, end);
        expect(app.incomeForecastIn(DateTime(2026, 12)), forecast);
        expect(app.thisMonthBalance, end);
      });
    }

    test('残高を書いていなければ、今までどおり足す', () async {
      final app = await fixedApp(DateTime(2026, 12, 26, 10));
      addShift(app, _shift(DateTime(2026, 11, 5)));
      await app.saveData();
      expect(app.forecastMonths().first.end, 5000);
    });
  });

  group('画面', () {
    Future<void> pump(WidgetTester t, HouseholdHarness app, Widget screen) async {
      t.view.physicalSize = const Size(390, 1500);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);
      await t.pumpWidget(hostApp(app, MaterialApp(home: screen)));
      await t.pumpAndSettle();
    }

    testWidgets('退職済みにする: 残るもの・受け取っていない給料・これからのシフトを見せてから。書きかけの入力は残る。勤務中に戻せる', (t) async {
      final app = await fixedApp(kTestNow); // 12/18
      app.addWorkplace(_job('w', name: 'カフェ'));
      for (final d in [DateTime(2026, 12, 3), DateTime(2026, 12, 18), DateTime(2026, 12, 19), DateTime(2026, 12, 24)]) {
        app.shiftRepository.addShift(d, _shift(d, id: 'w'));
      }
      await pump(t, app, const WorkplaceEditScreen(workplaceId: 'w'));
      expect(find.text('シフト 4 件があるため、完全には削除できません'), findsOneWidget);
      expect(t.widget<TextButton>(find.widgetWithText(TextButton, '完全に削除する')).onPressed, isNull);
      await t.enterText(find.widgetWithText(TextField, 'カフェ'), '書きかけ');

      await t.tap(find.text('退職済みにする'));
      await t.pumpAndSettle();
      expect(find.text('「カフェ」を退職済みにしますか？'), findsOneWidget);
      expect(find.text('1/15 給料日 ¥20,000'), findsOneWidget);
      expect(find.text('明日からのシフトが 2 件あります'), findsOneWidget); // 今日（12/18）は数えない
      await t.tap(find.text('キャンセル'));
      await t.pumpAndSettle();
      expect(app.workplaces.single.isRetired, isFalse);

      await t.tap(find.text('退職済みにする'));
      await t.pumpAndSettle();
      await t.tap(find.widgetWithText(FilledButton, '退職済みにする'));
      await t.pumpAndSettle();
      expect(app.workplaces.single.retiredOn, DateTime(2026, 12, 18));
      expect(find.text('退職済み（2026年12月18日）'), findsOneWidget);
      expect(find.text('書きかけ'), findsOneWidget);
      expect(find.text('退職済みにする'), findsNothing);

      await t.tap(find.text('勤務中に戻す'));
      await t.pumpAndSettle();
      expect(app.workplaces.single.isRetired, isFalse);
      expect(find.text('退職済みにする'), findsOneWidget);
    });

    testWidgets('完全に削除: 関係するデータが無ければ削除できる。確認している間にシフトが増えたら削除しない', (t) async {
      final app = await fixedApp(kTestNow);
      app.addWorkplace(_job('w', name: '間違えて作った'));
      final nav = GlobalKey<NavigatorState>();
      t.view.physicalSize = const Size(390, 1500);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);
      await t.pumpWidget(hostApp(app, MaterialApp(navigatorKey: nav, home: const WorkplaceListScreen())));
      await t.pumpAndSettle();
      await t.tap(find.text('間違えて作った'));
      await t.pumpAndSettle();
      await t.tap(find.text('完全に削除する'));
      await t.pumpAndSettle();
      app.shiftRepository.addShift(DateTime(2026, 12, 19), _shift(DateTime(2026, 12, 19), id: 'w'));
      await t.tap(find.widgetWithText(FilledButton, '完全に削除'));
      await t.pumpAndSettle();
      expect(find.text('関係するデータがあるため、削除していません'), findsOneWidget);
      expect(app.workplaces, hasLength(1));

      app.shiftRepository.removeShift('2026-12-19', 0);
      await t.pumpAndSettle();
      await t.tap(find.text('完全に削除する'));
      await t.pumpAndSettle();
      await t.tap(find.widgetWithText(FilledButton, '完全に削除'));
      await t.pumpAndSettle();
      expect(app.workplaces, isEmpty);
      expect(find.byType(WorkplaceEditScreen), findsNothing); // 一覧に戻る
    });

    testWidgets('一覧: 退職済みは畳んで分ける。つながりの切れたシフトを、選んだ勤務先につなぐ', (t) async {
      final app = await fixedApp(kTestNow);
      app.addWorkplace(_job('book', name: '本屋'));
      app.addWorkplace(_job('old', name: '倉庫'));
      app.retireWorkplace('old', DateTime(2026, 11, 30));
      addShift(app, _shift(DateTime(2026, 11, 5), id: 'gone'));
      await pump(t, app, const WorkplaceListScreen());
      expect(find.text('本屋'), findsOneWidget);
      expect(find.text('倉庫'), findsNothing);
      await t.tap(find.text('退職済み（1）'));
      await t.pumpAndSettle();
      expect(find.text('倉庫'), findsOneWidget);
      expect(find.text('2026/11/30 に退職済み'), findsOneWidget);

      expect(find.text('「カフェ」のシフト 1 件が、勤務先とつながっていません'), findsOneWidget);
      await t.tap(find.text('勤務先を選ぶ'));
      await t.pumpAndSettle();
      await t.tap(find.widgetWithText(SimpleDialogOption, '倉庫'));
      await t.pumpAndSettle();
      expect(app.shifts['2026-11-05']!.single.workplaceId, 'old');
      expect(find.text('シフト 1 件をつなぎました'), findsOneWidget);
      expect(find.textContaining('つながっていません'), findsNothing);
    });

    test('編集の ViewModel: 受け取っていない給料（62 日前〜翌々月末）・関係するデータ', () async {
      final app = await fixedApp(kTestNow); // 12/18
      app.addWorkplace(_job('w'));
      for (final d in [DateTime(2026, 9, 1), DateTime(2026, 10, 1), DateTime(2026, 11, 1), DateTime(2027, 1, 5), DateTime(2027, 2, 5)]) {
        app.shiftRepository.addShift(d, _shift(d, id: 'w'));
      }
      app.receiveSalary('w', DateTime(2026, 11, 15), 5000);
      final c = containerFor(app);
      addTearDown(c.dispose);
      final s = c.read(workplaceEditViewModelProvider('w'));
      // 9 月分（10/15）は 62 日より前。10 月分（11/15）は受け取った。1 月分は 2/15。2 月分（3/15）は翌々月末より後
      expect(s.unpaid, [(date: DateTime(2026, 12, 15), amount: 5000), (date: DateTime(2027, 2, 15), amount: 5000)]);
      expect(s.usage, 'シフト 5 件・実給料 1 件・給料の受け取りの記録 1 件・入出金の履歴 1 件');
      expect((s.canDelete, s.futureShifts), (false, 2));
      expect(c.read(workplaceListViewModelProvider).retired, isEmpty);
    });
  });
}
