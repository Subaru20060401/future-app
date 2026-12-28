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
const String kDifferenceLabel = '（確定との差額）', kOverpaidLabel = '（多く引いた分）';

class BillDifferences with HouseholdView {
  BillDifferences(this.data, this.bills);

  @override
  final HouseholdData data;
  final CardBills bills;

  DifferenceNote? noteOf(Payment row) => parseDifferenceNote(billDifferences[bankDrawId(row)]);

  /// 確定 [row] のまだの残りは、見込みで処理した額との差か。
  /// 💡 見込みの方を取り消したら、もう差額ではない（確定の、ふつうの残り）
  bool isDifference(Payment row) => noteOf(row) != null && bills.recordedOf(row).keys.any((by) => parseCardBillId(by) != null);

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

  /// 確定 [row] の分として、残高から引いた額（戻した分は除く）
  int drawnOf(Payment row) {
    final included = noteOf(row)?.included ?? const {};
    return bills.recordedOf(row).entries.fold(0, (s, e) => included.contains(e.key) ? s : s + e.value);
  }

  /// 確定 [row] の分として、もう引いた（残高に入っていると確かめた）額
  int paidOf(Payment row) => bills.recordedOf(row).values.fold(0, (s, v) => s + v);

  bool isOverpaidUnsure(Payment row) => _isUnsure(noteOf(row)!);
}
