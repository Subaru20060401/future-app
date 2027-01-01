// 画像からシフトを読み取る画面の ViewModel のテスト（Phase 5-4c）。
// ⚠️ 読み取りの失敗・形違いで 1 件も登録しない、重複は既定で外す、直したら重複を確かめ直す、を固める。
// 💡 読み取りは偽物（FakeShiftImageReader）。名前などはダミー。登録は本物の AppState（カレンダーへの書き出しは繋がない）
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:my_counter_app/app/undo.dart';
import 'package:my_counter_app/app/providers.dart';
import '../../support/household_harness.dart';
import 'package:my_counter_app/domain/shifts/shift_calendar_ocr.dart';
import 'package:my_counter_app/domain/shifts/shift_image_import.dart';
import 'package:my_counter_app/ui/core/command.dart';
import 'package:my_counter_app/ui/features/shifts/view_models/shift_image_import_view_model.dart';

import '../../support/fake_shift_image_reader.dart';
import '../../support/test_app.dart' show testClock;

ShiftReadResult readOf(List<Map<String, Object?>> shifts, {List<String> warnings = const []}) => parseShiftReadJson(
      jsonEncode({'personFound': true, 'shifts': shifts, 'warnings': warnings}),
      year: 2026,
      month: 11,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  final month = DateTime(2026, 11);
  final provider = shiftImageImportViewModelProvider(month);

  Future<(HouseholdHarness, ProviderContainer)> setup(FakeShiftImageReader reader, {bool withWorkplace = true}) async {
    final app = HouseholdHarness(clock: testClock);
    await app.ready;
    if (withWorkplace) {
      app.workplaces.add(Workplace(id: 'w1', name: 'カフェ', wagePeriods: [WagePeriod(hourlyWage: 1100)]));
    }
    final c = ProviderContainer(
      retry: noAutomaticRetry,
      overrides: [householdSessionProvider.overrideWithValue(app.session), shiftImageReaderProvider.overrideWithValue(reader)],
    );
    addTearDown(c.dispose);
    c.listen(provider, (_, _) {});
    await Future<void>.delayed(Duration.zero); // 端末の設定（キー・名前）の読み込み
    return (app, c);
  }

  ShiftImageImportViewModel vm(ProviderContainer c) => c.read(provider.notifier);

  void choose(ProviderContainer c) => vm(c).setImage(name: 'a.png', size: 10, bytes: Uint8List(10));

  group('画像を選ぶ', () {
    test('読めない形式・読み込めない・大きすぎる画像は理由を出し、前の画像のまま', () async {
      final (_, c) = await setup(FakeShiftImageReader());
      choose(c);
      final first = c.read(provider).image;
      expect(first, isNotNull);

      vm(c).setImage(name: 'a.heic', size: 10, bytes: Uint8List(10));
      expect(c.read(provider).command, const CommandState.failed('JPEG・PNG・WebP の画像を選んでください'));
      expect(c.read(provider).image, same(first));

      vm(c).setImage(name: 'a.jpg', size: 10, bytes: null);
      expect(c.read(provider).command.error, '画像を読み込めませんでした');

      // 8.5MB ＝ 8,912,896 バイト
      vm(c).setImage(name: 'a.webp', size: 8912896, bytes: Uint8List(1));
      expect(c.read(provider).command.error, '画像が大きすぎます（8.5MB）。8MB以下にしてください');
      expect(c.read(provider).image, same(first));

      // ちょうど 8MB は通る
      vm(c).setImage(name: 'b.JPEG', size: kMaxShiftImageBytes, bytes: Uint8List(2));
      expect(c.read(provider).command, CommandState.idle);
      expect(c.read(provider).image!.mimeType, 'image/jpeg');
    });

    test('勤務先が無い・画像が無い・この端末で読めないときは端末で読めない', () async {
      final (_, c) = await setup(FakeShiftImageReader(), withWorkplace: false);
      expect(c.read(provider).readyOnDevice, isFalse);
      choose(c);
      expect(c.read(provider).workplaceId, isNull);
      expect(c.read(provider).readyOnDevice, isFalse);

      final (_, c2) = await setup(FakeShiftImageReader(canReadOnDevice: false));
      choose(c2);
      expect(c2.read(provider).readyOnDevice, isFalse);
      expect(c2.read(provider).canReadOnDevice, isFalse);
    });

    test('年月の選択肢は今月の前後（先月〜再来月）。選んだ月が範囲外なら足す', () async {
      final (_, c) = await setup(FakeShiftImageReader());
      // 時計は 2026-12-18
      expect(c.read(provider).monthChoices,
          [DateTime(2026, 11), DateTime(2026, 12), DateTime(2027, 1), DateTime(2027, 2)]);
      vm(c).setMonth(DateTime(2026, 8, 20));
      expect(c.read(provider).month, DateTime(2026, 8));
      expect(c.read(provider).monthChoices.last, DateTime(2026, 8));
    });

    test('Gemini はキー・名前・勤務先・画像がそろうまで読めない', () async {
      final (_, c) = await setup(FakeShiftImageReader(hasKey: false));
      choose(c);
      expect(c.read(provider).readyWithGemini('テスト'), isFalse);
      final (_, c2) = await setup(FakeShiftImageReader());
      choose(c2);
      expect(c2.read(provider).readyWithGemini('  '), isFalse);
      expect(c2.read(provider).readyWithGemini('テスト'), isTrue);
    });
  });

  group('読み取り', () {
    test('端末で読んで何も無ければ、警告を理由に出す（無ければ「読み取れませんでした」）', () async {
      final reader = FakeShiftImageReader(
          onDevice: (y, m) => CalendarOcrResult(ShiftReadResult(const [], const ['日付の行が見つかりません', '時刻がありません']), y, m));
      final (_, c) = await setup(reader);
      choose(c);
      await vm(c).readOnDevice();
      expect(c.read(provider).command.error, '日付の行が見つかりません\n時刻がありません');
      expect(c.read(provider).candidates, isNull);

      reader.onDevice = (y, m) => CalendarOcrResult(const ShiftReadResult([], []), y, m);
      await vm(c).readOnDevice();
      expect(c.read(provider).command.error, 'シフトが読み取れませんでした');
    });

    test('端末で読んだ画面の月が違えば、その月に合わせる', () async {
      final reader = FakeShiftImageReader(
          onDevice: (y, m) => CalendarOcrResult(
              readOf([
                {'day': 5, 'start': '9:00', 'end': '17:00', 'breakMinutes': 0},
              ]),
              2026,
              12));
      final (_, c) = await setup(reader);
      choose(c);
      await vm(c).readOnDevice();
      expect(c.read(provider).month, DateTime(2026, 12));
      expect(c.read(provider).candidates, hasLength(1));
    });

    test('Gemini の形違いは「もう一度」、そのほかの失敗は理由つき。1 件も候補にしない', () async {
      final reader = FakeShiftImageReader(gemini: (p, y, m) => throw const FormatException('読み取り結果に shifts がありません'));
      final (_, c) = await setup(reader);
      choose(c);
      await vm(c).readWithGemini('テスト');
      expect(c.read(provider).command.error, '読み取り結果に shifts がありません。もう一度読み取ってください');
      expect(c.read(provider).candidates, isNull);

      reader.gemini = (p, y, m) => throw StateError('壊れた');
      await vm(c).readWithGemini('テスト');
      expect(c.read(provider).command.error, '読み取りに失敗しました（Bad state: 壊れた）');
      expect(c.read(provider).candidates, isNull);
    });

    test('読み取り中は「実行中」で、もう一度押しても走らせない', () async {
      final reader = FakeShiftImageReader(onDevice: (y, m) async {
        await Future<void>.delayed(const Duration(milliseconds: 10));
        return CalendarOcrResult(
            readOf([
              {'day': 5, 'start': '9:00', 'end': '17:00', 'breakMinutes': 0},
            ]),
            y,
            m);
      });
      final (_, c) = await setup(reader);
      choose(c);
      final first = vm(c).readOnDevice();
      expect(c.read(provider).reading, isTrue);
      await vm(c).readOnDevice();
      await first;
      expect(reader.calls, ['device:2026-11']);
      expect(c.read(provider).reading, isFalse);
    });
  });

  group('確認・修正・登録', () {
    Future<(HouseholdHarness, ProviderContainer)> reviewed(List<Map<String, Object?>> shifts) async {
      final (app, c) = await setup(FakeShiftImageReader(onDevice: (y, m) => CalendarOcrResult(readOf(shifts), y, m)));
      choose(c);
      await vm(c).readOnDevice();
      return (app, c);
    }

    test('登録済みと同じものは重複として外し、「すべて選ぶ」でも選ばない', () async {
      final app = HouseholdHarness(clock: testClock);
      await app.ready;
      final w = Workplace(id: 'w1', name: 'カフェ', wagePeriods: [WagePeriod(hourlyWage: 1100)]);
      app.workplaces.add(w);
      app.addShift(DateTime(2026, 11, 5),
          app.buildShiftFromWorkplace(w, DateTime(2026, 11, 5), DateTime(2026, 11, 5, 9), DateTime(2026, 11, 5, 17)));
      final c = ProviderContainer(retry: noAutomaticRetry, overrides: [
        householdSessionProvider.overrideWithValue(app.session),
        shiftImageReaderProvider.overrideWithValue(FakeShiftImageReader(
            onDevice: (y, m) => CalendarOcrResult(
                readOf([
                  {'day': 5, 'start': '9:00', 'end': '17:00', 'breakMinutes': 60},
                  {'day': 6, 'start': '9:00', 'end': '17:00', 'breakMinutes': 60},
                ]),
                y,
                m))),
      ]);
      addTearDown(c.dispose);
      c.listen(provider, (_, _) {});
      choose(c);
      await vm(c).readOnDevice();
      var rows = c.read(provider).candidates!;
      expect([for (final r in rows) (r.duplicate, r.selected)], [(true, false), (false, true)]);
      expect(c.read(provider).review!.chosen, 1);

      vm(c).clearSelection();
      expect(c.read(provider).review!.chosen, 0);
      expect(c.read(provider).review!.blocked, isTrue, reason: '1 件も選ばなければ登録できない');
      vm(c).selectAll();
      rows = c.read(provider).candidates!;
      expect([for (final r in rows) r.selected], [false, true]);

      expect(vm(c).register(), 1);
      expect(c.read(undoProvider)!.message, '1件のシフトを登録しました（重複1件は外しました）');
      expect(app.shifts['2026-11-05'], hasLength(1), reason: '重複は二重に入れない');
      expect(app.shifts['2026-11-06'], hasLength(1));
    });

    test('直すと日をまたぎ・休憩を整え、重複を確かめ直す', () async {
      final (app, c) = await reviewed([
        {'day': 5, 'start': '9:00', 'end': '17:00', 'breakMinutes': null},
        {'day': 6, 'start': '9:00', 'end': '17:00', 'breakMinutes': 60},
      ]);
      expect(c.read(provider).review!.missingBreak, 1);
      // 22:00〜1:30 に直す → 終わりは翌日。休憩 "45 " は 45 分
      vm(c).editCandidate(0,
          date: DateTime(2026, 11, 5), start: (hour: 22, minute: 0), end: (hour: 1, minute: 30), breakText: '45 ');
      var r = c.read(provider).candidates![0];
      expect((r.start, r.end, r.breakMinutes, r.overnight),
          (DateTime(2026, 11, 5, 22), DateTime(2026, 11, 6, 1, 30), 45, true));
      expect(c.read(provider).review!.missingBreak, 0);
      // 休憩が読めない・負なら空欄に戻す
      vm(c).editCandidate(0,
          date: DateTime(2026, 11, 5), start: (hour: 22, minute: 0), end: (hour: 1, minute: 30), breakText: '-5');
      expect(c.read(provider).candidates![0].breakMinutes, isNull);
      // 2 件目と同じ日・時間に直すと、2 件目が重複になる（候補どうし）
      vm(c).editCandidate(0,
          date: DateTime(2026, 11, 6), start: (hour: 9, minute: 0), end: (hour: 17, minute: 0), breakText: '60');
      final rows = c.read(provider).candidates!;
      expect([for (final x in rows) x.duplicate], [false, true]);
      expect(app.shifts, isEmpty, reason: '登録を押すまで何も保存しない');
    });

    test('空欄の休憩をまとめて入れる（読めない・負の値は何もしない）', () async {
      final (_, c) = await reviewed([
        {'day': 5, 'start': '9:00', 'end': '17:00', 'breakMinutes': null},
        {'day': 6, 'start': '9:00', 'end': '17:00', 'breakMinutes': 15},
      ]);
      vm(c).fillMissingBreaks('abc');
      vm(c).fillMissingBreaks('-1');
      expect(c.read(provider).candidates![0].breakMinutes, isNull);
      vm(c).fillMissingBreaks(' 30');
      expect([for (final r in c.read(provider).candidates!) r.breakMinutes], [30, 15]);
    });

    test('時給が無い・休憩が空欄なら登録しない（null を返し、何も保存しない）', () async {
      final (app, c) = await reviewed([
        {'day': 5, 'start': '9:00', 'end': '17:00', 'breakMinutes': null},
      ]);
      expect(vm(c).register(), isNull);
      expect(app.shifts, isEmpty);
    });

    test('読み取りに戻ると候補を捨て、画像・年月・勤務先はそのまま', () async {
      final (_, c) = await reviewed([
        {'day': 5, 'start': '9:00', 'end': '17:00', 'breakMinutes': 0},
      ]);
      final image = c.read(provider).image;
      vm(c).backToInput();
      final s = c.read(provider);
      expect(s.candidates, isNull);
      expect(s.review, isNull);
      expect(s.image, same(image));
      expect((s.month, s.workplaceId), (month, 'w1'));
    });

    test('登録の取り消しは登録したものだけ消す', () async {
      final (app, c) = await reviewed([
        {'day': 5, 'start': '9:00', 'end': '17:00', 'breakMinutes': 0},
        {'day': 7, 'start': '18:00', 'end': '23:00', 'breakMinutes': 0},
      ]);
      expect(vm(c).register(), 2);
      expect(app.shifts.keys.toSet(), {'2026-11-05', '2026-11-07'});
      expect(app.shifts['2026-11-07']!.single.hourlyWage, 1100);
      final undo = c.read(undoProvider.notifier), offer = c.read(undoProvider)!;
      expect(undo.undo(offer), isNull);
      expect(app.shifts, isEmpty);
      expect(undo.undo(offer), UndoNotifier.changedSince, reason: '2 回押しても何も起きない');
      expect(app.shifts, isEmpty);
    });
  });
}
