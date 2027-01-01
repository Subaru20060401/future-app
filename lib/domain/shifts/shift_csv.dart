// 💡 シフトの CSV（実績の一覧）の書き出しと取り込み（Phase 4-6f で AppState から移した。中身は以前のまま）。
//   取り込みの反映はシフトの Repository の取引の中で呼ぶ（lib/data/repositories/shift_repository_local.dart）。
//   💡 CSV には交通費・深夜/残業/休日の割増が載らないので、「給与」列から逆算して復元する
//     （そうしないと取り込んだ月の収入がズレる）。
//   ⚠️ モデルは変更できるクラスなので、渡されたシフト・勤務先をその場で変える（repair.dart と同じ。呼ぶのは取引の中だけ）。
//   時計を読まない（勤務先の ID・色は呼び出し側から受け取る）。
import 'dart:convert';

import '../household/repair.dart' as repair;
import '../models/shift.dart';
import '../models/workplace.dart';
import '../rules/date_keys.dart';
import '../rules/value_limits.dart';

/// 書き出しの見出し（取り込みはこの列名で位置を探す。無ければこの順の固定位置）
const List<String> kShiftCsvColumns = ['日付', '勤務先', '開始', '終了', '休憩(分)', '時給', '給与'];

// CSV取り込みの結果（画面に出す件数のまとめ）
class CsvImportResult {
  final int imported; // 取り込んだ件数
  final int skipped; // 同じシフトが既にあってスキップした件数
  final int failed; // 行として読めなかった件数
  final int mismatched; // 給与を再現できなかった件数
  final int retired; // 取り込んだうち、退職済みの勤務先のシフトの件数（状態は変えない）

  const CsvImportResult({
    this.imported = 0,
    this.skipped = 0,
    this.failed = 0,
    this.mismatched = 0,
    this.retired = 0,
  });
}

// シフトCSVの1行（給与列を「答え」として持ち、設定の逆算に使う）
class ShiftCsvRow {
  final String workplace;
  final DateTime start;
  final DateTime end;
  final int breakMinutes;
  final int hourlyWage;
  final int earnings;

  ShiftCsvRow({
    required this.workplace,
    required this.start,
    required this.end,
    required this.breakMinutes,
    required this.hourlyWage,
    required this.earnings,
  });

  double get hours {
    final m = end.difference(start).inMinutes - breakMinutes;
    return m <= 0 ? 0 : m / 60.0;
  }

  double get nightHours => nightOverlapMinutes(start, end) / 60.0;

  bool get isWeekend => start.weekday == DateTime.saturday || start.weekday == DateTime.sunday;

  // ShiftData.wageEarnings と同じ計算（交通費は含めない）
  int wageWith(double nm, double om, double hm) {
    final h = hours;
    if (h <= 0) return 0;
    var total = hourlyWage * h;
    if (nm > 1.0) total += nightHours * hourlyWage * (nm - 1.0);
    if (om > 1.0 && h > 8) total += (h - 8) * hourlyWage * (om - 1.0);
    if (hm > 1.0 && isWeekend) total += h * hourlyWage * (hm - 1.0);
    return roundYen(total);
  }
}

// 逆算で求めた勤務先の給料設定
class WageFit {
  final int transportPerDay;
  final double nightMultiplier;
  final double overtimeMultiplier;
  final double holidayMultiplier;

  const WageFit({
    this.transportPerDay = 0,
    this.nightMultiplier = 1.0,
    this.overtimeMultiplier = 1.0,
    this.holidayMultiplier = 1.0,
  });
}

/// CSV（シフトの実績一覧）を書き出す。表計算で見たい人向けの簡易版。
/// 💡 勤務先はいまの名前で書く。シフトに残っている名前（入れたときの名前）で書くと、名前を変えた勤務先が別の勤務先に見え、
///   読み直したときに前の名前の勤務先ができる
String shiftsToCsv(Map<String, List<ShiftData>> shifts, List<Workplace> workplaces) {
  final names = {for (final w in workplaces) w.id: w.name};
  final rows = <String>[kShiftCsvColumns.join(',')];
  final keys = shifts.keys.toList()..sort();
  for (final k in keys) {
    for (final s in shifts[k]!) {
      rows.add('$k,${_csvCell(names[s.workplaceId] ?? s.workplace)},${s.start.toIso8601String()},'
          '${s.end.toIso8601String()},${s.breakMinutes},${s.hourlyWage},${s.earnings}');
    }
  }
  return rows.join('\n');
}

// 区切り・引用符が入った値は "" で囲む（囲まないと列がずれて、書き出した CSV を読み直せない）。改行は 1 行に収まらないので空白にする
String _csvCell(String value) {
  final v = value.replaceAll(RegExp(r'[\r\n]+'), ' ');
  return v.contains(',') || v.contains('"') ? '"${v.replaceAll('"', '""')}"' : v;
}

