// 💡 動作の記録（Phase 7g）。確かめること: 種類・結果・時刻・件数だけを残す／同じ日の同じ結果はまとめる／300 件・30 日まで／
//   読めない記録・書けない端末でも、家計データの読込・保存を止めない／バックアップ・ドライブに入らない
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/app/event_log.dart';
import 'package:my_counter_app/app/household_session.dart';
import 'package:my_counter_app/data/services/key_value_store.dart';
import 'package:my_counter_app/domain/household/household_codec.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../save_paths_test.dart' show install;

typedef _Line = (LogKind, LogResult, int times, int count);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late DateTime now;
  late Map<String, Object> disk;
  setUp(() {
    now = DateTime(2026, 12, 23, 10);
    disk = {};
    SharedPreferences.setMockInitialValues({});
  });

  EventLog open() => EventLog((k, v) async => disk[k] = v, clock: () => now)..load(_Values(disk));
  List<_Line> lines(EventLog log) => [for (final e in log.entries) (e.kind, e.result, e.times, e.count)];

  group('まとめ方', () {
    test('同じ日の同じ結果は 1 行にする（間にほかの種類が入っても）', () {
      final log = open();
      for (var i = 0; i < 5; i++) {
        log.add(LogKind.drive, LogResult.ok);
        now = now.add(const Duration(minutes: 1));
        log.add(LogKind.mail, LogResult.ok);
        now = now.add(const Duration(minutes: 1));
      }
      expect(lines(log), [(LogKind.drive, LogResult.ok, 5, 0), (LogKind.mail, LogResult.ok, 5, 0)]);
      expect(log.entries.first.from, DateTime(2026, 12, 23, 10));
      expect(log.entries.first.to, DateTime(2026, 12, 23, 10, 8));
    });

    test('結果が変わったら分ける。戻った後は、新しい行から', () {
      final log = open();
      for (final r in [LogResult.ok, LogResult.ok, LogResult.network, LogResult.network, LogResult.ok]) {
        log.add(LogKind.drive, r);
      }
      expect(lines(log), [
        (LogKind.drive, LogResult.ok, 2, 0),
        (LogKind.drive, LogResult.network, 2, 0),
        (LogKind.drive, LogResult.ok, 1, 0),
      ]);
    });

    test('件数のあるものは、いつ何件だったかが分かるように、まとめない', () {
      final log = open();
      for (final n in [0, 3, 3, 0]) {
        log.add(LogKind.mail, LogResult.ok, count: n);
      }
      expect([for (final e in log.entries) e.count], [0, 3, 3, 0]);
    });

    test('日が変わったら・時計が戻っていたら、分ける', () {
      final log = open();
      now = DateTime(2026, 12, 23, 23, 59);
      log.add(LogKind.drive, LogResult.ok);
      now = DateTime(2026, 12, 24, 0, 1);
      log.add(LogKind.drive, LogResult.ok);
      now = DateTime(2026, 12, 24, 0, 0);
      log.add(LogKind.drive, LogResult.ok);
      expect([for (final e in log.entries) e.times], [1, 1, 1]);
    });
  });

  test('300 件まで（古いものから消す）・30 日まで', () {
    final log = open();
    for (var i = 0; i < 305; i++) {
      log.add(LogKind.mail, LogResult.ok, count: i + 1);
    }
    expect(log.entries.length, 300);
    expect((log.entries.first.count, log.entries.last.count), (6, 305));
    now = now.add(const Duration(days: 30));
    log.add(LogKind.startup, LogResult.ok);
    expect(log.entries.length, 301 - 1, reason: 'ちょうど 30 日前は残る');
    now = now.add(const Duration(seconds: 1));
    log.add(LogKind.startup, LogResult.failed);
    expect(lines(log), [(LogKind.startup, LogResult.ok, 1, 0), (LogKind.startup, LogResult.failed, 1, 0)]);
    // 開き直したときも、古いものは出さない
    now = now.add(const Duration(days: 31));
    expect(open().entries, isEmpty);
  });

  test('保存して読み直すと同じ。種類・結果・時刻・件数のほかは何も残さない', () {
    final log = open()
      ..add(LogKind.mail, LogResult.ok, count: 3)
      ..add(LogKind.drive, LogResult.conflict);
    now = now.add(const Duration(minutes: 2));
    log.add(LogKind.drive, LogResult.conflict);
    expect(open().entries, log.entries);
    final stored = jsonDecode(disk[EventLog.kKey]! as String) as List;
    expect({for (final e in stored) ...(e as Map).keys}, {'kind', 'result', 'from', 'to', 'times', 'count'});
  });

  test('読めない記録・知らない種類は飛ばす（起動を止めない）', () {
    for (final broken in ['{', 'null', '3', '{}']) {
      disk[EventLog.kKey] = broken;
      expect(open().entries, isEmpty, reason: broken);
    }
    disk[EventLog.kKey] = jsonEncode([
      7,
      {'kind': 'newKind', 'result': 'ok', 'from': '2026-12-23T09:00:00.000'},
      {'kind': 'mail', 'result': 'newResult', 'from': '2026-12-23T09:00:00.000'},
      {'kind': 'mail', 'result': 'ok', 'from': 'x'},
      {'kind': 'mail', 'result': 'ok', 'from': '2026-12-23T09:00:00.000', 'times': 'x', 'count': -4},
    ]);
    expect(lines(open()), [(LogKind.mail, LogResult.ok, 1, 0)]);
  });

  test('消すと、端末からも消える', () {
    final log = open()..add(LogKind.mail, LogResult.ok);
    log.clear();
    expect(log.entries, isEmpty);
    expect(open().entries, isEmpty);
  });

  group('家計データの読込・保存', () {
    Future<HouseholdSession> boot() async {
      SharedPreferences.resetStatic();
      final s = HouseholdSession(clock: () => now);
      try {
        await s.load();
      } catch (_) {}
      return s;
    }

    test('起動・復元・保存の失敗と復旧を記録し、開き直しても残る', () async {
      final s = await boot();
      await s.importJson(s.exportJson());
      await expectLater(s.importJson('{'), throwsA(anything));
      final d = await install();
      d.crashed = true;
      s.balanceRepository.updateBalance(900);
      await s.store.drain();
      s.balanceRepository.updateBalance(901); // 失敗が続いても 1 回
      await s.store.drain();
      d.heal();
      expect(await s.retryStorage(), true);
      final expected = [
        (LogKind.startup, LogResult.ok, 1, 0),
        (LogKind.restore, LogResult.ok, 1, 0),
        (LogKind.restore, LogResult.failed, 1, 0),
        (LogKind.save, LogResult.failed, 1, 0),
        (LogKind.save, LogResult.recovered, 1, 0),
      ];
      expect(lines(s.eventLog), expected);
      await pumpEventQueue();
      final again = await boot();
      expect(lines(again.eventLog), [
        ...expected.skip(1).toList()..insert(0, (LogKind.startup, LogResult.ok, 2, 0)),
      ]);
      expect(again.store.state.currentBalance, 901);
    });

    test('家計データを読めなかった起動も残り、診断に出る（値は出さない）', () async {
      SharedPreferences.setMockInitialValues({'saved_balance': 123456, 'saved_payments': '壊れた文字'});
      final s = await boot();
      expect(s.isLoaded, false);
      expect(lines(s.eventLog), [(LogKind.startup, LogResult.failed, 1, 0)]);
      final text = await s.startupDiagnosis();
      expect(text, contains('2026-12-23 10:00 アプリの起動: できませんでした'));
      expect(text, isNot(anyOf(contains('123456'), contains('壊れた文字'))));
    });

    test('記録を書けない端末でも、家計データは保存できる', () async {
      SharedPreferences.resetStatic();
      final s = HouseholdSession(clock: () => now, storage: const _NoLog());
      await s.load();
      s.balanceRepository.updateBalance(777);
      await s.store.drain();
      expect(s.store.storageIssue, isNull);
      expect((await boot()).store.state.currentBalance, 777);
    });

    test('バックアップ・家計データのキーに入らない', () async {
      final s = await boot();
      expect(s.exportJson(), isNot(contains('アプリの起動')));
      expect(s.exportJson(), isNot(contains('startup')));
      expect(HouseholdCodec.storageKeys, isNot(contains(EventLog.kKey)));
      expect(EventLog.kKey, startsWith('local_'));
    });
  });
}

class _Values implements StoredValues {
  _Values(this.m);
  final Map<String, Object> m;
  @override
  String? getString(String key) => m[key] as String?;
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

/// 記録のキーだけ書けない端末の保存
class _NoLog extends KeyValueStore {
  const _NoLog();
  @override
  Future<KeyValueSession> open() async => _NoLogSession(await SharedPreferences.getInstance());
}

class _NoLogSession extends KeyValueSession {
  _NoLogSession(super.prefs);
  @override
  Future<void> put(String key, Object value) =>
      key == EventLog.kKey ? Future.error(StateError('容量が足りません')) : super.put(key, value);
}
