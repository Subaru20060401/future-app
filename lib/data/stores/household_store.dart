// 💡 家計データの保存と取り込みの窓口（Phase 4-4。設計 §4.1・§15 A1）。
//   中身は部品に分けてある:
//   ・PersistenceEngine（persistence_engine.dart）: 一時保存 → 全キー → 一時保存を消す・直列化とまとめ・復旧点・false も失敗
//   ・StartupRecovery（startup_recovery.dart）: 起動時に途中で止まった保存・取り込みを整った状態へ戻す
//   ・ImportGate（import_gate.dart）: 取り込みの鍵と世代（取り込み中は変更を断る・自動の処理は待つ）
//   ここは家計データの正本（state。Phase 4-6a）・起動の段階（phase）・リビジョン・保存の状態（storageIssue）・
//   変更時刻（issueStamp）を持ち、部品をつなぐ。
//   💡 家計データを変える入口は transact（断る確認 → 写しを変える → 保存する値を作る → 差し替える → 保存の列に並べる → 通知）。
//     途中のどこで例外が出ても、写しを捨てるだけで正本・リビジョン・保存・通知は動かない（GPT 第 2 回レビュー）。
//     読込・取り込みの手順（HouseholdSession）だけが、新しい中身への差し替え（replaceState）と commit を使う。
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show visibleForTesting;

import '../../domain/household/backup_format.dart' show unrestorableAt;
import '../../domain/household/household_change.dart';
import '../../domain/household/household_codec.dart';
import '../../domain/household/household_data.dart';
import '../../domain/household/household_state.dart';
import '../services/key_value_store.dart';
import 'import_gate.dart';
import 'persistence_engine.dart';
import 'startup_recovery.dart';
import 'tab_coordinator.dart';

export 'import_gate.dart' show DataLock, DataLockedException, ImportGate;
export 'persistence_engine.dart' show StorageIssue, StorageWriteFailure, PersistenceEngine;
export 'startup_recovery.dart' show PersistedReader;
export 'tab_coordinator.dart' show TabCoordinator, TabTakenOverException;
export '../../domain/household/household_change.dart' show RevertedCalendarRows;
export '../../domain/household/household_data.dart' show HouseholdData;
export '../../domain/household/household_state.dart' show HouseholdState;

/// 起動の段階（端末の保存を読めたか）
enum StartupPhase {
  /// まだ読み終えていない（変更・保存・外への書き出しはできない）
  loading,

  /// 読み終えて、端末の保存も整っている
  ready,

  /// 読み終えたが、端末の保存が整っていない（回復待ち・回復不能）。表示と編集はできる。外への書き出しは止める
  recovery,

  /// 読めなかった。家計データは空のまま（正しい中身を知らない）ので、変更・保存・外への書き出しを全部止める。
  /// できるのは、読み直し・診断・バックアップやドライブからの復元だけ
  failed,
}

/// 家計データを読み終えていない（読込中・読込の失敗）ので、変更・書き出しを断った
class HouseholdNotReadyException implements Exception {
  HouseholdNotReadyException(this.phase);
  final StartupPhase phase;
  @override
  String toString() => phase == StartupPhase.failed
      ? '保存データを読み込めていないため、変更できません'
      : '保存データを読み込んでいます。終わるまで変更できません';
}

/// 保存するとバックアップから戻せなくなる値だったので、変更を断った。
/// 💡 画面の入力（lib/domain/rules/value_limits.dart）が先に理由を出して止める。これが出たら、その入力の確認が漏れている
class UnrestorableValueException implements Exception {
  UnrestorableValueException(this.label, this.at);
  final String label; // どの操作か
  final String at; // どの項目か（⚠️ 値は入れない）
  @override
  String toString() => '$label: 保存できない値です（$at）';
}

/// 1 回の取引の中身（transact に渡す）。
class HouseholdTx {
  HouseholdTx._(this._draft);

  HouseholdState? _draft;

  /// 家計データの写し（取引の中でだけ書き換える）。成功したら、これが正本に差し替わる。
  /// ⚠️ 取引が終わったら使えない（正本になったものを後から書き換えないため）
  HouseholdState get data => _draft ?? (throw StateError('終わった取引の家計データは書き換えられません'));
  bool _unchanged = false;

