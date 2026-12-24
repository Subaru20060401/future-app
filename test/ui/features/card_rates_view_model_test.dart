// 💡 カードの分割金利の設定の ViewModel（Phase 5-2）。
//   ⚠️ 2・3 回の手数料無料の表示は分割の規則（isInstallmentInterestFree）と同じ判定にした
//     （以前の画面は名前に 'Amazon' を含むかだけを見ていて、「アマゾン」のカードに出なかった）
import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/ui/features/cards/view_models/card_rates_view_model.dart';

import '../../support/test_app.dart';

void main() {
  test('支払い管理と同じカードの並び（「その他」は出さない）と、金利・分割の条件', () async {
    final app = await fixedApp(kTestNow);
    app.cardPaymentDays.addAll({'三井OLIVE': 26, 'アマゾンカード': 27});
    app.payments.add(usage('楽天', 1000, DateTime(2026, 12, 3, 12))); // 明細にだけ出てくるカード
    app.payments.add(usage('その他', 1000, DateTime(2026, 12, 3, 12)));
    app.cardInterestRates['楽天'] = 12.25;
    final c = containerFor(app);
    addTearDown(c.dispose);
    final rows = c.read(cardRatesViewModelProvider).rows;
    expect([for (final r in rows) r.card], ['三井OLIVE', 'アマゾンカード', '楽天']);
    expect([for (final r in rows) r.rate], [15.0, 15.0, 12.25]); // 未設定は 15%
    expect([for (final r in rows) r.minInstallment], [1000, 1000, 3000]);
    expect([for (final r in rows) r.twoThreeFree], [false, true, false]);
  });

  // ⚠️ 2026-12-23 に期待値を変えた: 以前は読めない入力（abc・12%）を黙って 15% で保存していた。いまは理由を返して変えない
  //   （GPT 再々レビュー R5。範囲の境目は test/input_round_trip_test.dart）
  test('入力した年率を保存する。読めなければ理由を返して変えない。空欄は既定の 15%', () async {
    final app = await fixedApp(kTestNow);
    app.cardPaymentDays['A'] = 26;
    final c = containerFor(app);
    addTearDown(c.dispose);
    final vm = c.read(cardRatesViewModelProvider.notifier);
    vm.setRate('A', '9.5');
    expect(c.read(cardRatesViewModelProvider).rows.single.rate, 9.5);
    expect(app.cardInterestRates['A'], 9.5);
    expect(vm.setRate('A', 'abc'), isNotNull);
    expect(app.cardInterestRates['A'], 9.5);
    expect(vm.setRate('A', ''), isNull);
    expect(c.read(cardRatesViewModelProvider).rows.single.rate, 15.0);
    await settle();
  });
}
