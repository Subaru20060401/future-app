// 💡 バックアップの「型は正しいが、ありえない値」の検証（GPT 再レビュー R3）。
//   以前は開始月「2027-13」が開始月なし（どの月にも載る）に、日付「2026-02-30」が 3/2 に、黙って変わって取り込まれていた。
//   ① ありえない値は断り、どの項目かを言う ② 以前の版・画面が実際に書けた値は、変に見えても断らない
//   （断ると、その人は自分のバックアップを戻せない）③ 受け取った端の値で、計算が例外にも終わらなくもならない
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/domain/household/backup_format.dart';
import 'package:my_counter_app/domain/household/household_calc.dart';
import 'package:my_counter_app/domain/household/household_codec.dart';
import 'package:my_counter_app/domain/household/household_state.dart';
import 'package:my_counter_app/domain/models/models.dart';
import 'package:my_counter_app/domain/rules/date_keys.dart';

import 'household_codec_test.dart' show fullState;

// 全項目に値のある家計データ＋時給の期間 2 つ（元のデータには無い）
Map<String, dynamic> _export() {
  final e = jsonDecode(jsonEncode({
    'version': kBackupVersion,
    'exportedAt': '2026-12-20T09:00:00.000',
    ...HouseholdCodec.toExport(fullState().view()),
  })) as Map<String, dynamic>;
  ((e['workplaces'] as List).first as Map)['wagePeriods'] = [
    WagePeriod(hourlyWage: 1000).toJson(),
    WagePeriod(hourlyWage: 1100, effectiveFrom: DateTime(2026, 10)).toJson(),
  ];
  return e;
}

/// [path] の場所を [value] にしたバックアップ。リストは [i]、表は中の 1 件目。[_absent] なら項目ごと消す
const Object _absent = Object();
Map<String, dynamic> _with(String path, Object? value) {
  final e = _export();
  final keys = path.split('.');
  dynamic at = e;
  for (final k in keys.take(keys.length - 1)) {
    at = k == '*' ? (at as Map).values.first : (at is List ? at[int.parse(k)] : (at as Map)[k]);
  }
  final last = keys.last;
  if (last == '@') {
    // 表の 1 件目のキーを変える
    final m = at as Map, first = m.keys.first, v = m.remove(first);
    m[value as String] = v;
  } else if (identical(value, _absent)) {
    (at as Map).remove(last);
  } else if (at is List) {
    at[int.parse(last)] = value;
  } else {
    (at as Map)[last == '*' ? at.keys.first : last] = value;
  }
  return e;
}

HouseholdState _read(Map<String, dynamic> e) => parseHouseholdBackup(jsonEncode(e)).toState(HouseholdState());

String? _refused(Map<String, dynamic> e) {
  try {
    parseHouseholdBackup(jsonEncode(e));
    return null;
  } on BackupFormatException catch (x) {
    expect(x.problem, BackupProblem.broken);
    return x.message;
  }
}