// カンマ区切りを1行ぶん分解する（"" のエスケープに対応）
List<String> splitCsvLine(String line) {
  final out = <String>[];
  final buf = StringBuffer();
  var inQuotes = false;
  for (var i = 0; i < line.length; i++) {
    final c = line[i];
    if (inQuotes) {
      if (c == '"') {
        if (i + 1 < line.length && line[i + 1] == '"') {
          buf.write('"');
          i++;
        } else {
          inQuotes = false;
        }
      } else {
        buf.write(c);
      }
    } else if (c == '"') {
      inQuotes = true;
    } else if (c == ',') {
      out.add(buf.toString());
      buf.clear();
    } else {
      buf.write(c);
    }
  }
  out.add(buf.toString());
  return out;
}

/// CSV を行に読む（[shiftsToCsv] が書き出した形式）。読めなかった行は [failed] に数える。
/// 💡 ヘッダー列名 → 位置。未知のヘッダーなら書き出し順の固定位置にフォールバック。
({List<ShiftCsvRow> rows, int failed}) parseShiftCsv(String text) {
  // 💡 先頭の BOM（表計算ソフトが付ける）を落とす
  final lines = const LineSplitter().convert(text.replaceAll('\uFEFF', '')).where((l) => l.trim().isNotEmpty).toList();
  if (lines.isEmpty) return (rows: const [], failed: 0);

  final header = splitCsvLine(lines.first).map((e) => e.trim()).toList();
  final idx = <String, int>{};
  for (var i = 0; i < header.length; i++) {
    idx[header[i]] = i;
  }
  final hasHeader = idx.containsKey('日付') && idx.containsKey('開始');
  for (var i = 0; i < kShiftCsvColumns.length; i++) {
    idx.putIfAbsent(kShiftCsvColumns[i], () => i);
  }

  var failed = 0;
  final parsed = <ShiftCsvRow>[];
  for (final line in lines.skip(hasHeader ? 1 : 0)) {
    final f = splitCsvLine(line);
    String cell(String name) {
      final i = idx[name]!;
      return i < f.length ? f[i].trim() : '';
    }

    final start = DateTime.tryParse(cell('開始'));
    final end = DateTime.tryParse(cell('終了'));
    final wp = cell('勤務先');
    // ⚠️ 年が 4 桁でない日付（「+12026-…」も DateTime.parse は読む）は、保存のキーの形にならない
    if (start == null || end == null || wp.isEmpty || !end.isAfter(start) || !isDayKey(dayKey(start)) || !isDayKey(dayKey(end))) {
      failed++;
      continue;
    }
    parsed.add(ShiftCsvRow(
      workplace: wp,
      start: start,
      end: end,
      breakMinutes: int.tryParse(cell('休憩(分)')) ?? 0,
      hourlyWage: int.tryParse(cell('時給')) ?? 0,
      earnings: int.tryParse(cell('給与')) ?? 0,
    ));
  }
  return (rows: parsed, failed: failed);
}

