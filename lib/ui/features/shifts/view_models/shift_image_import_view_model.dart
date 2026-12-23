// 💡 画像からシフトをまとめて登録する画面の ViewModel（Phase 5-4c）。
//   流れ: 画像を選ぶ → 年月・勤務先を指定 → 読み取る（端末の中／Gemini）→ 候補を確認・修正 → 選んだものだけ登録
//   （すぐ「元に戻す」もできる）。読み取りは shiftImageReaderProvider、登録はカレンダーにも書くので calendarLinkedActionsProvider。
// ⚠️ 読み取りに失敗・途中終了・形式違いのときは 1 件も登録しない。閉じたときも既存のシフトは変わらない
//   （登録を押すまで何も保存しない）。閉じた後に返ってきた読み取りの結果は使わない（ref.mounted）。
// 💡 読み取った候補（ShiftCandidate。domain の変更できるクラス）はこの ViewModel だけが持ち、画面には値をコピーした行を渡す。
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show immutable, listEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/providers.dart';
import '../../../../app/shift_image_reader.dart';
import '../../../../domain/household/household_calc.dart';
import '../../../../domain/models/shift.dart';
import '../../../../domain/rules/value_limits.dart';
import '../../../../domain/shifts/shift_image_import.dart';
import '../../../core/command.dart';
import 'shift_form_view_model.dart' show ClockTime;

const int kMaxShiftImageBytes = 8 * 1024 * 1024; // 8MB（実機で様子を見て調整）

/// 選べる画像の形式（拡張子から）。読めない形式は null
String? shiftImageMime(String fileName) {
  final ext = fileName.split('.').last.toLowerCase();
  switch (ext) {
    case 'jpg':
    case 'jpeg':
      return 'image/jpeg';
    case 'png':
      return 'image/png';
    case 'webp':
      return 'image/webp';
  }
  return null;
}

/// 選んだ画像
@immutable
class ShiftImage {
  const ShiftImage({required this.bytes, required this.name, required this.mimeType});

  final Uint8List bytes;
  final String name;
  final String mimeType;
}

/// 勤務先の選択肢
typedef WorkplaceOption = ({String id, String name});

/// 候補 1 件（表示に要る値だけ）
@immutable
class CandidateRow {
  const CandidateRow({
    required this.date,
    required this.start,
    required this.end,
    required this.breakMinutes,
    required this.note,
    required this.uncertain,
    required this.selected,
    required this.duplicate,
    required this.overlapWith,
  });

  factory CandidateRow.of(ShiftCandidate c) => CandidateRow(
        date: c.date,
        start: c.start,
        end: c.end,
        breakMinutes: c.breakMinutes,
        note: c.note,
        uncertain: c.uncertain,
        selected: c.selected,
        duplicate: c.duplicate,
        overlapWith: c.overlapWith,
      );

  final DateTime date;
  final DateTime start;
  final DateTime end;
  final int? breakMinutes;
  final String note;
  final bool uncertain;
  final bool selected;
  final bool duplicate;
  final String? overlapWith;

  bool get overnight => end.year != start.year || end.month != start.month || end.day != start.day;
  bool get needsBreak => breakMinutes == null;

  @override
  bool operator ==(Object other) =>
      other is CandidateRow &&
      other.date == date &&
      other.start == start &&
      other.end == end &&
      other.breakMinutes == breakMinutes &&
      other.note == note &&
      other.uncertain == uncertain &&
      other.selected == selected &&
      other.duplicate == duplicate &&
      other.overlapWith == overlapWith;

  @override
  int get hashCode => Object.hash(date, start, end, breakMinutes, note, uncertain, selected, duplicate, overlapWith);
}

/// 確認画面の判定（登録できるか）
typedef ReviewSummary = ({bool noWage, int chosen, int missingBreak, bool blocked});

@immutable
class ShiftImageImportState {
  const ShiftImageImportState({
    required this.image,
    required this.month,
    required this.monthChoices,
    required this.workplaces,
    required this.workplaceId,
    required this.workplaceName,
    required this.hasGeminiKey,
    required this.canReadOnDevice,
    required this.personName,
    required this.command,
    required this.candidates,
    required this.warnings,
    required this.totalMatched,
    required this.review,
  });

