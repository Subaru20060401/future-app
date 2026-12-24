// 💡 締め日が月末以外のカードの、分割払いとカード払いの頭金がどの月に落ちるか（2026-12-23 に見つけて直した）。
//   以前は一括の利用だけが締め日を見て、分割の初回・頭金はいつも利用した月の翌月に入っていた。
//   → 締め日を過ぎてから使った分割は、実際より 1 か月早く引かれ、1 か月早く終わる見込みになっていた
//     （明細を分割に変えると、引き落としの月が 1 か月早まって見えた）
//   期待値はカレンダーから手で書く。カード B: 15 日締め・翌月 10 日払い
import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/domain/expense/card_bills.dart';
import 'package:my_counter_app/domain/household/household_calc.dart';
import 'package:my_counter_app/domain/household/household_state.dart';
import 'package:my_counter_app/domain/models/models.dart';
import 'package:my_counter_app/domain/rules/installment_rules.dart';

final _now = DateTime(2026, 12, 20, 10);

HouseholdState _state({int closing = 15}) => HouseholdState()
  ..currentBalance = 100000
  ..balanceUpdatedAt = DateTime(2026, 12, 20, 9)
  ..cardPaymentDays['B'] = 10
  ..cardClosingDays['B'] = closing;

Installment _split(DateTime start, {int count = 3}) => newInstallment(
    id: 'i', name: 'カメラ', cardName: 'B', totalAmount: 30000, count: count, interestRate: 0, start: start);

/// 口座から出る日と額（今月から [months] か月）
List<(DateTime, int)> _draws(HouseholdState s, {DateTime? now, int months = 6}) => [
      for (final m in HouseholdCalc(s.view(), now ?? _now).forecast.forecastMonths(count: months))
        for (final l in m.lines) (l.date, -l.amount),
    ];

void main() {
  // 30,000 ÷ 3 = 10,000 円ずつ
  test('締め日を過ぎた利用（12/18）の分割は、一括と同じ 2/10 が初回', () {
    final once = _state()..payments = [Payment(id: 'p', cardName: 'B', amount: 30000, paymentDate: DateTime(2026, 12, 18))];
    expect(_draws(once), [(DateTime(2027, 2, 10), 30000)]);
    final split = _state()..installments = [_split(DateTime(2026, 12, 18))];
    expect(_draws(split), [
      (DateTime(2027, 2, 10), 10000), // 水
      (DateTime(2027, 3, 10), 10000), // 水
      (DateTime(2027, 4, 12), 10000), // 4/10 は土曜 → 月曜
    ]);
  });

  test('締め日まで（12/15 当日も）の利用は、翌月の 1/12 から（1/10 は日曜、1/11 は成人の日）', () {
    for (final day in [1, 15]) {
      expect(_draws(_state()..installments = [_split(DateTime(2026, 12, day))]), [
        (DateTime(2027, 1, 12), 10000),
        (DateTime(2027, 2, 10), 10000),
        (DateTime(2027, 3, 10), 10000),
      ], reason: '12/$day');
    }
  });

  test('月末締めは、今までどおり利用の翌月から', () {
    expect(_draws(_state(closing: 31)..installments = [_split(DateTime(2026, 12, 18))]).map((d) => d.$1),
        [DateTime(2027, 1, 12), DateTime(2027, 2, 10), DateTime(2027, 3, 10)]);
  });

  test('残りの回数も、同じ引き落とし日で数える', () {
    int remaining(DateTime now) {
      final s = _state()..installments = [_split(DateTime(2026, 12, 18))];
      return HouseholdCalc(s.view(), now).expense.remainingMonthsOf(s.installments.single);
    }

    expect(remaining(DateTime(2027, 1, 20)), 3, reason: '1/12 にはまだ落ちない');
    expect(remaining(DateTime(2027, 2, 9)), 3);
    expect(remaining(DateTime(2027, 2, 11)), 2);
    expect(remaining(DateTime(2027, 4, 13)), 0);
  });

  test('カード払いの頭金も、締め日で決まる月に落ちる', () {
    Loan loan(int day) => Loan(
        id: 'l', name: '車', principal: 0, totalCount: 1, startMonth: DateTime(2030, 1), interestRate: 0, payDay: 27,
        method: 'B', downPayment: 50000, downPaymentDate: DateTime(2026, 12, day), downPaymentMethod: 'B');
    expect(_draws(_state()..loans = [loan(16)]), [(DateTime(2027, 2, 10), 50000)]);
    expect(_draws(_state()..loans = [loan(15)]), [(DateTime(2027, 1, 12), 50000)]);
  });

  test('請求の内訳・予想の「うち分割」・確認待ちも同じ月になる', () {
    final s = _state()..installments = [_split(DateTime(2026, 12, 18))];
    final calc = HouseholdCalc(s.view(), _now);
    final jan = DateTime(2027, 1), feb = DateTime(2027, 2);
    expect(calc.bills.ofCard('B', jan), isEmpty);
    final bill = calc.bills.ofCard('B', feb).single;
    expect(bill.amount, 10000);
    final d = calc.bills.detailOf(bill).single;
    expect((d.title, d.subtitle, d.amount), ('分割: カメラ', '分割 1/3回目', 10000));
    expect((CardBills.installmentPartOf(calc.bills.of(jan)), CardBills.installmentPartOf(calc.bills.of(feb))), (0, 10000));
    // 2/11 になったら確認待ちに出る（1/13 には出ない）
    List<(DateTime, int)> pending(DateTime now) =>
        [for (final p in HouseholdCalc(s.view(), now).pending.pendingDraws) (p.date, p.amount)];
    expect(pending(DateTime(2027, 1, 13)), isEmpty);
    expect(pending(DateTime(2027, 2, 11)), [(DateTime(2027, 2, 10), 10000)]);
  });

  test('2 月の請求が銀行で確定したら、分割は足さない（確定額に入っている）', () {
    final s = _state()
      ..installments = [_split(DateTime(2026, 12, 18))]
      ..payments = [
        Payment(id: 'b', cardName: 'B', amount: 12000, paymentDate: DateTime(2027, 2, 10), source: PaymentSource.bank, sourceId: 'b'),
      ];
    expect(_draws(s), [(DateTime(2027, 2, 10), 12000), (DateTime(2027, 3, 10), 10000), (DateTime(2027, 4, 12), 10000)]);
  });
}