/// 読んだ行をシフトと勤務先に入れる。[replace] なら、行に無いシフトは消す（同じシフトは ID・カレンダーの予定・
/// CSV に載らない設定を引き継ぐ。作り直すと、書いてあるカレンダーの予定をどこからも消せなくなる）。
/// 同じシフト（日付＋勤務先＋開始＋終了）は足さない。新しい勤務先は推定した給料の設定つきで作り、
/// 最後にシフトへ勤務先の ID を紐づける（repair.migrateWorkplaces）。
/// [workplacePalette]: 自動で作る勤務先の色（ARGB）。[newWorkplaceId]: 勤務先の ID の採番。
CsvImportResult applyShiftCsvRows(
  Map<String, List<ShiftData>> shifts,
  List<Workplace> workplaces,
  ({List<ShiftCsvRow> rows, int failed}) parsed, {
  required bool replace,
  required List<int> workplacePalette,
  required String Function() newWorkplaceId,
}) {
  // 勤務先ごとに交通費・割増を推定
  final byWorkplace = <String, List<ShiftCsvRow>>{};
  for (final r in parsed.rows) {
    byWorkplace.putIfAbsent(r.workplace, () => []).add(r);
  }
  final fits = {for (final e in byWorkplace.entries) e.key: fitWageSettings(e.value)};

  // 既存シフトの重複判定キー（日付+勤務先+開始+終了）
  String keyOf(String dateKey, String workplace, ShiftData s) =>
      '$dateKey|$workplace|${s.start.toIso8601String()}|${s.end.toIso8601String()}';
  // 💡 名前を変えた勤務先のシフトは、いまの名前でも、入れたときの名前（変える前に書き出した CSV）でも同じシフトとみなす
  final names = {for (final w in workplaces) w.id: w.name};
  final before = <String, ShiftData>{
    for (final MapEntry(key: k, value: list) in shifts.entries)
      for (final s in list) ...{
        keyOf(k, s.workplace, s): s,
        if (names[s.workplaceId] case final name?) keyOf(k, name, s): s,
      },
  };
  if (replace) shifts.clear();
  final existing = replace ? <String>{} : before.keys.toSet();

  // 💡 同じ名前が退職済みの勤務先だけにあれば、そこにつなぐ（新しく作らない・勤務中に戻さない）。取り込みの結果で件数を知らせる
  final retiredNames = {
    for (final w in workplaces)
      if (w.isRetired) w.name,
  }..removeAll([
      for (final w in workplaces)
        if (!w.isRetired) w.name,
    ]);
  var imported = 0, skipped = 0, mismatched = 0, retired = 0;
  for (final r in parsed.rows) {
    final fit = fits[r.workplace]!;
    var s = ShiftData(
      workplace: r.workplace,
      hourlyWage: r.hourlyWage,
      start: r.start,
      end: r.end,
      breakMinutes: r.breakMinutes,
      transportPerDay: fit.transportPerDay,
      nightMultiplier: fit.nightMultiplier,
      overtimeMultiplier: fit.overtimeMultiplier,
      holidayMultiplier: fit.holidayMultiplier,
    );
    final key = dayKey(r.start);
    final k = keyOf(key, r.workplace, s);
    if (existing.contains(k)) {
      skipped++;
      continue;
    }
    existing.add(k);
    if (before[k] case final old?) {
      final same = old.hourlyWage == r.hourlyWage && old.breakMinutes == r.breakMinutes && old.earnings == r.earnings;
      s = same ? old : s.copyWith(id: old.id, calendarEventId: old.calendarEventId, workplaceId: old.workplaceId);
    }
    shifts.putIfAbsent(key, () => []).add(s);
    imported++;
    if (retiredNames.contains(r.workplace)) retired++;
    if (r.earnings > 0 && s.earnings != r.earnings) mismatched++;
  }

  // 新しい勤務先は推定した給料情報つきで作る（以後の手入力にも効く）
  // ⚠️ つなぐ勤務先の無いシフトを足したときだけ。以前は、全部の行が重複でも、その名前の勤務先ができていた
  final needed = {for (final s in shifts.values.expand((l) => l)) if (s.workplaceId == null) s.workplace};
  for (final entry in byWorkplace.entries) {
    if (!needed.contains(entry.key) || workplaces.any((w) => w.name == entry.key)) continue;
    final fit = fits[entry.key]!;
    final latest = entry.value.reduce((a, b) => a.start.isAfter(b.start) ? a : b);
    workplaces.add(Workplace(
      id: newWorkplaceId(),
      name: entry.key,
      colorValue: workplacePalette[workplaces.length % workplacePalette.length],
      wagePeriods: [
        WagePeriod(
          hourlyWage: latest.hourlyWage,
          transportPerDay: fit.transportPerDay,
          nightMultiplier: fit.nightMultiplier,
          overtimeMultiplier: fit.overtimeMultiplier,
          holidayMultiplier: fit.holidayMultiplier,
        ),
      ],
    ));
  }

  // workplaceId の紐付け
  repair.migrateWorkplaces(shifts, workplaces, palette: workplacePalette, newId: newWorkplaceId);
  return CsvImportResult(imported: imported, skipped: skipped, failed: parsed.failed, mismatched: mismatched, retired: retired);
}

// 💡 給与列に一致するように交通費と各割増を総当たりで推定する。
//    倍率は 1.00〜2.00 の 0.05 刻み。該当行が無い項目はループごと省くので軽い。
WageFit fitWageSettings(List<ShiftCsvRow> rows) {
  final hasNight = rows.any((r) => r.nightHours > 0);
  final hasOvertime = rows.any((r) => r.hours > 8);
  final hasHoliday = rows.any((r) => r.isWeekend);
  const steps = 21; // 1.00, 1.05, ... 2.00

  WageFit? best;
  var bestHits = -1, bestSimple = 99, bestTransport = 1 << 30;
  for (var a = 0; a < (hasNight ? steps : 1); a++) {
    final nm = 1.0 + a * 0.05;
    for (var b = 0; b < (hasOvertime ? steps : 1); b++) {
      final om = 1.0 + b * 0.05;
      for (var c = 0; c < (hasHoliday ? steps : 1); c++) {
        final hm = 1.0 + c * 0.05;
        // 残差（= 交通費の候補）の最頻値をとる
        final counts = <int, int>{};
        for (final r in rows) {
          final diff = r.earnings - r.wageWith(nm, om, hm);
          if (diff < 0) continue;
          counts[diff] = (counts[diff] ?? 0) + 1;
        }
        if (counts.isEmpty) continue;
        var tp = 0, hits = 0;
        counts.forEach((k, v) {
          if (v > hits || (v == hits && k < tp)) {
            tp = k;
            hits = v;
          }
        });
        final simple = (nm > 1.0001 ? 1 : 0) + (om > 1.0001 ? 1 : 0) + (hm > 1.0001 ? 1 : 0);
        // 一致数が多い → 設定が単純 → 交通費が小さい、の順に良いとみなす
        final better = hits > bestHits ||
            (hits == bestHits && (simple < bestSimple || (simple == bestSimple && tp < bestTransport)));
        if (!better) continue;
        bestHits = hits;
        bestSimple = simple;
        bestTransport = tp;
        best = WageFit(
          transportPerDay: tp,
          nightMultiplier: nm,
          overtimeMultiplier: om,
          holidayMultiplier: hm,
        );
      }
    }
  }
  return best ?? const WageFit();
}