  /// 何も変えなかった（保存・リビジョン・通知をしない）。⚠️ 書き換えたあとに呼ぶと、その書き換えは捨てる
  void unchanged() => _unchanged = true;
}

/// 元に戻せる 1 回の操作（HouseholdStore.track で覚え、HouseholdStore.revert で戻す）
class UndoableChange {
  UndoableChange._(this._change, this._generation);
  final HouseholdChange _change;
  final int _generation; // 操作をしたときの、取り込みの世代
}

class HouseholdStore {
  HouseholdStore({
    required this.clock,
    required this.onChanged,
    KeyValueStore storage = const KeyValueStore(),
    TabCoordinator? tabs,
  }) : tabs = tabs ?? TabCoordinator() {
    _engine = PersistenceEngine(
      storage: storage,
      tabs: this.tabs,
      onWriteSucceeded: _onWriteSucceeded,
      onWriteFailed: _onWriteFailed,
    );
  }

  final DateTime Function() clock;
  final void Function() onChanged; // 家計データ・保存の状態が変わったとき（画面への通知）
  late final PersistenceEngine _engine;

  /// 複数のタブのうち、編集・保存してよいのはどれか（lib/data/stores/tab_coordinator.dart）
  final TabCoordinator tabs;

  // ───── 家計データの正本 ─────
  // ⚠️ 正本になった入れ物は書き換えない（変えるときは写しを作って差し替える）。例外は変更時刻だけ（commit）
  HouseholdState _state = HouseholdState();

  /// 家計データ（端末に保存し、書き出し・ドライブ同期する全項目）の読み取り専用の見え方。
  /// 💡 受け取った時点の中身のまま変わらない（後の変更は新しい入れ物に入る）
  HouseholdData get state => _state.view();

  /// 取り込み・読込で中身を作るための写し
  HouseholdState copyState() => _state.copy();

  /// 中身を丸ごと差し替える（読込・取り込み・取り込みの失敗の巻き戻し）。保存・通知は呼び出し側
  /// ⚠️ 渡した入れ物は、この後書き換えない
  /// 戻り値は差し替える前の入れ物（失敗したら、そのまま戻す）
  HouseholdState replaceState(HouseholdState next) {
    final previous = _state;
    _state = next;
    _bumpRevision();
    return previous;
  }

  /// 正本そのもの。⚠️ テストの準備（取引を通さずに中身を並べる）だけに使う。保存もリビジョンも進まない
  @visibleForTesting
  HouseholdState get debugMutableState => _state;

  /// [debugMutableState] を直接並べたあとに、リビジョンだけを上げる（計算・画面に作り直させる）。テスト用
  @visibleForTesting
  void debugBumpRevision() => _bumpRevision();

  // 💡 家計データが変わるたびに増える番号（取引・取り込み・読込）。画面だけの通知（保存の状態など）では増えない。
  //   予想の計算の使い回し・ドライブの自動保存の予約（Phase 5・6）はこれで「中身が変わったか」を知る。
  int _revision = 0;
  int get revision => _revision;

  // 💡 リビジョンが上がったことを知りたいもの（Phase 5: Riverpod の householdRevisionProvider）。
  //   ⚠️ 上がった直後に同期で呼ぶ。呼ばれた側は「作り直しの印を付ける」だけにし、ここで家計データを変えない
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

  // ───── 起動の段階 ─────
  _LoadResult _load = _LoadResult.notYet;

  StartupPhase get phase => switch (_load) {
        _LoadResult.notYet => StartupPhase.loading,
        _LoadResult.failed => StartupPhase.failed,
        _LoadResult.loaded => _storageMixed ? StartupPhase.recovery : StartupPhase.ready,
      };

  /// 家計データを読めているか（読めていなければ、空の中身を正しいものとして扱わない）
  bool get isLoaded => _load == _LoadResult.loaded;

  void beginLoad() => _load = _LoadResult.notYet;
  void markLoaded() {
    _load = _LoadResult.loaded;
    _engine.hasUnwritten = false; // いまの中身は、端末から読んだもの
  }

  void markLoadFailed() => _load = _LoadResult.failed;

  void _ensureLoaded() {
    if (!isLoaded) throw HouseholdNotReadyException(phase);
  }

  /// 家計データを変えてよいか確かめる（取り込み中・読み終えていないなら例外）
  void ensureEditable() {
    gate.ensureEditable();
    _ensureLoaded();
  }

