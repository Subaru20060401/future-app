// 💡 1 つの計算を画面全体で共有する（同じ月の予想の行は 1 回だけ作る）ので、
//   「共有した計算に、どの順で何度聞いても、毎回作り直した計算と同じ答えになる」ことを確かめる。
//   ⚠️ 期待値は毎回作り直した計算（覚えた値を使わない）で、式の正しさは手計算のテストで確かめる
@Timeout(Duration(minutes: 5)) // 乱数の家計をたくさん計算する。遅い端末（Windows で並列など）では既定の 30 秒に収まらない
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/domain/household/household_calc.dart';
import 'package:my_counter_app/app/providers.dart';
import 'package:my_counter_app/domain/forecast/forecast.dart';

import 'support/household_harness.dart';
import 'support/random_household.dart';
import 'support/rich_fixture.dart';
import 'support/test_app.dart';

String _months(List<MonthForecast> list) => [
      for (final m in list)
        '${m.month} ${m.start} ${m.end} ${[for (final l in m.lines) '${l.key} ${l.group} ${l.date} ${l.amount} ${l.certainty} ${l.needsReview}']}'
    ].join('\n');

void main() {
  final cases = <String, Future<HouseholdHarness> Function()>{
    for (final now in [DateTime(2026, 11, 20, 10), DateTime(2026, 11, 30, 23, 59), DateTime(2027, 1, 1, 0, 1), DateTime(2027, 1, 31, 12)])
      '$now': () => richApp(now),
    // 1 年さかのぼって見るので、同じ月（去年と今年の 11 月）が両方出てくる
    '残高を 1 年書いていない': () async => (await richApp(DateTime(2026, 11, 20, 10)))..balanceUpdatedAt = DateTime(2025, 10, 1),
    for (var seed = 0; seed < 8; seed++) '乱数 $seed': () => randomHousehold(seed),
  };
  for (final MapEntry(key: name, value: make) in cases.entries) {
    test('共有した計算の答えは、毎回作り直した計算と同じ（$name）', () async {
      final app = await make();
      final now = app.session.clock();
      HouseholdCalc fresh() => HouseholdCalc(app.session.store.state, now);
      final asks = <String, String Function(HouseholdCalc)>{
        for (final n in [3, 1, 2, 6]) '予想 $n か月': (c) => _months(c.forecast.forecastMonths(count: n)),
        '今月末': (c) => '${c.forecast.thisMonthBalance}',
        '来月末': (c) => '${c.forecast.nextMonthBalance}',
        '翌々月末': (c) => '${c.forecast.monthAfterNextBalance}',
        '最低残高': (c) => '${c.forecast.lowestBalanceAhead()}',
        '足りない日': (c) => '${c.forecast.shortfallDaysAhead()}',
        '自由に使える金額': (c) => () {
              final f = c.forecast.freeToSpendAhead();
              return '${f.low} ${f.reserve} ${f.lowWithoutExpectedIncome} ${f.hasExpected} ${f.needsReview}';
            }(),
        '見込みの記録': (c) => '${c.forecast.record().toJson()}',
        '確認待ち': (c) => '${[for (final n in c.pending.homeNotices) '${n.title} ${n.amount}']}',
      };
      final expected = {for (final e in asks.entries) e.key: e.value(fresh())};
      final shared = fresh();
      for (final order in [asks.keys.toList(), asks.keys.toList().reversed.toList(), asks.keys.toList()]) {
        for (final k in order) {
          expect(asks[k]!(shared), expected[k], reason: k);
        }
      }
    });
  }

  test('覚えた行は、受け取った側が書き換えられない・元の並びを変えない', () async {
    final now = DateTime(2026, 11, 20, 10);
    final c = HouseholdCalc((await richApp(now)).session.store.state, now);
    final before = _months(c.forecast.forecastMonths());
    c.forecast.forecastMonths().first.lines.clear(); // 1 回ごとに新しい入れ物で渡している
    expect(_months(c.forecast.forecastMonths()), before);
  });

  test('データを変えたら、次に受け取る計算は新しい値になる（前の計算は前の値のまま）', () async {
    final now = DateTime(2026, 11, 20, 10);
    final HouseholdHarness app = await richApp(now);
    final old = app.session.calc;
    final was = old.forecast.thisMonthBalance;
    app.addPlannedExpense(title: '家電', amount: 12345, date: DateTime(2026, 11, 25));
    await settle();
    expect(app.session.calc.forecast.thisMonthBalance, was - 12345);
    expect(old.forecast.thisMonthBalance, was);
  });

  test('画面が受け取る計算（householdCalcProvider）は、取引・取り込みのたびに作り直される', () async {
    final now = DateTime(2026, 11, 20, 10);
    final app = await richApp(now);
    await app.saveData();
    final c = containerFor(app);
    addTearDown(c.dispose);
    final sub = c.listen(householdCalcProvider, (_, _) {});
    addTearDown(sub.close);
    int end() => c.read(householdCalcProvider).forecast.thisMonthBalance;
    final was = end(), backup = app.exportJson();
    app.addPlannedExpense(title: '家電', amount: 12345, date: DateTime(2026, 11, 25));
    expect(end(), was - 12345); // 保存の完了を待たず、すぐ新しい値
    app.updateBalance(app.currentBalance + 1000);
    expect(end(), app.session.calc.forecast.thisMonthBalance);
    await app.importJson(backup);
    expect(end(), was);
  });
}
