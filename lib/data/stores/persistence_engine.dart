// 💡 家計データの保存の仕組み（Phase 4-4 で AppState から移した。動作は以前のまま）。
//   保存は「全部そろったときだけ有効」にする（保存キーと JSON の形は以前のまま）。
//   1) 書く値を同じ瞬間にまとめて作る（呼び出し側。途中で状態が変わっても混ざらない）
//   2) その全部を一時保存（saved_pending_write）に書く。⚠️ 書けなければ既存のキーの上書きを始めない
//   3) 各キーを書く → 4) 一時保存を消す
//   途中で失敗・アプリ終了しても、次の起動で一時保存から全キーを書き直す（startup_recovery.dart）。
//   ⚠️ 以前は各キーを順に書くだけで、途中で失敗し続けると新旧のキーが混ざったまま残った
//     （docs/prepublish-review-plan.md §3）。
//   ⚠️ 一時保存には必ず全キーを入れる（全量保存。設計 §15 S1）。一部のキーだけの一時保存で上書きすると、
//     前の保存が残した一時保存の内容（まだ書けていないキー）が記録から消える。
import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../services/key_value_store.dart';
import 'tab_coordinator.dart';

/// 保存の状態（null＝正常）。正常でない間は、ドライブへの保存・自動バックアップを止める（uploadsBlocked）。
enum StorageIssue {
  saveFailed, // 直近の保存に失敗した（端末には前の整った状態か、次の起動で戻せる一時保存がある）
  recoveryPending, // 途中で止まった保存を戻せていない（中身は記録から読んだ整った状態。端末の保存は混ざっている）
  unrecoverable, // 戻すための記録が壊れていた（端末の保存が混ざっている可能性。取り込み直しが必要）
}

class StorageWriteFailure implements Exception {
  StorageWriteFailure(this.stage, this.cause);
  final String stage; // どの段階で失敗したか（一時保存・復旧点・保存）
  final Object cause;
  @override
  String toString() => '$stageに失敗しました: $cause';
}

class PersistenceEngine {
  PersistenceEngine({
    required this.onWriteSucceeded,
    required this.onWriteFailed,
    required this.tabs,
    this.storage = const KeyValueStore(),
  });

  /// 書いてよいタブか（別のタブが端末の保存を引き受けていたら、何も書かずに TabTakenOverException）
  final TabCoordinator tabs;

  final KeyValueStore storage;

  /// 1 回の保存が成功・失敗したとき（HouseholdStore が保存の状態に反映する）
  final void Function() onWriteSucceeded;
  final void Function(Object error) onWriteFailed;

  static const String kPendingWriteKey = 'saved_pending_write';
  // 💡 取り込み（ドライブ・バックアップ・貼り付け）の前の状態。取り込みの保存が終わる前に止まったら、
  //   次の起動でこの状態に戻す（取り込みは「失敗」と伝えているので、その前の状態が正しい）。
  static const String kRestorePointKey = 'saved_restore_point';

  // 💡 容量が足りないときに、作り直せるもの（Gmail の解析キャッシュなど）を消す。main.dart から渡す。
  //   ⚠️ 補助策。空きができる保証は無いので、これに頼らず「書けなければ上書きしない」で守る。
  Future<void> Function()? freeStorageSpace;

  Future<KeyValueSession> open() => storage.open();

  // ───── 保存の列 ─────
  // 💡 保存は1つずつ順に行い、待っている間に頼まれた分は1回にまとめる（書く値は新しい方）。
  Map<String, Object>? _queuedValues;
  Completer<void>? _queuedDone;
  Future<void>? _runningWrite;

  /// 頼まれた保存のうち、まだ端末に入っていないものがあるか（並んでいる・書いている途中・失敗した・断られた）。
  /// 💡 書くのは毎回いまの全項目なので、後の保存が 1 回成功すれば、前に失敗した分も入っている
  bool hasUnwritten = false;

  /// 保存を列に並べる。終わる（後ろに並んだ保存も含めて端末に入る）と完了する。
  Future<void> write(Map<String, Object> values) {
    hasUnwritten = true;
    final queued = _queuedValues;
    if (queued != null) {
      _queuedValues = {...queued, ...values};
      return _queuedDone!.future;
    }
    _queuedValues = values;
    final done = _queuedDone = Completer<void>();
    () async {
      while (_runningWrite != null) {
        try {
          await _runningWrite;
        } catch (_) {}
      }
      final v = _queuedValues!;
      _queuedValues = null;
      _queuedDone = null;
      final f = _writeValues(v);
      _runningWrite = f;
      Object? error;
      StackTrace? stack;
      try {
        await f;
        hasUnwritten = _queuedValues != null;
        onWriteSucceeded();
      } catch (e, st) {
        onWriteFailed(e);
        error = e;
        stack = st;
      } finally {
        if (identical(_runningWrite, f)) _runningWrite = null;
      }
      // 💡 書いている間に頼まれた保存（後ろに並んだもの）が終わるまで待ってから完了にする。
      //   「保存した」と返った時点で、それまでの変更がすべて端末に入っているようにするため。
      final next = _queuedDone?.future;
      if (next != null) {
        try {
          await next;
        } catch (_) {} // 後ろの保存の失敗は、その保存を頼んだ側と storageIssue に出る
      }
      if (error != null) {
        done.completeError(error, stack);
      } else {
        done.complete();
      }
    }();
    return done.future;
  }

  /// 走っている保存・並んでいる保存が全部終わるまで待つ（失敗は保存の状態に出る）。
  /// ⚠️ 取り込みの鍵を持っている間に呼ぶ（新しい保存が並ばないので、必ず終わる）
  Future<void> drain() async {
    while (true) {
      final waiting = _queuedDone?.future ?? _runningWrite;
      if (waiting == null) return;
      try {
        await waiting;
      } catch (_) {}
    }
  }

