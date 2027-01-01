// 💡 「買ったらどうなるか」の試算（lib/domain/simulation/spending_simulation.dart。Phase 7e）。
//   ・期待値はコメントの手計算から書く
//   ・試算の結果が、本当に登録したときの予想と同じになる（乱数のデータ）。家計データは 1 つも変えない
@Timeout(Duration(minutes: 5)) // 乱数の家計をたくさん計算する。遅い端末（Windows で並列など）では既定の 30 秒に収まらない
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/domain/forecast/forecast.dart';
import 'package:my_counter_app/domain/household/household_calc.dart';
import 'package:my_counter_app/domain/household/household_codec.dart';
import 'package:my_counter_app/domain/household/household_state.dart';
import 'package:my_counter_app/domain/models/models.dart';
import 'package:my_counter_app/domain/rules/installment_rules.dart';
import 'package:my_counter_app/domain/rules/card_type.dart';
import 'package:my_counter_app/domain/simulation/spending_simulation.dart';

import '../support/random_household.dart';

final _now = DateTime(2026, 12, 18, 10); // 金

/// 残高 100,000 円（今日入力）・財布 3,000 円・確保 20,000 円。A＝月末締め 27 日払い、B＝15 日締め 10 日払い、Amazon＝26 日払い。
/// 予定支出 家賃 60,000 円（1/5）・予定入金 50,000 円（1/25）
HouseholdState _state() => HouseholdState()
  ..currentBalance = 100000
  ..balanceUpdatedAt = DateTime(2026, 12, 18, 9)
  ..balanceEnteredAt = DateTime(2026, 12, 18, 9)
  ..walletCash = 3000
  ..reserveAmount = 20000
  ..cardPaymentDays.addAll({'A': 27, 'B': 10, 'Amazonマスター': 26})
  ..cardClosingDays['B'] = 15
  ..plannedExpenses = [PlannedExpense(id: 'rent', title: '家賃', amount: 60000, date: DateTime(2027, 1, 5))]
  ..plannedIncomes = [PlannedIncome(id: 'in', title: '仕送り', amount: 50000, date: DateTime(2027, 1, 25))];

HouseholdCalc _calc([HouseholdState? s]) => HouseholdCalc((s ?? _state()).view(), _now);

SpendingPlan _card(int amount, {String card = 'A', DateTime? date, int count = 1, bool interestFree = false}) =>
    SpendingPlan(amount: amount, date: date ?? _now, way: PayWay.card, card: card, count: count, interestFree: interestFree);

List<int> _before(SpendingImpact r) => [for (final m in r.months) m.before];
List<int> _after(SpendingImpact r) => [for (final m in r.months) m.after];
List<(DateTime, int)> _draws(SpendingImpact r) => [for (final d in r.draws) (d.date, d.amount)];