  final ShiftImage? image;
  final DateTime month;
  final List<DateTime> monthChoices;
  final List<WorkplaceOption> workplaces;
  final String? workplaceId;
  final String workplaceName;
  final bool hasGeminiKey;
  final bool canReadOnDevice;

  /// 前に使った読み取る人の名前（読み込めたら。画面の欄が空のときだけ入れる）
  final String? personName;

  /// 画像の選択・読み取りの状態（失敗の理由もここ）
  final CommandState command;

  /// 読み取った候補（null＝まだ読み取っていない＝入力の画面）
  final List<CandidateRow>? candidates;
  final List<String> warnings;

  /// 画面の「シフト合計時間」と読み取った合計が一致したか（端末で読んだとき。読めなければ null）
  final bool? totalMatched;

  /// 確認画面の判定（候補が無ければ null）
  final ReviewSummary? review;

  bool get reading => command.isRunning;

  /// この端末で読み取れるか
  bool get readyOnDevice => image != null && workplaceId != null && canReadOnDevice && !reading;

  /// Gemini で読み取れるか（名前は画面の入力を渡す）
  bool readyWithGemini(String person) =>
      image != null && person.trim().isNotEmpty && workplaceId != null && hasGeminiKey && !reading;

  @override
  bool operator ==(Object other) =>
      other is ShiftImageImportState &&
      identical(other.image, image) &&
      other.month == month &&
      listEquals(other.monthChoices, monthChoices) &&
      listEquals(other.workplaces, workplaces) &&
      other.workplaceId == workplaceId &&
      other.workplaceName == workplaceName &&
      other.hasGeminiKey == hasGeminiKey &&
      other.canReadOnDevice == canReadOnDevice &&
      other.personName == personName &&
      other.command == command &&
      listEquals(other.candidates, candidates) &&
      listEquals(other.warnings, warnings) &&
      other.totalMatched == totalMatched &&
      other.review == review;

  @override
  int get hashCode => Object.hash(
        image,
        month,
        Object.hashAll(monthChoices),
        Object.hashAll(workplaces),
        workplaceId,
        workplaceName,
        hasGeminiKey,
        canReadOnDevice,
        personName,
        command,
        candidates == null ? null : Object.hashAll(candidates!),
        Object.hashAll(warnings),
        totalMatched,
        review,
      );
}

/// 登録の結果（「元に戻す」は画面を閉じた後に押されるので、取り消しの関数を返す）
typedef RegisterOutcome = ({int added, int dupSkipped, int Function() undo});

/// 引数: 最初に選ぶ年月（カレンダーで選んだ日など。null＝今月）
final shiftImageImportViewModelProvider = NotifierProvider.autoDispose
    .family<ShiftImageImportViewModel, ShiftImageImportState, DateTime?>(ShiftImageImportViewModel.new);

class ShiftImageImportViewModel extends Notifier<ShiftImageImportState> {
  ShiftImageImportViewModel(this.initialMonth);

  final DateTime? initialMonth;

  // 💡 入力と読み取りの途中の値。家計データが変わって build が走り直しても保つ（Notifier は作り直されない）
  bool _started = false;
  ShiftImage? _image;
  late DateTime _month;
  String? _workplaceId;
  bool _hasKey = false;
  String? _personName;
  CommandState _command = CommandState.idle;
  List<ShiftCandidate>? _candidates;
  List<String> _warnings = const [];
  bool? _totalMatched;

  @override
  ShiftImageImportState build() {
    final calc = ref.watch(householdCalcProvider);
    if (!_started) {
      _started = true;
      final m = initialMonth ?? calc.now;
      _month = DateTime(m.year, m.month);
      _workplaceId = calc.workplaces.where((w) => !w.isRetired).firstOrNull?.id;
      Future.microtask(_loadDeviceSettings);
    }
    return _stateOf(calc);
  }

  Future<void> _loadDeviceSettings() async {
    if (!ref.mounted) return;
    final reader = ref.read(shiftImageReaderProvider);
    final hasKey = await reader.hasGeminiKey();
    final name = await reader.personName();
    if (!ref.mounted) return;
    _hasKey = hasKey;
    _personName = name;
    _emit();
  }

  void _emit() => state = _stateOf(ref.read(householdCalcProvider));

