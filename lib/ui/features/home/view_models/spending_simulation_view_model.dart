// 💡 「買ったらどうなるか」の試算の ViewModel（Phase 7e。設計 §9.5）。
//   入力を読んで、計算（domain の simulateSpending）に渡すだけ。⚠️ Repository を持たない＝どこにも書けない
import 'package:flutter/foundation.dart' show immutable;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/device_settings.dart';
import '../../../../app/providers.dart';
import '../../../../domain/household/household_calc.dart';
import '../../../../domain/rules/billing_rules.dart';
import '../../../../domain/rules/card_type.dart';
import '../../../../domain/rules/installment_rules.dart';
import '../../../../domain/rules/value_limits.dart';
import '../../../../domain/simulation/spending_simulation.dart';
import '../../../../money_format.dart';

export '../../../../domain/simulation/spending_simulation.dart' show PayWay, SpendingImpact;

/// 試した結果をひとことで言うと
enum SpendingVerdict {
  /// 口座の残高が足りなくなる
  shortfall,

  /// 足りるが、確保しておきたい金額を下回る
  belowReserve,

  /// 財布の現金より多い
  overWallet,

  /// 引き落とされる月の請求がもう確定していて、見込みに足せていない（足りるとは言えない）
  notCounted,

  /// 足りる
  enough,
}

@immutable
class SpendingSimulationState {
  const SpendingSimulationState({
    required this.date,
    required this.firstDate,
    required this.lastDate,
    required this.way,
    required this.cards,
    required this.card,
    required this.count,
    required this.interestFree,
    required this.cardIsFree,
    required this.showWallet,
    this.problem,
    this.impact,
    this.verdict,
  });

  /// 使う日と、選べる範囲（今日から、予想の範囲＝翌々月末まで）
  final DateTime date, firstDate, lastDate;
  final PayWay way;

  /// 口座から引き落とされるカード（デビット・ポイント払い・「その他」は除く）
  final List<String> cards;
  final String? card;

  /// 支払い回数（1＝一括）
  final int count;
  final bool interestFree;

  /// カードの規則で、この回数は手数料がかからない（「手数料なし」を選ぶ必要がない）
  final bool cardIsFree;

  /// 財布の現金を使っているか（設定で隠していれば、記録していない額と比べない）
  final bool showWallet;

  /// 試算できない理由（金額が空のうちは null）
  final String? problem;
  final SpendingImpact? impact;
  final SpendingVerdict? verdict;
}

final spendingSimulationProvider =
    NotifierProvider.autoDispose<SpendingSimulationViewModel, SpendingSimulationState>(SpendingSimulationViewModel.new);

/// 画面で入れたもの（null は、まだ選んでいない＝既定のまま）
class _Input {
  const _Input({this.amount = '', this.date, this.way, this.card, this.count = 1, this.interestFree = false});
  final String amount;
  final DateTime? date;
  final PayWay? way;
  final String? card;
  final int count;
  final bool interestFree;

  _Input copyWith({String? amount, DateTime? date, PayWay? way, String? card, int? count, bool? interestFree}) => _Input(
        amount: amount ?? this.amount,
        date: date ?? this.date,
        way: way ?? this.way,
        card: card ?? this.card,
        count: count ?? this.count,
        interestFree: interestFree ?? this.interestFree,
      );
}

class SpendingSimulationViewModel extends Notifier<SpendingSimulationState> {
  /// 選べる支払い回数
  static const counts = [1, 2, 3, 5, 6, 10, 12, 15, 18, 20, 24, 36];

  _Input _input = const _Input();

  // 💡 開いている間に残高・明細・日付が変わったら、新しい中身で計算し直す
  @override
  SpendingSimulationState build() => _simulate(ref.watch(householdCalcProvider), showWallet: ref.watch(_showWallet));

  static final _showWallet = deviceSettingsProvider.select((s) => s.showWalletCash);

  SpendingSimulationState _simulate(HouseholdCalc calc, {required bool showWallet}) {
    final today = DateTime(calc.now.year, calc.now.month, calc.now.day);
    final lastDate = DateTime(today.year, today.month + 3, 0);
    final cards = [
      for (final c in calc.billing.cardChoices)
        if (c != BillingRules.kOtherCard && !calc.billing.excludedFromDraw(c)) c,
    ];
    final i = _input;
    final picked = i.date ?? today;
    final date = picked.isBefore(today) ? today : (picked.isAfter(lastDate) ? lastDate : picked);
    final way = i.way ?? (cards.isEmpty ? PayWay.account : PayWay.card);
    final card = cards.contains(i.card) ? i.card : cards.firstOrNull;
    final cardIsFree = card != null && i.count > 1 && effectiveInstallmentRate(calc.cardInterestRates, card, calc.billing.typeOf(card), i.count) == 0;

    final (amount, problem) = _read(i.amount, way: way, card: card, type: card == null ? null : calc.billing.typeOf(card), count: i.count);
    SpendingImpact? impact;
    if (amount != null) {
      impact = simulateSpending(
        calc,
        SpendingPlan(amount: amount, date: date, way: way, card: card ?? '', count: i.count, interestFree: i.interestFree),
      );
    }
    return SpendingSimulationState(
      date: date,
      firstDate: today,
      lastDate: lastDate,
      way: way,
      cards: cards,
      card: card,
      count: i.count,
      interestFree: i.interestFree,
      cardIsFree: cardIsFree,
      showWallet: showWallet,
      problem: problem,
      impact: impact,
      verdict: impact == null ? null : _verdictOf(impact, showWallet: showWallet),
    );
  }

  /// 試算に使う金額（使えなければ null と、その理由。まだ何も入れていなければ理由も null）
  static (int?, String?) _read(String text, {required PayWay way, required String? card, required CardType? type, required int count}) {
    if (way == PayWay.card && card == null) return (null, '引き落としのカードがありません。設定の「カードの締め日・引き落とし日」で追加すると試せます');
    if (text.trim().isEmpty) return (null, null);
    final r = readYenInput(text, label: '金額');
    final amount = r.value;
    if (amount == null) return (null, r.problem);
    if (amount == 0) return (null, '1円以上の金額を入力してください');
    if (way == PayWay.card && count > 1 && !canInstallment(type!, amount)) {
      return (null, '$cardで分割できるのは ${yen(minInstallmentAmount(type))} からです');
    }
    return (amount, null);
  }

  static SpendingVerdict _verdictOf(SpendingImpact r, {required bool showWallet}) {
    if (r.wallet case final w?) return showWallet && w.after < 0 ? SpendingVerdict.overWallet : SpendingVerdict.enough;
    if (r.shortfall.after != null) return SpendingVerdict.shortfall;
    if (r.free.after.shortage > 0) return SpendingVerdict.belowReserve;
    return r.billConfirmed ? SpendingVerdict.notCounted : SpendingVerdict.enough;
  }

  void setAmount(String text) => _set(_input.copyWith(amount: text));
  void setDate(DateTime date) => _set(_input.copyWith(date: date));
  void setWay(PayWay way) => _set(_input.copyWith(way: way));
  void setCard(String card) => _set(_input.copyWith(card: card));
  void setCount(int count) => _set(_input.copyWith(count: count));
  void setInterestFree(bool free) => _set(_input.copyWith(interestFree: free));

  void _set(_Input input) {
    _input = input;
    state = _simulate(ref.read(householdCalcProvider), showWallet: ref.read(_showWallet));
  }
}
