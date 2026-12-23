// 💡 廃止した「メールから予定を探す」のデータの扱い（2026-12、設計 §13 Q5）。
//   既存のデータは消さず、読み書き・書き出しの対象外にする。登録済みの予定・シフトは残す。
//   ⚠️ 戻すと（HouseholdCodec.toStorage などに足すと）、端末に残っている提案の記録を空の値で上書きしてしまう。
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'support/household_harness.dart';
import 'support/test_app.dart';

/// 書き込み・削除したキーを記録するストア
class RecordingStore extends InMemorySharedPreferencesStore {
  RecordingStore(Map<String, Object> data) : super.withData(data);
  final touched = <String>[];

  @override
  Future<bool> setValue(String valueType, String key, Object value) {
    touched.add(key);
    return super.setValue(valueType, key, value);
  }

  @override
  Future<bool> remove(String key) {
    touched.add(key);
    return super.remove(key);
  }

  @override
  Future<bool> clear() {
    touched.add('（全消去）');
    return super.clear();
  }
}

// 廃止した機能が端末に残した値（形は以前の版のもの。新しい版は中身を読まないので架空の値でよい）
const legacy = {
  'flutter.saved_schedule_suggestions':
      '[{"id":"sg1","status":"approved","title":"説明会","targetRef":"ev-1"}]',
  'flutter.saved_mail_entity_links': '[{"accountKey":"g1","entityKey":"r1","targetRef":"ev-1"}]',
  'flutter.local_mail_schedule_rules': '{"v":1}',
  'flutter.local_mail_schedule_scan_at': '{"g1":"2026-12-01T09:00:00.000"}',
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final event = EventData(
    id: 'ev-1',
    title: '説明会',
    start: DateTime(2026, 12, 24, 14),
    end: DateTime(2026, 12, 24, 15),
  );

  /// 以前の版で「提案を承認して登録した予定」があり、提案の記録も残っている端末
  Future<RecordingStore> legacyDevice() async {
    SharedPreferences.setMockInitialValues({});
    final before = HouseholdHarness(clock: testClock);
    await before.ready;
    before.upsertEvent(event);
    await before.saveData();
    final saved = await SharedPreferencesStorePlatform.instance.getAll();
    final store = RecordingStore({...saved, ...legacy});
    SharedPreferencesStorePlatform.instance = store;
    return store;
  }

  Future<Map<String, Object>> legacyValues() async {
    final all = await SharedPreferencesStorePlatform.instance.getAll();
    return {for (final k in legacy.keys) if (all[k] != null) k: all[k]!};
  }

  test('廃止したキーの一覧は保存のキーと重ならない', () {
    expect(HouseholdHarness.kRetiredKeys, hasLength(4));
    expect(legacy.keys, [for (final k in HouseholdHarness.kRetiredKeys) 'flutter.$k']);
  });

  test('起動・保存では廃止したキーを書かず・消さず、値はそのまま残る', () async {
    final store = await legacyDevice();
    final app = await reloadApp(kTestNow);
    app.upsertEvent(EventData(id: 'ev-2', title: '別の予定', start: DateTime(2026, 12, 25, 10)));
    await app.saveData();
    await settle();

    expect(store.touched.where((k) => legacy.containsKey(k)), isEmpty);
    expect(store.touched, isNot(contains('（全消去）')));
    expect(await legacyValues(), legacy);
  });

  test('登録済みの予定は残る（提案の記録と独立している）', () async {
    await legacyDevice();
    final app = await reloadApp(kTestNow);
    final all = [for (final l in app.events.values) ...l];
    expect(all.map((e) => e.id), ['ev-1']);
    expect(all.single.title, '説明会');
  });

  test('書き出し（バックアップ・ドライブ同期）に提案の記録を含めない', () async {
    await legacyDevice();
    final app = await reloadApp(kTestNow);
    final map = jsonDecode(app.exportJson()) as Map<String, dynamic>;
    expect(map.containsKey('scheduleSuggestions'), isFalse);
    expect(map.containsKey('mailEntityLinks'), isFalse);
    expect(app.exportJson(), isNot(contains('説明会","targetRef')));
  });

  test('以前の版のバックアップ（提案の記録入り）を取り込める。提案の記録は無視し、端末の値も変えない', () async {
    final store = await legacyDevice();
    final app = await reloadApp(kTestNow);
    // 以前の版の書き出しに見立てる: いまの書き出しに提案の記録を足したもの
    final old = jsonDecode(app.exportJson()) as Map<String, dynamic>;
    old['scheduleSuggestions'] = [
      {'id': 'sg9', 'status': 'pending', 'title': '面接'},
    ];
    old['mailEntityLinks'] = [
      {'accountKey': 'g1', 'entityKey': 'r9', 'targetRef': ''},
    ];
    old['currentBalance'] = 12345;
    store.touched.clear();

    await app.importJson(jsonEncode(old));
    await settle();

    expect(app.currentBalance, 12345, reason: 'ほかの項目はふつうに取り込む');
    expect([for (final l in app.events.values) ...l].map((e) => e.id), ['ev-1']);
    expect(store.touched.where((k) => legacy.containsKey(k)), isEmpty);
    expect(await legacyValues(), legacy);
    final again = jsonDecode(app.exportJson()) as Map<String, dynamic>;
    expect(again.containsKey('scheduleSuggestions'), isFalse);
  });

  test('ホームの確認待ちに提案を出さない', () async {
    await legacyDevice();
    final app = await reloadApp(kTestNow);
    expect(app.homeNotices.map((n) => n.title).where((t) => t.contains('説明会')), isEmpty);
  });
}
