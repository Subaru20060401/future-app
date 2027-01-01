// 💡 シフト表の画像の読み取りの偽物（shiftImageReaderProvider を差し替える）。ネットワークにも OCR にも出ない。
//   返す結果は domain の検証（parseShiftReadJson）を通したものをテストで作って渡す。
import 'dart:async';
import 'dart:typed_data';

import 'package:my_counter_app/app/shift_image_reader.dart';
import 'package:my_counter_app/domain/shifts/shift_calendar_ocr.dart';
import 'package:my_counter_app/domain/shifts/shift_image_import.dart';

class FakeShiftImageReader implements ShiftImageReader {
  FakeShiftImageReader({this.canReadOnDevice = true, this.hasKey = true, this.savedName, this.onDevice, this.gemini});

  @override
  final bool canReadOnDevice;

  bool hasKey;
  String? savedName;

  /// この端末の中で読んだときの結果（例外を投げてもよい）
  FutureOr<CalendarOcrResult> Function(int year, int month)? onDevice;

  /// Gemini で読んだときの結果（例外を投げてもよい）
  FutureOr<ShiftReadResult> Function(String person, int year, int month)? gemini;

  /// 呼ばれた順の記録（'device:2026-11'・'gemini:名前:2026-11'・'remember:名前'）
  final calls = <String>[];

  @override
  Future<bool> hasGeminiKey() async => hasKey;

  String model = 'gemini-2.5-flash';

  @override
  Future<String> geminiModel() async => model;

  @override
  Future<CalendarOcrResult> readOnDevice(Uint8List bytes, {required int year, required int month}) async {
    calls.add('device:$year-$month');
    return onDevice!(year, month);
  }

  @override
  Future<ShiftReadResult> readWithGemini({
    required Uint8List bytes,
    required String mimeType,
    required String personName,
    required int year,
    required int month,
  }) async {
    calls.add('gemini:$personName:$year-$month');
    return gemini!(personName, year, month);
  }

  @override
  Future<String?> personName() async => savedName;

  @override
  Future<void> rememberPersonName(String name) async {
    calls.add('remember:$name');
    savedName = name;
  }
}
