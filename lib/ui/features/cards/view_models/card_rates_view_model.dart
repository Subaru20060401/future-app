// 💡 カードの分割金利の設定の ViewModel（Phase 5-2）。分割に変えるときの手数料の計算に使う年率。
//   カードの並びは支払い管理と同じ（設定のカード＋明細に出てくるカード。「その他」は除く）。
//   分割の規則（最低金額・手数料無料）は lib/domain/rules/installment_rules.dart（画面と保存が同じ規則を使う）
import 'package:flutter/foundation.dart' show immutable, listEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/providers.dart';
import '../../../../domain/rules/billing_rules.dart';
import '../../../../domain/rules/installment_rules.dart';
import '../../../../domain/rules/value_limits.dart';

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
        if (c != BillingRules.kOtherCard && calc.billing.typeOf(c).hasBill)
          CardRateRow(
            card: c,
            rate: cardInterestRateOf(calc.cardInterestRates, c),
            minInstallment: minInstallmentAmount(calc.billing.typeOf(c)),
            twoThreeFree: [2, 3].every((n) => isInstallmentInterestFree(calc.billing.typeOf(c), n)),
          ),
    ]);
  }

  /// 入力した年率を保存する（空欄は既定の 15.0%）。読めない・0〜100 でなければ理由を返す（保存しない）
  /// ⚠️ 以前は「12%」のように読めない入力を、黙って 15.0% で保存していた。範囲も無く、「NaN」は保存の途中で例外になった
  String? setRate(String card, String input) {
    final rate = readRateInput(input, label: '年率', empty: kDefaultInstallmentRate);
    if (rate.value case final v?) ref.read(cardRepositoryProvider).setInterestRate(card, v);
    return rate.problem;
  }
}
