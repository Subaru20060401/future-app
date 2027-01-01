// 💡 web/ocr.js の pocketOcrDigits を呼ぶ（tesseract.js で数字と「:」を位置つきで読む）。
//   返すのは web/ocr.js の JSON（{w, h, words: [{t, x0, y0, x1, y1}]}）をそのまま。読み方は domain の OcrPage.fromJson
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

@JS('pocketOcrDigits')
external JSPromise<JSString> _pocketOcrDigits(JSUint8Array bytes);

bool get ocrDigitsAvailable => globalContext.has('pocketOcrDigits');

Future<String> ocrDigitsJson(Uint8List bytes) async => (await _pocketOcrDigits(bytes.toJS).toDart).toDart;
