// 💡 差分テスト用の、乱数で作る架空の家計データ（実データではない）。
//   種（seed）が同じなら、いつ・どこで実行しても同じデータになる（dart:math の Random(seed) は決定的）。
//   ⚠️ 作ったデータで記録した出力は「その時点の実装の出力」であって正しさの根拠ではない。
//     ここで確かめるのは「構造を変えても出力が変わらない」ことだけ（設計 §11 の差分テスト）。
//   ⚠️ 作り方を変えると記録（test/regression/parity_hashes.json）が全部変わる。変えたら記録し直し、理由をコミットに書く。
import 'dart:math';

import 'package:my_counter_app/app_state.dart';

import 'test_app.dart';

/// 通る道が変わりやすい「今」（月末が休み・年末年始・2 月・月の途中など）
final parityClocks = [
  DateTime(2026, 10, 30, 9), // 金。10/31 土
  DateTime(2026, 11, 19, 10),
  DateTime(2026, 12, 20, 10),
  DateTime(2026, 12, 30, 22), // 年末（銀行の休業日）
  DateTime(2027, 1, 5, 10),
  DateTime(2027, 1, 30, 10), // 1/31 日
  DateTime(2027, 2, 27, 10), // 2 月末
  DateTime(2027, 3, 31, 10),
  DateTime(2028, 2, 28, 10), // うるう年
];

const _cardPool = ['三井OLIVE', '楽天カード', '三菱カード', '月末払いカード', 'Amazonマスター', 'イオンカード'];
const _debit = '三井デビット';

class _Gen {
  _Gen(int seed) : r = Random(seed);
  final Random r;
  int n(int min, int max) => min + r.nextInt(max - min + 1); // [min, max]
  bool p(double prob) => r.nextDouble() < prob;
  T pick<T>(List<T> xs) => xs[r.nextInt(xs.length)];
  int yen(int min, int max, {int step = 10}) => (n(min ~/ step, max ~/ step)) * step;
}

