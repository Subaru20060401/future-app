// 💡 シフト表の画像の読み取りの窓口（Phase 5-4c）。画面の ViewModel はここだけを通して読む（テストでは偽物に差し替える）。
//   ・この端末の中で読む（カレンダー形式の画面。Web 版だけ。画像はどこにも送らない）
//   ・Gemini で読む（本人の API キー。画像と名前・年月だけを送る）
//   ・読み取る人の名前（表の中の自分の名前。端末にだけ残す。local_ 始まり＝書き出し・同期に含めない）
// ⚠️ 読み取った結果は domain の検証（parseShiftReadJson / parseShiftCalendarOcr）を通したものだけを返す。
//   形が違えば FormatException（＝1 件も登録しない）。Gemini の失敗は ShiftReadFailure（理由の文言つき）にして返す
//   （ViewModel が Gemini の型を知らなくて済むように）。
import 'dart:typed_data';

import '../data/services/key_value_store.dart';
import '../data/services/ocr/ocr_digits.dart';
import '../domain/shifts/shift_calendar_ocr.dart';
import '../domain/shifts/shift_image_import.dart';
import '../gemini_client.dart';

/// 読み取りに失敗した（[message] は画面にそのまま出す理由）
class ShiftReadFailure implements Exception {
  const ShiftReadFailure(this.message);

  final String message;

  @override
  String toString() => message;
}

abstract interface class ShiftImageReader {
  /// この端末の中で読めるか（Web 版だけ）
  bool get canReadOnDevice;

  /// Gemini の API キーが入っているか（端末に保存したキーを読んでから答える）
  Future<bool> hasGeminiKey();

  /// Gemini で使うモデルの名前（設定の画面に出す）
  Future<String> geminiModel();

  /// この端末の中で読む（カレンダー形式の画面）
  Future<CalendarOcrResult> readOnDevice(Uint8List bytes, {required int year, required int month});

  /// Gemini で読む。失敗は ShiftReadFailure（理由の文言つき）か FormatException（形が違う）
  Future<ShiftReadResult> readWithGemini({
    required Uint8List bytes,
    required String mimeType,
    required String personName,
    required int year,
    required int month,
  });

  /// 前に使った読み取る人の名前（無ければ null）
  Future<String?> personName();

  /// 読み取る人の名前を覚える（残せなくても読み取りは続ける）
  Future<void> rememberPersonName(String name);
}

class DefaultShiftImageReader implements ShiftImageReader {
  const DefaultShiftImageReader({this.storage = const KeyValueStore()});

  final KeyValueStore storage;

  // ⚠️ 同期しない（saved_ で始めない）。以前と同じキー
  static const String _kPerson = 'local_shift_person_name';

  @override
  bool get canReadOnDevice => ocrDigitsAvailable;

  @override
  Future<bool> hasGeminiKey() async {
    await GeminiClient.instance.load();
    return GeminiClient.instance.hasKey;
  }

  @override
  Future<String> geminiModel() async {
    await GeminiClient.instance.load();
    return GeminiClient.instance.model;
  }

  @override
  Future<CalendarOcrResult> readOnDevice(Uint8List bytes, {required int year, required int month}) async =>
      parseShiftCalendarOcr(OcrPage.fromJson(await ocrDigitsJson(bytes)), year: year, month: month);

  @override
  Future<ShiftReadResult> readWithGemini({
    required Uint8List bytes,
    required String mimeType,
    required String personName,
    required int year,
    required int month,
  }) async {
    final String raw;
    try {
      raw = await GeminiClient.instance.readShiftImage(
        bytes: bytes,
        mimeType: mimeType,
        personName: personName,
        year: year,
        month: month,
      );
    } on GeminiException catch (e) {
      throw ShiftReadFailure(e.message);
    }
    return parseShiftReadJson(raw, year: year, month: month);
  }

  @override
  Future<String?> personName() async {
    try {
      return (await storage.open()).getString(_kPerson);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> rememberPersonName(String name) async {
    try {
      await (await storage.open()).tryPut(_kPerson, name);
    } catch (_) {}
  }
}