  /// 保存する全キーと値（この瞬間の状態。変更時刻があれば必ず入る）
  Map<String, Object> persistedValues() => HouseholdCodec.toStorage(state);

  /// commit の保存が成功したあとに呼ぶ（HouseholdSession: 1 日 1 回の自動バックアップの予約）。
  /// 💡 初回の書き込み・取り込みの復旧点などの直接の write では呼ばない（以前の saveData と同じ）
  void Function()? afterCommitSucceeded;

  /// いまの中身を保存の列に並べる。[markModified] なら、この端末での変更として変更時刻を新しくし、リビジョンを上げる。
  /// 💡 [markModified] が false（保存のやり直し・取り込みの保存）なら、変更時刻は新しくしない。
  ///   ⚠️ 新しくしないことと、書かないことは別。いまの変更時刻は必ず一緒に書く（保存に失敗した変更をやり直したとき、
  ///     変更時刻だけが端末に残らないと、再起動後に「同期済み」に見える）
  /// 💡 呼び出し側の多くは待たない。失敗は storageIssue で画面に出すので、未処理の例外にしない（待っている側には届く）
  Future<void> commit({bool markModified = true}) {
    _ensureLoaded();
    if (markModified) {
      _state.dataUpdatedAt = issueStamp();
      _bumpRevision();
    }
    return _queueSave(persistedValues());
  }

  /// まだ端末に入っていない変更があるか（並んでいる・書いている途中・失敗した・別のタブが引き受けて断られた）。
  /// ⚠️ メモリにしか無いので、読み直す・ページを移動すると消える。その前に確かめる
  bool get hasUnsaved => _engine.hasUnwritten;

  Future<void> _queueSave(Map<String, Object> values) {
    final f = write(values);
    f.catchError((_) {});
    f.then((_) => afterCommitSucceeded?.call(), onError: (_) {});
    return f;
  }

  /// 家計データを変える取引。取り込み中・読み終えていないなら始める前に断る（何も変えない）。
  /// [body] の中で tx.data（写し）を書き換える。終わったら写しを正本に差し替え、保存の列に並べて通知する。
  /// 何も変えなかったら tx.unchanged()。
  /// ⚠️ [body] か、保存する値の書き出しが例外を投げたら、写しを捨てる（正本・リビジョン・変更時刻・保存・通知は動かない）。
  /// ⚠️ [body] は同期で終わらせる。中で別の取引を始めない（外側の差し替えで、内側の変更が消える）。
  /// 戻り値は [body] の戻り値。[label] は今は使わない（Undo の記録・診断で使う。Phase 7）
  ///
  /// [skipIfSame]: 終わったあとの中身が前と同じなら、何も変えなかったことにする（自動の処理用。
  /// 5 分ごとの取得のたびに保存・変更時刻の更新をして、ほかの端末と競合しないように）
  T transact<T>(String label, T Function(HouseholdTx tx) body, {bool skipIfSame = false}) =>
      _run(label, body, skipIfSame: skipIfSame).result;

  /// 保存の完了まで待つ取引（保存に失敗したら、その例外で終わる。メモリの変更はそのまま＝戻すかは呼び出し側）。
  /// ⚠️ 取り込み中の断りは呼んだ時点で投げる（Future の失敗ではない。transact と同じ）
  Future<T> transactAndSave<T>(String label, T Function(HouseholdTx tx) body) {
    final r = _run(label, body);
    final saved = r.saved;
    return saved == null ? Future.value(r.result) : saved.then((_) => r.result);
  }

  /// [action]（画面の 1 回の操作。同期で終わるもの）が変えた分を、あとで元に戻せるように覚える（「元に戻す」。Phase 7d）。
  /// change は、家計データが変わらなければ null
  ({T result, UndoableChange? change}) track<T>(T Function() action) {
    final before = _state;
    final result = action();
    if (result is Future) throw StateError('元に戻せる操作は同期で終わらせてください');
    final changed = !identical(before, _state);
    return (
      result: result,
      change: changed ? UndoableChange._(HouseholdChange(before, _state), gate.generation) : null,
    );
  }

  /// [c] で変えた分だけを元に戻す（新しい変更として保存・同期する）。
  /// 戻せなければ null: 変えた所がそのあとで変わった・取り込みで中身が置き換わった・もう戻した
  RevertedCalendarRows? revert(UndoableChange c) => transact('元に戻す', (tx) {
        final reverted = c._generation == gate.generation ? c._change.revertIn(tx.data) : null;
        if (reverted == null) tx.unchanged();
        return reverted;
      });

