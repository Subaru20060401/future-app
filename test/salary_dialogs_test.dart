// 💡 どの給料かを選ぶ画面（R4）: 入金のお知らせ・手入力の入金・以前の記録の確認・別の月に入った実給料の確認。
//   ・入金した日から給料を決めつけない。1 つに決まらなければ、選ぶまで反映できない
//   ・勤務先は時給 1,000 円。カフェ・本屋とも月末締め・翌月払い
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:my_counter_app/app/providers.dart';
import 'package:my_counter_app/domain/household/household_codec.dart';
import 'package:my_counter_app/domain/household/household_state.dart';
import 'package:my_counter_app/ui/features/balance/view_models/balance_actions_view_model.dart';
import 'package:my_counter_app/ui/features/balance/widgets/balance_dialogs.dart';
import 'package:my_counter_app/ui/features/home/view_models/home_notices_view_model.dart';
import 'package:my_counter_app/ui/features/home/widgets/home_cards.dart';

import 'support/household_harness.dart';
import 'support/test_app.dart';

Workplace _workplace(String id, String name, {int day = 25, PaydayAdjust adjust = PaydayAdjust.before}) => Workplace(
    id: id, name: name, closingDay: 31, paydayDay: day, paydayMonthOffset: 1, paydayAdjust: adjust,
    wagePeriods: [WagePeriod(hourlyWage: 1000)]);

