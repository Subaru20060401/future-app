// 💡 数の範囲と入力の読み方（lib/domain/rules/value_limits.dart。GPT 再々レビュー R5）。
//   ① 欄ごとの境目 ② 入力できる値は、必ずバックアップから戻せる ③ 桁違いの値でも終わるように直した計算が、
//   以前の「1 つずつ数える」計算と同じ結果になる
import 'dart:convert';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/domain/household/backup_format.dart';
import 'package:my_counter_app/domain/household/household_calc.dart';
import 'package:my_counter_app/domain/household/household_codec.dart';
import 'package:my_counter_app/domain/household/household_state.dart';
import 'package:my_counter_app/domain/models/models.dart';
import 'package:my_counter_app/domain/rules/installment_rules.dart';
import 'package:my_counter_app/domain/rules/value_limits.dart';

import 'household_codec_test.dart' show fullState;

String _exportOf(HouseholdState s) =>
    jsonEncode({'version': kBackupVersion, 'exportedAt': '2026-12-23T09:00:00.000', ...HouseholdCodec.toExport(s.view())});

void main() {
  group('入力の読み方の境目', () {
    test('整数: 桁区切り・前後の空白は無視。読めなければ null（0 にしない）', () {
      expect(parseIntInput(' 12,000 '), 12000);
      expect(parseIntInput('１'), isNull);
      expect(parseIntInput('-5'), -5);
      for (final bad in ['', ' ', '12.5', '1e3', '千', '¥100', 'NaN', '99999999999999999999']) {
        expect(parseIntInput(bad), isNull, reason: '「$bad」');
      }
    });

    test('金額: 0〜999,999,999,999 円', () {
      InputValue<int> read(String t) => readYenInput(t, label: '元金');
      expect(read('0').value, 0);
      expect(read('999,999,999,999').value, kMaxInputYen);
      for (final bad in ['1000000000000', '-1', 'abc', '']) {
        expect(read(bad).value, isNull, reason: '「$bad」');
        expect(read(bad).problem, startsWith('元金'), reason: '「$bad」');
      }
      expect(readYenInput(' ', label: '元金', empty: 0), (value: 0, problem: null));
      expect(readYenInput('abc', label: '元金', empty: 0).value, isNull, reason: '読めない文字は空欄とは別');
      expect((yenProblem(-kMaxInputYen), yenProblem(-kMaxInputYen - 1) != null), (null, true), reason: 'マイナスの残高も同じ幅');
    });

    test('年率: 0〜100%。NaN・無限大・負は断る', () {
      InputValue<double> read(String t) => readRateInput(t, label: '年利');
      expect([read('0').value, read('1.25').value, read('100').value], [0.0, 1.25, 100.0]);
      for (final bad in ['100.01', '1000001', '-0.1', 'NaN', 'Infinity', '-Infinity', '1e999', '15%', '']) {
        expect(read(bad).value, isNull, reason: '「$bad」');
        expect(read(bad).problem, startsWith('年利'), reason: '「$bad」');
      }
      expect(readRateInput('', label: '年利', empty: 15).value, 15);
    });

    test('倍率: 1〜10。休憩: 0〜1440 分。日: 1〜31。回数: 2〜1200（分割）', () {
      expect([readMultiplierInput('1').value, readMultiplierInput('1.25').value, readMultiplierInput('10').value], [1.0, 1.25, 10.0]);
      for (final bad in ['0.99', '10.01', 'NaN', 'Infinity', '', 'x']) {
        expect(readMultiplierInput(bad).problem, isNotNull, reason: '倍率「$bad」');
      }
      expect([readBreakInput('').value, readBreakInput('0').value, readBreakInput('1440').value], [0, 0, 1440]);
      for (final bad in ['-1', '1441', 'x']) {
        expect(readBreakInput(bad).problem, isNotNull, reason: '休憩「$bad」');
      }
      expect([readDayInput('1', label: '日').value, readDayInput('31', label: '日').value, readDayInput('', label: '日', empty: 27).value], [1, 31, 27]);
      for (final bad in ['0', '32', '-1', 'x', '']) {
        expect(readDayInput(bad, label: '日').problem, isNotNull, reason: '日「$bad」');
      }
      expect([for (final n in [1, 2, 1200, 1201]) installmentCountProblem(n) == null], [false, true, true, false]);
      expect([for (final n in [1, 1200, 1201]) paymentCountProblem(n) == null], [true, true, false]);
    });

    test('年率の文字: 丸めない。欄に出した文字を読み直すと、必ず元の値', () {
      expect([rateText(15), rateText(1.25), rateText(0), rateText(12.875)], ['15.0', '1.25', '0.0', '12.875']);
      final r = Random(5);
      for (var i = 0; i < 500; i++) {
        final v = r.nextInt(10001) / 100;
        expect(readRateInput(rateText(v), label: '').value, v);
      }
      expect(double.parse(rateText(1e300)), 1e300);
    });
  });

  group('入力できる値は、必ずバックアップから戻せる', () {
    // 入力の上限の値を、それぞれの項目に入れた家計データ
    HouseholdState atInputLimits() {
      final s = fullState();
      final day = DateTime(2026, 12, 20);
      s
        ..currentBalance = -kMaxInputYen
        ..walletCash = kMaxInputYen
        ..goalAmount = kMaxInputYen
        ..budgets['食費'] = kMaxInputYen
        ..cardInterestRates['楽天カード'] = kMaxInputRate
        ..actualSalariesByWp['2026-11|w'] = kMaxInputYen;
      s.loans.add(Loan(
          id: 'max',
          name: '上限',
          principal: kMaxInputYen,
          totalCount: kMaxInputPaymentCount,
          interestRate: kMaxInputRate,
          startMonth: DateTime(2060, 12),
          payDay: 31,
          monthlyOverride: kMaxInputYen,
          firstPaymentAmount: kMaxInputYen,
          downPayment: kMaxInputYen,
          downPaymentDate: DateTime(2060, 12, 31)));
      // 計算した値（月額・総額）も書き出すので、上限どうしの組み合わせで確かめる
      s.installments.add(Installment(
          id: 'max',
          name: '上限',
          cardName: '楽天カード',
          totalAmount: kMaxInputYen,
          installmentCount: kMaxInputPaymentCount,
          remainingMonths: kMaxInputPaymentCount,
          monthlyAmount: computeInstallmentMonthly(kMaxInputYen, kMaxInputPaymentCount, kMaxInputRate),
          interestRate: kMaxInputRate,
          startDate: day));
      (s.shifts['2026-12-20'] ??= []).add(ShiftData(
          workplace: '上限',
          hourlyWage: kMaxInputYen,
          start: day,
          end: day.add(const Duration(days: 1)),
          breakMinutes: 0,
          transportPerDay: kMaxInputYen,
          transportMonthlyCap: kMaxInputYen,
          nightMultiplier: kMaxInputMultiplier,
          overtimeMultiplier: kMaxInputMultiplier,
          holidayMultiplier: kMaxInputMultiplier));
      return s;
    }

    test('全部の欄を上限にしても、保存でき、取り込めて、同じ中身に戻る', () {
      final s = atInputLimits();
      expect(unrestorableAt(s.view()), isNull);
      final again = parseHouseholdBackup(_exportOf(s)).toState(HouseholdState());
      expect(jsonEncode(HouseholdCodec.toExport(again.view())), jsonEncode(HouseholdCodec.toExport(s.view())));
    });

    test('ばらばらな値（桁違いを含む）: 書き出しと取り込みの判定が同じ。取り込めたものは同じ中身に戻る', () {
      final r = Random(20261223);
      const ints = [0, 1, -1, 31, 32, 1200, 1201, 1000000001, kMaxInputYen, kMaxInputYen + 1, kMaxExactInt, kMaxExactInt + 1, -kMaxExactInt - 1];
      const rates = [0.0, 0.5, 1.0, 1.25, 10.01, 100.01, 1000001.0, 1e300, -1.0];
      int n() => ints[r.nextInt(ints.length)];
      double d() => rates[r.nextInt(rates.length)];
      var refused = 0;
      for (var i = 0; i < 400; i++) {
        final s = fullState()
          ..currentBalance = n()
          ..goalAmount = n();
        s.loans.add(Loan(id: 'l$i', name: 'x', principal: n(), totalCount: n(), interestRate: d(), startMonth: DateTime(2026, 4), payDay: r.nextInt(33), monthlyOverride: n(), firstPaymentAmount: n(), downPayment: n()));
        s.installments.add(Installment(id: 'i$i', name: 'x', cardName: 'A', totalAmount: n(), installmentCount: n(), remainingMonths: n(), monthlyAmount: n(), interestRate: d(), startDate: DateTime(2026, 11, 3)));
        s.cardInterestRates['A'] = d();
        (s.shifts['2026-12-20'] ??= []).add(ShiftData(workplace: 'x', hourlyWage: n(), breakMinutes: n(), start: DateTime(2026, 12, 20, 9), end: DateTime(2026, 12, 20, 23), nightMultiplier: d(), overtimeMultiplier: d(), holidayMultiplier: d()));
        final broken = unrestorableAt(s.view());
        if (broken != null) {
          refused++;
          expect(() => parseHouseholdBackup(_exportOf(s)), throwsA(isA<BackupFormatException>()), reason: broken);
          continue;
        }
        final again = parseHouseholdBackup(_exportOf(s)).toState(HouseholdState());
        expect(jsonEncode(HouseholdCodec.toExport(again.view())), jsonEncode(HouseholdCodec.toExport(s.view())));
        final calc = HouseholdCalc(again.view(), DateTime(2026, 12, 23));
        calc.forecast.forecastMonths();
        calc.expense.expenseBreakdownOf(DateTime(2026, 12));
      }
      expect(refused, inExclusiveRange(20, 380), reason: '断る場合・受け付ける場合の両方を確かめている');
    });
  });

  group('終わらない・例外になる計算を直しても、結果は以前と同じ', () {
    test('円への丸め: ふつうの値は round と同じ。無限大・NaN は例外にしない', () {
      final r = Random(1);
      for (var i = 0; i < 1000; i++) {
        final v = (r.nextDouble() - 0.5) * 1e9;
        expect(roundYen(v), v.round());
      }
      expect([roundYen(0.5), roundYen(-0.5), roundYen(2.5)], [1, -1, 3]);
      expect([roundYen(double.infinity), roundYen(double.negativeInfinity), roundYen(double.nan)], [kMaxExactInt, -kMaxExactInt, 0]);
    });

    // 以前の計算（1 分ずつ）
    int byMinute(DateTime start, DateTime end) {
      var n = 0;
      for (var t = start; t.isBefore(end); t = t.add(const Duration(minutes: 1))) {
        if (t.hour >= 22 || t.hour < 5) n++;
      }
      return n;
    }

    test('深夜の分数: 1 分ずつ数えたときと同じ（日またぎ・境目・秒のずれ・数日）', () {
      final r = Random(7);
      DateTime at(int minutes, [int seconds = 0]) => DateTime(2026, 12, 20, 0, minutes, seconds);
      for (final (a, b) in [(1320, 1740), (1319, 1321), (300, 1320), (299, 301), (0, 1440), (540, 1020), (1739, 1741), (600, 600), (700, 600)]) {
        expect(nightOverlapMinutes(at(a), at(b)), byMinute(at(a), at(b)), reason: '$a〜$b 分');
      }
      for (var i = 0; i < 400; i++) {
        final a = r.nextInt(1440), len = r.nextInt(i.isEven ? 1000 : 6000);
        final start = at(a, r.nextInt(60)), end = at(a + len, r.nextInt(60));
        expect(nightOverlapMinutes(start, end), byMinute(start, end), reason: '$start 〜 $end');
      }
      expect(nightOverlapMinutes(DateTime(2020), DateTime(2099)), greaterThan(0), reason: '何十年でも終わる');
    });

    test('分割の残り回数: 1 回ずつ数えたときと同じ。0 以下・桁違いの回数でも終わる', () {
      final now = DateTime(2026, 12, 23);
      final s = fullState();
      int left(int count, DateTime? start) => HouseholdCalc(s.view(), now).expense.remainingMonthsOf(Installment(
          id: 'i', name: '', cardName: 'A', totalAmount: 1000, installmentCount: count, remainingMonths: 7, monthlyAmount: 100, startDate: start));
      final calc = HouseholdCalc(s.view(), now);
      for (final count in [1, 2, 3, 12, 36]) {
        for (var back = -2; back < 40; back++) {
          final start = DateTime(2026, 12 - back, 3);
          // 以前の計算（全部の回を数える）
          var paid = 0;
          for (var k = 0; k < count; k++) {
            if (!calc.billing.cardDrawDateOf('A', DateTime(start.year, start.month + 1 + k)).isAfter(now)) paid++;
          }
          expect(left(count, start), (count - paid).clamp(0, count), reason: '$count 回・$start');
        }
      }
      // ⚠️ 0 以下の回数は「残り 0 回」（マイナスの残りを出さない）
      expect([left(0, DateTime(2026, 11)), left(-3, DateTime(2026, 11)), left(-3, null)], [0, 0, 7]);
      expect(left(kMaxExactInt, DateTime(2026, 11, 3)), greaterThan(kMaxExactInt - 5));
    });

    test('完済の月: 日付の範囲を超える回数でも例外にせず、始まりより前の月にもしない', () {
      Loan of(int count) => Loan(id: 'l', name: '', principal: 1000, totalCount: count, startMonth: DateTime(2026, 12), payDay: 27);
      expect([of(1).finishMonth, of(14).finishMonth, of(1200).finishMonth], [DateTime(2026, 12), DateTime(2028, 1), DateTime(2126, 11)]);
      for (final count in [1200000, 3300000, 1000000000, kMaxExactInt]) {
        expect(of(count).finishMonth.isAfter(DateTime(2100)), isTrue, reason: '$count 回');
      }
    });

    test('ローンの残債: 1 回ずつ足したときと同じ', () {
      final r = Random(3);
      for (var i = 0; i < 500; i++) {
        final l = Loan(
          id: 'l',
          name: '',
          principal: r.nextInt(3000000),
          totalCount: 1 + r.nextInt(60),
          startMonth: DateTime(2024 + r.nextInt(4), 1 + r.nextInt(12)),
          payDay: 1 + r.nextInt(31),
          interestRate: r.nextInt(150) / 10,
          monthlyOverride: r.nextInt(3) == 0 ? r.nextInt(50000) : 0,
          firstPaymentAmount: r.nextInt(3) == 0 ? r.nextInt(50000) : 0,
        );
        final now = DateTime(2024 + r.nextInt(6), 1 + r.nextInt(12), 1 + r.nextInt(28));
        final done = l.totalCount - l.remainingCountAt(now);
        var sum = 0;
        for (var n = done + 1; n <= l.totalCount; n++) {
          sum += l.amountForCount(n);
        }
        expect(l.remainingAmountAt(now), sum, reason: '${l.toJson()} $now');
      }
    });
  });
}
