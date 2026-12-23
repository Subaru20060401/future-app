// 💡 支払い管理の「ATM」タブの ViewModel（Phase 5-5b）。
//   引き出し＝口座のお金が財布へ移る（BalanceRepository.addWithdrawal。口座から引いて財布に足し、入出金の履歴に残す）。
//   消すと動かした分だけ口座と財布を戻す。
// ⚠️ 行はモデル（Withdrawal）を持たず値を写す。
import 'package:flutter/foundation.dart' show immutable, listEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/providers.dart';
import '../../../../app/undo.dart';
import '../../../../domain/rules/value_limits.dart';
import '../../../../money_format.dart';

@immutable
class WithdrawalLine {
  const WithdrawalLine({required this.id, required this.date, required this.amount, required this.memo});

  final String id;
  final DateTime date;
  final int amount;
  final String memo;

  @override
  bool operator ==(Object other) =>
      other is WithdrawalLine && other.id == id && other.date == date && other.amount == amount && other.memo == memo;

  @override
  int get hashCode => Object.hash(id, date, amount, memo);
}

@immutable
class WithdrawalsState {
  const WithdrawalsState({required this.lines, required this.today});

  /// 新しい順
  final List<WithdrawalLine> lines;

  /// 追加の日付の初期値
  final DateTime today;

  @override
  bool operator ==(Object other) => other is WithdrawalsState && listEquals(other.lines, lines) && other.today == today;

  @override
  int get hashCode => Object.hash(Object.hashAll(lines), today);
}

final withdrawalsViewModelProvider =
    NotifierProvider.autoDispose<WithdrawalsViewModel, WithdrawalsState>(WithdrawalsViewModel.new);

class WithdrawalsViewModel extends Notifier<WithdrawalsState> {
  @override
  WithdrawalsState build() {
    final calc = ref.watch(householdCalcProvider);
    final lines = [
      for (final w in calc.withdrawals) WithdrawalLine(id: w.id, date: w.date, amount: w.amount, memo: w.memo),
    ]..sort((a, b) => b.date.compareTo(a.date));
    return WithdrawalsState(lines: lines, today: calc.now);
  }

  /// 引き出しを足す（口座から引いて財布に足す）。入力に問題があれば理由を返す（保存しない）
  /// 💡 以前は金額が空のまま保存でき、口座も財布も動かない 0 円の記録が残った
  String? add({required DateTime date, required String amountText, required String memo}) {
    final amount = parseIntInput(amountText) ?? 0;
    if (amount <= 0) return '金額を入力してください';
    if (yenProblem(amount) case final problem?) return problem;
    ref.read(balanceRepositoryProvider).addWithdrawal(date: date, amount: amount, memo: memo.trim());
    return null;
  }

  /// 消す（登録したときに動かした分だけ口座と財布を戻す）
  void remove(WithdrawalLine line) => ref.read(undoProvider.notifier).offer('${yen(line.amount)} の引き出しを削除しました',
      () => ref.read(balanceRepositoryProvider).removeWithdrawal(line.id));
}
