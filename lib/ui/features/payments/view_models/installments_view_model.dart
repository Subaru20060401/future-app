// 💡 支払い管理の「分割」タブの ViewModel（Phase 5-5b）。
//   ・一覧の残り回数は計算（ExpenseCalc.remainingMonthsOf。経過に応じた残回数）から
//   ・金利と月額の見込みは installment_rules 1 か所（保存＝Repository と同じ規則）
//   ・追加・編集・削除は Repository の取引
// ⚠️ 行はモデル（Installment）を持たず値を写す。画面がモデルを書き換えないように。
import 'package:flutter/foundation.dart' show immutable, listEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/providers.dart';
import '../../../../app/undo.dart';
import '../../../../domain/rules/billing_rules.dart';
import '../../../../domain/rules/installment_rules.dart' as installment_rules;
import '../../../../domain/rules/value_limits.dart';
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
          if (c != BillingRules.kOtherCard && calc.billing.typeOf(c).hasBill) c, // デビット・プリペイドは分割できない
      ],
    );
  }

  /// 編集の最初に選んでおくカード。カードが空・選べないカード（「その他」など）なら null（選び直してもらう）
  String? initialCardOf(InstallmentLine line) => state.cards.contains(line.cardName) ? line.cardName : null;

  /// そのカード・回数で分割したときの見込み（金利・手数料無料か・月額）。保存も同じ規則で計算する。
  /// [interestFree] は「手数料なし（金利 0%）」を選んだとき
  InstallmentPlan planOf(String card, int principal, int count, {bool interestFree = false}) {
    final calc = ref.read(householdCalcProvider);
    return installment_rules.installmentPlanOf(calc.cardInterestRates, card, calc.billing.typeOf(card), principal, count,
        interestFree: interestFree);
  }

  /// 回数の入力に問題があれば理由（分割の規則）
  static String? countProblemOf(int count) => installment_rules.installmentCountProblem(count);

  /// 追加の入力の見込み（総額・回数が読めないうちは null）
  InstallmentPlan? planOfInput(String card, String totalText, String countText, {required bool interestFree}) {
    final total = parseIntInput(totalText) ?? 0, count = parseIntInput(countText) ?? 0;
    return total <= 0 || yenProblem(total) != null || countProblemOf(count) != null ? null : planOf(card, total, count, interestFree: interestFree);
  }

  /// 編集の最初に「手数料なし」を選んでおくか: カードの規則では金利が付くのに 0% で登録してあるもの。
  /// ⚠️ 選んでおかないと、回数を直しただけで、店の無金利の分割にカードの金利が付く。
  ///   以前の版で手入力した分割は、選んでいなくても 0% になっていた（正しい 0% と見分けられないので自動では直さない）。
  ///   直すときは、ここで選択を外して保存する
  bool initialInterestFreeOf(InstallmentLine line) =>
      line.interestRate == 0 && planOf(line.cardName, line.totalAmount, line.count).rate != 0;

  /// 分割払いを足す。入力に問題があれば理由を返す（保存しない）
  /// 💡 以前は総額 0 円・回数 1 回（空欄）のまま保存できた（予想に 0 円の分割が残る）
  String? add(
      {required String name,
      required String totalText,
      required String countText,
      required String? card,
      bool interestFree = false}) {
    final total = parseIntInput(totalText) ?? 0;
    final count = parseIntInput(countText) ?? 0;
    if (name.trim().isEmpty) return '品名を入力してください';
    if (total <= 0) return '総額を入力してください';
    if (yenProblem(total) case final problem?) return problem;
    if (countProblemOf(count) case final problem?) return '回数は$problem';
    if (card == null) return 'カードを選んでください';
    // 💡 金利はカードの設定から（編集・明細からの変換と同じ規則。Amazon の 2・3 回は 0%、設定で 0% にしたカードも 0%）。
    //   ⚠️ 以前は渡していなくて、手で足した分割だけが金利 0% になり、月額が画面の見込みより少なかった
    final added = ref.read(commitmentRepositoryProvider).addInstallment(
          name: name.trim(),
          totalAmount: total,
          count: count,
          cardName: card,
          interestRate: planOf(card, total, count, interestFree: interestFree).rate,
        );
    // ⚠️ 以前は何も言わずに閉じていた（登録できたように見えた）
    return added ? null : '同じカード・総額・回数の分割払いを、今日もう登録しています';
  }

  /// 回数・カードを変える（金利と月額は新しいカードの規則で計算し直す）。入力に問題があれば理由を返す
  String? edit(String id, {required int count, required String? card, bool interestFree = false}) {
    if (countProblemOf(count) case final problem?) return problem;
    if (card == null) return 'カードを選んでください';
    // ⚠️ 開いている間に消えていたら（ほかの端末の同期・取り込みなど）、何も変えずに知らせる
    final inst = ref.read(householdCalcProvider).installments.where((e) => e.id == id).firstOrNull;
    if (inst == null) return 'この分割払いは削除されています';
    _undo.offer(
        '「${inst.name}」を変更しました',
        () => ref
            .read(commitmentRepositoryProvider)
            .editInstallment(id, count: count, cardName: card, interestFree: interestFree));
    return null;
  }

  UndoNotifier get _undo => ref.read(undoProvider.notifier);

  void remove(InstallmentLine line) =>
      _undo.offer('「${line.name}」を削除しました', () => ref.read(commitmentRepositoryProvider).removeInstallment(line.id));
}
