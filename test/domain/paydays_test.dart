// 💡 給料日の 3 つの日付（勤務月・支払月・入金日。lib/domain/income/paydays.dart。GPT 再々レビュー R4）。
//   ・月をまたがない設定では、以前の計算と結果が同じ（以前の計算をこのファイルに写して、乱数の設定・シフトで比べる）
//   ・月をまたぐ設定の期待値は、暦から手で数えたもの（コメントのとおり）
@Timeout(Duration(minutes: 5)) // 乱数の家計をたくさん計算する。遅い端末（Windows で並列など）では既定の 30 秒に収まらない
library;

import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/domain/household/household_calc.dart';
import 'package:my_counter_app/domain/household/household_state.dart';
import 'package:my_counter_app/domain/income/income.dart';
import 'package:my_counter_app/domain/income/salary_records.dart';
import 'package:my_counter_app/domain/models/models.dart';
import 'package:my_counter_app/domain/rules/date_keys.dart';

import '../support/salary_targets.dart' show DueSalary;

String _md(DateTime d) => '${d.month}/${d.day}';
DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);

Workplace _wp(int day, PaydayAdjust adjust, {int offset = 1, String id = 'w'}) =>
    Workplace(id: id, name: id, paydayDay: day, paydayAdjust: adjust, paydayMonthOffset: offset);

