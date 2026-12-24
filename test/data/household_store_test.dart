// 💡 保存の仕組み（lib/data/stores）を AppState を通さずに試す（Phase 4-4。設計 §15 A1「各部品は単体でテストする」）。
//   AppState を通した保存・取り込みの試験は storage_recovery_test・save_paths_test・import_lock_test にある。
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:my_counter_app/data/stores/household_store.dart';

import '../support/failing_prefs.dart';

String f(String k) => 'flutter.$k';

Future<CountingPrefsStore> useStore([Map<String, Object> data = const {}]) => useCountingStore(data);

void main() {
  final t = DateTime(2026, 12, 18, 10);
  late int notified;
  HouseholdStore newStore() => HouseholdStore(clock: () => t, onChanged: () => notified++)..markLoaded();
  setUp(() => notified = 0);

  group('変更時刻（issueStamp）', () {
    test('時計が同じ値を返しても必ず増える', () {
      final store = newStore();
      final a = store.issueStamp();
      final b = store.issueStamp();
      expect(a, t);
      expect(b, t.add(const Duration(microseconds: 1)));
      expect(store.issueStamp().isAfter(b), isTrue);
    });

    test('時計が戻っても前の値より後になる', () {
      var now = t;
      final store = HouseholdStore(clock: () => now, onChanged: () {})..markLoaded();
      final a = store.issueStamp();
      now = t.subtract(const Duration(hours: 1));
      expect(store.issueStamp().isAfter(a), isTrue);
    });
  });

  group('保存の列', () {
    test('一時保存 → 全キー → 保存した印 → 一時保存と復旧点を消す、の順に書く', () async {
      final s = await useStore();
      final store = newStore();
      await store.write({'saved_a': 'x', 'saved_n': 3, 'saved_l': ['p', 'q'], 'saved_b': true});
      expect(s.keys, [
        f(PersistenceEngine.kPendingWriteKey),
        f('saved_a'), f('saved_n'), f('saved_l'), f('saved_b'),
        // 💡 ほかのタブに「保存した」と知らせる印（Phase 6a）。全部のキーの後・一時保存を消す前に書く
        f(TabCoordinator.kRevisionKey),
        '-${f(PersistenceEngine.kPendingWriteKey)}',
        '-${f(PersistenceEngine.kRestorePointKey)}',
      ]);
      final all = await s.getAll();
      expect(all[f('saved_l')], ['p', 'q']);
      expect(all.containsKey(f(PersistenceEngine.kPendingWriteKey)), isFalse);
      expect(store.storageIssue, isNull);
    });

    test('書いている間に頼まれた保存は 1 回にまとめ、新しい値を書く。完了は後ろの保存が終わってから', () async {
      final s = await useStore();
      final store = newStore();
      final first = store.write({'saved_a': '1'});
      final second = store.write({'saved_a': '2'});
      final third = store.write({'saved_a': '3', 'saved_b': 'b'});
      await first;
      // 💡 1 回目が完了した時点で、後ろに並んだ保存（まとめた 2・3 回目）も端末に入っている
      expect((await s.getAll())[f('saved_a')], '3');
      await Future.wait([second, third]);
      // 1 回目（1）と、まとめた 2 回目（3・b）の 2 回だけ
      expect(s.keys.where((k) => k == f(PersistenceEngine.kPendingWriteKey)), hasLength(2));
      expect((await s.getAll())[f('saved_a')], '3');
      expect((await s.getAll())[f('saved_b')], 'b');
    });

    test('一時保存が書けなければ既存のキーを書き換えない。保存の失敗になり、次の成功で戻る', () async {
      final s = await useStore({'saved_a': 'old'});
      final store = newStore();
      s.failFrom = 0;
      await expectLater(store.write({'saved_a': 'new'}), throwsA(isA<StorageWriteFailure>()));
      expect((await s.getAll())[f('saved_a')], 'old');
      expect(store.storageIssue, StorageIssue.saveFailed);
      expect(store.uploadsBlocked, isFalse); // 保存の失敗だけなら、端末には整った状態が残っている
      expect(notified, 1);
      s.failFrom = null;
      await store.write({'saved_a': 'new'});
      expect(store.storageIssue, isNull);
      expect(notified, 2);
    });

    test('false を返す保存も失敗として扱う（一時保存が false → 上書きしない）', () async {
      final s = await useStore({'saved_a': 'old'});
      final store = newStore();
      s.falseOnSet = {f(PersistenceEngine.kPendingWriteKey)};
      await expectLater(store.write({'saved_a': 'new'}), throwsA(isA<StorageWriteFailure>()));
      expect((await s.getAll())[f('saved_a')], 'old');
    });

    test('一時保存が書けないとき、空きを作る処理を 1 回だけ呼んでやり直す', () async {
      final s = await useStore();
      final store = newStore();
      var freed = 0;
      store.freeStorageSpace = () async {
        freed++;
        s.falseOnSet = {};
      };
      s.falseOnSet = {f(PersistenceEngine.kPendingWriteKey)};
      await store.write({'saved_a': 'x'});
      expect(freed, 1);
      expect((await s.getAll())[f('saved_a')], 'x');
    });

    test('回復不能は、ふつうの保存が成功しても解消しない（取り込みの成功でだけ解消）', () async {
      await useStore();
      final store = newStore()..storageIssue = StorageIssue.unrecoverable;
      await store.write({'saved_a': 'x'});
      expect(store.storageIssue, StorageIssue.unrecoverable);
      expect(store.uploadsBlocked, isTrue);
      store.markImportSaved();
      expect(store.storageIssue, isNull);
    });

    test('drain は走っている保存と並んでいる保存が終わるまで待つ', () async {
      final s = await useStore();
      final store = newStore();
      store.write({'saved_a': '1'});
      store.write({'saved_a': '2'});
      await store.drain();
      expect((await s.getAll())[f('saved_a')], '2');
      expect((await s.getAll()).containsKey(f(PersistenceEngine.kPendingWriteKey)), isFalse);
    });
  });

  group('起動時の回復（openForLoad）', () {
    test('一時保存が残っていれば書き直し、記録を消して「戻した」にする', () async {
      final s = await useStore({
        'saved_a': 'mixed',
        PersistenceEngine.kPendingWriteKey: jsonEncode({'v': 1, 'values': {'saved_a': 'want', 'saved_l': ['x']}}),
      });
      final store = newStore();
      final r = await store.openForLoad();
      expect(r.getString('saved_a'), 'want');
      expect(r.getStringList('saved_l'), ['x']);
      expect(store.recoveredOnStartup, isTrue);
      expect(store.storageIssue, isNull);
      expect((await s.getAll()).containsKey(f(PersistenceEngine.kPendingWriteKey)), isFalse);
    });

    test('書き直せなければ回復待ち。記録の値で読む（混ざった保存を読まない）', () async {
      final s = await useStore({
        'saved_a': 'mixed',
        'saved_other': 'keep',
        PersistenceEngine.kPendingWriteKey: jsonEncode({'v': 1, 'values': {'saved_a': 'want'}}),
      });
      s.failFrom = 0;
      final store = newStore();
      final r = await store.openForLoad();
      expect(store.storageIssue, StorageIssue.recoveryPending);
      expect(store.uploadsBlocked, isTrue);
      expect(r.getString('saved_a'), 'want');
      expect(r.getString('saved_other'), 'keep'); // 記録に無いキーは端末の値
      expect((await s.getAll()).containsKey(f(PersistenceEngine.kPendingWriteKey)), isTrue); // 記録は残す
    });

    test('記録が壊れていたら回復不能（端末の保存をそのまま読むが、正常扱いしない）', () async {
      await useStore({'saved_a': 'mixed', PersistenceEngine.kPendingWriteKey: '{壊れた'});
      final store = newStore();
      final r = await store.openForLoad();
      expect(store.storageIssue, StorageIssue.unrecoverable);
      expect(r.getString('saved_a'), 'mixed');
    });

    test('復旧点があり、端末が取り込み後の状態と一致 → 記録だけ消す（取り込みは終わっていた）', () async {
      final s = await useStore();
      final store = newStore();
      await store.writeRestorePoint(before: {'saved_a': 'before'}, after: {'saved_a': 'after'});
      await s.setValue('String', f('saved_a'), 'after');
      SharedPreferences.resetStatic(); // 再起動（キャッシュを捨てる）
      final store2 = newStore();
      final r = await store2.openForLoad();
      expect(r.getString('saved_a'), 'after');
      expect(store2.recoveredOnStartup, isFalse);
      expect((await s.getAll()).containsKey(f(PersistenceEngine.kRestorePointKey)), isFalse);
    });

    test('復旧点があり、取り込み後の保存が終わっていない → 取り込む前へ戻す', () async {
      final s = await useStore();
      final store = newStore();
      await store.writeRestorePoint(before: {'saved_a': 'before'}, after: {'saved_a': 'after'});
      await s.setValue('String', f('saved_a'), 'half');
      SharedPreferences.resetStatic();
      final store2 = newStore();
      final r = await store2.openForLoad();
      expect(r.getString('saved_a'), 'before');
      expect(store2.recoveredOnStartup, isTrue);
    });
  });

  group('取り込みの失敗の巻き戻し（rollbackFailedImport）', () {
    test('戻せたら正常に戻り、記録も消える', () async {
      final s = await useStore({'saved_a': 'half'});
      final store = newStore()..storageIssue = StorageIssue.saveFailed;
      await store.writeRestorePoint(before: {'saved_a': 'before'}, after: {'saved_a': 'after'});
      await store.rollbackFailedImport(before: {'saved_a': 'before'}, after: {'saved_a': 'after'});
      expect(store.storageIssue, isNull);
      final all = await s.getAll();
      expect(all[f('saved_a')], 'before');
      expect(all.containsKey(f(PersistenceEngine.kRestorePointKey)), isFalse);
    });

    test('戻せなければ回復待ち（復旧点が残り、次の起動で戻す）', () async {
      final s = await useStore({'saved_a': 'half'});
      final store = newStore()..storageIssue = StorageIssue.saveFailed;
      await store.writeRestorePoint(before: {'saved_a': 'before'}, after: {'saved_a': 'after'});
      s.failFrom = s.keys.length;
      await store.rollbackFailedImport(before: {'saved_a': 'before'}, after: {'saved_a': 'after'});
      expect(store.storageIssue, StorageIssue.recoveryPending);
      expect((await s.getAll()).containsKey(f(PersistenceEngine.kRestorePointKey)), isTrue);
    });

    test('回復不能のときは書き戻さない（元が混ざっている可能性）', () async {
      final s = await useStore({'saved_a': 'half'});
      final store = newStore()..storageIssue = StorageIssue.unrecoverable;
      await store.rollbackFailedImport(before: {'saved_a': 'before'}, after: {'saved_a': 'after'});
      expect(store.storageIssue, StorageIssue.unrecoverable);
      expect((await s.getAll())[f('saved_a')], 'half');
    });

    test('復旧点が書けなければ StorageWriteFailure（呼び出し側は上書きを始めない）', () async {
      final s = await useStore();
      s.falseOnSet = {f(PersistenceEngine.kRestorePointKey)};
      await expectLater(newStore().writeRestorePoint(before: {'saved_a': 'b'}, after: {'saved_a': 'a'}),
          throwsA(isA<StorageWriteFailure>().having((e) => e.stage, 'stage', '復旧点の保存')));
    });
  });

  // 💡 家計データを変える入口（Phase 4-6a）。取り込み中は始める前に断る・変えたら保存の列に並べて通知・リビジョンを上げる
  group('取引（transact）とリビジョン', () {
    test('変えたら: 変更時刻を進めて全キーを保存し、リビジョンを上げて通知する。戻り値はそのまま返す', () async {
      final s = await useStore();
      final store = newStore();
      final r = store.transact('残高', (tx) {
        tx.data.currentBalance = 5000;
        return 'ok';
      });
      expect(r, 'ok');
      expect(store.revision, 1);
      expect(notified, 1);
      expect(store.state.dataUpdatedAt, t);
      await store.drain();
      final all = await s.getAll();
      expect(all[f('saved_balance')], 5000);
      expect(all[f('saved_data_updated_at')], t.toIso8601String());
      expect(all.containsKey(f('saved_payments')), isTrue, reason: '保存は全キー（差分ではない）');
    });

    test('何も変えなかった（unchanged）なら保存・通知・リビジョンをしない', () async {
      final s = await useStore();
      final store = newStore();
      store.transact('なし', (tx) => tx.unchanged());
      expect(store.revision, 0);
      expect(notified, 0);
      expect(store.state.dataUpdatedAt, isNull);
      await store.drain();
      expect(s.keys, isEmpty);
    });

    test('取り込み中は始める前に断る（中身を実行しない・何も変えない）', () async {
      final s = await useStore();
      final store = newStore();
      final lock = store.gate.acquire('取り込み');
      var ran = false;
      expect(() => store.transact('残高', (tx) => ran = true), throwsA(isA<DataLockedException>()));
      expect(ran, isFalse);
      expect(store.revision, 0);
      store.gate.release(lock);
      store.transact('残高', (tx) => ran = true);
      expect(ran, isTrue);
      expect(store.revision, 1);
      await store.drain();
      expect(s.keys, isNotEmpty);
    });

    test('中身が例外を投げたら保存も通知もしない（例外はそのまま届く）', () async {
      final s = await useStore();
      final store = newStore();
      expect(() => store.transact<void>('失敗', (tx) => throw StateError('x')), throwsStateError);
      expect(store.revision, 0);
      expect(notified, 0);
      await store.drain();
      expect(s.keys, isEmpty);
    });

    test('保存に失敗しても例外は呼び出し側に漏れない（保存の状態に出る）。成功したときだけ後の処理を呼ぶ', () async {
      final s = await useStore();
      var after = 0;
      final store = newStore()..afterCommitSucceeded = () => after++;
      s.failFrom = 0;
      store.transact('残高', (tx) => tx.data.currentBalance = 1);
      await store.drain();
      expect(store.storageIssue, StorageIssue.saveFailed);
      expect(after, 0);
      expect(store.revision, 1, reason: 'メモリでは変わっている（以前と同じ。次の保存で書く）');
      s.failFrom = null;
      store.transact('残高', (tx) => tx.data.currentBalance = 2);
      await store.drain();
      await Future<void>.delayed(Duration.zero);
      expect(store.storageIssue, isNull);
      expect(after, 1);
    });

    test('commit(markModified: false) は変更時刻もリビジョンも変えない（保存のやり直し・取り込みの保存）', () async {
      await useStore();
      final store = newStore();
      await store.commit(markModified: false);
      expect(store.revision, 0);
      expect(store.state.dataUpdatedAt, isNull);
      await store.commit();
      expect(store.revision, 1);
      expect(store.state.dataUpdatedAt, t);
    });
  });

  test('端末ごとの印（putDeviceValue）も false を失敗にする', () async {
    final s = await useStore();
    s.falseOnSet = {f('migrated_x')};
    await expectLater(newStore().putDeviceValue('migrated_x', true), throwsA(isA<StateError>()));
  });
}