void main() {
  group('年月・日付の読み方（保存の値で共通に使う）', () {
    test('年月: 「2026-03」の形で 01〜12 月だけ', () {
      expect(parseMonthKey('2026-03'), DateTime(2026, 3));
      expect(parseMonthKey('2026-01'), DateTime(2026));
      expect(parseMonthKey('2026-12'), DateTime(2026, 12));
      for (final bad in ['2027-13', '2027-00', '2027-1', '2027-1-1', '2027-01-01', '27-01', '2027/01', '2027-01 ', ' 2027-01', '2027-01\n', '', '-', 'なし', '２０２７-０１', '2027--1', '+2027-01']) {
        expect(parseMonthKey(bad), isNull, reason: '「$bad」');
      }
      for (final m in [DateTime(2026, 1), DateTime(2026, 12), DateTime(1999, 9)]) {
        expect(parseMonthKey(monthKey(m)), m, reason: '書いた形は必ず読める');
      }
    });

    test('無いこともある年月: null は「無い」、読めないものは例外（null にしない）', () {
      expect(readMonthKey(null), isNull);
      expect(readMonthKey('2026-12'), DateTime(2026, 12));
      for (final bad in ['2027-13', '', 'なし', 202612, true, ['2026-12']]) {
        expect(() => readMonthKey(bad), throwsFormatException, reason: '$bad');
      }
    });

    test('日付・日時: 実際にある日だけ。繰り上げて別の日に読まない', () {
      for (final ok in ['2026-12-20', '2026-12-20T09:30', '2026-12-20T23:59:59.999999', '2026-12-20 09:30:00', '2028-02-29T00:00:00.000Z', '2026-12-20T09:00:00+09:00']) {
        expect(isStoredDate(ok), isTrue, reason: ok);
      }
      for (final bad in ['2026-13-01', '2026-00-10', '2026-02-30', '2026-02-29', '2026-04-31', '2026-12-00', '2026-12-32', '2026-12-20T24:00:00', '2026-12-20T09:60', '2026-12-20T09:00:60', '2026-12', '20261220', '', 'あした']) {
        expect(isStoredDate(bad), isFalse, reason: bad);
      }
      for (final d in [DateTime(2026, 12, 31, 23, 59, 59, 999, 999), DateTime(2028, 2, 29), DateTime.utc(2026, 3, 1)]) {
        expect(isStoredDate(d.toIso8601String()), isTrue, reason: 'アプリが書く形は必ず通る');
      }
      expect((isDayKey('2026-12-20'), isDayKey('2026-02-30'), isDayKey('2026-12-20T00:00')), (true, false, false));
    });
  });

  group('定期支払いの開始月', () {
    test('項目が無い（以前の版）・null は「開始月なし」。正しい年月はその月。書き出すと元の形に戻る', () {
      expect(_read(_with('subscriptions.0.startMonth', _absent)).subscriptions.first.startMonth, isNull);
      expect(_read(_with('subscriptions.0.startMonth', null)).subscriptions.first.startMonth, isNull);
      final s = _read(_with('subscriptions.0.startMonth', '2027-02'));
      expect(s.subscriptions.first.startMonth, DateTime(2027, 2));
      expect(s.subscriptions.first.toJson()['startMonth'], '2027-02');
    });

    test('正しくない年月・文字は断る（以前は開始月なし＝どの月にも載る定期になっていた）', () {
      for (final bad in <Object>['2027-13', '2027-00', '2027-1', '2027-01-01T00:00:00.000', '', '来年', 202701]) {
        expect(_refused(_with('subscriptions.0.startMonth', bad)), 'バックアップの中身を読めません（subscriptions[0].startMonth）', reason: '$bad');
      }
    });

    test('端末の保存も同じ読み方（モデルの fromJson）', () {
      Map<String, dynamic> json(Object? m) => {'id': 's', 'title': 't', 'amount': 1, 'payDay': 1, 'method': '', 'startMonth': m};
      expect(Subscription.fromJson(json(null)).startMonth, isNull);
      expect(Subscription.fromJson(json('2027-02')).startMonth, DateTime(2027, 2));
      expect(() => Subscription.fromJson(json('2027-13')), throwsFormatException);
    });
  });

  // 場所, 断る値
  final refused = <String, List<Object?>>{
    // 日付（別の日に繰り上がる）
    'payments.0.paymentDate': ['2026-02-30T00:00:00.000', '2026-13-05T00:00:00.000', '20261205'],
    'payments.0.mailReceivedAt': ['2026-02-30T00:00:00.000'],
    'installments.0.startDate': ['2026-11-31T00:00:00.000'],
    'loans.0.startMonth': ['2026-13-01T00:00:00.000', '2026-12'],
    'loans.0.downPaymentDate': ['2026-06-31T00:00:00.000', ''],
    'plannedExpenses.0.date': ['2026-02-29T00:00:00.000'],
    'plannedIncomes.0.date': ['2026-02-29T00:00:00.000'],
    'withdrawals.0.date': ['2026-12-20T25:00:00.000'],
    'balanceHistory.0.at': ['2026-12-32T00:00:00.000'],
    'pendingDeposits.0.date': ['2026-00-20T00:00:00.000'],
    'paypayTransfers.0.scheduledDate': ['2026-02-30T00:00:00.000'],
    'shifts.*.0.start': ['2026-12-20T09:75:00.000'],
    'workplaces.0.wagePeriods.1.effectiveFrom': ['2026-02-30T00:00:00.000'],
    'balanceUpdatedAt': ['2026-02-30T00:00:00.000'], // 二重計上ゲートの基準日
    'balanceEnteredAt': ['2026-02-30T00:00:00.000'],
    'salaryPaidThroughMonth': ['2026-13-01T00:00:00.000'],
    'goalDate': ['2027-13-01T00:00:00.000'],
    // 表のキー（日付・年月）
    'shifts.@': ['2026-02-30', '2026/12/20', '2026-12-20T00:00', ''],
    'events.@': ['2026-13-01'],
    'todos.@': ['2026-12-00'],
    'actualSalaries.@': ['2026-13', '2026-1', '2026-12-01'],
    'actualSalariesByWp.@': ['2026-13|wp1', '2026-12', '2026-12|', 'wp1|2026-12'],
    // 請求の月・受け取り済みの記録
    'bankBillMonths.*': ['2026-13', '2026-12-01', ''],
    'paidSalaryKeys.0': ['wp1|2026-13', 'wp1', '2026-12'],
    'salaryReceipts.0.payMonth': ['2026-13', '2026-10-01', '', null],
    'salaryReceipts.0.workMonth': ['2026-00'],
    'salaryReceipts.0.payDate': ['2026-02-30', '2026-10'],
    'salaryReceipts.0.kind': ['known', '', null], // 知らない種類を黙って捨てると、受け取った給料が未受け取りに戻る
    'salaryReceipts.0.strayMonth': ['2026-13'],
    'salaryReceipts.0.strayAmount': [1.5, _absent],
    'salaryReceipts.1.legacyKey': ['wp-1|2026-13', 'wp-1'],
    'salaryReceipts.1.candidates': [['2026-13'], null],
    'salaryReceipts.1.reason': ['unknown'],
    'balanceHistory.0.salaryPayMonth': ['2026-13', ''],
    'balanceHistory.0.salaryBefore': [1.5],
    'receivedPlannedKeys.0': ['pi1|2026-00', 'pi1|2026-12-01'],
    'paidPlannedExpenseKeys.0': ['pe1|', ''],
    'balanceHistory.0.paidSalaryKey': ['wp1|2026-13', ''],
    'balanceHistory.0.receivedPlannedKey': ['pi1|2026-13'],
    // 日（どの版も 1〜31 に丸めて保存していた）
    'cardPaymentDays.*': [0, 32, -1, 99],
    'cardClosingDays.*': [0, 32, -5],
    'cardTypes.*': ['debitcard', '', null, 1], // 知らない支払い方を黙って捨てると、デビットがクレジットに戻って二重に引く
    // 文字で持っている記録は、中の形まで見る。⚠️ 読めない記録を「無い」とみなすと、確定の一部だけを引いてあるのに、全額が済んだことに
    //   なる（2026-12-26。GPT 第 4 回レビュー E。それまでは受け付けていた）。どの版も、読めない形は書いていない
    'chargeLinks.*': [1, null, '', '読めない行き先', 'card:カードA'],
    'chargeLinks.@': ['e:', 'e:2026-13:p:1', 'e:2026-12', 'e:2026-12:', 'e:202612:p:1xx'], // 前に入れてあった請求（enteredRef）のキー
    'settledAt.*': [1, null, '読めない中身', 'card:カードA:2026-13', '生活用|x|2026-12-15'],
    // 空の記録（{}）は、どの版も書かない（空になったら記録ごと消す）。読むと、確定の全額が済んだことになる（2026-12-28。GPT 第 5 回レビュー R4）。額・向きが合わないものは partial_payment_records_test
    'rowPayments.*': [1, null, '', '{', '[]', '{"bank:g#1":"3000"}', '{"bank:g#1":1.5}', '{}'],
    'rowTraces.*': [1, null, '', '{', '{"beside":1}'],
    'unsureDraws.*': [1, null, ''],
    'billDifferences.*': [1, null, '', '{', '[]', 'mixed', '{"kept":-1}', '{"kept":"1"}', '{"reopened":1}', '{"drawnAt":"きのう"}', '{"returned":{"b1":{"card:A:2026-12":0}}}'],
    'keptRows.0': [1, null],
    'balanceStartedAt': ['2026-02-30', 'なし', 20261220],
    'workplaces.0.closingDay': [0, 32],
    'workplaces.0.paydayDay': [0, 32],
    'workplaces.0.paydayMonthOffset': [-1, 3, 12],
    'loans.0.payDay': [0, 32],
    // 回数（どの版も 1 回以上で保存していた）
    'loans.0.totalCount': [0, -1],
    // 整数でない金額・回数、割増の倍率（どの版も 1 以上で保存していた）
    'currentBalance': [1.5, '1000', null],
    'installments.0.installmentCount': [2.5, null],
    'workplaces.0.wagePeriods.0.nightMultiplier': [0, 0.5, -1],
    'shifts.*.0.overtimeMultiplier': [0.99],
  };

  test('断る: 型は正しいがありえない値。どの項目かを言い、値そのものは出さない', () {
    for (final e in refused.entries) {
      final first = e.key.split('.').first;
      for (final v in e.value) {
        final message = _refused(_with(e.key, v));
        expect(message, startsWith('バックアップの中身を読めません（$first'), reason: '${e.key} = $v');
        if (v is String && v.length > 6) expect(message, isNot(contains(v)), reason: e.key);
      }
    }
  });

  // 場所, 断らない値（以前の版・画面が書けた／いまも書ける）
  // ⚠️ 桁違いの回数・金額・金利は、R3 では「計算が終わらない・無限大になる」ので断っていた。以前の画面には上限が無く、
  //   保存はできていたので、断るとその人は自分のバックアップを戻せない（GPT 再々レビュー R5）。計算の方を直して受け付ける
  final accepted = <String, List<Object?>>{
    'subscriptions.0.payDay': [0, 1, 31, 45, -3], // 2026-12 より前の画面は確かめずに保存していた。計算は 1 日〜月末に丸める
    'installments.0.installmentCount': [0, 1, 2, 1200, 1201, -1, 1000000000, 9007199254740991], // 同上。0 回以下はどの月にも載らない
    'installments.0.remainingMonths': [0, -1, 1000000000],
    'installments.0.interestRate': [1e300, -1e300],
    'cardInterestRates.*': [0, 1000001, 1e300, -1],
    'installments.0.startDate': [null], // 開始日を持たない以前の分割
    'installments.0.totalAmount': [0, -100],
    'payments.0.amount': [0, -3000, 9007199254740991, 9007199254740992], // 返金・以前の入力
    'payments.0.mailReceivedAt': [null, ''],
    'currentBalance': [0, -44358, -9007199254740991, 9007199254740992, 999999999999999999],
    'walletCash': [-1],
    'cardPaymentDays.*': [1, 31],
    'cardClosingDays.*': [1, 31], // 31 = 月末締め
    'cardTypes': [<String, Object>{}],
    'cardTypes.*': ['credit', 'debit', 'prepaid', 'smbc', 'amazon'],
    'chargeLinks': [<String, Object>{}],
    'chargeLinks.*': ['card:カードA:2026-12', 'card:カードA:2026-12#2'],
    'chargeLinks.@': ['e:2026-12:p:1', 'e:2026-12:s:1:2026-11'],
    'settledAt': [<String, Object>{}],
    'settledAt.*': ['生活用|980|2026-12-15', '', 'm:g#1', 'p:x', 'bank:g#1', 'bank:カードA|2026-12-10|3000', 'card:カードA:2026-12#2'],
    'rowPayments': [<String, Object>{}],
    'rowPayments.*': ['{"bank:g#1":3000}', '{"bank:g#1":0}'], // 0 円 = その確定の一部を引いたものではない、という記録
    'rowTraces': [<String, Object>{}],
    'rowTraces.*': ['{"separate":true}', '{}'],
    'unsureDraws': [<String, Object>{}],
    'billDifferences': [<String, Object>{}],
    'billDifferences.*': ['known', '{}', '{"kept":0}', '{"drawnAt":"2026-12-10T09:00:00.000","returned":{"b1":{"card:A:2026-12":1}}}'],
    'keptRows': [<Object>[]],
    'balanceStartedAt': [null, ''],
    'workplaces.0.closingDay': [31],
    'workplaces.0.paydayDay': [31],
    'workplaces.0.paydayMonthOffset': [0, 1, 2],
    'workplaces.0.wagePeriods': [<Object>[]],
    'workplaces.0.wagePeriods.0.effectiveFrom': [null],
    'workplaces.0.wagePeriods.0.nightMultiplier': [1, 1.0, 1.25, 1000001, 1e300],
    'shifts.*.0.nightMultiplier': [1e300],
    'loans.0.payDay': [1, 31],
    'loans.0.totalCount': [1, 420, 1200, 1201, 3300000, 1000000000, 9007199254740991], // 330 万回は完済の月が日付の範囲を超える
    'loans.0.interestRate': [0, 14.6, -1, 1000000, 1000001, 1e300, -1e300],
    'loans.0.downPaymentDate': [null],
    'loans.0.startMonth': ['2020-04-01T00:00:00.000'],
    'loans.0.monthlyOverride': [0],
    'loans.0.principal': [0, 1, 9007199254740992, 999999999999999999],
    'plannedIncomes.0.amount': [0, -500],
    'balanceHistory.0.amount': [-500], // 以前は負の額で引けた
    'balanceHistory.0.paidSalaryKey': [null],
    'shifts.*.0.breakMinutes': [0, -10, 900],
    'shifts.*.0.end': ['2026-12-21T02:00:00.000', '2099-12-31T00:00:00.000'], // 日をまたぐ・以前の CSV の年の打ち間違い
    'shifts.*.0.hourlyWage': [0, 999999999999999999],
    'actualSalariesByWp.@': ['2026-10|name:カフェ', '2026-10|a|b'], // 勤務先の ID が無いころのキー・区切りの入った名前
    'paidSalaryKeys.0': ['名前|あり|2026-12'],
    'salaryReceipts': [<Object>[]],
    'salaryReceipts.1.candidates': [<Object>[]], // 勤務先がもう無い記録
    'balanceHistory.0.salaryPayMonth': [_absent], // 2026-12-23 より前の行
    'balanceUpdatedAt': [null, ''],
    'balanceEnteredAt': [null, ''],
    'salaryPaidThroughMonth': [null, ''],
    'goalDate': [null, ''],
    'goalAmount': [0],
    'budgets.*': [0],
  };

  test('断らない: 以前の版・画面が書けた値。取り込んだあと、どの計算も例外にならずに終わる', () {
    for (final e in accepted.entries) {
      for (final v in e.value) {
        final json = _with(e.key, v);
        expect(_refused(json), isNull, reason: '${e.key} = $v');
        final state = _read(json);
        expect(() => _calculateAll(state), returnsNormally, reason: '${e.key} = $v の計算');
      }
    }
  });

  test('元のまま: 値の検証を足しても、全項目に値のある書き出しは同じ中身に戻る', () {
    final again = jsonDecode(jsonEncode(HouseholdCodec.toExport(_read(_export()).view()))) as Map;
    expect(again, _export()..remove('version')..remove('exportedAt'));
  });
}