void main() {
  group('月をまたぐ給料日', () {
    test('月末払い・翌営業日: 2027 年 11 月は 11/1（10 月の支払い）と 11/30（11 月の支払い）の 2 回。12 月は 0 回', () {
      // 2027/10/31 は日曜 → 11/1。11/30 は火曜。12/31 は年末の休業日 → 2028/1/4（1/1〜1/3 も休業）。1/31 は月曜
      final w = _wp(31, PaydayAdjust.after);
      List<String> of(int y, int m) => [
            for (final p in paydaysInCalendarMonth(w, DateTime(y, m)))
              '${_md(p.date)} 支払${p.payMonth.month}月 勤務${p.workMonth.month}月',
          ];
      expect(of(2027, 11), ['11/1 支払10月 勤務9月', '11/30 支払11月 勤務10月']);
      expect(of(2027, 12), isEmpty);
      expect(of(2028, 1), ['1/4 支払12月 勤務11月', '1/31 支払1月 勤務12月']);
    });

    test('1 日払い・前営業日: 2027 年 7 月は 7/1（7 月の支払い）と 7/30（8 月の支払い）', () {
      // 2027/8/1 は日曜 → 7/30（金）
      final w = _wp(1, PaydayAdjust.before, offset: 2);
      expect([for (final p in paydaysInCalendarMonth(w, DateTime(2027, 7))) (_md(p.date), p.payMonth.month, p.workMonth.month)],
          [('7/1', 7, 5), ('7/30', 8, 6)]);
    });

    test('範囲は両端の日を含む。支払月と勤務月は行き来しても同じ', () {
      final w = _wp(31, PaydayAdjust.after, offset: 2);
      expect([for (final p in paydaysBetween(w, DateTime(2027, 11), DateTime(2027, 11, 1, 23))) _md(p.date)], ['11/1']);
      expect(paydaysBetween(w, DateTime(2027, 11, 2), DateTime(2027, 11, 29)), isEmpty);
      for (var m = 0; m < 30; m++) {
        final work = DateTime(2027, 1 + m);
        expect(paydayOf(w, payMonthOfWork(w, work)).workMonth, work);
      }
    });

    test('どの設定・どの月でも、同じ入金日になる支払月は 1 つだけ（入金日のずれは隣の月まで）', () {
      for (final adjust in PaydayAdjust.values) {
        for (var day = 1; day <= 31; day++) {
          final w = _wp(day, adjust);
          final dates = <DateTime>{};
          for (var m = 0; m < 120; m++) {
            final p = paydayOf(w, DateTime(2024, 1 + m));
            expect(dates.add(p.date), isTrue, reason: '$adjust $day日 ${p.payMonth}');
            expect(((p.date.year - p.payMonth.year) * 12 + p.date.month - p.payMonth.month).abs(), lessThanOrEqualTo(1));
          }
        }
      }
    });

    test('翌々月払いで月をまたぐ給料日も、その日のカレンダーに出る', () {
      // 2027/12/31 の支払い（10 月の勤務）は 2028/1/4 に入る。以前は 1 月から見て 2 か月前の勤務月までしか探さず、出なかった
      final s = HouseholdState()
        ..workplaces.add(_wp(31, PaydayAdjust.after, offset: 2))
        ..actualSalariesByWp['2027-10|w'] = 5000;
      final income = HouseholdCalc(s.view(), DateTime(2028, 1, 4)).income;
      expect([for (final e in income.paydaysOnDay(DateTime(2028, 1, 4))) (e.amount, e.workMonth)], [(5000, DateTime(2027, 10))]);
    });
  });

  test('確認待ちの給料は、入金日から 62 日まで出す（月の数では切らない）', () {
    // 3/1 から見て 12/31 は 60 日前。以前は「3 か月分の月」（1〜3 月）しか見ず、3/1 になると黙って消えていた
    final s = HouseholdState()
      ..workplaces.add(_wp(31, PaydayAdjust.none))
      ..actualSalariesByWp['2026-11|w'] = 5000;
    List<String> due(DateTime now) =>
        [for (final d in HouseholdCalc(s.view(), now).pending.dueSalaries) '${_md(d.payDate)} ${d.amount}'];
    expect(due(DateTime(2026, 12, 30)), isEmpty);
    expect(due(DateTime(2026, 12, 31)), ['12/31 5000']);
    expect(due(DateTime(2027, 3, 1)), ['12/31 5000']);
    expect(due(DateTime(2027, 3, 3)), ['12/31 5000'], reason: 'ちょうど 62 日');
    expect(due(DateTime(2027, 3, 4)), isEmpty);
  });

  // ─────── 以前の計算（2026-12-23 の 4f3cd84 までの lib/domain/income・forecast・pending の写し） ───────
  group('月をまたがない設定では、以前の計算と同じ', () {
    test('カレンダーの給料日・予想の給料・確認待ちの給料・受け取り済みの記録の移行（乱数の設定 400 組）', () {
      var paydays = 0, dues = 0, forecasts = 0, extra = 0;
      for (var seed = 0; seed < 400; seed++) {
        final r = Random(seed);
        final now = DateTime(2026, 9 + r.nextInt(30), 1 + r.nextInt(28), r.nextInt(24));
        final s = _randomHousehold(r, now);
        final keys = {...s.paidSalaryKeys};
        // 以前の記録を移しても、月をまたがない設定では受け取り済みの範囲が変わらない（写しも同じ）。2 回目は何もしない
        expect(migrateSalaryRecords(s), keys.isNotEmpty);
        expect(s.salaryReceipts.whereType<UnresolvedReceipt>(), isEmpty, reason: 'seed $seed');
        expect(s.paidSalaryKeys, keys);
        expect(migrateSalaryRecords(s), isFalse);
        final calc = HouseholdCalc(s.view(), now);
        final old = _Before(s, now);
        String sig(DateTime d, String id, int amount) => '${dayKey(d)} $id $amount';

        final days = calc.income.paydaysOnDays([for (var i = -40; i < 100; i++) DateTime(now.year, now.month, now.day + i)]);
        for (final d in days.keys) {
          final was = [for (final e in old.paydaysOnDay(d)) sig(e.date, e.workplace.id, e.amount)];
          expect([for (final e in days[d]!) sig(e.date, e.workplace.id, e.amount)], was,
              reason: 'seed $seed $d');
          paydays += was.length;
        }
        for (var m = 0; m < 4; m++) {
          final month = DateTime(now.year, now.month + m);
          final was = old.salaryForecastIn(month);
          expect(calc.forecast.incomeForecastIn(month), was, reason: 'seed $seed $month');
          if (was > 0) forecasts++;
        }
        final was = {for (final e in old.dueSalaries) sig(e.payDate, e.workplace.id, e.amount)};
        final is_ = {for (final e in calc.pending.dueSalaries) sig(e.payDate, e.workplace.id, e.amount): e.payDate};
        expect(is_.keys.toSet().containsAll(was), isTrue, reason: 'seed $seed 以前の確認待ちが消えない');
        dues += was.length;
        // 💡 違ってよいのは 1 つだけ: 以前は「直近 62 日」のうち 3 か月前の月の日付（3/1 に 12/29 など）を見落としていた
        for (final e in is_.entries.where((e) => !was.contains(e.key))) {
          extra++;
          expect(e.value.isBefore(DateTime(now.year, now.month - 2)), isTrue, reason: 'seed $seed ${e.key}');
        }
      }
      // 空どうしを比べて通っていないことを確かめる
      expect((paydays > 1000, dues > 200, forecasts > 500, extra < 40), (true, true, true, true),
          reason: 'paydays $paydays dues $dues forecasts $forecasts extra $extra');
    });
  });
}

/// 月をまたがない給料日の設定（ずらさない・翌営業日の 1〜26 日・前営業日の 6〜31 日）
Workplace _plainWorkplace(Random r, int i) {
  final adjust = PaydayAdjust.values[r.nextInt(3)];
  final day = switch (adjust) {
    PaydayAdjust.none => 1 + r.nextInt(31),
    PaydayAdjust.after => 1 + r.nextInt(26),
    PaydayAdjust.before => 6 + r.nextInt(26),
  };
  return Workplace(
      id: 'w$i',
      name: '勤務先$i',
      paydayDay: day,
      paydayAdjust: adjust,
      paydayMonthOffset: r.nextInt(3),
      wagePeriods: [WagePeriod(hourlyWage: 1000 + 100 * i)]);
}

