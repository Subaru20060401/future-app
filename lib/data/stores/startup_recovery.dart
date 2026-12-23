// 💡 起動時に、途中で止まった保存・取り込みを整った状態へ戻す（Phase 4-4 で AppState から移した。動作は以前のまま）。
//   ・復旧点があり、取り込み後の保存が最後まで終わっていない → 取り込む前の状態へ戻す
//   ・復旧点があるが、端末の保存が取り込み後の状態と一致 → 取り込みは終わっていた（記録を消すだけ）
//   ・一時保存だけがある → その状態（最後に保存しようとした状態）を書き直す
//   書き戻せなかったら、記録を残したまま「回復待ち」にし、記録の値で読む（PersistedReader）。
import 'dart:convert';

import '../../domain/household/household_codec.dart' show StoredValues;
import '../services/key_value_store.dart';
import 'persistence_engine.dart';

/// 起動時の読み込み用の読み取り口。
/// 💡 戻すべき記録（一時保存・復旧点）を端末に書き戻せなかったときは、その記録の値を優先して読む
///   （混ざった保存を正常なデータとして読まない）。
class PersistedReader implements StoredValues {
  PersistedReader(this._kv, this._overlay, [this._added = const {}]);
  final KeyValueSession _kv;
  final Map<String, Object>? _overlay;
  final Set<String> _added; // 途中で止まった取り込みが増やしたキー（取り込む前には無かった＝無いものとして読む）

  Object? _read(String k) {
    final o = _overlay;
    if (o != null && o.containsKey(k)) return o[k];
    return _added.contains(k) ? null : _kv.get(k);
  }

  @override
  String? getString(String k) => _read(k) as String?;
  @override
  int? getInt(String k) => _read(k) as int?;
  @override
  bool? getBool(String k) => _read(k) as bool?;
  @override
  List<String>? getStringList(String k) {
    final v = _read(k);
    return v == null ? null : [for (final e in v as List) '$e'];
  }
}

class StartupRecoveryResult {
  StartupRecoveryResult(this.reader, {this.issue, this.recovered = false});
  final PersistedReader reader;
  final StorageIssue? issue; // 回復待ち・回復不能のとき
  final bool recovered; // 途中で止まっていた保存を整った状態へ戻した（ホームで一度知らせる）
}

class StartupRecovery {
  const StartupRecovery._();

  static Future<StartupRecoveryResult> run(KeyValueSession kv) async {
    final rpRaw = kv.getString(PersistenceEngine.kRestorePointKey);
    final walRaw = kv.getString(PersistenceEngine.kPendingWriteKey);
    if (rpRaw == null && walRaw == null) return StartupRecoveryResult(PersistedReader(kv, null));
    Map<String, Object> target;
    var added = const <String>{};
    try {
      if (rpRaw != null) {
        final rp = jsonDecode(rpRaw) as Map<String, dynamic>;
        final afterKeys = [for (final k in (rp['afterKeys'] as List)) '$k'];
        final done = walRaw == null &&
            PersistenceEngine.fingerprint(_currentValues(kv, afterKeys)) == rp['afterHash'];
        if (done) {
          await kv.remove(PersistenceEngine.kRestorePointKey);
          return StartupRecoveryResult(PersistedReader(kv, null));
        }
        target = PersistenceEngine.decodeValues(rp['before']);
        added = {for (final k in afterKeys) if (!target.containsKey(k)) k};
      } else {
        target = PersistenceEngine.decodeValues((jsonDecode(walRaw!) as Map<String, dynamic>)['values']);
      }
    } catch (_) {
      // ⚠️ 記録が壊れている。端末の保存は混ざっている可能性がある（正常なデータとして扱わない）
      return StartupRecoveryResult(PersistedReader(kv, null), issue: StorageIssue.unrecoverable);
    }
    try {
      for (final e in target.entries) {
        await kv.put(e.key, e.value);
      }
      for (final k in added) {
        await kv.remove(k);
      }
      await kv.remove(PersistenceEngine.kPendingWriteKey);
      await kv.remove(PersistenceEngine.kRestorePointKey);
      return StartupRecoveryResult(PersistedReader(kv, null), recovered: true);
    } catch (_) {
      return StartupRecoveryResult(PersistedReader(kv, target, added), issue: StorageIssue.recoveryPending);
    }
  }

  // 今の端末の保存から、指定したキーの値を読み直す（復旧点の照合用）
  static Map<String, Object> _currentValues(KeyValueSession kv, Iterable<String> keys) => {
        for (final k in keys)
          if (kv.get(k) != null) k: kv.get(k)!,
      };
}
