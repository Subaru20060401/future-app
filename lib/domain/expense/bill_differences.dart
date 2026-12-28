// 💡 確定との差額: 見込みで処理した請求に、あとから届いた銀行の確定の額が違うときの差（docs/bill-difference-proposal.md）。
//   ここは読むだけ（記録するのは lib/domain/household/difference_notes.dart）。
//   ・確定の方が多い … まだ引いていない残り。額は、ふつうの「一部を処理した確定」と同じ所（CardBills.settledPartOf）で決まり、確認待ちと予想に出る。
//     ここでは、それが差額か・残高に入っているか分からないものか、だけを決める
//   ・確定の方が少ない … 多く引いた額（[overpaidOf]）。予想には入れず、残高に戻すかを聞く
import 'dart:math';

import '../household/household_data.dart';
import '../models/models.dart';
import '../pending/draw_ids.dart';
import '../rules/difference_records.dart';
import 'card_bills.dart';

/// 確認待ち・履歴の行の名前に付ける言葉
const String kDifferenceLabel = '（確定との差額）', kOverpaidLabel = '（多く引いた分）', kReturnedLabel = '（残高に戻した分を含む）';

class BillDifferences with HouseholdView {
  BillDifferences(this.data, this.bills);

  @override
  final HouseholdData data;
  final CardBills bills;

  DifferenceNote? noteOf(Payment row) => parseDifferenceNote(billDifferences[bankDrawId(row)]);

  /// 確定 [row] のまだの残りは、見込みで処理した額との差か。
  /// 💡 見込みの方を（一部でも）取り消したら、もう差額ではない（確定の、ふつうの残り）
  bool isDifference(Payment row) => noteOf(row)?.reopened == false && bills.recordedOf(row).keys.any((by) => parseCardBillId(by) != null);

  /// 差額が、残高に入っているか分からないか（見込みには入れずに聞く）: 「残高はそのまま」で済ませた・引いたあとで残高を入力し直した
  bool isUnsure(Payment row) => isDifference(row) && _isUnsure(noteOf(row)!);

  bool _isUnsure(DifferenceNote note) {
    final drawn = note.drawnAt, entered = balanceEnteredAt;
    return drawn == null || entered != null && !entered.isBefore(drawn); // 同じ時刻なら、どちらが先か分からない
  }

  /// 確定 [row] より多く引いている額（引いていなければ 0。「残高に入っている」と確かめただけの分は数えない）
  int overpaidOf(Payment row) {
    final note = noteOf(row);
    return note == null ? 0 : max(0, drawnOf(row) - row.amount - note.kept);
  }

  /// 確定 [row] の分として、残高から引いた額（戻した分は除く）。
  /// 💡 確定の残りを、出ていた額より少ない額に直して引いたなら、引いた額（⚠️ 出ていた額で数えると、確定が減ったときに、戻しすぎる）
  int drawnOf(Payment row) {
    final included = noteOf(row)?.included ?? const {};
    return bills.recordedOf(row).entries.fold(0, (s, e) {
      if (included.contains(e.key)) return s;
      final drawn = bankRowId(e.key) == null ? null : bills.drawnFor(e.key);
      return s + (drawn == null ? e.value : min(e.value, drawn - _returnedOf(e.key)));
    });
  }

  int _returnedOf(String by) => [
        for (final text in billDifferences.values)
          for (final back in parseDifferenceNote(text)?.returned.values ?? const <Map<String, int>>[]) back[by] ?? 0,
      ].fold(0, (s, v) => s + v);

  /// 確定 [row] で多く引いた分を残高に戻してあるのに、もとの引き落としの方が取り消してある額（まだの残りに足す）。
  /// 💡 いまの版は、先に、戻した方を取り消してもらう。戻した記録を知らない版（公開中）で取り消したときだけ起きる
  int returnedAloneOf(Payment row) {
    final id = bankDrawId(row);
    if (!billDifferences.containsKey(id) || handledDrawIds.contains(id)) return 0;
    return [
      for (final back in noteOf(row)?.returned.values ?? const <Map<String, int>>[])
        for (final e in back.entries) if (!handledDrawIds.contains(e.key)) e.value,
    ].fold(0, (s, v) => s + v);
  }

  /// 確定 [row] の分として、もう引いた（残高に入っていると確かめた）額
  int paidOf(Payment row) => bills.recordedOf(row).values.fold(0, (s, v) => s + v);

  bool isOverpaidUnsure(Payment row) => _isUnsure(noteOf(row)!);
}
