// 💡 入出金の履歴の ViewModel（Phase 5-3b）。口座残高に反映した入金・引き落としと、デビットの利用を新しい順に並べる。
//   ・並べるものは計算の balanceLedger 1 か所（デビットは明細から毎回作る。保存しない）
//   ・取り消し・記録の追加は BalanceRepository の取引（取り消しは元の通知・確認待ちも未処理に戻す）
//   ・合計は絞り込みに関係なく全部の行から出す（以前の画面と同じ）
import 'package:flutter/foundation.dart' show immutable, listEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/providers.dart';
import '../../../../domain/household/household_calc.dart';
import '../../../../domain/models/money.dart' show BalanceEntryKind;
import '../../../../domain/repositories/balance_repository.dart' show UndoOutcome;
import '../../../../domain/rules/value_limits.dart';

enum LedgerFilter { all, deposits, draws }

/// 履歴の 1 行（値だけを写す。モデルは持たない）
@immutable
class LedgerItem {
  const LedgerItem({
    required this.at,
    required this.label,
    required this.amount,
    required this.isDeposit,
    required this.entryId,
    required this.balanceAfter,
    this.recordOnly = false,
  });

  final DateTime at;
  final String label;
  final int amount; // 正の数
  final bool isDeposit;

  /// 保存した履歴の ID（取り消しに使う）。デビットの利用は null（明細が正本なので、ここでは取り消せない）
  final String? entryId;

  /// 反映後の残高。デビットは残高を動かさないので null
  final int? balanceAfter;

  /// 記録だけの行（残高を動かしていない。取り消しても残高は変わらない）
  final bool recordOnly;

  bool get isDebit => entryId == null;

  /// 残高への影響（入金＝＋、引き落とし＝−）
  int get signedAmount => isDeposit ? amount : -amount;

  @override
  bool operator ==(Object other) =>
      other is LedgerItem &&
      other.at == at &&
      other.label == label &&
      other.amount == amount &&
      other.isDeposit == isDeposit &&
      other.entryId == entryId &&
      other.balanceAfter == balanceAfter &&
      other.recordOnly == recordOnly;

  @override
  int get hashCode => Object.hash(at, label, amount, isDeposit, entryId, balanceAfter, recordOnly);
}

@immutable
class BalanceHistoryState {
  const BalanceHistoryState({
    required this.filter,
    required this.rows,
    required this.depositTotal,
    required this.drawTotal,
    required this.currentBalance,
  });

  final LedgerFilter filter;

  /// 絞り込んだ行（新しい順）
  final List<LedgerItem> rows;

  /// 入金の合計・引き落としの合計（絞り込みに関係なく全部の行）
  final int depositTotal;
  final int drawTotal;

  /// 今の口座残高（取り消したあとの残高の案内に使う）
  final int currentBalance;

  @override
  bool operator ==(Object other) =>
      other is BalanceHistoryState &&
      other.filter == filter &&
      listEquals(other.rows, rows) &&
      other.depositTotal == depositTotal &&
      other.drawTotal == drawTotal &&
      other.currentBalance == currentBalance;

  @override
  int get hashCode => Object.hash(filter, Object.hashAll(rows), depositTotal, drawTotal, currentBalance);
}

/// 画面を閉じたら捨てる（絞り込みも一緒に捨てる＝次に開くと「すべて」から）
final balanceHistoryViewModelProvider =
    NotifierProvider.autoDispose<BalanceHistoryViewModel, BalanceHistoryState>(BalanceHistoryViewModel.new);

class BalanceHistoryViewModel extends Notifier<BalanceHistoryState> {
  LedgerFilter _filter = LedgerFilter.all;

  @override
  BalanceHistoryState build() => _stateOf(ref.watch(householdCalcProvider));

  void setFilter(LedgerFilter f) {
    _filter = f;
    state = _stateOf(ref.read(householdCalcProvider));
  }

  /// 記録を追加するときの日付の初期値（今。時計に従う）
  DateTime now() => ref.read(householdCalcProvider).now;

  /// その行を取り消したあとの残高（確認の案内に出す）。記録だけの行は今の残高のまま。
  /// 💡 残高はデビットの利用を引いた額（ホームに出ている額。取り消すときに残高へ畳み込む）
  int balanceAfterUndo(LedgerItem row) => row.recordOnly ? state.currentBalance : state.currentBalance - row.signedAmount;

  /// 過去の入出金を履歴だけに書き足す（残高は変えない）。入力が足りなければ理由を返し、何もしない
  String? addPastEntry({
    required BalanceEntryKind kind,
    required String label,
    required String amountText,
    required DateTime at,
  }) {
    final amount = parseIntInput(amountText) ?? 0;
    final name = label.trim();
    if (amount <= 0 || name.isEmpty) return '内容と金額を入力してください';
    if (yenProblem(amount) case final problem?) return problem;
    ref.read(balanceRepositoryProvider).addPastBalanceEntry(kind: kind, label: name, amount: amount, at: at);
    return null;
  }

  /// 履歴を取り消す（残高を戻し、元の通知・確認待ちを未処理に戻す。記録だけの行は消すだけ）。デビットの行は何もしない。
  /// 戻り値は画面に出す知らせ
  String? undo(LedgerItem row) {
    final id = row.entryId;
    if (id == null) return null;
    return switch (ref.read(balanceRepositoryProvider).undoBalanceEntry(id)) {
      UndoOutcome.done => '取り消しました',
      UndoOutcome.doneSalaryStillMarked =>
        '残高を戻しました。どの月の給料だったか記録が無いので、給料は「受け取り済み」のままです。入れ直すときは「口座に入金」を使ってください',
      UndoOutcome.returnedFirst => '取り消していません。この引き落としで多く引いた分を、残高に戻してあります。先に「多く引いた分」の行を取り消してください',
      UndoOutcome.notFound => 'この記録はもう取り消されています',
    };
  }

  BalanceHistoryState _stateOf(HouseholdCalc calc) {
    final all = [
      for (final e in calc.balanceLedger())
        LedgerItem(
          at: e.at,
          label: e.label,
          amount: e.amount,
          isDeposit: e.isDeposit,
          entryId: e.entry?.id,
          balanceAfter: e.balanceAfter,
          recordOnly: e.entry?.recordOnly ?? false,
        ),
    ];
    var deposits = 0, draws = 0;
    for (final e in all) {
      if (e.isDeposit) {
        deposits += e.amount;
      } else {
        draws += e.amount;
      }
    }
    return BalanceHistoryState(
      filter: _filter,
      rows: switch (_filter) {
        LedgerFilter.all => all,
        LedgerFilter.deposits => [for (final e in all) if (e.isDeposit) e],
        LedgerFilter.draws => [for (final e in all) if (!e.isDeposit) e],
      },
      depositTotal: deposits,
      drawTotal: draws,
      currentBalance: calc.forecast.effectiveBalance,
    );
  }
}