  bool _inTransaction = false;

  ({T result, Future<void>? saved}) _run<T>(String label, T Function(HouseholdTx tx) body, {bool skipIfSame = false}) {
    ensureEditable();
    if (_inTransaction) throw StateError('取引の中で別の取引を始められません（$label）');
    final draft = _state.copy();
    final tx = HouseholdTx._(draft);
    final T result;
    final Map<String, Object> values;
    _inTransaction = true;
    try {
      result = body(tx);
      if (result is Future) throw StateError('取引の中身は同期で終わらせてください（$label）');
      if (tx._unchanged || skipIfSame && _sameContents(draft.view(), state)) return (result: result, saved: null);
      draft.dataUpdatedAt = issueStamp();
      final after = draft.view();
      // ⚠️ 保存できてもバックアップから戻せない値は、ここで断る（画面の入力の確認の漏れ。写しを捨てるので何も残らない）。
      //   以前から戻せない値が入っているときは断らない（関係ない編集まで全部できなくなる）
      final broken = unrestorableAt(after);
      if (broken != null && unrestorableAt(state) == null) throw UnrestorableValueException(label, broken);
      values = HouseholdCodec.toStorage(after); // ⚠️ 書き出せない値（NaN など）なら、ここで例外 → 写しを捨てる
    } finally {
      _inTransaction = false;
      tx._draft = null;
    }
    _state = draft;
    final saved = _queueSave(values);
    _bumpRevision();
    onChanged();
    return (result: result, saved: saved);
  }

  // 変更時刻は、取引の中では変えないので、保存する値がそのまま比べられる
  static bool _sameContents(HouseholdData a, HouseholdData b) =>
      jsonEncode(HouseholdCodec.toStorage(a)) == jsonEncode(HouseholdCodec.toStorage(b));

  /// 取り込みの鍵と世代
  final ImportGate gate = ImportGate();

  // ───── 保存の状態 ─────
  // 💡 null＝正常。正常でない間は、ドライブへの保存・自動バックアップを止める（uploadsBlocked）。
  StorageIssue? storageIssue;
  // 前回の保存が途中で止まっていて、起動時に整った状態へ戻したか（ホームで一度知らせる）
  bool recoveredOnStartup = false;

  // 端末の保存が混ざっている可能性がある
  bool get _storageMixed =>
      storageIssue == StorageIssue.recoveryPending || storageIssue == StorageIssue.unrecoverable;

  /// 正常なコピー（ドライブ・バックアップ・カレンダー）を上書きしてはいけない間: 保存データが整っていない可能性がある・
  /// まだ読み終えていない・読めなかった（中身が空のまま上げてしまう）
  bool get uploadsBlocked => !isLoaded || _storageMixed;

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

  void _onWriteFailed(Object error) {
    if (error is TabTakenOverException) return; // 保存先の失敗ではない（このタブを止める＝TabCoordinator.onLost）
    // 回復待ち・回復不能のときはそのまま（保存の失敗より重い状態）
    if (storageIssue == null) {
      storageIssue = StorageIssue.saveFailed;
      onChanged();
    }
  }

  // ───── 起動 ─────

  /// 端末の保存を開いて読み取り口を返す。前回の保存・取り込みが途中で止まっていたら、先に整った状態へ戻す。
  /// 💡 ここで、端末の保存をこのタブが引き受ける（ほかのタブは止まる）。
  ///   ⚠️ 開いた写し（SharedPreferences）は前に作られたものかもしれないので、排他の中で読み直す。読み直さないと、
  ///     その間に別のタブが保存した内容を知らないまま引き受けて、古い中身で上書きする
  Future<PersistedReader> openForLoad() async {
    final kv = await _engine.open();
    final r = await tabs.exclusive(() async {
      await tabs.refresh(kv);
      final r = await StartupRecovery.run(kv);
      await tabs.claim(kv);
      return r;
    });
    storageIssue = r.issue;
    if (r.recovered) recoveredOnStartup = true;
    return r.reader;
  }

  // ───── 保存 ─────

