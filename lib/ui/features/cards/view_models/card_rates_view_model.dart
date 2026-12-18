// 💡 カードの分割金利の設定の ViewModel（Phase 5-2）。分割に変えるときの手数料の計算に使う年率。
//   カードの並びは支払い管理と同じ（設定のカード＋明細に出てくるカード。「その他」は除く）。
//   分割の規則（最低金額・手数料無料）は lib/domain/rules/installment_rules.dart（画面と保存が同じ規則を使う）
import 'package:flutter/foundation.dart' show immutable, listEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/providers.dart';
import '../../../../domain/rules/billing_rules.dart';
import '../../../../domain/rules/installment_rules.dart';

@immutable
class CardRateRow {
  const CardRateRow({
    required this.card,
    required this.rate,
    required this.minInstallment,
    required this.twoThreeFree,
  });

  final String card;
  final double rate; // 年率%（未設定は既定の 15.0）
  final int minInstallment; // 分割にできる最低金額
  final bool twoThreeFree; // 2・3 回払いは手数料無料

  @override
  bool operator ==(Object other) =>
      other is CardRateRow &&
      other.card == card &&
      other.rate == rate &&
      other.minInstallment == minInstallment &&
      other.twoThreeFree == twoThreeFree;

  @override
  int get hashCode => Object.hash(card, rate, minInstallment, twoThreeFree);
}

@immutable
class CardRatesViewState {
  const CardRatesViewState(this.rows);

  final List<CardRateRow> rows;

  @override
  bool operator ==(Object other) => other is CardRatesViewState && listEquals(other.rows, rows);

  @override
  int get hashCode => Object.hashAll(rows);
}

final cardRatesViewModelProvider =
    NotifierProvider<CardRatesViewModel, CardRatesViewState>(CardRatesViewModel.new);

class CardRatesViewModel extends Notifier<CardRatesViewState> {
  @override
  CardRatesViewState build() {
    final calc = ref.watch(householdCalcProvider);
    return CardRatesViewState([
      for (final c in calc.billing.cardChoices)
        if (c != BillingRules.kOtherCard)
          CardRateRow(
            card: c,
            rate: cardInterestRateOf(calc.cardInterestRates, c),
            minInstallment: minInstallmentAmount(c),
            twoThreeFree: isInstallmentInterestFree(c, 2) && isInstallmentInterestFree(c, 3),
          ),
    ]);
  }

  /// 入力した年率を保存する。数字として読めなければ既定の年率（15.0%）にする（以前の画面と同じ）
  void setRate(String card, String input) =>
      ref.read(cardRepositoryProvider).setInterestRate(card, double.tryParse(input) ?? kDefaultInstallmentRate);
}