void main() {
  // 前: 12 月末 100,000 → 1 月末 100,000 − 60,000 + 50,000 = 90,000 → 2 月末 90,000
  //     いちばん少ないのは 1/5 の 40,000。自由に使えるのは 40,000 − 20,000 = 20,000
  group('手計算', () {
    test('カードの一括（月末締め）: 翌月の引き落とし日に出る', () {
      final r = simulateSpending(_calc(), _card(30000));
      expect(_before(r), [100000, 90000, 90000]);
      expect(_after(r), [100000, 60000, 60000]);
      expect(_draws(r), [(DateTime(2027, 1, 27), 30000)]); // 水
      // 1/25 に 50,000 入ってから落ちるので、いちばん少ないのは 1/5 の 40,000 のまま（1/27 は 90,000 − 30,000 = 60,000）
      expect((r.free.before.free, r.free.after.free), (20000, 20000));
      expect((r.later, r.billConfirmed, r.wallet, r.installment), (0, false, null, null));
    });

    test('締め日を過ぎた利用は、翌々月に出る。休みなら翌営業日', () {
      // B は 15 日締め。12/18 の利用 → 2/10（水）、12/15 の利用はもう過ぎた日。1/15 の利用 → 2/10、1/16 → 3/10（予想の範囲の外）
      expect(_draws(simulateSpending(_calc(), _card(8000, card: 'B'))), [(DateTime(2027, 2, 10), 8000)]);
      expect(_draws(simulateSpending(_calc(), _card(8000, card: 'B', date: DateTime(2027, 1, 15)))), [(DateTime(2027, 2, 10), 8000)]);
      final far = simulateSpending(_calc(), _card(8000, card: 'B', date: DateTime(2027, 1, 16)));
      expect((far.draws.length, far.later, far.firstDraw), (0, 8000, DateTime(2027, 3, 10)));
      expect(_after(far), [100000, 90000, 90000]);
      // Amazon は 26 日払い。1/26 は火。12/31 までの利用で 1/26、1/5 の利用は 2/26（金）
      expect(_draws(simulateSpending(_calc(), _card(500, card: 'Amazonマスター'))), [(DateTime(2027, 1, 26), 500)]);
      final weekend = _state()..cardPaymentDays['A'] = 30; // 1/30 は土曜 → 2/1（月）
      final r = simulateSpending(_calc(weekend), _card(1000));
      expect(_draws(r), [(DateTime(2027, 2, 1), 1000)]);
      expect(_after(r), [100000, 90000, 89000], reason: '1 月末ではなく、実際に落ちる 2 月に減る');
    });

    test('カードの分割: 手数料を含む月額が毎月出る。残りは範囲の外', () {
      // 60,000 円・6 回・年 15%: 手数料 60,000 × 0.15 × 6/12 = 4,500 → (64,500) ÷ 6 = 10,750 円
      final r = simulateSpending(_calc(), _card(60000, count: 6));
      expect(r.installment, (rate: 15.0, monthly: 10750, total: 64500, fee: 4500));
      // 2 回目は 2/27 が土曜なので 3/1。予想の範囲（2 月末）の外なので、見えるのは 1 回目だけ
      expect(_draws(r), [(DateTime(2027, 1, 27), 10750)]);
      expect(r.later, 53750); // 64,500 − 10,750
      expect(_after(r), [100000, 79250, 79250]);
    });

    test('Amazon の 2・3 回は無料。手数料なしを選んだときも 0%', () {
      // 9,000 ÷ 3 = 3,000。1/26（火）・2/26（金）、残り 1 回 3,000 は範囲の外
      final amazon = simulateSpending(_calc(), _card(9000, card: 'Amazonマスター', count: 3));
      expect(amazon.installment, (rate: 0.0, monthly: 3000, total: 9000, fee: 0));
      expect(_draws(amazon), [(DateTime(2027, 1, 26), 3000), (DateTime(2027, 2, 26), 3000)]);
      expect(amazon.later, 3000);
      expect(_after(amazon), [100000, 87000, 84000]);
      final shop = simulateSpending(_calc(), _card(12000, count: 12, interestFree: true));
      expect(shop.installment, (rate: 0.0, monthly: 1000, total: 12000, fee: 0));
    });

    test('口座からすぐ: 今日なら残高がその場で減る（残高を今日書いていても）', () {
      final r = simulateSpending(_calc(), SpendingPlan(amount: 50000, date: _now, way: PayWay.account));
      expect(_after(r), [50000, 40000, 40000]);
      expect(_draws(r), [(DateTime(2026, 12, 18), 50000)]);
      // 1/5 の 40,000 − 50,000 = −10,000 で足りない
      expect((r.free.after.free, r.free.after.shortage, r.free.after.low.balance), (0, 30000, -10000));
      expect((r.shortfall.before, r.shortfall.after), (null, (date: DateTime(2027, 1, 5), balance: -10000)));
    });

    test('口座からすぐ: 先の日なら、その日に出る', () {
      final r = simulateSpending(_calc(), SpendingPlan(amount: 50000, date: DateTime(2027, 1, 4), way: PayWay.account));
      expect(_after(r), [100000, 40000, 40000]);
      expect(_draws(r), [(DateTime(2027, 1, 4), 50000)]);
      expect(r.free.after.low, (date: DateTime(2027, 1, 5), balance: -10000));
      // 給料日の後（1/26）なら足りる
      final later = simulateSpending(_calc(), SpendingPlan(amount: 50000, date: DateTime(2027, 1, 26), way: PayWay.account));
      expect((later.shortfall.after, later.free.after.low), (null, (date: DateTime(2027, 1, 5), balance: 40000)));
      expect(_after(later), [100000, 40000, 40000]);
    });

    test('口座からすぐ: 払った時点で足りなければ、今日が最初の日になる', () {
      // ⚠️ 残高を今日書いていると、今日の支払いは「行」ではなく残高そのものが減る。引き落としのある日だけを見ると、
      //   100,000 − 120,000 = −20,000 なのに「足りる」と出ていた（2026-12-24）
      final s = _state()..plannedExpenses = []; // このあとに引き落としが 1 つも無い
      for (final (enteredAt, planned) in [
        (DateTime(2026, 12, 18, 9), true),
        (DateTime(2026, 12, 18, 9), false), // 入金の予定も無い
        (DateTime(2026, 12, 17, 9), true), // 昨日書いた残高なら、今日の行として出る
      ]) {
        final own = s.copy()..balanceUpdatedAt = enteredAt;
        if (!planned) own.plannedIncomes.clear();
        final r = simulateSpending(_calc(own), SpendingPlan(amount: 120000, date: _now, way: PayWay.account));
        expect(r.shortfall.before, null);
        expect(r.shortfall.after, (date: DateTime(2026, 12, 18), balance: -20000), reason: '$enteredAt $planned');
        expect(_after(r).last, planned ? 30000 : -20000);
      }
      // 払ったあとの残高がちょうど 0 なら、足りている
      final zero = simulateSpending(_calc(s), SpendingPlan(amount: 100000, date: _now, way: PayWay.account));
      expect(zero.shortfall.after, null);
    });

    test('現金: 財布だけが減り、口座の予想は変わらない', () {
      final r = simulateSpending(_calc(), SpendingPlan(amount: 5000, date: _now, way: PayWay.cash));
      expect(_after(r), _before(r));
      expect((r.wallet, r.draws.length, r.later), ((before: 3000, after: -2000), 0, 0));
      expect(r.free.after.free, r.free.before.free);
    });

    test('その月の請求が銀行で確定していれば、予想に足されないことを知らせる', () {
      final s = _state()
        ..payments = [
          Payment(id: 'b', cardName: 'A', amount: 7000, paymentDate: DateTime(2027, 1, 27), source: PaymentSource.bank, sourceId: 'b'),
        ];
      final once = simulateSpending(_calc(s), _card(3000));
      expect((once.billConfirmed, once.draws.length, once.later), (true, 0, 0));
      expect(_after(once), _before(once));
      // 分割なら初回（1 月）だけ足されず、2 月の分（3/1 に落ちる）からは範囲の外
      final split = simulateSpending(_calc(s), _card(6000, count: 6, interestFree: true));
      expect((split.billConfirmed, split.later + split.draws.fold<int>(0, (a, d) => a + d.amount)), (true, 5000));
      // 来月の利用（2 月の請求）は確定していない
      expect(simulateSpending(_calc(s), _card(3000, date: DateTime(2027, 1, 3))).billConfirmed, isFalse);
    });

    test('いまの見込みでもう足りないとき、前後の両方に最初の日が出る', () {
      final s = _state()..currentBalance = 30000; // 1/5 に −30,000
      final r = simulateSpending(_calc(s), _card(1000));
      expect(r.shortfall.before, (date: DateTime(2027, 1, 5), balance: -30000));
      expect(r.shortfall.after, r.shortfall.before);
    });
  });

  group('乱数の家計データ', () {
    List<int> ends(HouseholdCalc c) => [for (final m in c.forecast.forecastMonths()) m.end];
    (int, DateTime, int) free(FreeToSpend f) => (f.free, f.low.date, f.low.balance);

    var cards = 0, splits = 0, planned = 0;
    // 💡 1 つのテストが長くなりすぎないように、種を分ける
    for (final part in [0, 1, 2, 3]) {
      test('試算は、本当に登録したときの予想と同じ。口座から出る額の合計も合う（$part）', () async {
      for (var seed = part; seed < 28; seed += 4) {
        final app = await randomHousehold(seed);
        final calc = app.session.calc, now = calc.now;
        final state = app.store.copyState();
        final frozen = HouseholdCodec.toExport(state.view()).toString();
        for (final card in calc.cardPaymentDays.keys) {
          for (final (days, amount, count) in seed.isEven ? [(0, 12345, 1), (3, 60000, 3)] : [(9, 40000, 1), (20, 24000, 12)]) {
            final date = DateTime(now.year, now.month, now.day + days);
            final plan = SpendingPlan(amount: amount, date: date, way: PayWay.card, card: card, count: count);
            final r = simulateSpending(calc, plan);
            final real = state.copy();
            if (count == 1) {
              real.payments.add(Payment(id: 'new', cardName: card, amount: amount, paymentDate: date));
              cards++;
            } else {
              real.installments.add(newInstallment(
                  id: 'new', name: 'x', cardName: card, totalAmount: amount, count: count,
                  interestRate: effectiveInstallmentRate(real.cardInterestRates, card, CardType.ofName(card), count), start: date));
              splits++;
            }
            final registered = HouseholdCalc(real.view(), now);
            final reason = 'seed $seed・$card・$amount・$count 回';
            expect(_before(r), ends(calc), reason: reason);
            expect(_after(r), ends(registered), reason: reason);
            expect(free(r.free.after), free(registered.forecast.freeToSpendAhead()), reason: reason);
            final shown = r.draws.fold<int>(0, (s, d) => s + d.amount);
            expect(r.months.last.before - r.months.last.after, shown, reason: '$reason: 見せた引き落としの合計だけ減る');
            expect(r.draws.every((d) => d.amount > 0 && !d.date.isBefore(DateTime(now.year, now.month, now.day))), isTrue, reason: reason);
            final total = r.installment?.total ?? amount;
            final skipped = r.billConfirmed ? (r.installment?.monthly ?? amount) : 0;
            expect(shown + r.later + skipped, total, reason: reason);
            expect(r.later, greaterThanOrEqualTo(0), reason: '$reason: 買った額より多く引かれない');
            // 一括は「出る・確定で足さない・範囲の外」のどれか 1 つ。範囲の中に落ちる日なのに「範囲の外」と言わない
            final drawDate = calc.billing.drawDateForUsage(card, date)!;
            final inRange = !drawDate.isAfter(DateTime(now.year, now.month + 3, 0));
            if (count == 1 && !r.billConfirmed) expect(shown, inRange ? amount : 0, reason: '$reason・$drawDate');
            expect(r.firstDraw, drawDate, reason: reason);
            if (!r.billConfirmed && r.draws.isNotEmpty) expect(r.draws.first.date, drawDate, reason: '$reason: 分割の初回も同じ日');
          }
        }
        for (final days in [1, 12, 40]) {
          final date = DateTime(now.year, now.month, now.day + days);
          final r = simulateSpending(calc, SpendingPlan(amount: 33000, date: date, way: PayWay.account));
          final real = state.copy()..plannedExpenses.add(PlannedExpense(id: 'new', title: 'x', amount: 33000, date: date));
          expect(_after(r), ends(HouseholdCalc(real.view(), now)), reason: 'seed $seed・$days 日後');
          expect(_draws(r), [(date, 33000)], reason: 'seed $seed・$days 日後');
          planned++;
        }
        expect(HouseholdCodec.toExport(state.view()).toString(), frozen);
        expect(HouseholdCodec.toExport(app.store.state).toString(), frozen, reason: '家計データは変わらない');
      }
    });
    }
    test('（上で確かめた件数）', () => expect((cards > 40, splits > 40, planned > 40), (true, true, true)));
  });
}