void main() {
  setUpAll(() => initializeDateFormatting('ja_JP', null));

  /// [shifts]: 勤務先の並び順・勤務日・時間。残高は 100,000 円
  Future<HouseholdHarness> open(
    WidgetTester t, {
    required DateTime now,
    required List<Workplace> workplaces,
    required List<(int, DateTime, int)> shifts,
    void Function(HouseholdState s)? old, // 以前の版の記録など
    required Future<void> Function(BuildContext c, HouseholdHarness a) dialog,
  }) async {
    late HouseholdHarness a;
    await t.runAsync(() async {
      final s = HouseholdState()
        ..workplaces.addAll(workplaces)
        ..currentBalance = 100000
        ..balanceUpdatedAt = DateTime(now.year, now.month, now.day)
        ..balanceEnteredAt = DateTime(now.year, now.month, now.day);
      for (final (i, day, hours) in shifts) {
        final start = DateTime(day.year, day.month, day.day, 9);
        s.shifts.putIfAbsent('${day.year}-${'${day.month}'.padLeft(2, '0')}-${'${day.day}'.padLeft(2, '0')}', () => []).add(ShiftData(
            id: 's$i${day.month}', workplace: workplaces[i].name, workplaceId: workplaces[i].id, hourlyWage: 1000,
            start: start, end: start.add(Duration(hours: hours))));
      }
      old?.call(s);
      a = await fixedApp(now, prefs: {
        ...HouseholdCodec.toStorage(s.view())..remove('saved_salary_receipts'),
        'migrated_salary_paid_through_202608': true,
      });
    });
    await t.pumpWidget(hostApp(
        a,
        MaterialApp(
          home: Scaffold(
            body: Builder(builder: (c) => TextButton(onPressed: () => dialog(c, a), child: const Text('開く'))),
          ),
        )));
    await t.tap(find.text('開く'));
    await t.pumpAndSettle();
    return a;
  }

  Future<void> press(WidgetTester t, String label) async {
    await t.ensureVisible(find.text(label).last);
    await t.tap(find.text(label).last);
    await t.pumpAndSettle();
  }

  bool selected(WidgetTester t, String label) =>
      t.widget<ChoiceChip>(find.ancestor(of: find.text(label), matching: find.byType(ChoiceChip))).selected;
  String amount(WidgetTester t) => t.widget<TextField>(find.widgetWithText(TextField, '入金額')).controller!.text;

  group('入金のお知らせ', () {
    // 2027/11/25（木）。カフェ・本屋の 10 月分がどちらもこの日。カフェは 9 月分（10/25）も受け取っていない
    final shifts = [(0, DateTime(2027, 9, 2), 4), (0, DateTime(2027, 10, 2), 6), (1, DateTime(2027, 10, 3), 3)];
    Future<HouseholdHarness> notice(WidgetTester t, {List<(int, DateTime, int)>? work}) => open(t,
        now: DateTime(2027, 11, 25, 12),
        workplaces: [_workplace('cafe', 'カフェ'), _workplace('book', '本屋')],
        shifts: work ?? shifts,
        old: (s) => s.pendingDeposits.add(DepositNotice(sourceId: 'm1', date: DateTime(2027, 11, 25, 9))),
        dialog: (c, a) => showDepositDialog(c, a.pendingDeposits.single));

    testWidgets('給料日が近い給料が 2 つ: 決めつけない。選ぶまで反映できない。選ぶと見込みの額が入る', (t) async {
      final a = await notice(t);
      expect(amount(t), isEmpty);
      expect([for (final l in ['カフェの給料', '本屋の給料', 'その他の入金']) selected(t, l)], [false, false, false]);
      await t.enterText(find.widgetWithText(TextField, '入金額'), '3000');
      await press(t, '残高に追加');
      expect(find.text('何の入金か選んでください'), findsOneWidget);
      expect(a.currentBalance, 100000);

      await press(t, 'カフェの給料'); // 11/25 が近い。10/25 も選べる
      expect(amount(t), '6000');
      expect((selected(t, '10/25 の給料（9月分） ¥4,000'), selected(t, '11/25 の給料（10月分） ¥6,000')), (false, true));
      expect(find.text('※ 10月分の実給料としても記録します'), findsOneWidget);
      await press(t, '10/25 の給料（9月分） ¥4,000');
      expect(amount(t), '4000');
      expect(find.text('※ 9月分の実給料としても記録します'), findsOneWidget);
      await press(t, '残高に追加');
      expect(a.currentBalance, 104000);
      expect(a.actualSalariesByWp, {'2027-09|cafe': 4000});
      expect([for (final d in a.dueSalaries) '${d.workplace.id} ${d.payDate.month}/${d.payDate.day}'], ['cafe 11/25', 'book 11/25']);
    });

    testWidgets('近い給料が 1 つなら、初めから選んでおく。見込みの無い給料に変えると、入れておいた額は消す（打った額は残す）', (t) async {
      final a = await notice(t, work: [(0, DateTime(2027, 10, 2), 6)]);
      // 本屋はシフトが無い（見込み 0 円）が、給料日が近いので選べる。近い給料が 2 つあるので決めつけない
      expect((selected(t, 'カフェの給料'), selected(t, '本屋の給料'), amount(t)), (false, false, ''));
      await press(t, 'カフェの給料');
      expect(amount(t), '6000');
      await press(t, '本屋の給料');
      expect(amount(t), '');
      await t.enterText(find.widgetWithText(TextField, '入金額'), '2500');
      await press(t, '本屋の給料'); // もう一度押すと外れる → その他の入金
      expect((selected(t, 'その他の入金'), amount(t)), (true, '2500'));
      await press(t, '本屋の給料');
      expect(amount(t), '2500');
      await press(t, '残高に追加');
      expect((a.currentBalance, a.actualSalariesByWp['2027-10|book']), (102500, 2500));
    });
  });

  group('手入力の入金', () {
    // 12/1。10/25 と 11/25 の給料をどちらも受け取っていない（どちらも 3 日以内ではない）
    Future<HouseholdHarness> manual(WidgetTester t) => open(t,
        now: DateTime(2027, 12, 1, 12),
        workplaces: [_workplace('cafe', 'カフェ')],
        shifts: [(0, DateTime(2027, 9, 2), 4), (0, DateTime(2027, 10, 2), 6)],
        dialog: (c, _) => showManualDepositDialog(c));

    testWidgets('まだ受け取っていない給料が 2 つ: 勤務先を選んだだけでは反映できない', (t) async {
      final a = await manual(t);
      expect(selected(t, 'その他の入金'), isTrue);
      await t.enterText(find.widgetWithText(TextField, '入金額'), '4100');
      await press(t, 'カフェの給料');
      expect(find.text('どの給料か選んでください'), findsOneWidget);
      await press(t, '入金する');
      expect((a.currentBalance, find.text('どの給料か選んでください').evaluate().length), (100000, 2)); // 欄の下と知らせ
      await press(t, '10/25 の給料（9月分） ¥4,000');
      expect(amount(t), '4100', reason: '手入力の額は変えない');
      await press(t, '入金する');
      expect((a.currentBalance, a.actualSalariesByWp.toString()), (104100, '{2027-09|cafe: 4100}'));
    });

    testWidgets('一覧に無い給料: 勤務月を選んで記録する（半年前の 5 月分）', (t) async {
      final a = await manual(t);
      await t.enterText(find.widgetWithText(TextField, '入金額'), '5000');
      await press(t, '一覧に無い給料');
      await press(t, '入金する');
      expect(a.currentBalance, 100000, reason: 'どの給料かを選ぶまで反映できない');
      await t.tap(find.byKey(const Key('other-salary')));
      await t.pumpAndSettle();
      await press(t, 'カフェ 2027/6/25 の給料（5月分）');
      await press(t, '入金する');
      expect((a.currentBalance, a.actualSalariesByWp.toString()), (105000, '{2027-05|cafe: 5000}'));
    });
  });

  HomeNoticeRow noticeOf(HouseholdHarness a, HomeNoticeKind kind) {
    final c = containerFor(a);
    final row = c.read(homeNoticesProvider).rows.singleWhere((n) => n.kind == kind);
    c.dispose();
    return row;
  }

  // カフェは月末払い・翌営業日。9 月分 5,000 円は 11/1、10 月分 6,000 円は 11/30
  Future<HouseholdHarness> openNotice(WidgetTester t, HomeNoticeKind kind, void Function(HouseholdState s) old) => open(t,
      now: DateTime(2027, 12, 1, 12),
      workplaces: [_workplace('cafe', 'カフェ', day: 31, adjust: PaydayAdjust.after)],
      shifts: [(0, DateTime(2027, 9, 2), 5), (0, DateTime(2027, 10, 2), 6)],
      old: old,
      dialog: (c, a) {
        return openHomeNotice(c, noticeOf(a, kind));
      });
  List<String> due(HouseholdHarness a) => [for (final d in a.dueSalaries) '${d.payDate.month}/${d.payDate.day} ${d.amount}'];

  group('以前の記録が、どの給料のものか分からない', () {
    testWidgets('印を付けた給料だけを受け取り済みにする。残高は変わらず、印の無い給料は確認待ちに戻る', (t) async {
      final a = await openNotice(t, HomeNoticeKind.salaryRecord, (s) => s.paidSalaryKeys.add('cafe|2027-11'));
      expect(due(a), isEmpty);
      expect(find.text('11月は給料日が2回あり、どちらを受け取った記録か分かりません。'), findsOneWidget);
      expect(find.text('受け取っていない'), findsNothing, reason: '受け取ったから付いた記録');
      final button = find.widgetWithText(FilledButton, '印を付けた給料を受け取った');
      expect(t.widget<FilledButton>(button).enabled, isFalse);
      await press(t, '2027/11/1 の給料（9月分）');
      await press(t, '印を付けた給料を受け取った');
      expect((due(a).join(), a.currentBalance), ('11/30 6000', 100000));
      expect(a.homeNotices.where((n) => n.kind == HomeNoticeKind.salaryRecord), isEmpty);
    });

    testWidgets('「あとで」なら何も変えない', (t) async {
      final a = await openNotice(t, HomeNoticeKind.salaryRecord, (s) => s.paidSalaryKeys.add('cafe|2027-11'));
      final r = a.revision;
      await press(t, '2027/11/1 の給料（9月分）');
      await press(t, 'あとで');
      expect((a.revision, a.salaryReceipts.single is UnresolvedReceipt), (r, true));
    });

    testWidgets('受け取っていないかもしれない記録（その月に給料日が無い）には「受け取っていない」を出す', (t) async {
      // 2027/10 は 9/30 と 11/1 の間で給料日が無い → 直前の 9/30（8 月分）が候補。62 日以内なのは 12/1 まで
      final a = await open(t,
          now: DateTime(2027, 12, 1, 12),
          workplaces: [_workplace('cafe', 'カフェ', day: 31, adjust: PaydayAdjust.after)],
          shifts: [(0, DateTime(2027, 8, 2), 5)],
          old: (s) => s.paidSalaryKeys.add('cafe|2027-10'),
          dialog: (c, a) => openHomeNotice(c, noticeOf(a, HomeNoticeKind.salaryRecord)));
      expect(find.text('10月に受け取った記録がありますが、いまの設定では10月に給料日がありません。'), findsOneWidget);
      await press(t, '受け取っていない');
      expect((due(a).join(), a.salaryReceipts.length), ('9/30 5000', 0));
    });

    testWidgets('開いている間に決まっていたら、変えずに知らせる', (t) async {
      final a = await openNotice(t, HomeNoticeKind.salaryRecord, (s) => s.paidSalaryKeys.add('cafe|2027-11'));
      a.balanceRepository.settleSalaryRecord(
          a.salaryReceipts.single as UnresolvedReceipt, [a.paydayOn('cafe', DateTime(2027, 11, 30))]);
      await press(t, '2027/11/1 の給料（9月分）');
      await press(t, '印を付けた給料を受け取った');
      expect(find.text(BalanceActions.recordChanged), findsOneWidget);
      expect(due(a), ['11/1 5000']);
    });
  });

  group('以前の版が別の月に書いた実給料', () {
    void old(HouseholdState s) {
      s.paidSalaryKeys.add('cafe|2027-11');
      s.actualSalariesByWp['2027-10|cafe'] = 5000;
      s.balanceHistory = [
        BalanceEntry(id: 'h', kind: BalanceEntryKind.deposit, label: 'カフェ', amount: 5000, at: DateTime(2027, 11, 3, 10), balanceAfter: 0, workplaceId: 'cafe'),
      ];
    }

    testWidgets('9 月分に移す: 10 月分は見込みの 6,000 円に戻る。読めない額は受け付けない', (t) async {
      final a = await openNotice(t, HomeNoticeKind.straySalary, old);
      expect(due(a), ['11/30 5000']);
      await t.enterText(find.byKey(const Key('stray-correct')), 'abc');
      await press(t, '9月分に移す');
      expect(find.text('金額を入力してください'), findsOneWidget);
      expect(a.actualSalariesByWp, {'2027-10|cafe': 5000});
      await t.enterText(find.byKey(const Key('stray-correct')), '');
      await press(t, '9月分に移す');
      expect(a.actualSalariesByWp, {'2027-09|cafe': 5000});
      expect((due(a).join(), a.currentBalance), ('11/30 6000', 100000));
    });

    testWidgets('このままで正しい: 変えずに、もう聞かない', (t) async {
      final a = await openNotice(t, HomeNoticeKind.straySalary, old);
      await press(t, '10月分のままで正しい');
      expect(a.actualSalariesByWp, {'2027-10|cafe': 5000});
      expect(a.homeNotices.where((n) => n.kind == HomeNoticeKind.straySalary), isEmpty);
    });

    testWidgets('9 月分にもう額があるとき: 10 月分の正しい額を入れるまで直せない', (t) async {
      final a = await openNotice(t, HomeNoticeKind.straySalary, (s) {
        old(s);
        s.actualSalariesByWp['2027-09|cafe'] = 5100;
      });
      await press(t, '10月分を直す');
      expect(find.text('正しい額を入力してください'), findsOneWidget);
      await t.enterText(find.byKey(const Key('stray-correct')), '6,200');
      await press(t, '10月分を直す');
      expect(a.actualSalariesByWp, {'2027-09|cafe': 5100, '2027-10|cafe': 6200});
    });
  });
}
