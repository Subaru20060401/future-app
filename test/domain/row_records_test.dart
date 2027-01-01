// 💡 確定 1 通の記録（row_records.dart）: 引いた額と、済んだと確かめた額（SettledAs）の読み書きと、どちらで数えるか
import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/domain/rules/row_records.dart';

void main() {
  const card = 'card:A:2026-12', bank = 'bank:b1', later = 'bank:b1+2';
  // 確定 14,000 の残り 4,000 を、3,000 円と打って引いた
  const SettledAs claim = (amount: 4000, drawn: 3000, rows: {bank: 14000}, until: null);
  String text(RowPayments paid, {int? was, SettledAs c = claim}) => rowPaymentsText(paid, was: was, settled: {bank: c});
  RowPayments amounts(String text, {bool isSame = true}) => settledAmounts(parseRowRecord(text)!, (_) => isSame);

  test('書いて読むと、同じ', () {
    for (final was in [null, 13000]) {
      final r = parseRowRecord(text({card: 10000, bank: 3000}, was: was))!;
      expect(r.paid, {card: 10000, bank: 3000});
      expect(r.was, was);
      expect(r.settled.keys, [bank]);
      final c = r.settled[bank]!;
      expect((c.amount, c.drawn, c.until), (4000, 3000, null));
      expect(c.rows, {bank: 14000});
    }
    // 打った額の無い記録は、前からの形のまま（以前に書いたものと 1 文字も変わらない）
    expect(rowPaymentsText({card: 10000}), '{"$card":10000}');
    expect(rowPaymentsText({card: 10000}, was: 12000), '{"$card":10000,"was":12000}');
  });

  test('確定が同じ間だけ、済んだと確かめた額で数える', () {
    final t = text({card: 10000, bank: 3000});
    expect(amounts(t), {card: 10000, bank: 4000});
    expect(amounts(t, isSame: false), {card: 10000, bank: 3000});
    // 引いた額の一部を残高に戻した
    expect(amounts(text({card: 10000, bank: 2000})), {card: 10000, bank: 2000});
    // 確定が変わったあとで、残りを引いてある。その処理を取り消したら、また確かめた額
    const SettledAs over = (amount: 4000, drawn: 3000, rows: {bank: 14000}, until: later);
    expect(amounts(text({card: 10000, bank: 3000, later: 2500}, c: over)), {card: 10000, bank: 3000, later: 2500});
    expect(amounts(text({card: 10000, bank: 3000}, c: over)), {card: 10000, bank: 4000});
  });

  test('処理がなくなったら、確かめた額も残さない', () {
    expect(text({card: 10000}), '{"$card":10000}');
  });

  test('ありえない記録は断る', () {
    expect(isRowRecord(text({card: 10000, bank: 3000})), isTrue);
    for (final bad in <SettledAs>[
      (amount: 0, drawn: 3000, rows: {bank: 14000}, until: null),
      (amount: 4000, drawn: -1, rows: {bank: 14000}, until: null),
      (amount: 4000, drawn: 3000, rows: {}, until: null),
    ]) {
      expect(isRowRecord(text({card: 10000, bank: 3000}, c: bad)), isFalse, reason: '$bad');
    }
    for (final bad in ['{"$bank":3000,"settled":1}', '{"$bank":3000,"settled":{"$bank":{"amount":"4000","drawn":3000,"rows":{"$bank":14000}}}}', '{"settled":{}}', '{}', 'x']) {
      expect(isRowRecord(bad), isFalse, reason: bad);
    }
  });
}
