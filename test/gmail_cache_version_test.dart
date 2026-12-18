// 💡 解析キャッシュの番号を上げたとき、前の番号のキャッシュを端末に残さない（localStorage の容量を取るだけなので）。
// ⚠️ GmailService は 1 つしか無く、キャッシュを読み込むのは最初の 1 回だけ。読み込みを確かめるため、このファイルは別に分けた
//   （ほかのテストの setUp の clearCache で「読み込み済み」になると、読み込み時の掃除が走らない）
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:my_counter_app/gmail_service.dart';

const oldKey = 'saved_gmail_msg_cache_v1';
const currentKey = 'saved_gmail_msg_cache_v2';

Map<String, Object> signedIn() => {
      'saved_google_access_token': 'test-token',
      // トークンの期限は実時刻で判定されるので、十分先の固定の日時にする（実時刻を読まない）
      'saved_google_token_expiry': DateTime.utc(2099).toIso8601String(),
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final service = GmailService.instance;
  http.Response empty(http.Request _) => http.Response(jsonEncode({}), 200,
      headers: {'content-type': 'application/json; charset=utf-8'});

  test('最初の読み込みで前の番号のキャッシュを消し、今の番号のキャッシュは残す', () async {
    SharedPreferences.setMockInitialValues({
      ...signedIn(),
      oldKey: jsonEncode({'old': {'t': 0}}),
      currentKey: '{}',
    });
    final client = MockClient((r) async => empty(r));
    final result = await http.runWithClient(() => service.fetchCardPayments(), () => client);
    expect(result, isEmpty);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.containsKey(oldKey), isFalse);
    expect(prefs.getString(currentKey), '{}');
  });

  test('取り込み直す（clearCache）でも前の番号のキャッシュを消す', () async {
    SharedPreferences.setMockInitialValues({oldKey: '{}', currentKey: '{}'});
    await service.clearCache();
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.containsKey(oldKey), isFalse);
    expect(prefs.containsKey(currentKey), isFalse);
  });
}
