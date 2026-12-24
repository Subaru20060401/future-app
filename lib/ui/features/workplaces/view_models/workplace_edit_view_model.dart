// 💡 勤務先の編集・追加の ViewModel（Phase 5-3）。
//   ・入力中の値（フォーム）は View の State に置き、ここは「最初の値」と「保存・削除・入力の検査」を持つ
//     （入力のたびに家計データの通知を起こさない。⚠️ 自動の同期で家計データが変わっても、入力中のフォームは上書きしない）
//   ・保存・削除は給料日のカレンダーの予定も動かすので、カレンダーへの書き出しを伴う操作（calendarLinkedActionsProvider）を通す
import 'package:flutter/foundation.dart' show immutable, listEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/providers.dart';
import '../../../../domain/household/household_calc.dart';
import '../../../../domain/income/workplace_usage.dart';
import '../../../../domain/models/workplace.dart';

/// 勤務先の入力の値（不変。給料の区間 WagePeriod も不変のクラス）
@immutable
class WorkplaceDraft {
  const WorkplaceDraft({
    required this.name,
    required this.location,
    required this.colorValue,
    required this.genre,
    required this.closingDay,
    required this.paydayMonthOffset,
    required this.paydayDay,
    required this.paydayAdjust,
    required this.periods,
  });

  /// 新規の既定（以前の画面と同じ: ブルー・月末締め・翌月 25 日・休みなら前の営業日・時給 1,000 円）
  factory WorkplaceDraft.initial() => WorkplaceDraft(
        name: '',
        location: '',
        colorValue: 0xFF42A5F5,
        genre: '',
        closingDay: 31,
        paydayMonthOffset: 1,
        paydayDay: 25,
        paydayAdjust: PaydayAdjust.before,
        periods: [WagePeriod(hourlyWage: 1000)],
      );

  factory WorkplaceDraft.of(Workplace w) => WorkplaceDraft(
        name: w.name,
        location: w.location,
        colorValue: w.colorValue,
        genre: w.genre,
        closingDay: w.closingDay,
        paydayMonthOffset: w.paydayMonthOffset,
        paydayDay: w.paydayDay,
        paydayAdjust: w.paydayAdjust,
        periods: sortedPeriods(w.wagePeriods),
      );

  final String name;
  final String location;
  final int colorValue;
  final String genre;
  final int closingDay; // 31 = 月末
  final int paydayMonthOffset;
  final int paydayDay;
  final PaydayAdjust paydayAdjust;
  final List<WagePeriod> periods; // 開始日の順（null＝最古が先頭）

  /// 給料の区間を開始日の順に並べた新しい一覧（null＝最古を先頭。以前の画面と同じ並べ方）
  static List<WagePeriod> sortedPeriods(Iterable<WagePeriod> periods) => periods.toList()
    ..sort((a, b) {
      if (a.effectiveFrom == null) return -1;
      if (b.effectiveFrom == null) return 1;
      return a.effectiveFrom!.compareTo(b.effectiveFrom!);
    });

  @override
  bool operator ==(Object other) =>
      other is WorkplaceDraft &&
      other.name == name &&
      other.location == location &&
      other.colorValue == colorValue &&
      other.genre == genre &&
      other.closingDay == closingDay &&
      other.paydayMonthOffset == paydayMonthOffset &&
      other.paydayDay == paydayDay &&
      other.paydayAdjust == paydayAdjust &&
      listEquals(other.periods, periods);

  @override
  int get hashCode => Object.hash(name, location, colorValue, genre, closingDay, paydayMonthOffset, paydayDay,
      paydayAdjust, Object.hashAll(periods));
}

@immutable
class WorkplaceEditState {
  const WorkplaceEditState({
    required this.isNew,
    required this.exists,
    required this.initial,
    this.retiredOn,
    this.usage = '',
    this.futureShifts = 0,
    this.unpaid = const [],
  });

  final bool isNew;

  /// 編集する勤務先がまだあるか（開いている間にほかの端末の取り込みなどで消えたら false）
  final bool exists;

  /// フォームの最初の値（編集なら保存されている値）
  final WorkplaceDraft initial;

  /// 退職済みにした日（勤務中なら null）
  final DateTime? retiredOn;

  /// 関係するデータ（「シフト 42 件・実給料 3 件」）。空のときだけ完全に削除できる
  final String usage;

  /// 今日より後のシフトの件数（退職済みにする前に知らせる。消さない）
  final int futureShifts;

  /// まだ受け取っていない給料（給料日の順）。退職済みにしても残る
  final List<({DateTime date, int amount})> unpaid;

  bool get canDelete => !isNew && exists && usage.isEmpty;

