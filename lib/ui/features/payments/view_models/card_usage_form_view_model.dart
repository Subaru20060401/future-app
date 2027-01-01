// 💡 「カードの利用を追加」の ViewModel（Phase 5-5a）。入力は画面が持ち、ここは初期値・案内・検証・保存だけ。
// ⚠️ 入れてもらう日付は「利用日」（カードを使った日）。計算は締め日でどの月の引き落としに入るかを決めるので、
//   引き落とし日を入れると翌月にずれる。どの引き落としに入るかをその場で見せる（drawOf）。
import 'package:flutter/foundation.dart' show immutable, listEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/providers.dart';
import '../../../../domain/rules/card_type.dart';
import '../../../../domain/rules/value_limits.dart';

@immutable
class CardUsageFormState {
  const CardUsageFormState({required this.cards, required this.initialDate});

  /// 選べるカード（設定で足したカードも。「その他」は最後）
  final List<String> cards;

  /// 利用日の初期値（今日。時計に従う）
  final DateTime initialDate;

  @override
  bool operator ==(Object other) =>
      other is CardUsageFormState && listEquals(other.cards, cards) && other.initialDate == initialDate;

  @override
  int get hashCode => Object.hash(Object.hashAll(cards), initialDate);
}

final cardUsageFormViewModelProvider =
    NotifierProvider.autoDispose<CardUsageFormViewModel, CardUsageFormState>(CardUsageFormViewModel.new);

class CardUsageFormViewModel extends Notifier<CardUsageFormState> {
  @override
  CardUsageFormState build() {
    final calc = ref.watch(householdCalcProvider);
    return CardUsageFormState(cards: calc.billing.cardChoices, initialDate: calc.now);
  }

  /// その日の利用がどの引き落としに入るか（締め日・引落日が未登録のカードは drawDate が null）。
  /// 請求の無いカード（デビット・プリペイド）は null
  ({DateTime? drawDate, String closingLabel})? drawOf(String card, DateTime usageDate) {
    final billing = ref.read(householdCalcProvider).billing;
    if (!billing.typeOf(card).hasBill) return null;
    return (drawDate: billing.drawDateForUsage(card, usageDate), closingLabel: billing.closingLabelOf(card));
  }

  /// カードの支払い方
  CardType typeOf(String card) => ref.read(householdCalcProvider).billing.typeOf(card);

  /// 保存する。金額が読めない・0 円なら理由を返して何もしない（以前は 0 円の明細ができていた）
  String? add({required String card, required String amountText, required DateTime date, required String note}) {
    final amount = parseIntInput(amountText) ?? 0;
    if (amount == 0) return '利用額を入力してください';
    if (yenProblem(amount) case final problem?) return problem;
    ref.read(cardRepositoryProvider).addPayment(cardName: card, amount: amount, date: date, note: note);
    return null;
  }
}
