// 💡 予定支出（車検・旅行・家電の買い替えなど、決まった日に一度だけ出ていくお金）のシートの ViewModel（Phase 5-5c）。
//   毎月の固定費は「定期支払い」、カードの請求は「支払い」で扱う。
//   払い済みにすると予想から外す（残高から引くか、もう残高に入っているかを選ぶ。BalanceRepository.payPlannedExpense）。
// ⚠️ 行はモデル（PlannedExpense）を持たず値を写す。
import 'package:flutter/foundation.dart' show immutable, listEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/providers.dart';
import '../../../../app/undo.dart';
import '../../../../domain/rules/value_limits.dart';
import '../../../../money_format.dart';

@immutable
class PlannedExpenseLine {
  const PlannedExpenseLine({
    required this.id,
    required this.title,
    required this.amount,
    required this.date,
    required this.monthly,
    required this.next,
    required this.paidOnce,
  });

  final String id;
  final String title;
  final int amount;

  /// 支払予定日（毎月なら最初の回。日にちが毎月の支払日）
  final DateTime date;
  final bool monthly;

  /// 次に来る、まだ払っていない回（今日以降・1 年先まで）。一度きりで払い済み・過ぎたものは null
  final DateTime? next;

  /// 一度きりの予定支出を払い済みにした（予想から外している）
  final bool paidOnce;

  @override
  bool operator ==(Object other) =>
      other is PlannedExpenseLine &&
      other.id == id &&
      other.title == title &&
      other.amount == amount &&
      other.date == date &&
      other.monthly == monthly &&
      other.next == next &&
      other.paidOnce == paidOnce;

  @override
  int get hashCode => Object.hash(id, title, amount, date, monthly, next, paidOnce);
}

@immutable
class PlannedExpensesState {
  const PlannedExpensesState({required this.lines, required this.today});

  /// 予定日の順
  final List<PlannedExpenseLine> lines;

  /// 追加の日付の初期値
  final DateTime today;

  @override
  bool operator ==(Object other) =>
      other is PlannedExpensesState && listEquals(other.lines, lines) && other.today == today;

  @override
  int get hashCode => Object.hash(Object.hashAll(lines), today);
}

final plannedExpensesViewModelProvider =
    NotifierProvider.autoDispose<PlannedExpensesViewModel, PlannedExpensesState>(PlannedExpensesViewModel.new);

class PlannedExpensesViewModel extends Notifier<PlannedExpensesState> {
  @override
  PlannedExpensesState build() {
    final calc = ref.watch(householdCalcProvider);
    final lines = [
      for (final e in calc.plannedExpenses)
        PlannedExpenseLine(
          id: e.id,
          title: e.title,
          amount: e.amount,
          date: e.date,
          monthly: e.monthly,
          next: calc.expense.nextUnpaidPlannedExpenseDate(e),
          paidOnce: !e.monthly && calc.expense.isPlannedExpensePaid(e.id, e.date),
        ),
    ];
    // 💡 同じ日は ID の順（List.sort は安定ではないので、並びが描くたびに変わらないようにする）
    lines.sort((a, b) {
      final c = a.date.compareTo(b.date);
      return c != 0 ? c : a.id.compareTo(b.id);
    });
    return PlannedExpensesState(lines: lines, today: DateTime(calc.now.year, calc.now.month, calc.now.day));
  }

  /// 追加（[id] が null）・変更。入力に問題があれば理由を返す（保存しない）
  /// 💡 以前は内容・金額が空だと「保存」を押しても何も起きず、理由が出なかった
  String? save(String? id,
      {required String title, required String amountText, required DateTime date, required bool monthly}) {
    if (title.trim().isEmpty) return '内容を入力してください';
    final amount = parseIntInput(amountText) ?? 0;
    if (amount <= 0) return '金額を入力してください';
    if (yenProblem(amount) case final problem?) return problem;
    final repo = ref.read(commitmentRepositoryProvider);
    if (id == null) {
      repo.addPlannedExpense(title: title.trim(), amount: amount, date: date, monthly: monthly);
      return null;
    }
    // ⚠️ 編集中に別の画面・端末から消されていたら、保存しない（以前は例外で止まった）
    if (!ref.read(householdCalcProvider).plannedExpenses.any((e) => e.id == id)) return 'この予定支出は削除されています';
    _undo.offer('「${title.trim()}」を変更しました',
        () => repo.updatePlannedExpense(id, title: title.trim(), amount: amount, date: date, monthly: monthly));
    return null;
  }

  UndoNotifier get _undo => ref.read(undoProvider.notifier);

  void remove(PlannedExpenseLine line) => _undo.offer(
      '「${line.title}」を削除しました', () => ref.read(commitmentRepositoryProvider).removePlannedExpense(line.id));

  /// 残高を動かさなかったときの知らせ
  static const String changed = '払い済みにしていません。処理済みか、予定の内容が変わりました。もう一度確認してください';

  /// [line] の [date] の回を払い済みにする。[subtract] が true なら残高から引く（false＝もう残高に入っている）。どちらも予想からは外れる。
  /// もう処理済み・消した・確認の画面で見せた額や日付から変わったなら何もせず false
  bool pay(PlannedExpenseLine line, DateTime date, {required bool subtract}) => _undo.offer(
      subtract ? '「${line.title}」${yen(line.amount)} を残高から引きました' : '「${line.title}」を払い済みにしました',
      () => ref.read(balanceRepositoryProvider).payPlannedExpense(line.id, line.amount, date, subtract: subtract));

  /// 払い済みを取り消す
  void unmarkPaid(PlannedExpenseLine line) => _undo.offer('「${line.title}」の払い済みを取り消しました',
      () => ref.read(balanceRepositoryProvider).unmarkPlannedExpensePaid(line.id, line.date));
}
