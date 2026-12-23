// 💡 シフトと勤務先の Repository（Phase 4-6b。AppState の同じ名前のメソッドの本文を移した）。
//   家計データは Store の取引（transact）の中でだけ変える（取り込み中は始める前に断る・保存の列・通知・リビジョン）。
//   💡 保存するかどうかは以前と同じにした（以前は保存していた呼び出しで、今も保存する）。
import '../../domain/income/workplace_usage.dart';
import '../../domain/models/models.dart';
import '../../domain/repositories/shift_repository.dart';
import '../../domain/rules/date_keys.dart';
import '../../domain/shifts/shift_csv.dart';
import '../stores/household_store.dart';

class ShiftRepositoryLocal implements ShiftRepository {
  /// [newWorkplaceId]: 勤務先の ID の採番（HouseholdSession.newWorkplaceId）。[workplacePalette]: 自動で作る勤務先の色（ARGB。
  /// lib/workplace_styles.dart の色。data は画面の部品を import しないので数値で受け取る）
  ShiftRepositoryLocal(this._store, {required this._newWorkplaceId, required this._workplacePalette});

  final HouseholdStore _store;
  final String Function() _newWorkplaceId;
  final List<int> _workplacePalette;

  @override
  void addShift(DateTime date, ShiftData shift) => _store.transact('シフトを追加', (tx) {
        tx.data.shifts.putIfAbsent(dayKey(date), () => []).add(shift);
      });

  @override
  List<({String dateKey, ShiftData shift})> addShifts(Iterable<({DateTime date, ShiftData shift})> entries) {
    final list = entries.toList();
    if (list.isEmpty) return [];
    return _store.transact('シフトをまとめて追加', (tx) {
      final added = <({String dateKey, ShiftData shift})>[];
      for (final e in list) {
        final key = dayKey(e.date);
        tx.data.shifts.putIfAbsent(key, () => []).add(e.shift);
        added.add((dateKey: key, shift: e.shift));
      }
      return added;
    });
  }

  @override
  List<ShiftData> removeAddedShifts(List<({String dateKey, ShiftData shift})> added) =>
      _store.transact('まとめて追加したシフトを取り消す', (tx) {
        final shifts = tx.data.shifts;
        final removed = <ShiftData>[];
        for (final a in added) {
          final list = shifts[a.dateKey];
          if (list == null) continue;
          // 💡 追加したそのものを消す（同じ中身の元からの 1 件を巻き込まない）。
          //   追加した後にカレンダーの予定の ID が付くと別の 1 件に差し替わるので、「ID が付いただけのもの」も追加したものとみなす
          //   （後から時刻などを変えたシフトは消さない）
          var i = list.indexWhere((x) => identical(x, a.shift));
          if (i < 0 && a.shift.calendarEventId == null) {
            i = list.lastIndexWhere((x) => x.calendarEventId != null && x.sameExceptCalendar(a.shift));
          }
          if (i < 0) continue;
          removed.add(list.removeAt(i));
          if (list.isEmpty) shifts.remove(a.dateKey);
        }
        if (removed.isEmpty) tx.unchanged();
        return removed;
      });

  @override
  ShiftData? removeShift(String dateKey, int index) => _store.transact('シフトを削除', (tx) {
        final shifts = tx.data.shifts;
        final list = shifts[dateKey];
        if (list == null) return null;
        if (index < 0 || index >= list.length) {
          tx.unchanged(); // 開いたままの画面から（もう消えている）。何もしない
          return null;
        }
        final removed = list.removeAt(index);
        if (list.isEmpty) shifts.remove(dateKey);
        return removed;
      });

  @override
  ShiftData? updateShift(String dateKey, int index, ShiftData newShift) => _store.transact('シフトを変更', (tx) {
        final list = tx.data.shifts[dateKey];
        if (list == null || index < 0 || index >= list.length) {
          tx.unchanged();
          return null;
        }
        final old = list[index];
        // 💡 編集しても同じシフト（ID と、カレンダーの予定の ID を引き継ぐ）
        return list[index] = newShift.copyWith(id: old.id, calendarEventId: old.calendarEventId);
      });

  @override
  String newWorkplaceId() => _newWorkplaceId();

