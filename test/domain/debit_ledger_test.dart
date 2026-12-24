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

  test('台帳の額は、番号があっても読める。メールのなくなった行は数えない', () {
    const at = '2026-12-10T12:00:00.000|usage';
    expect(debitLedgerEntryOf('A|500|$at#2'), (date: DateTime(2026, 12, 10, 12), amount: 500));
    expect(debitLedgerEntryOf('A|500|$at~'), isNull);
    expect(debitLedgerEntryOf('A|500'), isNull);
  });
}