  ShiftImageImportState _stateOf(HouseholdCalc calc) {
    final now = calc.now;
    final months = [for (var d = -1; d <= 2; d++) DateTime(now.year, now.month + d)];
    if (!months.contains(_month)) months.add(_month);
    final w = calc.income.workplaceById(_workplaceId);
    final candidates = _candidates;
    ReviewSummary? review;
    if (candidates != null) {
      final period = w == null ? null : calc.income.wagePeriodFor(w, _month);
      final noWage = period == null || period.hourlyWage <= 0;
      final chosen = candidates.where((c) => c.selected).toList();
      final missingBreak = chosen.where((c) => c.needsBreak).length;
      review = (
        noWage: noWage,
        chosen: chosen.length,
        missingBreak: missingBreak,
        blocked: noWage || missingBreak > 0 || chosen.isEmpty,
      );
    }
    return ShiftImageImportState(
      image: _image,
      month: _month,
      monthChoices: months,
      workplaces: [
        for (final x in calc.workplaces)
          if (!x.isRetired || x.id == _workplaceId) (id: x.id, name: x.name),
      ],
      workplaceId: _workplaceId,
      workplaceName: w?.name ?? '',
      hasGeminiKey: _hasKey,
      canReadOnDevice: ref.read(shiftImageReaderProvider).canReadOnDevice,
      personName: _personName,
      command: _command,
      candidates: candidates == null ? null : [for (final c in candidates) CandidateRow.of(c)],
      warnings: _warnings,
      totalMatched: _totalMatched,
      review: review,
    );
  }

  // ───── 読み取り前 ─────

  /// 選んだ画像を確かめて使う（形式・大きさ）。使えなければ理由を出し、前の画像のまま
  void setImage({required String name, required int size, required Uint8List? bytes}) {
    final mime = shiftImageMime(name);
    String? err;
    if (mime == null) {
      err = 'JPEG・PNG・WebP の画像を選んでください';
    } else if (bytes == null) {
      err = '画像を読み込めませんでした';
    } else if (size > kMaxShiftImageBytes) {
      err = '画像が大きすぎます（${(size / 1024 / 1024).toStringAsFixed(1)}MB）。8MB以下にしてください';
    }
    _command = err == null ? CommandState.idle : CommandState.failed(err);
    _candidates = null;
    if (err == null) _image = ShiftImage(bytes: bytes!, name: name, mimeType: mime!);
    _emit();
  }

  void setMonth(DateTime month) {
    _month = DateTime(month.year, month.month);
    _emit();
  }

  void setWorkplace(String? id) {
    _workplaceId = id;
    _emit();
  }

  /// Gemini のキーを入れ直したあと（設定のシートを閉じたとき）に確かめ直す
  Future<void> refreshKey() async {
    final hasKey = await ref.read(shiftImageReaderProvider).hasGeminiKey();
    if (!ref.mounted) return;
    _hasKey = hasKey;
    _emit();
  }

  /// この端末の中で読む（カレンダー形式の画面。AI を使わない・画像を送らない）
  Future<void> readOnDevice() async {
    if (!state.readyOnDevice) return;
    final image = _image!;
    final reader = ref.read(shiftImageReaderProvider);
    _start();
    try {
      final r = await reader.readOnDevice(image.bytes, year: _month.year, month: _month.month);
      if (!ref.mounted) return; // 閉じた後に返ってきた結果は使わない
      if (r.read.candidates.isEmpty) {
        _finish(CommandState.failed(r.read.warnings.isEmpty ? 'シフトが読み取れませんでした' : r.read.warnings.join('\n')));
        return;
      }
      // 画面の日付の並びから月を読み替えたときは、そちらに合わせる（時給の期間もその月で見る）
      _month = DateTime(r.year, r.month);
      _review(r.read.candidates, r.read.warnings, r.totalMatched);
    } catch (e) {
      if (ref.mounted) _finish(CommandState.failed('読み取りに失敗しました（$e）'));
    }
  }

