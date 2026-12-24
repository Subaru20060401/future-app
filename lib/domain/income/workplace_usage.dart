// 💡 勤務先に関係するデータの数（完全に削除してよいかの判定。docs/workplace-archive-proposal.md）。
//   ⚠️ 1 件でもあれば削除しない。以前の「削除」は、まだ受け取っていない給料を予想から消し、入力した実給料も消していた。
//     使わなくなった勤務先は、消さずに退職済みにする（Workplace.retiredOn）
import '../household/household_data.dart';

class WorkplaceUsage {
  const WorkplaceUsage({required this.shifts, required this.actualSalaries, required this.receipts, required this.history});

  final int shifts; // シフト
  final int actualSalaries; // 入力した実給料
  final int receipts; // 給料の受け取りの記録
  final int history; // 入出金の履歴の行

  bool get isEmpty => shifts == 0 && actualSalaries == 0 && receipts == 0 && history == 0;

  /// 「シフト 42 件・実給料 3 件」。何も無ければ空
  String get summary => [
        if (shifts > 0) 'シフト $shifts 件',
        if (actualSalaries > 0) '実給料 $actualSalaries 件',
        if (receipts > 0) '給料の受け取りの記録 $receipts 件',
        if (history > 0) '入出金の履歴 $history 件',
      ].join('・');
}

WorkplaceUsage workplaceUsageOf(HouseholdData d, String id) => WorkplaceUsage(
      shifts: d.shifts.values.fold(0, (n, list) => n + list.where((s) => s.workplaceId == id).length),
      actualSalaries: d.actualSalariesByWp.keys.where((k) => k.endsWith('|$id')).length,
      receipts: d.salaryReceipts.where((r) => r.workplaceId == id).length,
      history: d.balanceHistory.where((e) => e.workplaceId == id).length,
    );
