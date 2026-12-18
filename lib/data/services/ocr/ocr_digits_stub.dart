import 'dart:typed_data';

bool get ocrDigitsAvailable => false;

Future<String> ocrDigitsJson(Uint8List bytes) =>
    throw UnsupportedError('この端末では画像の読み取りに対応していません（Web版で使ってください）');
