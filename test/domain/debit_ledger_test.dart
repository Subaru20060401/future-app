// 💡 デビットの台帳（残高から引いた額の記録）の行の付け替え。残高そのものは debit_ledger_invariant_test・settled_payments_test
import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/domain/household/debit_ledger.dart';

void main() {
  test('カードをまとめると、同じ内容の行は番号を続ける。メールのなくなった行の印（~）も残る', () {
    const at = '2026-12-10T12:00:00.000|usage';
    final ledger = {'A|500|$at', 'A|500|$at#2', 'A|700|$at~', 'B|500|$at', 'C|500|$at'};
    renameInDebitLedger(ledger, 'A', 'B');
    expect(ledger, {'B|500|$at', 'B|500|$at#2', 'B|500|$at#3', 'B|700|$at~', 'C|500|$at'});
  });

  // 数えるのは 12/2 からの A の 500 と 700。ほかのカード・12/1 まで・メールのなくなった行は残す
  test('デビットでなくなったカードの、数えている行だけを消して、額の合計を返す', () {
    String row(String card, int amount, int day) => '$card|$amount|${DateTime(2026, 12, day).toIso8601String()}|0';
    final keep = {row('B', 900, 10), row('A', 300, 1), '${row('A', 200, 10)}~'};
    final ledger = {...keep, row('A', 500, 10), '${row('A', 500, 10)}#2', row('A', 700, 2)};
    expect(clearCardInDebitLedger(ledger, 'A', (d) => d.isAfter(DateTime(2026, 12))), 1700);
    expect(ledger, keep);
  });

  test('台帳の行のカード・日時・額は、番号があっても読める。メールのなくなった行は数えない', () {
    const at = '2026-12-10T12:00:00.000|usage';
    expect(debitLedgerEntryOf('A|500|$at#2'), (card: 'A', date: DateTime(2026, 12, 10, 12), amount: 500));
    expect(debitLedgerEntryOf('A|B|500|$at')?.card, 'A|B'); // 名前に | が入っていても
    expect(debitLedgerEntryOf('A|500|$at~'), isNull);
    expect(debitLedgerEntryOf('A|500'), isNull);
  });
}
