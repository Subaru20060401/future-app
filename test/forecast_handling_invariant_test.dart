// 💡 性質のテスト: 確認待ち（引き落とし・給料・予定入金）を予想どおりの額・日付で処理しても、月末の見込みは 1 円も変わらない。
//   変わるなら、予想・確認待ち・残高のどれかが、同じお金を 2 回数えているか、数え忘れている。
//   乱数で作った架空の家計データで、順番を変えて全部処理する（2026-12-24。これで「同じ請求の月に確定が 2 通」の二重を見つけた）。
//   💡 1 つのテストを短くするため、10 件ずつに分けてある。
import 'dart:convert';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';

import 'support/household_harness.dart';
import 'support/random_household.dart';
import 'support/test_app.dart';

DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);

/// 種 [seed] の家計データを、「しばらく前に残高を書いたきり、何も処理していない」状態にする
Future<(HouseholdHarness, DateTime wrote)> _untouched(int seed) async {
  final src = await randomHousehold(seed);
  final now = src.clockNow();
  final wrote = now.subtract(Duration(days: 20 + seed * 37 % 180)); // 3 分の 2 は、確認待ちの 62 日より前
  final m = jsonDecode(src.exportJson()) as Map<String, dynamic>;
  m['balanceUpdatedAt'] = m['balanceEnteredAt'] = wrote.toIso8601String();
  for (final k in ['handledDrawIds', 'paidPlannedExpenseKeys', 'paidSalaryKeys', 'salaryReceipts']) {
    expect(m[k], isA<List<dynamic>>(), reason: '$k の形が変わった');
    m[k] = <dynamic>[];
  }
  m['salaryPaidThroughMonth'] = '2025-12-01T00:00:00.000'; // 記録を付け始める前（この月まで受け取り済みとみなす）は、対象にしない
  final app = await fixedApp(now);
  await app.importJson(jsonEncode(m));
  return (app, _day(wrote));
}

void main() {
  for (var from = 0; from < 60; from += 10) {
    test('確認待ちを全部処理しても、月末の見込みは変わらない（種 $from〜${from + 9}）', () async {
      var handled = 0;
      for (var seed = from; seed < from + 10; seed++) {
        final (app, wrote) = await _untouched(seed);
        List<int> ends() => [for (final m in app.forecastMonths(count: 4)) m.end];
        final before = ends();

        // 残高を書いた日までのものは、残高に入っている（引かずに「確認した」）
        for (final d in [...app.pendingDraws]..shuffle(Random(seed))) {
          if (_day(d.date).isAfter(wrote)) {
            app.applyDraw(d.id, d.amount);
            handled++;
          } else {
            app.skipDraw(d.id);
          }
        }
        for (final s in [...app.dueSalaries]) {
          if (_day(s.payday.date).isAfter(wrote)) app.receiveSalary(s.payday.workplace.id, s.payday.date, s.amount);
        }
        for (final i in [...app.duePlannedIncomes]) {
          if (_day(i.date).isAfter(wrote)) app.receivePlannedIncome(i.income.id, i.income.amount, i.date);
        }
        // 💡 PayPay からの入金は、銀行の入金のお知らせが来たときに受け取る（確認待ちには出ない）。来ていない分は見込みから外れる
        final waiting = app.pendingTransfers
            .where((t) => _day(t.scheduledDate).isAfter(wrote) && !_day(t.scheduledDate).isAfter(_day(app.clockNow())))
            .fold(0, (s, t) => s + t.amount);

        expect(app.pendingDraws, isEmpty, reason: '種 $seed: 処理し終えた');
        expect([for (final e in ends()) e + waiting], before, reason: '種 $seed: 月末（今月から 4 か月）');
      }
      expect(handled, greaterThan(20), reason: '確かめた引き落としが少なすぎる（データの作り方が変わった）');
    });
  }
}
