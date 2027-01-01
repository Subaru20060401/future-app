// 💡 日付が進むだけでは、月末の見込みは変わらない（変わるのは、データか、残高を書いた日が変わったとき）。
//   ⚠️ 以前は、日付が過ぎてもまだ反映していない引き落とし（確認待ち）が、月をまたいだ瞬間に予想から消えていた。
//     残高からも引かれていないので、その分だけ見込みが多く出る（2026-12-23、自由に使える金額を作っていて見つけた）
@Timeout(Duration(minutes: 5)) // 乱数の家計をたくさん計算する。遅い端末（Windows で並列など）では既定の 30 秒に収まらない
library;

import 'package:flutter_test/flutter_test.dart';

import 'support/household_harness.dart';
import 'support/random_household.dart';
import 'support/test_app.dart';

void main() {
  // 口座 100,000円（12/20 に入力）。カードA は 28 日払いで、11/10 に 12,000円・12/5 に 7,000円
  //   12/28（月）に −12,000、1/28（木）に −7,000。1/15 に会費 1,000円
  Future<HouseholdHarness> at(DateTime now) async {
    final app = await fixedApp(now);
    app.currentBalance = 100000;
    app.balanceUpdatedAt = DateTime(2026, 12, 20, 9);
    app.cardPaymentDays['カードA'] = 28;
    app.payments.addAll([
      usage('カードA', 12000, DateTime(2026, 11, 10, 12)),
      usage('カードA', 7000, DateTime(2026, 12, 5, 12)),
    ]);
    app.plannedExpenses.add(PlannedExpense(id: 'p', title: '会費', amount: 1000, date: DateTime(2027, 1, 15)));
    return app;
  }

  test('反映していない先月の引き落としは、月が変わっても引いたまま', () async {
    // 1 月末 = 100,000 − 12,000 − 1,000 − 7,000 = 80,000
    expect((await at(DateTime(2026, 12, 21, 10))).nextMonthBalance, 80000);
    expect((await at(DateTime(2026, 12, 31, 23))).nextMonthBalance, 80000);
    final jan = await at(DateTime(2027, 1, 1, 0, 5));
    expect(jan.thisMonthBalance, 80000);
    expect(jan.forecastMonths().first.lines.map((l) => (l.date, l.amount)), [
      (DateTime(2027, 1, 28), -7000),
      (DateTime(2027, 1, 15), -1000),
      (DateTime(2026, 12, 28), -12000),
    ]);
    // いちばん少なくなるのは 1/28。自由に使える金額も多く出ない
    expect(jan.freeToSpendAhead().low, (date: DateTime(2027, 1, 28), balance: 80000));
    expect((await at(DateTime(2027, 2, 3))).thisMonthBalance, 80000, reason: '2 か月過ぎても');
  });

  test('確認待ちで処理したら（引いた・残高に入っている）、二重に引かない', () async {
    final jan = await at(DateTime(2027, 1, 5, 10));
    final draw = jan.pendingDraws.single;
    expect((draw.amount, draw.date), (12000, DateTime(2026, 12, 28)));
    jan.applyDraw(draw.id, draw.amount); // 100,000 − 12,000
    expect((jan.currentBalance, jan.thisMonthBalance), (88000, 80000));
    final skipped = await at(DateTime(2027, 1, 5, 10));
    skipped.skipDraw(skipped.pendingDraws.single.id); // 100,000 にもう入っている
    expect((skipped.currentBalance, skipped.thisMonthBalance), (100000, 92000));
  });

  // ⚠️ 以前は、カードの引き落としだけ、確かめても予想から引き続けていた（二重。ローン・定期・予定支出は外れていた）
  test('同じ月の中でも、「残高に入っている」と確かめたカードの引き落としは、もう引かない', () async {
    final dec = await at(DateTime(2026, 12, 29, 10));
    expect(dec.thisMonthBalance, 88000);
    dec.skipDraw(dec.pendingDraws.single.id);
    // 100,000 にもう入っている。1 月末は − 1,000 − 7,000
    expect((dec.thisMonthBalance, dec.nextMonthBalance), (100000, 92000));

    // 銀行の確定（12/28 に 12,000円）が 2 通に分かれていて、片方だけ確かめたとき
    final two = await at(DateTime(2026, 12, 29, 10));
    for (final (id, yen) in [('b1', 9000), ('b2', 3000)]) {
      two.payments.add(Payment(
          id: id, sourceId: id, cardName: 'カードA', amount: yen, paymentDate: DateTime(2026, 12, 28), source: PaymentSource.bank));
    }
    expect((two.pendingDraws.length, two.thisMonthBalance), (2, 88000));
    two.skipDraw('bank:b1');
    expect(two.thisMonthBalance, 97000); // 残りの 3,000円だけ引く
    two.skipDraw('bank:b2');
    expect(two.thisMonthBalance, 100000);
  });

  test('残高を書き直したら、それより前の引き落としは引かない', () async {
    final jan = await at(DateTime(2027, 1, 5, 10));
    jan.updateBalance(88000);
    expect(jan.thisMonthBalance, 80000);
  });

  test('残高を一度も入力していなければ、先月より前は数えない（どこから数えるか決められない）', () async {
    final app = await at(DateTime(2027, 1, 5, 10));
    app.balanceUpdatedAt = null;
    expect(app.thisMonthBalance, 92000);
  });

  // 💡 5 件ずつに分ける（CI の機械は遅く、40 件をまとめると 1 本 30 秒の制限を超える）
  for (var first = 0; first < 40; first += 5) {
    test('乱数の家計データ $first〜${first + 4} でも、日付だけを 70 日進めて、どの月の月末の見込みも変わらない', () async {
      final changed = <String>[];
      for (var seed = first; seed < first + 5; seed++) {
        final made = await randomHousehold(seed);
        // 開始日の無い以前の分割払いは、何回目か分からないので「今月だけ」に数える（いつ見るかで変わる。推測で決めない）
        made.installments.removeWhere((i) => i.startDate == null);
        final json = made.exportJson();
        final from = parityClocks[seed % parityClocks.length];
        final ends = <DateTime, int>{};
        for (var day = 0; day <= 70; day += 5) {
          final now = from.add(Duration(days: day));
          final app = await fixedApp(now);
          await app.importJson(json);
          for (final m in app.forecastMonths()) {
            final before = ends.putIfAbsent(m.month, () => m.end);
            if (before != m.end) changed.add('種 $seed: $now に ${m.month.month}月末が $before → ${m.end}');
          }
        }
      }
      expect(changed, isEmpty);
    });
  }
}
