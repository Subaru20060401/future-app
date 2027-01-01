// 💡 Gemini（シフトの画像の読み取り）の API キーとモデルの設定（Phase 5-7c-2。設定のシートから分けた）。
//   ⚠️ キーは状態に持たない・画面へ返さない（有無だけ）。既定でメモリのみ、「この端末に保存」のときだけ端末に残す。
//     保存キーは local_ 始まりで、書き出し・ドライブ同期・診断に含めない（GeminiClient）
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../gemini_client.dart';

@immutable
class GeminiSettings {
  const GeminiSettings({required this.hasKey, required this.keySaved, required this.model});

  /// キーが入っているか（キーそのものは持たない）
  final bool hasKey;

  /// キーをこの端末に保存しているか
  final bool keySaved;
  final String model;

  @override
  bool operator ==(Object other) =>
      other is GeminiSettings && other.hasKey == hasKey && other.keySaved == keySaved && other.model == model;

  @override
  int get hashCode => Object.hash(hasKey, keySaved, model);
}

/// Gemini の窓口（テストでは通信の偽物を入れる: GeminiClient.clientFactory）
final geminiClientProvider = Provider<GeminiClient>((ref) => GeminiClient.instance);

final geminiSettingsProvider =
    NotifierProvider<GeminiSettingsNotifier, GeminiSettings>(GeminiSettingsNotifier.new);

class GeminiSettingsNotifier extends Notifier<GeminiSettings> {
  GeminiClient get _client => ref.read(geminiClientProvider);

  GeminiSettings _current() =>
      GeminiSettings(hasKey: _client.hasKey, keySaved: _client.keySaved, model: _client.model);

  @override
  GeminiSettings build() => _current();

  /// 端末に保存した設定を読む（読み終えていれば何もしない）
  Future<GeminiSettings> load() async {
    await _client.load();
    return state = _current();
  }

  /// [key] が空ならキーは変えない（保存のオン・オフだけ変わったら、今のキーで保存し直す）。
  /// ⚠️ 端末に保存できなければ例外（GeminiException）。状態は実際の値にそろえてから知らせる
  Future<void> save({required String key, required bool remember, required String model}) => _apply(() async {
        if (key.trim().isNotEmpty) {
          await _client.setKey(key, remember: remember);
        } else if (_client.hasKey && remember != _client.keySaved) {
          await _client.setKey(_client.currentKeyForResave, remember: remember);
        }
        await _client.setModel(model);
      });

  /// ⚠️ 端末から消せなければ例外（GeminiException）
  Future<void> clearKey() => _apply(_client.clearKey);

  Future<void> _apply(Future<void> Function() change) async {
    try {
      await change();
    } finally {
      state = _current();
    }
  }

  /// このキーで使えるモデルの一覧。[key] を入力していれば、先にそのキーにする。
  /// ⚠️ 失敗は例外（GeminiException。文言は画面にそのまま出す）
  Future<List<String>> listModels({required String key, required bool remember}) async {
    if (key.trim().isNotEmpty) {
      await _apply(() => _client.setKey(key, remember: remember));
    }
    return _client.listModels();
  }
}