  /// 家計データの全キー（[values]）を保存の列に並べる。⚠️ 呼ぶのは取引・commit と HouseholdSession の読込・取り込みだけ。
  /// ⚠️ 読み終えていないなら書かない（空・途中までの中身で端末の保存を上書きしない）
  Future<void> write(Map<String, Object> values) {
    _ensureLoaded();
    return _engine.write(values);
  }

  /// 取り込んだ中身の全キーを書く。読めなかった端末の保存を、確かめたバックアップで置き換えるときだけ読込の確認を通さない
  /// （⚠️ 先に復旧点＝いま端末にある値を書いてから呼ぶ）
  Future<void> writeImported(Map<String, Object> values) => _engine.write(values);

  /// 走っている保存・並んでいる保存が全部終わるまで待つ（取り込みの鍵を持っている間に呼ぶ）
  Future<void> drain() => _engine.drain();

  /// 別のタブが端末の保存を引き受けていないかを確かめる（画面に戻ってきたとき）
  Future<void> checkOtherTabs() async => tabs.checkWith(await _engine.open());

  /// 端末ごとの記録（家計データではない印。一度きりの移行の済み印など）を書く。false も失敗。
  /// ⚠️ 家計データのキーはここで書かない（保存の列を飛ばすと古い値で上書きされる）
  Future<void> putDeviceValue(String key, Object value) async => (await _engine.open()).put(key, value);

  /// 端末ごとの記録のうち、このタブが端末の保存を引き受けているときだけ書いてよいもの（ドライブ同期の記録）。
  /// ⚠️ 別のタブが引き受けた後に、古い記録で上書きしない（別のタブの保存が「同期済み」に見えたり、見えなくなったりする）。
  ///   引き継がれていれば TabTakenOverException
  Future<void> putOwnedValue(String key, Object value) async {
    final kv = await _engine.open();
    await tabs.exclusive(() async {
      tabs.ensureOwned(kv);
      await kv.put(key, value);
    });
  }

  /// 端末に入っている家計データの値を、読み解かずにそのまま返す（読めなかったときの復旧点・診断・書き出しに使う）
  Future<Map<String, Object>> rawStoredValues() async {
    final kv = await _engine.open();
    return {
      for (final k in HouseholdCodec.storageKeys)
        if (kv.get(k) != null) k: kv.get(k)!,
    };
  }

  // ───── 取り込み（置き換え） ─────

  /// 取り込む前の全キーを復旧点に書く。書けなければ StorageWriteFailure（上書きを始めない）。
  Future<void> writeRestorePoint({required Map<String, Object> before, required Map<String, Object> after}) =>
      _engine.writeRestorePoint(before: before, after: after);

  /// 取り込んだ状態の保存が失敗したあと、端末を取り込む前（[before]）へ戻す。
  /// 戻せなければ「回復待ち」（復旧点が残る → 次の起動で戻す）。
  /// [after] にあって [before] に無いキーは、取り込みで増えたものなので消す。
  /// ⚠️ 回復不能（元が混ざっている可能性）のときは書き戻さず、そのまま。
  Future<void> rollbackFailedImport({required Map<String, Object> before, required Map<String, Object> after}) async {
    if (storageIssue == StorageIssue.unrecoverable) return;
    try {
      await _engine.restoreValues(before, added: after.keys.where((k) => !before.containsKey(k)));
      _engine.hasUnwritten = false; // [before] はいまの中身の全項目。端末に入った
      storageIssue = null;
    } on TabTakenOverException {
      // 端末の保存は、引き受けたタブが復旧点から整える（StartupRecovery）。このタブは触らない
    } catch (_) {
      storageIssue = StorageIssue.recoveryPending;
    }
  }

  /// 取り込み直し・復元が保存まで成功した＝整った状態になった
  void markImportSaved() {
    storageIssue = null;
    markLoaded(); // 読めなかった端末の保存も、確かめたバックアップで置き換わった
  }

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

  /// 前に出した時刻（端末に保存してある変更時刻・同期の時刻）を覚え、次の時刻が必ずそれより後になるようにする。
  /// ⚠️ しないと、端末の時計が戻っていたとき、再起動後の変更の時刻が前回の同期より前になり、「同期済み」に見える
  void seedStamp(DateTime? issued) {
    final last = _lastStamp;
    if (issued != null && (last == null || issued.isAfter(last))) _lastStamp = issued;
  }
}

enum _LoadResult { notYet, loaded, failed }
