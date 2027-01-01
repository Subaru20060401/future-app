import 'dart:async';

import 'package:http/http.dart' as http;

/// 返事が無いまま待ち続けない通信（Phase 6d）。
/// ⚠️ ブラウザの通信は、電波が切れかけていると、失敗もせずに止まったままになることがある。自動の同期は同じ種類を 1 本しか
///   動かさないので、止まったままだと、画面を開き直すまで二度と更新されない。
class TimeoutClient extends http.BaseClient {
  TimeoutClient(this._inner, {this.limit = const Duration(seconds: 30)});
  final http.Client _inner;

  /// 返事が始まるまで・本文の続きが届くまでの待ち時間
  final Duration limit;

  // 💡 返事は送り終えてから始まる。大きい中身（ドライブへの保存）は、遅い回線でも送り終えられるように長く待つ（毎秒 10 KB を見込む）
  Duration _limitOf(http.BaseRequest r) => limit + Duration(seconds: (r.contentLength ?? 0) ~/ 10240);

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final r = await _inner.send(request).timeout(_limitOf(request));
    return http.StreamedResponse(
      r.stream.timeout(limit),
      r.statusCode,
      contentLength: r.contentLength,
      request: r.request,
      headers: r.headers,
      isRedirect: r.isRedirect,
      persistentConnection: r.persistentConnection,
      reasonPhrase: r.reasonPhrase,
    );
  }

  @override
  void close() => _inner.close();
}