  // 一時保存 → 全キー → 一時保存を消す。成功したら、残っていた復旧点も消す（端末の保存＝いまの状態になったため）。
  // 💡 確認から最後の印までを 1 つの排他の中で行う（別のタブの保存・読み込みと混ざらない）
  Future<void> _writeValues(Map<String, Object> values) async {
    final kv = await storage.open();
    return tabs.exclusive(() => _writeAll(kv, values));
  }

  Future<void> _writeAll(KeyValueSession kv, Map<String, Object> values) async {
    tabs.ensureOwned(kv); // ⚠️ 一時保存を書く前（別のタブの一時保存も上書きしない）
    final updatedAt = values[TabCoordinator.kUpdatedAtKey];
    try {
      await _putRecord(kv, kPendingWriteKey, jsonEncode({'v': 1, 'values': values}));
    } catch (e) {
      throw StorageWriteFailure('一時保存', e); // ⚠️ 既存のキーは何も書き換えていない
    }
    try {
      tabs.willWrite(updatedAt);
      for (final e in values.entries) {
        await kv.put(e.key, e.value);
      }
      // ⚠️ 失敗した取り込みを戻せないまま（回復待ち）保存し直すとき、取り込みが増やしたキーだけが残らないようにする
      //   （中身は取り込む前なのに、変更時刻だけが取り込みの値になる。GPT 再レビュー R1 の対応で見つけた）
      for (final k in _keysAddedByFailedImport(kv, values)) {
        await kv.remove(k);
      }
      await tabs.stamp(kv, updatedAt); // 全部のキーがそろった後
      await kv.remove(kPendingWriteKey);
      await kv.remove(kRestorePointKey);
    } catch (e) {
      throw StorageWriteFailure('保存', e); // 一時保存が残るので、次の起動で書き直せる
    }
  }

  // 残っている復旧点の「取り込んだあとのキー」のうち、いま書いた中身に無いもの。
  // 💡 ふつうの保存（復旧点が無い）・取り込みの保存そのもの（キーが同じ）では空
  static List<String> _keysAddedByFailedImport(KeyValueSession kv, Map<String, Object> values) {
    final raw = kv.getString(kRestorePointKey);
    if (raw == null) return const [];
    try {
      return [
        for (final k in (jsonDecode(raw) as Map)['afterKeys'] as List)
          if (!values.containsKey('$k')) '$k',
      ];
    } catch (_) {
      return const []; // 記録が壊れている。消すキーが分からないので触らない
    }
  }

  // 1つのキーに全部を書く（一時保存・復旧点）。書けなければ空きを作って一度だけやり直す。
  Future<void> _putRecord(KeyValueSession kv, String key, String json) async {
    try {
      await kv.put(key, json);
    } catch (_) {
      final free = freeStorageSpace;
      if (free == null) rethrow;
      try {
        await free();
      } catch (_) {}
      await kv.put(key, json);
    }
  }

  // ───── 取り込み（置き換え）の復旧点 ─────

  /// 取り込む前の全キー（[before]）と、取り込んだ後の状態の指紋（[after]）を復旧点に書く。
  /// ⚠️ 書けなければ StorageWriteFailure（呼び出し側は上書きを始めない）。
  /// ⚠️ 先に [drain] で走っている保存を終わらせてから呼ぶ。走っている保存は成功すると復旧点を消すので、
  ///   先に書くと「戻す先」が消えて、取り込みの保存が途中で止まったときに取り込む前の状態へ戻せなくなる。
  Future<void> writeRestorePoint({required Map<String, Object> before, required Map<String, Object> after}) async {
    try {
      final kv = await storage.open();
      await tabs.exclusive(() {
        tabs.ensureOwned(kv);
        return _putRecord(
            kv,
            kRestorePointKey,
            jsonEncode({
              'v': 1,
              'before': before,
              'afterKeys': after.keys.toList(),
              'afterHash': fingerprint(after),
            }));
      });
    } on TabTakenOverException {
      rethrow;
    } catch (e) {
      throw StorageWriteFailure('復旧点の保存', e);
    }
  }

  /// 端末の保存を [values] に書き戻し（[added]＝その後に増えたキーは消す）、一時保存と復旧点を消す（失敗したら例外。記録は残る）。
  Future<void> restoreValues(Map<String, Object> values, {Iterable<String> added = const []}) async {
    final kv = await storage.open();
    await tabs.exclusive(() async {
      tabs.ensureOwned(kv);
      final updatedAt = values[TabCoordinator.kUpdatedAtKey];
      tabs.willWrite(updatedAt);
      for (final e in values.entries) {
        await kv.put(e.key, e.value);
      }
      for (final k in added) {
        await kv.remove(k);
      }
      await tabs.stamp(kv, updatedAt);
      await kv.remove(kPendingWriteKey);
      await kv.remove(kRestorePointKey);
    });
  }

  // ───── 記録の形 ─────

  /// 記録（一時保存・復旧点）に書いた値を読み直す（文字列のリストは `List<String>` にそろえる）
  static Map<String, Object> decodeValues(Object? raw) {
    final m = (raw as Map).cast<String, Object?>();
    return {
      for (final e in m.entries)
        if (e.value != null) e.key: e.value is List ? [for (final x in e.value as List) '$x'] : e.value!,
    };
  }

  static String fingerprint(Map<String, Object> values) =>
      sha256.convert(utf8.encode(jsonEncode(values))).toString();
}
