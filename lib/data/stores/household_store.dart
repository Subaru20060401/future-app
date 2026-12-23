// 💡 家計データの保存と取り込みの窓口（Phase 4-4。設計 §4.1・§15 A1）。
//   中身は部品に分けてある:
//   ・PersistenceEngine（persistence_engine.dart）: 一時保存 → 全キー → 一時保存を消す・直列化とまとめ・復旧点・false も失敗
//   ・StartupRecovery（startup_recovery.dart）: 起動時に途中で止まった保存・取り込みを整った状態へ戻す
//   ・ImportGate（import_gate.dart）: 取り込みの鍵と世代（取り込み中は変更を断る・自動の処理は待つ）
//   ここは家計データの正本（state。Phase 4-6a）・リビジョン・保存の状態（storageIssue）・変更時刻（issueStamp）を持ち、部品をつなぐ。
//   💡 家計データを変える入口は transact（取り込み中は断る → 変える → リビジョンを上げて保存の列に並べる → 通知）。
//     読込・取り込み・保存のやり直しの手順（HouseholdSession）だけが saveData（＝commit）を使う。
import 'dart:async';

import '../../domain/household/household_codec.dart';
import '../../domain/household/household_state.dart';
import '../services/key_value_store.dart';
import 'import_gate.dart';
import 'persistence_engine.dart';
import 'startup_recovery.dart';

export 'import_gate.dart' show DataLock, DataLockedException, ImportGate;
export 'persistence_engine.dart' show StorageIssue, StorageWriteFailure, PersistenceEngine;
export 'startup_recovery.dart' show PersistedReader;
export '../../domain/household/household_state.dart' show HouseholdState;

/// 1 回の取引の中身（transact に渡す）。
class HouseholdTx {
  HouseholdTx._(this.data);

  /// 家計データ（取引の中でだけ書き換える）
  final HouseholdState data;
  bool _unchanged = false;

  /// 何も変えなかった（保存・リビジョン・通知をしない）。⚠️ 書き換えたあとに呼ばない（保存されずに消える）
  void unchanged() => _unchanged = true;
}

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
  final void Function() onChanged; // 家計データ・保存の状態が変わったとき（画面への通知）
  late final PersistenceEngine _engine;

  // ───── 家計データの正本 ─────
  /// 家計データ（端末に保存し、書き出し・ドライブ同期する全項目）
  final HouseholdState state = HouseholdState();

  // 💡 家計データが変わるたびに増える番号（取引・取り込み・読込）。画面だけの通知（保存の状態など）では増えない。
  //   予想の計算の使い回し・ドライブの自動保存の予約（Phase 5・6）はこれで「中身が変わったか」を知る。
  int _revision = 0;
  int get revision => _revision;

  /// 家計データが変わった（取引の外で変えたとき: 読込・取り込み・HouseholdSession の saveData）
  void bumpRevision() => _bumpRevision();

  // 💡 リビジョンが上がったことを知りたいもの（Phase 5: Riverpod の householdRevisionProvider）。
  //   ⚠️ 上がった直後に同期で呼ぶ（取引の保存より前）。呼ばれた側は「作り直しの印を付ける」だけにし、ここで家計データを変えない
  final List<void Function()> _revisionListeners = [];
  void addRevisionListener(void Function() listener) => _revisionListeners.add(listener);
  void removeRevisionListener(void Function() listener) => _revisionListeners.remove(listener);
  int get revisionListenerCount => _revisionListeners.length; // テストで解除漏れを確かめる

  void _bumpRevision() {
    _revision++;
    for (final l in List.of(_revisionListeners)) {
      l();
    }
  }

  /// 保存する全キーと値（この瞬間の状態）
  Map<String, Object> persistedValues({required bool includeUpdatedAt}) =>
      HouseholdCodec.toStorage(state, includeUpdatedAt: includeUpdatedAt);

  /// commit の保存が成功したあとに呼ぶ（HouseholdSession: 1 日 1 回の自動バックアップの予約）。
  /// 💡 初回の書き込み・取り込みの復旧点などの直接の write では呼ばない（以前の saveData と同じ）
  void Function()? afterCommitSucceeded;

  /// この端末での変更として保存の列に並べる（変更時刻を進める・リビジョンを上げる）。
  /// [markModified] が false なら変更時刻もリビジョンも変えない（保存のやり直し・取り込みの保存）。
  /// 💡 呼び出し側の多くは待たない。失敗は storageIssue で画面に出すので、未処理の例外にしない（待っている側には届く）
  Future<void> commit({bool markModified = true}) {
    if (markModified) {
      state.dataUpdatedAt = issueStamp();
      _bumpRevision();
    }
    final f = write(persistedValues(includeUpdatedAt: markModified));
    f.catchError((_) {});
    f.then((_) => afterCommitSucceeded?.call(), onError: (_) {});
    return f;
  }

  /// 家計データを変える取引。取り込み中なら始める前に断る（DataLockedException。何も変えない）。
  /// [body] の中で state を書き換え、終わったら保存の列に並べて通知する。何も変えなかったら tx.unchanged()。
  /// ⚠️ [body] が例外を投げたら保存も通知もしない（以前の各メソッドと同じ。途中まで変えたものは残る）。
  /// 戻り値は [body] の戻り値。[label] は今は使わない（Undo の記録・診断で使う。Phase 7）
  T transact<T>(String label, T Function(HouseholdTx tx) body) => _run(label, body).result;

  /// 保存の完了まで待つ取引（保存に失敗したら、その例外で終わる。メモリの変更はそのまま＝戻すかは呼び出し側）。
  /// ⚠️ 取り込み中の断りは呼んだ時点で投げる（Future の失敗ではない。transact と同じ）
  Future<T> transactAndSave<T>(String label, T Function(HouseholdTx tx) body) {
    final r = _run(label, body);
    final saved = r.saved;
    return saved == null ? Future.value(r.result) : saved.then((_) => r.result);
  }

  ({T result, Future<void>? saved}) _run<T>(String label, T Function(HouseholdTx tx) body) {
    gate.ensureEditable();
    final tx = HouseholdTx._(state);
    final result = body(tx);
    if (tx._unchanged) return (result: result, saved: null);
    final saved = commit();
    onChanged();
    return (result: result, saved: saved);
  }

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

  /// 家計データの全キー（[values]）を保存の列に並べる。⚠️ 呼ぶのは commit と HouseholdSession の読込・取り込みだけ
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