/// 種 [seed] から家計データを作る。「今」は [parityClocks] から種で選ぶ。
Future<AppState> randomHousehold(int seed) async {
  final g = _Gen(seed);
  final now = parityClocks[seed % parityClocks.length];
  final app = await fixedApp(now);
  DateTime month(int offset) => DateTime(now.year, now.month + offset);
  DateTime dayIn(int offset, {int hour = 12}) {
    final m = month(offset);
    final last = DateTime(m.year, m.month + 1, 0).day;
    return DateTime(m.year, m.month, g.n(1, last), hour);
  }

  // 残高（マイナスも）と、残高を書いた日
  app.currentBalance = g.yen(-30000, 400000, step: 100);
  app.walletCash = g.p(0.5) ? g.yen(0, 20000) : 0;
  final wrote = now.subtract(Duration(days: g.n(0, 40), hours: g.n(0, 20)));
  app.balanceUpdatedAt = wrote;
  if (g.p(0.7)) app.balanceEnteredAt = wrote.subtract(Duration(hours: g.n(0, 30)));

  // カード（引落日・締め日）
  final cards = <String>[];
  for (final c in _cardPool) {
    if (g.p(0.6)) cards.add(c);
  }
  if (cards.isEmpty) cards.add(_cardPool.first);
  for (final c in cards) {
    app.cardPaymentDays[c] = c == '月末払いカード' ? 31 : g.pick([4, 5, 10, 15, 25, 26, 27, 28, 31]);
    if (g.p(0.3)) app.cardClosingDays[c] = g.pick([5, 10, 15, 20, 25]);
  }

  // カードの明細（利用・手入力・記録だけ・請求予定・銀行の確定）
  var seq = 0;
  final p = app.payments;
  final usageCount = g.n(0, 36);
  for (var i = 0; i < usageCount; i++) {
    final card = g.p(0.1) ? _debit : g.pick(cards);
    final at = dayIn(g.n(-3, 1), hour: g.n(0, 23));
    final amount = g.yen(100, 60000);
    final id = 'u$seed-${seq++}';
    if (g.p(0.12)) {
      p.add(Payment(
          id: id, cardName: card, amount: amount, paymentDate: at, source: PaymentSource.manual, note: '手入力'));
    } else {
      p.add(Payment(
        id: id,
        cardName: card,
        amount: amount,
        paymentDate: at,
        source: PaymentSource.usage,
        sourceId: g.p(0.08) ? 'amazon#$id' : 'mail-$id',
        infoOnly: g.p(0.05),
      ));
    }
  }
  for (final c in cards) {
    for (var off = -2; off <= 1; off++) {
      final payDay = app.cardPaymentDays[c]!;
      final m = month(off);
      final last = DateTime(m.year, m.month + 1, 0).day;
      final d = DateTime(m.year, m.month, payDay > last ? last : payDay);
      if (g.p(0.25)) {
        p.add(Payment(
          id: 'bill$seed-${seq++}',
          cardName: c,
          amount: g.yen(1000, 80000),
          paymentDate: d,
          source: PaymentSource.billing,
          sourceId: 'bill-$seed-$c-$off',
        ));
      }
      if (g.p(0.3)) {
        // 引落日どおり・数日ずれ（休日）・設定と無関係な日（判定できない）
        final shift = g.pick([0, 0, 1, 2, 3, -9]);
        p.add(Payment(
          id: 'bank$seed-${seq++}',
          cardName: c,
          amount: g.yen(1000, 90000),
          paymentDate: d.add(Duration(days: shift)),
          source: PaymentSource.bank,
          sourceId: 'bank-$seed-$c-$off',
        ));
      }
    }
  }

  // 分割払い（カードあり・なし）
  for (var i = 0, k = g.n(0, 3); i < k; i++) {
    final count = g.pick([3, 6, 10, 12, 24]);
    final monthly = g.yen(1000, 20000, step: 100);
    app.installments.add(Installment(
      id: 'inst$seed-$i',
      name: '分割$i',
      cardName: g.p(0.8) ? g.pick(cards) : '',
      totalAmount: monthly * count,
      installmentCount: count,
      remainingMonths: g.n(0, count),
      monthlyAmount: monthly,
      interestRate: g.p(0.3) ? g.pick([0.0, 12.0, 15.0]) : 0,
      startDate: g.p(0.85) ? dayIn(g.n(-6, 1)) : null,
    ));
  }

  // ローン（口座払い・カード払い、頭金あり・なし）
  for (var i = 0, k = g.n(0, 2); i < k; i++) {
    final down = g.p(0.4) ? g.yen(5000, 40000, step: 1000) : 0;
    app.loans.add(Loan(
      id: 'loan$seed-$i',
      name: 'ローン$i',
      principal: g.yen(30000, 300000, step: 1000),
      totalCount: g.pick([6, 10, 12, 24]),
      startMonth: month(g.n(-4, 2)),
      interestRate: g.p(0.4) ? g.pick([3.0, 9.8, 15.0]) : 0,
      payDay: g.pick([1, 10, 20, 27, 31]),
      method: g.p(0.5) ? g.pick(cards) : '',
      monthlyOverride: g.p(0.2) ? g.yen(3000, 20000, step: 100) : 0,
      firstPaymentAmount: g.p(0.2) ? g.yen(3000, 30000, step: 100) : 0,
      downPayment: down,
      downPaymentDate: down > 0 ? dayIn(g.n(-1, 1)) : null,
      downPaymentMethod: down > 0 && g.p(0.4) ? g.pick(cards) : '',
    ));
  }

  // 定期支払い（口座振替・カード・手動、開始月あり・なし）
  for (var i = 0, k = g.n(0, 4); i < k; i++) {
    app.subscriptions.add(Subscription(
      id: 'sub$seed-$i',
      title: '定期$i',
      amount: g.yen(100, 12000),
      payDay: g.pick([1, 5, 10, 15, 27, 31]),
      method: g.pick(['', '', kManualPayMethod, ...cards]),
      startMonth: g.p(0.5) ? month(g.n(-4, 2)) : null,
    ));
  }

  // 予定の入出金・PayPay・ATM
  for (var i = 0, k = g.n(0, 2); i < k; i++) {
    app.plannedIncomes.add(PlannedIncome(
        id: 'pi$seed-$i', title: '入金$i', amount: g.yen(1000, 50000, step: 100), date: dayIn(g.n(-2, 2)), monthly: g.p(0.4)));
  }
  for (var i = 0, k = g.n(0, 3); i < k; i++) {
    app.plannedExpenses.add(PlannedExpense(
        id: 'pe$seed-$i', title: '出費$i', amount: g.yen(1000, 90000, step: 100), date: dayIn(g.n(-2, 2)), monthly: g.p(0.3)));
  }
  for (var i = 0, k = g.n(0, 2); i < k; i++) {
    final at = dayIn(g.n(-1, 0), hour: g.n(0, 23));
    app.paypayTransfers.add(PayPayTransfer(
        id: 'pp$seed-$i', amount: g.yen(1000, 30000, step: 100), acceptedAt: at, scheduledDate: at.add(Duration(days: g.n(0, 4))), bank: '三井住友銀行'));
  }
  for (var i = 0, k = g.n(0, 2); i < k; i++) {
    app.withdrawals.add(Withdrawal(
        id: 'atm$seed-$i', date: dayIn(g.n(-2, 0)), amount: g.yen(1000, 30000, step: 1000), movedToWallet: g.p(0.5)));
  }

  // 勤務先（給料日・締め日・休日の扱い・時給の改定）とシフト
  for (var w = 0, k = g.n(0, 2); w < k; w++) {
    final wp = Workplace(
      id: 'wp$seed-$w',
      name: '勤務先$w',
      closingDay: g.pick([31, 31, 15, 20, 25]),
      paydayMonthOffset: g.pick([0, 1, 1, 2]),
      paydayDay: g.pick([5, 10, 15, 20, 25, 31]),
      paydayAdjust: g.pick(PaydayAdjust.values),
      wagePeriods: [
        WagePeriod(hourlyWage: g.yen(1000, 1500), transportPerDay: g.p(0.4) ? g.yen(200, 800) : 0, transportMonthlyCap: g.p(0.3) ? 10000 : 0, nightMultiplier: g.p(0.3) ? 1.25 : 1.0),
        if (g.p(0.4)) WagePeriod(effectiveFrom: dayIn(g.n(-2, 1)), hourlyWage: g.yen(1100, 1700)),
      ],
    );
    app.workplaces.add(wp);
    for (var off = -4; off <= 2; off++) {
      for (var i = 0, s = g.n(0, 8); i < s; i++) {
        final day = dayIn(off, hour: 0);
        final startH = g.n(6, 20);
        final start = DateTime(day.year, day.month, day.day, startH);
        final end = start.add(Duration(hours: g.n(2, 9)));
        addShift(app, ShiftData(
          workplace: wp.name,
          workplaceId: wp.id,
          hourlyWage: g.yen(1000, 1500),
          start: start,
          end: end,
          breakMinutes: g.pick([0, 0, 30, 60]),
        ));
      }
      if (g.p(0.15)) {
        final m = month(off);
        app.actualSalariesByWp['${m.year}-${m.month.toString().padLeft(2, '0')}|${wp.id}'] = g.yen(5000, 120000);
      }
    }
  }

  // 確認待ちの一部を処理する（引いた・引かない・給料の受け取り）
  for (final d in List.of(app.pendingDraws)) {
    if (g.p(0.25)) {
      app.applyDraw(d.id, d.amount, label: d.label);
    } else if (g.p(0.15)) {
      app.skipDraw(d.id);
    }
  }
  for (final s in List.of(app.dueSalaries)) {
    if (g.p(0.3)) app.receiveSalary(s.workplace.id, s.payDate, s.amount);
  }

  // 予算・目標貯金（Phase 4-3 で足した項目のため）。
  // 💡 上の乱数とは別の乱数で作る（上の並びを変えると、既に記録した項目まで変わるため）。
  //   予算・目標は予想・確認待ちに影響しないので、既存の項目の出力は変わらない。
  final g2 = _Gen(seed * 7919 + 17);
  for (final label in [...cards, '定期支払い', 'ATM']) {
    if (g2.p(0.4)) app.budgets[label] = g2.yen(1000, 60000, step: 1000);
  }
  if (g2.p(0.5)) {
    app.goalAmount = g2.yen(50000, 2000000, step: 10000);
    app.goalDate = DateTime(now.year, now.month + g2.n(-1, 24));
  }
  await settle();
  return app;
}
