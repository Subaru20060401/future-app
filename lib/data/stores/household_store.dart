// 💡 家計データの保存と取り込みの窓口（Phase 4-4。設計 §4.1・§15 A1）。
//   中身は部品に分けてある:
//   ・PersistenceEngine（persistence_engine.dart）: 一時保存 → 全キー → 一時保存を消す・直列化とまとめ・復旧点・false も失敗
//   ・StartupRecovery（startup_recovery.dart）: 起動時に途中で止まった保存・取り込みを整った状態へ戻す
//   ・ImportGate（import_gate.dart）: 取り込みの鍵と世代（取り込み中は変更を断る・自動の処理は待つ）
//   ここは保存の状態（storageIssue）と変更時刻（issueStamp）を持ち、部品をつなぐだけ。
//   ⚠️ 家計データそのもの（と保存する値を作ること）は、Phase 4-6・4-7 まで AppState が持つ。
//     保存する値は AppState の _persistedValues が作り、ここへ渡す（家計データのキーを書く入口は saveData だけ）。
import 'dart:async';

import '../services/key_value_store.dart';
import 'import_gate.dart';
import 'persistence_engine.dart';
import 'startup_recovery.dart';

export 'import_gate.dart' show DataLock, DataLockedException, ImportGate;
export 'persistence_engine.dart' show StorageIssue, StorageWriteFailure, PersistenceEngine;
export 'startup_recovery.dart' show PersistedReader;

class HouseholdStore {
  HouseholdStore({
    required this.clock,
    required this.onChanged,
    KeyValueStore storage = const KeyValueStore(),
  }) {
    _engine = PersistenceEngine(
      storage: storage,
      onWriteSucceeded: _onWriteSucceeded,
      onWriteFailed: _onWriteFailed,
    );
  }

  final DateTime Function() clock;
  final void Function() onChanged; // 保存の状態が変わったとき（画面への通知）
  late final PersistenceEngine _engine;

  /// 取り込みの鍵と世代
  final ImportGate gate = ImportGate();

  // ───── 保存の状態 ─────
  // 💡 null＝正常。正常でない間は、ドライブへの保存・自動バックアップを止める（uploadsBlocked）。
  StorageIssue? storageIssue;
  // 前回の保存が途中で止まっていて、起動時に整った状態へ戻したか（ホームで一度知らせる）
  bool recoveredOnStartup = false;

  /// 保存データが整っていない可能性がある間は、正常なコピー（ドライブ・バックアップ）を上書きしない
  bool get uploadsBlocked =>
      storageIssue == StorageIssue.recoveryPending || storageIssue == StorageIssue.unrecoverable;

  /// 容量が足りないときに作り直せるものを消す処理（main.dart から渡す。補助策）
  Future<void> Function()? get freeStorageSpace => _engine.freeStorageSpace;
  set freeStorageSpace(Future<void> Function()? f) => _engine.freeStorageSpace = f;

  void _onWriteSucceeded() {
    // ⚠️ 回復不能（混ざっている可能性）は、ふつうの保存が成功しても解消しない。
    //   取り込み直し・復元（importJson の成功）でだけ解消する。
    if (storageIssue != null && storageIssue != StorageIssue.unrecoverable) {
      storageIssue = null;
      onChanged();
    }
  }

  void _onWriteFailed() {
    // 回復待ち・回復不能のときはそのまま（保存の失敗より重い状態）
    if (storageIssue == null) {
      storageIssue = StorageIssue.saveFailed;
      onChanged();
    }
  }

  // ───── 起動 ─────

  /// 端末の保存を開いて読み取り口を返す。前回の保存・取り込みが途中で止まっていたら、先に整った状態へ戻す。
  Future<PersistedReader> openForLoad() async {
    final r = await StartupRecovery.run(await _engine.open());
    if (r.issue != null) storageIssue = r.issue;
    if (r.recovered) recoveredOnStartup = true;
    return r.reader;
  }

  // ───── 保存 ─────

  /// 家計データの全キー（[values]）を保存の列に並べる。⚠️ 呼ぶのは AppState.saveData だけ
  Future<void> write(Map<String, Object> values) => _engine.write(values);

  /// 走っている保存・並んでいる保存が全部終わるまで待つ（取り込みの鍵を持っている間に呼ぶ）
  Future<void> drain() => _engine.drain();

  /// 端末ごとの記録（家計データではない印。一度きりの移行の済み印など）を書く。false も失敗。
  /// ⚠️ 家計データのキーはここで書かない（保存の列を飛ばすと古い値で上書きされる）
  Future<void> putDeviceValue(String key, Object value) async => (await _engine.open()).put(key, value);

  // ───── 取り込み（置き換え） ─────

  /// 取り込む前の全キーを復旧点に書く。書けなければ StorageWriteFailure（上書きを始めない）。
  Future<void> writeRestorePoint({required Map<String, Object> before, required Map<String, Object> after}) =>
      _engine.writeRestorePoint(before: before, after: after);

  /// 取り込んだ状態の保存が失敗したあと、端末を取り込む前（[before]）へ戻す。
  /// 戻せなければ「回復待ち」（復旧点が残る → 次の起動で戻す）。
  /// ⚠️ 回復不能（元が混ざっている可能性）のときは書き戻さず、そのまま。
  Future<void> rollbackFailedImport(Map<String, Object> before) async {
    if (storageIssue == StorageIssue.unrecoverable) return;
    try {
      await _engine.restoreValues(before);
      storageIssue = null;
    } catch (_) {
      storageIssue = StorageIssue.recoveryPending;
    }
  }

  /// 取り込み直し・復元が保存まで成功した＝整った状態になった
  void markImportSaved() => storageIssue = null;

  // ───── 変更時刻 ─────
  // 💡 変更時刻・同期の基準時刻は、時計が同じ値を返しても必ず増える値にする。
  //   ⚠️ 取り込みを始めた時刻と、その後の編集の時刻が同じだと、編集が「同期済み」に紛れる（GPT 実装レビュー P1）。
  DateTime? _lastStamp;
  DateTime issueStamp() {
    var t = clock();
    final last = _lastStamp;
    if (last != null && !t.isAfter(last)) t = last.add(const Duration(microseconds: 1));
    _lastStamp = t;
    return t;
  }
}