  @override
  void addWorkplace(Workplace w) => _store.transact('勤務先を追加', (tx) {
        tx.data.workplaces.add(w.withSortedWagePeriods());
      });

  @override
  bool updateWorkplace(Workplace w) => _store.transact('勤務先を変更', (tx) {
        final workplaces = tx.data.workplaces;
        final i = workplaces.indexWhere((e) => e.id == w.id);
        if (i < 0) {
          tx.unchanged();
          return false;
        }
        workplaces[i] = w.withSortedWagePeriods().withRetiredOn(workplaces[i].retiredOn);
        return true;
      });

  @override
  bool retireWorkplace(String id, DateTime on) => _setRetired('勤務先を退職済みにする', id, on);

  @override
  bool restoreWorkplace(String id) => _setRetired('勤務先を勤務中に戻す', id, null);

  bool _setRetired(String label, String id, DateTime? on) => _store.transact(label, (tx) {
        final workplaces = tx.data.workplaces;
        final i = workplaces.indexWhere((e) => e.id == id);
        if (i < 0 || workplaces[i].isRetired == (on != null)) {
          tx.unchanged();
          return false;
        }
        workplaces[i] = workplaces[i].withRetiredOn(on);
        return true;
      });

  @override
  List<({String calendarId, String? sig})>? removeWorkplace(String id) => _store.transact('勤務先を削除', (tx) {
        final s = tx.data;
        // ⚠️ 画面で見たあとにシフトが足されていることがあるので、取引の中で確かめる
        if (!s.workplaces.any((e) => e.id == id) || !workplaceUsageOf(s.view(), id).isEmpty) {
          tx.unchanged();
          return null;
        }
        // 給料日の予定の記録（キー＝"payday_勤務先ID_年月"）。カレンダーから消すかは呼び出し側が置いた日付で決める
        final prefix = 'payday_${id}_';
        final removed = <({String calendarId, String? sig})>[];
        for (final key in s.specialCalendarIds.keys.where((k) => k.startsWith(prefix)).toList()) {
          removed.add((calendarId: s.specialCalendarIds[key]!, sig: s.specialCalendarSigs[key]));
          s.specialCalendarIds.remove(key);
          s.specialCalendarSigs.remove(key);
        }
        s.workplaces.removeWhere((e) => e.id == id);
        return removed;
      });

  @override
  int linkShifts(String missingId, String workplaceId) => _store.transact('シフトを勤務先につなぐ', (tx) {
        final s = tx.data;
        var linked = 0;
        final known = {for (final w in s.workplaces) w.id};
        if (!known.contains(missingId) && known.contains(workplaceId)) {
          for (final list in s.shifts.values) {
            for (var i = 0; i < list.length; i++) {
              if (list[i].workplaceId != missingId) continue;
              list[i] = list[i].copyWith(workplaceId: workplaceId);
              linked++;
            }
          }
          // つながっていない間に入れた実給料も移す。⚠️ つなぐ先に同じ月の実給料があれば上書きしない（元の記録は残す）
          for (final key in s.actualSalariesByWp.keys.where((k) => k.endsWith('|$missingId')).toList()) {
            final to = '${key.substring(0, key.length - missingId.length)}$workplaceId';
            if (s.actualSalariesByWp.containsKey(to)) continue;
            s.actualSalariesByWp[to] = s.actualSalariesByWp.remove(key)!;
          }
        }
        if (linked == 0) tx.unchanged();
        return linked;
      });

  // 💡 読み取り・推定・反映は lib/domain/shifts/shift_csv.dart。1 回の取引（保存 1 回）。
  //   ⚠️ 取り込み中なら、読む前に断る（以前と同じ）。1 行も読めなければ保存しない（以前と同じ）
  @override
  CsvImportResult importShiftsCsv(String text, {bool replace = false}) => _store.transact('シフトの CSV を取り込む', (tx) {
        final parsed = parseShiftCsv(text);
        if (parsed.rows.isEmpty) {
          tx.unchanged();
          return CsvImportResult(failed: parsed.failed);
        }
        return applyShiftCsvRows(tx.data.shifts, tx.data.workplaces, parsed,
            replace: replace, workplacePalette: _workplacePalette, newWorkplaceId: _newWorkplaceId);
      });
}
