// 💡 給料日が休みで翌月・前月にずれる勤務先の、受け取りと実給料（GPT 再々レビュー R4）。
//   ⚠️ いまの版では、ここの「R4」のテストは落ちる（指摘の再現）。受け取り済みの記録を「ずらしたあとの日付の月」で
//     付けているため、同じ月に給料日が 2 回あると、受け取っていない方まで受け取り済みになり、実給料も別の月へ書く。
//     記録の形と既存データの移行が要るので、設計（docs/salary-month-design.md）の承認を待って直す。それまでは skip。
//     落ちることの確認: flutter test --run-skipped test/salary_pay_month_test.dart
//   💡 直すときは [_kWaiting] を null にする。期待値は手計算（コメントのとおり）で、直したあとも変えない
//     （操作の引数は、承認された設計に合わせて足す。例: 手動入金で選んだ給料）
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/ui/features/balance/view_models/balance_actions_view_model.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/household_harness.dart';
import 'support/test_app.dart';

const String _kWaiting = 'R4: 移行設計（docs/salary-month-design.md）の承認待ち。いまの版では落ちる（指摘の再現）';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late DateTime now;
  setUp(() => SharedPreferences.resetStatic());

  /// 時給 1,000 円の勤務先「w」と、勤務日ごとの時間。残高は [balanceAt] に 0 円と入力した
  Future<HouseholdHarness> worker({
    required int day,
    required PaydayAdjust adjust,
    int offset = 1,
    required Map<DateTime, int> hours,
    required DateTime balanceAt,
    required DateTime at,
  }) async {
    now = balanceAt;
    final app = await clockApp(() => now);
    app.shiftRepository.addWorkplace(Workplace(
        id: 'w',
        name: 'カフェ',
        colorValue: 1,
        closingDay: 31,
        paydayDay: day,
        paydayMonthOffset: offset,
        paydayAdjust: adjust,
        wagePeriods: [WagePeriod(hourlyWage: 1000)]));
    final w = app.workplaces.single;
    for (final e in hours.entries) {
      final start = DateTime(e.key.year, e.key.month, e.key.day, 9);
      app.shiftRepository.addShift(e.key, shiftAt(w, start, start.add(Duration(hours: e.value))));
    }
    app.balanceRepository.updateBalance(0);
    now = at;
    return app;
  }

  Future<HouseholdHarness> restart(HouseholdHarness app) async {
    await app.store.drain();
    SharedPreferences.resetStatic();
    final again = HouseholdHarness(clock: () => now);
    await again.ready;
    return again;
  }

  String md(DateTime d) => '${d.month}/${d.day}';
  // 予想に入っている給料（日付 額）
  List<String> forecast(HouseholdHarness app) => [
        for (final m in app.forecastMonths())
          for (final l in m.lines)
            if (l.kind == ForecastKind.income) '${md(l.date)} ${l.amount}',
      ]..sort();
  List<String> due(HouseholdHarness app) => [for (final d in app.dueSalaries) '${md(d.payDate)} ${d.amount}'];

  // 月末払い・翌営業日。2027/10/31 は日曜 → 9 月分 5,000 円は 11/1、10 月分 6,000 円は 11/30（火）
  Future<HouseholdHarness> monthEnd({int september = 5, int october = 6}) => worker(
        day: 31,
        adjust: PaydayAdjust.after,
        hours: {DateTime(2027, 9, 2): september, DateTime(2027, 10, 2): october},
        balanceAt: DateTime(2027, 10, 20, 9),
        at: DateTime(2027, 11, 3, 10),
      );

  group('月をまたがない給料（25 日払い・前営業日）: いまも正しい。直したあとも変わらない', () {
    // 2027/10/25（月）と 11/25（木）
    Future<HouseholdHarness> cafe() => worker(
          day: 25,
          adjust: PaydayAdjust.before,
          hours: {DateTime(2027, 9, 2): 5, DateTime(2027, 10, 2): 6},
          balanceAt: DateTime(2027, 10, 20, 9),
          at: DateTime(2027, 10, 26, 10),
        );

    test('受け取った月だけが受け取り済みになり、実給料は 9 月分に入る。再起動しても同じ', () async {
      var app = await cafe();
      expect(due(app), ['10/25 5000']);
      expect(forecast(app), ['10/25 5000', '11/25 6000']);
      expect(app.receiveSalary('w', DateTime(2027, 10, 25), 5000), isTrue);
      for (var i = 0; i < 2; i++) {
        expect(app.currentBalance, 5000);
        expect(app.actualSalariesByWp, {'2027-09|w': 5000});
        expect(due(app), isEmpty);
        expect(forecast(app), ['11/25 6000']);
        app = await restart(app);
      }
    });

    test('取り消すと、残高と確認待ちが戻る', () async {
      final app = await cafe();
      app.receiveSalary('w', DateTime(2027, 10, 25), 5000);
      app.undoBalanceEntry(app.balanceHistory.single.id);
      expect(app.currentBalance, 0);
      expect(due(app), ['10/25 5000'], reason: '基準日は今日まで進んでいるので、予想ではなく確認待ちに出る');
      expect(forecast(app), ['11/25 6000']);
    });
  });

  group('R4 月末払い・翌営業日（指摘の再現条件）', () {
    test('11/1 の給料を受け取ると、9 月分の実給料になり、11/30 の給料は予想と確認待ちに残る（再起動しても）', () async {
      var app = await monthEnd();
      expect(due(app), ['11/1 5000']);
      expect(forecast(app), ['11/1 5000', '11/30 6000']);
      expect(app.receiveSalary('w', DateTime(2027, 11), 5000), isTrue);
      for (var i = 0; i < 2; i++) {
        expect(app.currentBalance, 5000);
        expect(app.actualSalariesByWp, {'2027-09|w': 5000});
        expect(due(app), isEmpty);
        expect(forecast(app), ['11/30 6000']);
        app = await restart(app);
      }
      now = DateTime(2027, 12, 1, 9);
      expect(due(app), ['11/30 6000']);
    }, skip: _kWaiting);

    test('入力済みの 10 月分の実給料 6,000 円は、上書きされない', () async {
      final app = await monthEnd(october: 0);
      app.setActualSalaryOfWorkplace(DateTime(2027, 10), 'w', 6000);
      app.receiveSalary('w', DateTime(2027, 11), 5000);
      expect(app.actualSalariesByWp, {'2027-09|w': 5000, '2027-10|w': 6000});
      expect(forecast(app), ['11/30 6000']);
    }, skip: _kWaiting);

    test('2 回が同じ額でも、受け取った方だけが済みになる。両方受け取ると両方の月に入る', () async {
      final app = await monthEnd(october: 5);
      app.receiveSalary('w', DateTime(2027, 11), 5000);
      expect(forecast(app), ['11/30 5000']);
      now = DateTime(2027, 12, 1, 9);
      expect(app.receiveSalary('w', DateTime(2027, 11, 30), 5000), isTrue);
      expect(app.currentBalance, 10000);
      expect(due(app), isEmpty);
      expect(app.actualSalariesByWp, {'2027-09|w': 5000, '2027-10|w': 5000});
    }, skip: _kWaiting);

    test('取り消し: 受け取った 11/1 の分だけが戻り、10 月分の実給料と 11/30 の給料は変わらない', () async {
      final app = await monthEnd(october: 0);
      app.setActualSalaryOfWorkplace(DateTime(2027, 10), 'w', 6000);
      app.receiveSalary('w', DateTime(2027, 11), 5000);
      app.undoBalanceEntry(app.balanceHistory.single.id);
      expect(app.currentBalance, 0);
      expect(app.actualSalariesByWp['2027-10|w'], 6000);
      expect(due(app), ['11/1 5000']);
      expect(forecast(app), ['11/30 6000']);
    }, skip: _kWaiting);

    test('カレンダーに出る額（端末の中・Google への書き出しの元）: 受け取ったあとも 11/1 は 5,000 円、11/30 は 6,000 円', () async {
      final app = await monthEnd();
      app.receiveSalary('w', DateTime(2027, 11), 5000);
      expect([for (final p in app.paydaysOnDay(DateTime(2027, 11, 1))) p.amount], [5000]);
      expect([for (final p in app.paydaysOnDay(DateTime(2027, 11, 30))) p.amount], [6000]);
      expect([
        for (final p in app.paydaysNear(now))
          if (p.amount > 0) '${md(p.date)} ${p.amount}',
      ], ['11/1 5000', '11/30 6000']);
    }, skip: _kWaiting);

    test('入金のお知らせ（11/1）: 勤務先と 9 月分の見込み 5,000 円を出す。反映すると 9 月分の実給料になる', () async {
      final app = await monthEnd();
      app.addDepositNotices([(sourceId: 'mail1', date: DateTime(2027, 11, 1, 9))]);
      final c = containerFor(app);
      addTearDown(c.dispose);
      final actions = c.read(_actions);
      final setup = actions.depositSetupOf(app.pendingDeposits.single);
      expect((setup.initialWorkplaceId, setup.initialAmountText), ('w', '5000'));
      expect(due(app), isEmpty, reason: 'お知らせの方で確認するので、確認待ちには重ねて出さない');
      expect(actions.applyDeposit('mail1', '5000', workplaceId: 'w', prefilled: 5000), isNull);
      expect(app.actualSalariesByWp, {'2027-09|w': 5000});
      expect(forecast(app), ['11/30 6000']);
    }, skip: _kWaiting);
  });

  // 1 日払い・前営業日。2027/8/1 は日曜 → 6 月分 5,000 円は 7/1（木）、7 月分 6,000 円は 7/30（金）
  group('R4 月初払い・前営業日', () {
    Future<HouseholdHarness> monthStart() => worker(
          day: 1,
          adjust: PaydayAdjust.before,
          hours: {DateTime(2027, 6, 2): 5, DateTime(2027, 7, 2): 6},
          balanceAt: DateTime(2027, 6, 20, 9),
          at: DateTime(2027, 7, 2, 10),
        );

    test('7/1 の給料を受け取っても、7/30 の給料は予想に残る', () async {
      final app = await monthStart();
      expect(app.receiveSalary('w', DateTime(2027, 7), 5000), isTrue);
      expect(app.actualSalariesByWp, {'2027-06|w': 5000});
      expect(forecast(app), ['7/30 6000']);
    }, skip: _kWaiting);

    test('7/30 を過ぎたら、8/1 を待たずに確認待ちに出る', () async {
      final app = await monthStart();
      now = DateTime(2027, 7, 31, 10);
      expect(due(app), ['7/1 5000', '7/30 6000']);
    }, skip: _kWaiting);
  });

  // 月末払い・翌営業日。2027/12/31 は年末の休業日 → 2028/1/4（火）。次は 2028/1/31（月）
  group('R4 年またぎ・当月／翌月／翌々月払い', () {
    for (final offset in [0, 1, 2]) {
      final december = DateTime(2027, 12 - offset), january = DateTime(2028, 1 - offset);
      test('$offset か月後の支払い: 1/4 に受け取ると ${december.year}/${december.month} の分になり、1/31 は残る', () async {
        final app = await worker(
          day: 31,
          adjust: PaydayAdjust.after,
          offset: offset,
          hours: {DateTime(december.year, december.month, 2): 5, DateTime(january.year, january.month, 2): 6},
          balanceAt: DateTime(2027, 12, 20, 9),
          at: DateTime(2028, 1, 5, 10),
        );
        expect(due(app), ['1/4 5000']);
        expect([for (final p in app.paydaysOnDay(DateTime(2028, 1, 4))) p.amount], [5000], reason: 'カレンダー');
        expect(app.receiveSalary('w', DateTime(2028, 1, 4), 5000), isTrue);
        expect(app.actualSalariesByWp, {'${december.year}-${'${december.month}'.padLeft(2, '0')}|w': 5000});
        expect(forecast(app), ['1/31 6000']);
      }, skip: _kWaiting);
    }
  });

  // 25 日払い・前営業日。2027/12/25 は土曜 → 11 月分 5,000 円は 12/24（金）、12 月分 6,000 円は 2028/1/25（火）
  test('R4 給料日と違う日の手動入金: 12/24 の給料を 1/4 に入れると、12/24 の分が済みになり、1/25 は残る', () async {
    final app = await worker(
      day: 25,
      adjust: PaydayAdjust.before,
      hours: {DateTime(2027, 11, 2): 5, DateTime(2027, 12, 2): 6},
      balanceAt: DateTime(2027, 12, 20, 9),
      at: DateTime(2028, 1, 4, 10),
    );
    final c = containerFor(app);
    addTearDown(c.dispose);
    expect(c.read(_actions).addDeposit('5000', workplaceId: 'w'), isNull);
    // ⚠️ いまの版は 12/24 が確認待ちに残り（もう一度受け取ると二重）、1/25 が予想から消える
    expect(due(app), isEmpty);
    expect(forecast(app), ['1/25 6000']);
    expect(app.actualSalariesByWp, {'2027-11|w': 5000});
  }, skip: _kWaiting);
}

final _actions = Provider<BalanceActions>((ref) => ref.watch(balanceActionsProvider));