/// 画面が使う計算をひととおり呼ぶ（値は確かめない。例外・終わらない計算が無いことだけ）
void _calculateAll(HouseholdState state) {
  final watch = Stopwatch()..start();
  _callAll(state);
  // 💡 ふつうは数 ms。1 回ずつ・1 分ずつ数える計算が残っていると、桁違いの値で終わらなくなる
  expect(watch.elapsedMilliseconds, lessThan(3000), reason: '計算に時間がかかりすぎる');
}

void _callAll(HouseholdState state) {
  final calc = HouseholdCalc(state.view(), DateTime(2026, 12, 23, 10));
  calc.forecast
    ..forecastMonths()
    ..savingsForecast();
  calc.dataYears;
  calc.pending
    ..pendingDraws
    ..dueSalaries
    ..duePlannedIncomes;
  for (var m = 1; m <= 12; m++) {
    calc.expense.expenseBreakdownOf(DateTime(2026, m));
  }
  for (final i in calc.installments) {
    calc.expense.remainingMonthsOf(i);
  }
  for (final l in calc.loans) {
    l
      ..remainingAmountAt(calc.now)
      ..remainingCountAt(calc.now)
      ..finishMonth
      ..totalRepayment;
  }
  for (final list in calc.shifts.values) {
    for (final s in list) {
      s.earnings;
    }
  }
}
