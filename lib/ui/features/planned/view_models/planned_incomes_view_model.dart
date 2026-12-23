// 💡 予定入金（仕送り・返金・臨時収入など）のシートの ViewModel（Phase 5-5c）。
//   給料はシフトから自動計算するので、それ以外の入ってくるお金をここに登録する。
//   予定日が過ぎて受け取っていないものは「受け取り待ち」（確認待ちと同じ duePlannedIncomes）。
// ⚠️ 行はモデル（PlannedIncome）を持たず値を写す。
// ⚠️ 受け取りは残高の基準日を進める。未処理の引き落としの先確認は View（confirmDrawsBeforeDeposit）。
import 'package:flutter/foundation.dart' show immutable, listEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/providers.dart';
import '../../../../app/undo.dart';
import '../../../../domain/models/money.dart' show PlannedIncome;
import '../../../../domain/rules/value_limits.dart';
import '../../../../money_format.dart';

@immutable
class PlannedIncomeLine {
  const PlannedIncomeLine({
    required this.id,
    required this.title,
    required this.amount,
    required this.date,
    required this.monthly,
  });

  final String id;
  final String title;
  final int amount;

  /// 入金予定日（受け取り待ちの行では、その回の日付）
  final DateTime date;
  final bool monthly;

  @override
  bool operator ==(Object other) =>
      other is PlannedIncomeLine &&
      other.id == id &&
      other.title == title &&
      other.amount == amount &&
      other.date == date &&
      other.monthly == monthly;

  @override
  int get hashCode => Object.hash(id, title, amount, date, monthly);
}

@immutable
class PlannedIncomesState {
  const PlannedIncomesState({required this.due, required this.lines, required this.today});

  /// 予定日が過ぎて、まだ受け取っていない回（古い順）
  final List<PlannedIncomeLine> due;

  /// 登録した予定入金（予定日の順）
  final List<PlannedIncomeLine> lines;

  /// 追加の日付の初期値
  final DateTime today;

  @override
  bool operator ==(Object other) =>
      other is PlannedIncomesState && listEquals(other.due, due) && listEquals(other.lines, lines) && other.today == today;

  @override
  int get hashCode => Object.hash(Object.hashAll(due), Object.hashAll(lines), today);
}

final plannedIncomesViewModelProvider =
    NotifierProvider.autoDispose<PlannedIncomesViewModel, PlannedIncomesState>(PlannedIncomesViewModel.new);

class PlannedIncomesViewModel extends Notifier<PlannedIncomesState> {
  @override
  PlannedIncomesState build() {
    final calc = ref.watch(householdCalcProvider);
    PlannedIncomeLine lineOf(PlannedIncome p, DateTime date) =>
        PlannedIncomeLine(id: p.id, title: p.title, amount: p.amount, date: date, monthly: p.monthly);
    final lines = [for (final p in calc.plannedIncomes) lineOf(p, p.date)]
      // 💡 同じ日は ID の順（List.sort は安定ではない）
      ..sort((a, b) {
        final c = a.date.compareTo(b.date);
        return c != 0 ? c : a.id.compareTo(b.id);
      });
    return PlannedIncomesState(
      due: [for (final e in calc.pending.duePlannedIncomes) lineOf(e.income, e.date)],
      lines: lines,
      today: DateTime(calc.now.year, calc.now.month, calc.now.day),
    );
  }

  /// 追加（[id] が null）・変更。入力に問題があれば理由を返す（保存しない）
  String? save(String? id,
      {required String title, required String amountText, required DateTime date, required bool monthly}) {
    final amount = parseIntInput(amountText) ?? 0;
    if (amount <= 0 || title.trim().isEmpty) return '内容と金額を入力してください';
    if (yenProblem(amount) case final problem?) return problem;
    final repo = ref.read(balanceRepositoryProvider);
    if (id == null) {
      repo.addPlannedIncome(title: title.trim(), amount: amount, date: date, monthly: monthly);
      return null;
    }
    // ⚠️ 編集中に消されていたら、保存しない（以前は何も起きずに閉じた）
    if (!ref.read(householdCalcProvider).plannedIncomes.any((e) => e.id == id)) return 'この予定入金は削除されています';
    _undo.offer('「${title.trim()}」を変更しました',
        () => repo.updatePlannedIncome(id, title: title.trim(), amount: amount, date: date, monthly: monthly));
    return null;
  }

  UndoNotifier get _undo => ref.read(undoProvider.notifier);

  void remove(PlannedIncomeLine line) => _undo.offer(
      '「${line.title}」を削除しました', () => ref.read(balanceRepositoryProvider).removePlannedIncome(line.id));

  /// 残高を動かさなかったときの知らせ
  static const String changed = '残高には足していません。受け取り済みか、予定の内容が変わりました。もう一度確認してください';

  /// 受け取った（その回の金額を残高に足し、受け取り済みにする）。もう処理済み・消した・額か日付が変わったなら何もせず false
  bool receive(PlannedIncomeLine due) => _undo.offer('「${due.title}」${yen(due.amount)} を残高に足しました',
      () => ref.read(balanceRepositoryProvider).receivePlannedIncome(due.id, due.amount, due.date));

  /// 今回は無し（残高は変えず、その回を受け取り済みにする）。receive と同じ条件で false
  bool skip(PlannedIncomeLine due) => _undo.offer('「${due.title}」を今回は無しにしました',
      () => ref.read(balanceRepositoryProvider).skipPlannedIncome(due.id, due.amount, due.date));
}
