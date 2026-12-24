// 返事の無い通信を打ち切る（Phase 6d）。止まったままだと、自動の同期が二度と動かない
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:googleapis/calendar/v3.dart' show DetailedApiRequestError;
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:my_counter_app/app/sync/sync_status.dart';
import 'package:my_counter_app/data/services/google/calendar_api.dart' show isAlreadyGone;
import 'package:my_counter_app/data/services/google/timeout_client.dart';

void main() {
  const limit = Duration(milliseconds: 50);
  final uri = Uri.parse('https://example.com/');

  test('返事が来なければ、通信の失敗として終わる（自動で試し直すもの）', () async {
    final c = TimeoutClient(MockClient((_) => Completer<http.Response>().future), limit: limit);
    final e = await c.get(uri).then<Object?>((_) => null, onError: (Object e) => e);
    expect(e, isA<TimeoutException>());
    expect(classifySyncError('$e'), SyncFailure.network);
  });

  test('本文の途中で止まっても終わる', () async {
    final body = StreamController<List<int>>()..add([65]);
    addTearDown(body.close);
    final c = TimeoutClient(MockClient.streaming((_, _) async => http.StreamedResponse(body.stream, 200)), limit: limit);
    await expectLater(c.get(uri), throwsA(isA<TimeoutException>()));
  });

  test('届いたものは、そのまま渡す（状態・見出し・日本語の本文）', () async {
    final c = TimeoutClient(MockClient((r) async => http.Response('{"a":"残高"}', 403,
        request: r, headers: {'content-type': 'application/json; charset=utf-8'}, reasonPhrase: 'Forbidden')));
    final r = await c.post(uri, body: 'x');
    expect((r.statusCode, r.body, r.reasonPhrase, r.request?.method), (403, '{"a":"残高"}', 'Forbidden', 'POST'));
  });

  // 返事は送り終えてから始まる。遅い回線で大きい中身を送っている途中に打ち切ると、いつまでもドライブに保存できない
  test('大きい中身を送るときは、送り終えるまで長く待つ', () async {
    final slow = MockClient((_) => Future.delayed(limit * 4, () => http.Response('ok', 200)));
    final c = TimeoutClient(slow, limit: limit);
    await expectLater(c.post(uri, body: 'x' * 1000), throwsA(isA<TimeoutException>()));
    expect((await c.post(uri, body: 'x' * 20480)).body, 'ok'); // 20 KB → 2 秒足す
  });

  test('予定を消したときの「もう無い」（404・410）は、消せたのと同じ', () {
    expect([for (final s in [404, 410, 403, 500]) isAlreadyGone(DetailedApiRequestError(s, ''))], [true, true, false, false]);
    expect(isAlreadyGone(TimeoutException('')), false);
  });
}