  @override
  bool operator ==(Object other) =>
      other is WorkplaceEditState &&
      other.isNew == isNew &&
      other.exists == exists &&
      other.initial == initial &&
      other.retiredOn == retiredOn &&
      other.usage == usage &&
      other.futureShifts == futureShifts &&
      listEquals(other.unpaid, unpaid);

  @override
  int get hashCode => Object.hash(isNew, exists, initial, retiredOn, usage, futureShifts, Object.hashAll(unpaid));
}

/// 引数は勤務先の ID（null＝新規）。画面を閉じたら捨てる（autoDispose。画面は build で watch して保つ）
final workplaceEditViewModelProvider = NotifierProvider.autoDispose
    .family<WorkplaceEditViewModel, WorkplaceEditState, String?>(WorkplaceEditViewModel.new);

class WorkplaceEditViewModel extends Notifier<WorkplaceEditState> {
  WorkplaceEditViewModel(this.id);

  final String? id;

  @override
  WorkplaceEditState build() {
    final calc = ref.watch(householdCalcProvider);
    if (id == null) return WorkplaceEditState(isNew: true, exists: true, initial: WorkplaceDraft.initial());
    final w = calc.income.workplaceById(id);
    return WorkplaceEditState(
      isNew: false,
      exists: w != null,
      initial: w == null ? WorkplaceDraft.initial() : WorkplaceDraft.of(w),
      retiredOn: w?.retiredOn,
      usage: w == null ? '' : workplaceUsageOf(calc.data, w.id).summary,
      futureShifts: w == null ? 0 : calc.shiftsAfterToday(w.id),
      unpaid: w == null ? const [] : _unpaidOf(calc, w),
    );
  }

  // 給料日が 62 日前（確認待ちに出る範囲）〜翌々月末で、受け取っていない給料
  static List<({DateTime date, int amount})> _unpaidOf(HouseholdCalc calc, Workplace w) => [
        for (final p in calc.income.unpaidSalariesOf(w, calc.now)) (date: p.payday.date, amount: p.amount),
      ];

  /// 今日（給料が変わる日を選ぶ画面の最初の日）
  DateTime today() => ref.read(clockProvider)();

  /// 給料が変わる日を、締め日で区切った期間の始まりにそろえる（例: 15 日締めで 4/20 → 4/16）
  static DateTime periodStartFor(int closingDay, DateTime picked) =>
      Workplace(id: 'tmp', name: '', closingDay: closingDay).payPeriodStartFor(picked);

  /// 給料の区間を足す: [picked] を期間の始まりにそろえ、直近の区間の時給などを引き継ぐ。同じ開始日があれば置き換える
  static List<WagePeriod> addPeriod(List<WagePeriod> periods, int closingDay, DateTime picked) {
    final from = periodStartFor(closingDay, picked);
    final base = periods.isNotEmpty ? periods.last : WagePeriod(hourlyWage: 1000);
    return WorkplaceDraft.sortedPeriods([
      for (final p in periods)
        if (p.effectiveFrom != from) p,
      base.copyWith(effectiveFrom: from),
    ]);
  }

  /// 保存する。入力に足りないものがあれば、その理由を返す（保存しない）。保存したら null
  String? save(WorkplaceDraft d) {
    final name = d.name.trim();
    if (name.isEmpty) return '勤務先名を入力してください';
    final w = Workplace(
      id: id ?? ref.read(shiftRepositoryProvider).newWorkplaceId(),
      name: name,
      colorValue: d.colorValue,
      genre: d.genre,
      location: d.location.trim(),
      closingDay: d.closingDay,
      paydayMonthOffset: d.paydayMonthOffset,
      paydayDay: d.paydayDay,
      paydayAdjust: d.paydayAdjust,
      wagePeriods: d.periods.toList(),
    );
    final actions = ref.read(calendarLinkedActionsProvider);
    if (id == null) {
      actions.addWorkplace(w);
    } else {
      actions.updateWorkplace(w); // 💡 もう無ければ何もしない（以前と同じ）
    }
    return null;
  }

  /// 退職済みにする（シフト・実給料・受け取っていない給料は残る）。もう退職済み・勤務先が無いときは false
  bool retire() => id != null && ref.read(shiftRepositoryProvider).retireWorkplace(id!, today());

  /// 勤務中に戻す。退職済みでなければ false
  bool restore() => id != null && ref.read(shiftRepositoryProvider).restoreWorkplace(id!);

  /// 完全に削除する。関係するデータがあれば（開いている間に増えたときも）削除せずに false
  bool delete() => id != null && ref.read(calendarLinkedActionsProvider).removeWorkplace(id!);
}