HouseholdState _randomHousehold(Random r, DateTime now) {
  final s = HouseholdState()..salaryPaidThroughMonth = r.nextBool() ? DateTime(2026, 8) : null;
  for (var i = 0; i < 1 + r.nextInt(3); i++) {
    s.workplaces.add(_plainWorkplace(r, i));
  }
  for (var i = 0; i < 30; i++) {
    final w = s.workplaces[r.nextInt(s.workplaces.length)];
    final day = DateTime(now.year, now.month - 6 + r.nextInt(8), 1 + r.nextInt(28), 9);
    s.shifts.putIfAbsent(dayKey(day), () => []).add(ShiftData(
        workplace: w.name,
        workplaceId: w.id,
        hourlyWage: w.wagePeriods.single.hourlyWage,
        start: day,
        end: day.add(Duration(hours: 1 + r.nextInt(8)))));
  }
  for (final w in s.workplaces) {
    for (var m = -6; m < 2; m++) {
      if (r.nextInt(4) == 0) {
        s.actualSalariesByWp['${monthKey(DateTime(now.year, now.month + m))}|${w.id}'] = 1000 * (1 + r.nextInt(90));
      }
    }
    for (var m = -4; m < 3; m++) {
      if (r.nextInt(4) == 0) s.paidSalaryKeys.add('${w.id}|${monthKey(DateTime(now.year, now.month + m))}');
    }
  }
  if (r.nextInt(8) != 0) {
    s.balanceUpdatedAt = DateTime(now.year, now.month, now.day - r.nextInt(50), r.nextInt(24));
    s.currentBalance = 100000;
  }
  for (var i = 0; i < r.nextInt(3); i++) {
    // 給料日と同じ月に届いたお知らせ（月をまたいで近い日付のお知らせは、以前は給料日と結びつかなかった）
    final d = DateTime(now.year, now.month - r.nextInt(2), 5 + r.nextInt(20), r.nextInt(24));
    s.pendingDeposits.add(DepositNotice(sourceId: 'n$i', date: d));
  }
  return s;
}

typedef _OldPayday = ({DateTime date, Workplace workplace, int amount});

class _Before {
  _Before(this.s, this.now);
  final HouseholdState s;
  final DateTime now;
  late final IncomeCalc income = HouseholdCalc(s.view(), now).income; // 手取り（takeHomeOfWorkplace）だけ使う

  static String _paidKey(String wpId, DateTime payDate) => '$wpId|${monthKey(payDate)}';

  final _byMonth = <DateTime, List<_OldPayday>>{}; // 同じ月を何度も計算しない（テストを速くするためだけ）
  List<_OldPayday> _paydaysInMonth(DateTime month) => _byMonth.putIfAbsent(month, () => _paydaysOf(month));

  List<_OldPayday> _paydaysOf(DateTime month) {
    final result = <_OldPayday>[];
    for (final w in s.workplaces) {
      final payDate = w.paydayIn(DateTime(month.year, month.month + w.paydayMonthOffset));
      final amount = income.takeHomeOfWorkplace(month, w.id);
      if (amount > 0) result.add((date: payDate, workplace: w, amount: amount));
    }
    return result;
  }

  List<_OldPayday> paydaysOnDay(DateTime date) => [
        for (var dm = -2; dm <= 3; dm++)
          for (final e in _paydaysInMonth(DateTime(date.year, date.month + dm)))
            if (_day(e.date) == _day(date)) e,
      ];

  bool _isSalaryPaid(String wpId, DateTime payDate) {
    final through = s.salaryPaidThroughMonth;
    if (through != null && !DateTime(payDate.year, payDate.month).isAfter(DateTime(through.year, through.month))) return true;
    return s.paidSalaryKeys.contains(_paidKey(wpId, payDate));
  }

  int salaryForecastIn(DateTime payMonth) {
    // 💡 以前は、残高を一度も動かしていなければ全勤務先をまとめて足していた（受け取り済みにした給料が残る）。2026-12-24 に、いつも勤務先ごとにした
    var total = 0;
    for (final w in s.workplaces) {
      final wm = DateTime(payMonth.year, payMonth.month - w.paydayMonthOffset);
      final payDate = w.paydayIn(payMonth);
      if (s.paidSalaryKeys.contains(_paidKey(w.id, payDate))) continue;
      if (HouseholdCalc(s.view(), now).forecast.forecastInclude(payDate)) total += income.takeHomeOfWorkplace(wm, w.id);
    }
    return total;
  }

  bool _paydayNear(Workplace w, DateTime date) =>
      _day(date).difference(w.paydayIn(DateTime(date.year, date.month))).inDays.abs() <= 3;

  List<({Workplace workplace, DateTime payDate, int amount})> get dueSalaries {
    final today = _day(now);
    final oldest = today.subtract(const Duration(days: 62));
    return [
      for (final w in s.workplaces)
        for (var back = 0; back < 3; back++)
          if (DateTime(now.year, now.month - back) case final m)
            if (w.paydayIn(m) case final payDate when !payDate.isAfter(today) && !payDate.isBefore(oldest))
              if (!_isSalaryPaid(w.id, payDate))
                if (income.takeHomeOfWorkplace(DateTime(m.year, m.month - w.paydayMonthOffset), w.id) case final amount
                    when amount > 0)
                  if (!s.pendingDeposits.any((n) => _paydayNear(w, n.date) && n.date.difference(payDate).inDays.abs() <= 3))
                    (workplace: w, payDate: payDate, amount: amount),
    ];
  }
}
