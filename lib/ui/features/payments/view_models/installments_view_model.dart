// 💡 支払い管理の「分割」タブの ViewModel（Phase 5-5b）。
//   ・一覧の残り回数は計算（ExpenseCalc.remainingMonthsOf。経過に応じた残回数）から
//   ・金利と月額の見込みは installment_rules 1 か所（保存＝Repository と同じ規則）
//   ・追加・編集・削除は Repository の取引
// ⚠️ 行はモデル（Installment）を持たず値を写す。画面がモデルを書き換えないように。
import 'package:flutter/foundation.dart' show immutable, listEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/providers.dart';
import '../../../../domain/rules/billing_rules.dart';
import '../../../../domain/rules/installment_rules.dart' as installment_rules;
import 'card_payments_view_model.dart' show InstallmentPlan;

/// 分割払い 1 件（値だけを写す）
@immutable
class InstallmentLine {
  const InstallmentLine({
    required this.id,
    required this.name,
    required this.cardName,
    required this.totalAmount,
    required this.count,
    required this.interestRate,
    required this.fee,
    required this.remaining,
    required this.monthly,
  });

  final String id;
  final String name;
  final String cardName;

  /// 元金
  final int totalAmount;

  /// 分割回数
  final int count;
  final double interestRate;

  /// 手数料（金利込みの総額 − 元金）
  final int fee;

  /// 残り回数（経過に応じて減る。0 以下＝完済）
  final int remaining;
  final int monthly;

  bool get done => remaining <= 0;

  @override
  bool operator ==(Object other) =>
      other is InstallmentLine &&
      other.id == id &&
      other.name == name &&
      other.cardName == cardName &&
      other.totalAmount == totalAmount &&
      other.count == count &&
      other.interestRate == interestRate &&
      other.fee == fee &&
      other.remaining == remaining &&
      other.monthly == monthly;

  @override
  int get hashCode => Object.hash(id, name, cardName, totalAmount, count, interestRate, fee, remaining, monthly);
}

@immutable
class InstallmentsState {
  const InstallmentsState({required this.lines, required this.cards});

  final List<InstallmentLine> lines;

  /// 分割を組めるカード（「その他」は除く。分割はカードの請求に入るので、カードが決まらないと日付も額も決まらない）
  final List<String> cards;

  @override
  bool operator ==(Object other) =>
      other is InstallmentsState && listEquals(other.lines, lines) && listEquals(other.cards, cards);

  @override
  int get hashCode => Object.hash(Object.hashAll(lines), Object.hashAll(cards));
}

final installmentsViewModelProvider =
    NotifierProvider.autoDispose<InstallmentsViewModel, InstallmentsState>(InstallmentsViewModel.new);

class InstallmentsViewModel extends Notifier<InstallmentsState> {
  @override
  InstallmentsState build() {
    final calc = ref.watch(householdCalcProvider);
    return InstallmentsState(
      lines: [
        for (final i in calc.installments)
          InstallmentLine(
            id: i.id,
            name: i.name,
            cardName: i.cardName,
            totalAmount: i.totalAmount,
            count: i.installmentCount,
            interestRate: i.interestRate,
            fee: i.totalWithInterest - i.totalAmount,
            remaining: calc.expense.remainingMonthsOf(i),
            monthly: i.monthlyAmount,
          ),
      ],
      cards: [
        for (final c in calc.billing.cardChoices)
          if (c != BillingRules.kOtherCard) c,
      ],
    );
  }

  /// 編集の最初に選んでおくカード。カードが空・選べないカード（「その他」など）なら null（選び直してもらう）
  String? initialCardOf(InstallmentLine line) => state.cards.contains(line.cardName) ? line.cardName : null;

  /// そのカード・回数で分割したときの見込み（金利・手数料無料か・月額）。保存も同じ規則で計算する
  InstallmentPlan planOf(String card, int principal, int count) =>
      installment_rules.installmentPlanOf(ref.read(householdCalcProvider).cardInterestRates, card, principal, count);

  /// 分割払いを足す。入力に問題があれば理由を返す（保存しない）
  /// 💡 以前は総額 0 円・回数 1 回（空欄）のまま保存できた（予想に 0 円の分割が残る）
  String? add({required String name, required String totalText, required String countText, required String? card}) {
    final total = _parseYen(totalText);
    final count = int.tryParse(countText.trim()) ?? 0;
    if (name.trim().isEmpty) return '品名を入力してください';
    if (total <= 0) return '総額を入力してください';
    if (count < 2) return '回数は2回以上を入力してください';
    if (card == null) return 'カードを選んでください';
    ref.read(commitmentRepositoryProvider).addInstallment(
          name: name.trim(),
          totalAmount: total,
          count: count,
          cardName: card,
        );
    return null;
  }

  /// 回数・カードを変える（金利と月額は新しいカードの規則で計算し直す）。入力に問題があれば理由を返す
  String? edit(String id, {required int count, required String? card}) {
    if (count < 2) return '2回以上を入力してください';
    if (card == null) return 'カードを選んでください';
    // ⚠️ 開いている間に消えていたら（ほかの端末の同期・取り込みなど）、何も変えずに知らせる
    if (!ref.read(householdCalcProvider).installments.any((e) => e.id == id)) {
      return 'この分割払いは削除されています';
    }
    ref.read(commitmentRepositoryProvider).editInstallment(id, count: count, cardName: card);
    return null;
  }

  void remove(String id) => ref.read(commitmentRepositoryProvider).removeInstallment(id);
}

// 「12,000」のようにカンマを含んでもよい。読めなければ 0
int _parseYen(String text) => int.tryParse(text.replaceAll(',', '').trim()) ?? 0;