  /// Gemini で読む（画像と名前・年月だけを送る）
  Future<void> readWithGemini(String personName) async {
    if (!state.readyWithGemini(personName)) return;
    final image = _image!;
    final reader = ref.read(shiftImageReaderProvider);
    final name = personName.trim();
    _start();
    await reader.rememberPersonName(name);
    try {
      final r = await reader.readWithGemini(
        bytes: image.bytes,
        mimeType: image.mimeType,
        personName: name,
        year: _month.year,
        month: _month.month,
      );
      if (!ref.mounted) return; // 閉じた後に返ってきた結果は使わない
      _review(r.candidates, r.warnings, null);
    } on ShiftReadFailure catch (e) {
      if (ref.mounted) _finish(CommandState.failed(e.message));
    } on FormatException catch (e) {
      if (ref.mounted) _finish(CommandState.failed('${e.message}。もう一度読み取ってください'));
    } catch (e) {
      if (ref.mounted) _finish(CommandState.failed('読み取りに失敗しました（$e）'));
    }
  }

  void _start() {
    _command = CommandState.running;
    _emit();
  }

  void _finish(CommandState c) {
    _command = c;
    _emit();
  }

  void _review(List<ShiftCandidate> candidates, List<String> warnings, bool? totalMatched) {
    _candidates = candidates;
    _warnings = warnings;
    _totalMatched = totalMatched;
    _markDuplicates();
    _finish(CommandState.idle);
  }

  // 既にあるシフト・候補どうしの重複と、時間の重なり（重複は既定で外す）
  void _markDuplicates() {
    final calc = ref.read(householdCalcProvider);
    final w = calc.income.workplaceById(_workplaceId);
    markDuplicates(_candidates!, calc.shifts, workplaceName: w?.name ?? '', workplaceId: w?.id);
  }

  // ───── 確認・修正 ─────

  void toggle(int index, bool selected) {
    _candidates![index].selected = selected;
    _emit();
  }

  /// すべて選ぶ（重複は選ばない）
  void selectAll() {
    for (final c in _candidates!) {
      c.selected = !c.duplicate;
    }
    _emit();
  }

  void clearSelection() {
    for (final c in _candidates!) {
      c.selected = false;
    }
    _emit();
  }

  /// 休憩が空欄の候補に同じ休憩を入れる。読めない・0〜1440 分でない値なら何もしない
  void fillMissingBreaks(String text) {
    final v = parseIntInput(text);
    if (v == null || !isBreakMinutes(v)) return;
    for (final c in _candidates!.where((c) => c.needsBreak)) {
      c.breakMinutes = v;
    }
    _emit();
  }

  /// 候補を直す（終わりが始まり以前なら翌日。休憩は読めない・0〜1440 分でなければ空欄）。直したら重複を確かめ直す
  void editCandidate(int index, {required DateTime date, required ClockTime start, required ClockTime end, required String breakText}) {
    final c = _candidates![index];
    c.date = DateTime(date.year, date.month, date.day);
    c.start = c.date.add(Duration(hours: start.hour, minutes: start.minute));
    var e = c.date.add(Duration(hours: end.hour, minutes: end.minute));
    if (!e.isAfter(c.start)) e = e.add(const Duration(days: 1));
    c.end = e;
    final b = parseIntInput(breakText);
    c.breakMinutes = b != null && isBreakMinutes(b) ? b : null;
    _markDuplicates();
    _emit();
  }

  /// 読み取りの画面に戻る（候補は捨てる。画像・年月・勤務先はそのまま）
  void backToInput() {
    _candidates = null;
    _emit();
  }

  /// 選んだ候補を登録する（給与は勤務先の設定でスナップショット）。登録できない状態なら null
  RegisterOutcome? register() {
    final calc = ref.read(householdCalcProvider);
    final w = calc.income.workplaceById(_workplaceId);
    final candidates = _candidates;
    if (w == null || candidates == null || state.review?.blocked != false) return null;
    final chosen = candidates.where((c) => c.selected).toList();
    final dupSkipped = candidates.where((c) => c.duplicate && !c.selected).length;
    final actions = ref.read(calendarLinkedActionsProvider);
    final List<({String dateKey, ShiftData shift})> added = actions.addShiftsBatch(w, [
      for (final c in chosen) (date: c.date, start: c.start, end: c.end, breakMinutes: c.breakMinutes ?? 0),
    ]);
    return (added: added.length, dupSkipped: dupSkipped, undo: () => actions.undoShiftsBatch(added));
  }
}
