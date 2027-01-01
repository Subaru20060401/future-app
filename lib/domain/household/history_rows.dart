// 💡 入出金の履歴（balanceHistory）を、どこまで残すか。
//   ふだんは新しい方から 300 件まで。ただし、済んだ支払いで「実際にいくら引いたか」と、多く引いた分を「いくら残高に戻したか」は、履歴の行が正本
//   なので、古くても消さない（ほかに写しは持たない。写しを作ると、どちらが正しいか分からなくなる）。
//   ⚠️ 前は 300 件を超えると、どの行も消していた。見込みで 10,000 円を引いたあとで履歴が増えると、確定を取り直したときに、いくら引いたか
//     分からなくなって、もう引いた 4,000 円をもう一度聞いた（2027-01-01。GPT 第 7 回レビュー G1）
//   ⚠️ 公開中の版（形式 1）は、残高を動かすたびに 300 件より古い行を全部消す。消された行は、控え（kept_records.dart）から戻す
import '../models/models.dart';
import '../rules/difference_records.dart';
import 'household_data.dart';
import 'household_state.dart';
import 'kept_records.dart';

/// 理由が無くても残す、新しい方からの件数
const int kRecentHistoryRows = 300;

/// 履歴の行 [e] は、済んだ支払いで残高から引いた額の記録か
bool isDrawnAmount(HouseholdData s, BalanceEntry e) =>
    e.kind == BalanceEntryKind.draw && !e.recordOnly && e.sourceKey != null && s.handledDrawIds.contains(e.sourceKey);

/// 確定より多く引いた分を残高に戻した、履歴の行の ID
Set<String> returnedEntryIds(HouseholdData s) => {for (final text in s.billDifferences.values) ...?parseDifferenceNote(text)?.returned.keys};

/// 履歴を、残す行だけにする
void trimHistory(HouseholdState s) {
  if (s.balanceHistory.length <= kRecentHistoryRows) return;
  final data = s.view(), returned = returnedEntryIds(data);
  s.balanceHistory = [
    for (final (n, e) in s.balanceHistory.indexed)
      if (n < kRecentHistoryRows || isDrawnAmount(data, e) || returned.contains(e.id)) e,
  ];
}

/// 控えにあって、いまの履歴 [left]（行の ID。新しい順）に無い行のうち、以前の版が、いっぱい（300 件）になって消した行。
/// [entries]: 控えた行（新しい順）、[recent]: 控えたときの新しい行、[size]: 控えたときの履歴の件数
/// ⚠️ 残りは、本人が以前の版で取り消した行。見分け方: 以前の版は、並びの最後から消す。もっと古い行が残っていれば、取り消したもの。
///   控えたときの件数と、そのあとで増えた件数を足しても 300 件に届かなければ、まだ 1 件も消していない
///   ⚠️ いまの件数・残っている行の日付では見ない。消したあとで 1 件取り消すと 299 件になり、古い日付の行（記録を追加）は、あとから足せる。
///     どちらも、消された行を「取り消した」とみなして、もう引いた額をもう一度聞いた（2027-01-01。独立レビュー）
Set<String> trimmedRows(List<String> left, {required List<String> entries, required Iterable<String> recent, required int size}) {
  final ours = {...entries, ...recent}, added = left.indexWhere(ours.contains);
  if (size + (added < 0 ? left.length : added) < kRecentHistoryRows) return const {};
  return entries.skip(entries.lastIndexWhere(left.toSet().contains) + 1).toSet();
}

/// 以前の版が履歴から消した、引いた額・戻した額の行を、控え [kept] から戻す。
/// ⚠️ 本人が取り消した行は戻さない（trimmedRows）。引き落としは、取り消したら、処理済みの印も外れる
void restoreTrimmedHistory(HouseholdState s, KeptRecords kept) {
  final ours = {for (final e in kept.entries) e.id};
  final trimmed = trimmedRows([for (final e in s.balanceHistory) e.id], entries: [...ours], recent: kept.history, size: kept.historySize);
  final data = s.view(), returned = returnedEntryIds(data);
  // 以前の版で取り消してから、もう一度引いた
  final again = {for (final e in s.balanceHistory) if (isDrawnAmount(data, e) && !ours.contains(e.id)) e.sourceKey};
  s.balanceHistory = [
    ...s.balanceHistory,
    for (final e in kept.entries)
      if (trimmed.contains(e.id))
        if (returned.contains(e.id) || isDrawnAmount(data, e) && !again.contains(e.sourceKey)) e,
  ];
}
