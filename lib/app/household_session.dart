// 💡 家計の部品をまとめる側（Phase 5-7b で AppState から移した。設計 §2・§11）。
//   家計データの正本と保存の仕組み（Store）・家計データを変える窓口（Repository）・カレンダーへの書き出し・
//   端末ごとの設定・ドライブ同期の記録・自動バックアップを 1 つずつ作り、起動時の読込・書き出しと取り込み・
//   取り込みの鍵・保存のやり直しの手順を持つ。中身（いつ保存するか・鍵・復旧点・自己修復）は以前の AppState と同じ。
//   main.dart が 1 つ作って根の ProviderScope で渡し、Provider（lib/app/providers.dart）はここから Store・Repository を取る。
//     ⚠️ 2 つ作らない（保存の列・取り込みの鍵が分かれて、後の保存が前の保存を古い値で上書きする）
//   ⚠️ 計算はしない（lib/domain の HouseholdCalc）。外への副作用（カレンダー）は CalendarExport の段取りを通す
import 'dart:async';
import 'dart:convert';
import 'dart:io' show Directory, File, Platform;

import 'package:flutter/foundation.dart' show ChangeNotifier, kIsWeb, visibleForTesting;

import '../data/repositories/balance_repository_local.dart';
import '../data/repositories/budget_repository_local.dart';
import '../data/repositories/calendar_item_repository_local.dart';
import '../data/repositories/card_repository_local.dart';
import '../data/repositories/commitment_repository_local.dart';
import '../data/repositories/shift_repository_local.dart';
import '../data/services/content_hash.dart';
import '../data/services/key_value_store.dart';
import '../data/stores/household_store.dart';
import '../domain/household/backup_format.dart';
import '../domain/household/household_calc.dart';
import '../domain/household/household_codec.dart';
import '../domain/household/household_data.dart' show HouseholdData;
import '../domain/household/kept_records.dart';
import '../domain/household/older_records.dart';
import '../domain/household/repair.dart' as repair;
import '../domain/household/set_aside_records.dart';
import '../domain/household/settled_marks.dart' show keepPaidAmounts;
import '../domain/income/salary_records.dart';
import '../domain/repositories/balance_repository.dart';
import '../domain/repositories/budget_repository.dart';
import '../domain/repositories/calendar_item_repository.dart';
import '../domain/repositories/card_repository.dart';
import '../domain/repositories/commitment_repository.dart';
import '../domain/repositories/shift_repository.dart';
import '../domain/rules/calendar_reminders.dart';
import '../workplace_styles.dart';
import 'auto_backup.dart';
import 'calendar_export.dart';
import 'device_settings.dart';
import 'drive_sync_record.dart';
import 'event_log.dart';
import 'forecast_baseline.dart';
import 'set_aside.dart';

export '../data/stores/household_store.dart' show HouseholdNotReadyException, StartupPhase;
export '../domain/household/backup_format.dart' show BackupFormatException, BackupProblem;

/// 取り込む中身（[isChanged]: 書いてあった中身から直した。[setAside]: 使わなかった控え）
typedef _Incoming = ({HouseholdState state, bool isChanged, SetAsideRecords? setAside});

class HouseholdSession extends ChangeNotifier {
  /// [clock]: 今の日時（テストで固定する）。⚠️ 計算・判定は必ずこれを使う（DateTime.now() を直接読まない）。
  /// [_backupDirectory]・[_backupSupported]: 自動バックアップの書く場所と、書ける端末か（テストで差し替える）
  /// [_tabs]・[_storage]: ほかのタブとの関係と、端末の保存の開き方（テストで 2 つのタブを再現するときに差し替える）
  HouseholdSession({DateTime Function()? clock, this._backupDirectory, this._backupSupported, this._tabs, this._storage = const KeyValueStore()})
      : clock = clock ?? DateTime.now {
    store.tabs.onLost = _stopForOtherTab;
    addListener(_keepForecastBaseline);
  }

  /// 今の日時（注入した時計）
  final DateTime Function() clock;
  final Future<Directory> Function()? _backupDirectory;
  final bool? _backupSupported;
  final TabCoordinator? _tabs;
  final KeyValueStore _storage;

  // ════════════════ 部品 ════════════════

  // 💡 家計データの正本・保存の列・一時保存・復旧点・起動時の回復・取り込みの鍵と世代・変更時刻（lib/data/stores。Phase 4-4・4-6a）。
  //   保存する値・読み方・書き出しの形は HouseholdCodec（lib/domain/household/household_codec.dart）。
  //   ⚠️ 自動バックアップは関数で包む（ここで autoBackup を作ると、端末の設定 → store と循環して初期化できない）
  late final HouseholdStore store = HouseholdStore(clock: clock, onChanged: _onStoreChanged, tabs: _tabs, storage: _storage)
    ..afterCommitSucceeded = () => autoBackup.runIfDue(); // 成功したら自動バックアップを予約

  // 💡 家計データを変える窓口（Phase 4-6。Store の取引を使う）。
  //   ⚠️ カレンダーへの書き出しなどの外部への副作用は Repository でしない（CalendarExport が戻り値で決める）
  late final ShiftRepository shiftRepository =
      ShiftRepositoryLocal(store, newWorkplaceId: newWorkplaceId, workplacePalette: _workplacePalette);
  late final CalendarItemRepository calendarItemRepository = CalendarItemRepositoryLocal(store, newId);
  late final CardRepository cardRepository = CardRepositoryLocal(store, newId);
  late final CommitmentRepository commitmentRepository = CommitmentRepositoryLocal(store, newId);
  late final BalanceRepository balanceRepository = BalanceRepositoryLocal(store, newId);
  late final BudgetRepository budgetRepository = BudgetRepositoryLocal(store);

  /// 端末ごとの設定（家計データではない。書き出し・ドライブ同期に入らない。Phase 5-7a）
  late final DeviceSettingsStore deviceSettings = DeviceSettingsStore(store.putDeviceValue)
    ..addListener(notifyListeners);

  /// ドライブ同期の記録（端末ごと。Phase 5-7a）
  late final DriveSyncRecord driveSyncRecord = DriveSyncRecord(store.putOwnedValue)..addListener(notifyListeners);

  /// 「見込みが変わった理由」で比べる前回の記録（端末ごと。Phase 7c）
  late final ForecastBaseline forecastBaseline = ForecastBaseline(store.putOwnedValue);

  /// 同じ家計の続きと確かめられず、使わなかった控え（本人が選ぶまで取っておく）
  late final SetAside setAside = SetAside(store.putOwnedValue);

  /// 動作の記録（端末ごと。種類・結果・時刻・件数だけ。Phase 7g）
  late final EventLog eventLog = EventLog(store.putOwnedValue, clock: clock);

  StorageIssue? _loggedIssue; // 最後に記録した、保存の状態

  void _onStoreChanged() {
    if (store.storageIssue != _loggedIssue) {
      _loggedIssue = store.storageIssue;
      eventLog.add(LogKind.save, switch (_loggedIssue) {
        null => LogResult.recovered,
        StorageIssue.saveFailed => LogResult.failed,
        _ => LogResult.damaged,
      });
    }
    notifyListeners();
  }

  Future<T> _logged<T>(LogKind kind, Future<T> work) async {
    try {
      final result = await work;
      eventLog.add(kind, LogResult.ok);
      return result;
    } catch (_) {
      eventLog.add(kind, LogResult.failed);
      rethrow;
    }
  }

  // 比べる記録がまだ無ければ、いまの見込みで取る。💡 残高を一度も入力していない間は取らない（見込みになっていないため）
  void _keepForecastBaseline() {
    if (!isLoaded || dataLocked || store.state.balanceUpdatedAt == null) return;
    forecastBaseline.keep(() => calc.forecast.record(), month: clock());
  }

  /// カレンダーへの書き出しの段取り（lib/app/calendar_export.dart。Phase 5-4a）
  late final CalendarExport calendarExport = CalendarExport(
    store: store,
    shifts: shiftRepository,
    items: calendarItemRepository,
    calc: () => calc,
    clock: clock,
    shiftReminder: () => deviceSettings.value.shiftReminder,
    shortfallAlerts: () => deviceSettings.value.shortfallAlerts,
  );

  /// 自動バックアップ（端末アプリだけ）
  late final AutoBackup autoBackup = AutoBackup(
    settings: deviceSettings,
    exportJson: exportJson,
    clock: clock,
    canWrite: () => !dataLocked && !uploadsBlocked,
    directory: _backupDirectory,
    supported: _backupSupported,
  );

  /// 家計データの計算の入口（呼ぶたびに今の値で作る。⚠️ 取引の外で持ち続けない）
  HouseholdCalc get calc => HouseholdCalc(store.state, clock());

  // 💡 一括追加でも衝突しないユニークID（マイクロ秒＋連番）。
  //   ID の採番は時計と無関係に一意であればよいので DateTime.now() のまま（テストで固定した時計だと重なる）
  int _idCounter = 0;
  String newId() => '${DateTime.now().microsecondsSinceEpoch}-${_idCounter++}';

  String newWorkplaceId() => 'wp-${newId()}';

  // 同期の表示に使う端末名（ドライブのバックアップを、どの端末が書いたか分かるように）
  String get deviceLabel {
    if (kIsWeb) return 'ブラウザ（Web版）';
    return Platform.isIOS ? 'iPhone/iPad' : 'この端末';
  }

  // 自動で作る勤務先の色（ARGB。自己修復と CSV の取り込みで使う）。domain・data は Flutter の色を知らないので数値で渡す
  static List<int> get _workplacePalette => [for (final c in workplaceColorPalette) c.toARGB32()];

  // ════════════════ 外への処理を伴う端末の設定 ════════════════

  // 💡 変えたら、まだ始まっていないシフトのカレンダー予定を書き直す（通知の時刻を揃える）
  Future<void> setShiftReminder(ShiftReminder mode) async {
    await deviceSettings.setShiftReminder(mode);
    await calendarExport.rewriteUpcomingShifts();
  }

  // 💡 変えたら、残高不足の見込みの予定を書き直す
  Future<void> setShortfallAlerts(bool on) async {
    await deviceSettings.setShortfallAlerts(on);
    await calendarExport.syncShortfalls();
  }

  // 💡 ON にしたら、その場で自動バックアップを試す（待たない）
  Future<void> setAutoBackupEnabled(bool on) async {
    await deviceSettings.setAutoBackupEnabled(on);
    if (on) autoBackup.run();
  }

  // ════════════════ 書き出し・取り込み ════════════════

  // 全データを1つのJSON文字列に書き出す（機種変・バックアップ用）。
  // ⚠️ 読み終えていない間（読込中・読込の失敗）は断る。空の中身が「正しい形のバックアップ」として残り、
  //   ドライブや正常なバックアップを置き換えてしまうため
  String exportJson() {
    if (!store.isLoaded) throw HouseholdNotReadyException(store.phase);
    final export = HouseholdCodec.toExport(store.state);
    final map = {
      'version': kBackupVersion,
      'exportedAt': clock().toIso8601String(),
      ...export,
      // 💡 以前の版のアプリが取り込んで書き戻しても、捨てられた記録を戻せるように、控えを入れておく（kept_records.dart）
      'paymentNotes': {...store.state.paymentNotes, kKeptRecordsNote: KeptRecords.of(store.state, export).toText()},
    };
    return const JsonEncoder.withIndent('  ').convert(map);
  }

  // エクスポートしたJSONを取り込んで全データを置き換える。入口は 2 つ（中の手順 _import は同じ。違うのは変更時刻の扱いだけ）。
  // 💡 利用者の操作（ファイル・貼り付け・自動バックアップからの復元）＝ importJson
  //     → 家計データが変わったら「この端末での変更」（変更時刻を新しくする）。
  //     ⚠️ 新しくしないと、同期のあとに復元した内容が「同期済み」に見え、別の端末の変更で黙って上書きされる（GPT 再レビュー R1）
  //   ドライブからの取り込み ＝ importFromDrive
  //     → ドライブと同じ中身になっただけなので、変更時刻は変えない（変えると、取り込むたびに上げ直す無限の同期になる）。
  //       同期済みの記録は呼び出し側（DriveSync.pullNow）が、保存まで成功したときだけ付ける
  // 💡 保存が終わるまで待つ（Future）。呼び出し側（ドライブの取り込み・復元）は、
  //   保存まで成功したときだけ「同期済み」「復元しました」にする。
  //   手順:
  //   1) バックアップの形式・項目・型を確かめ（parseHouseholdBackup）、いまのデータとは別の入れ物に読んで自己修復する。
  //      だめなら BackupFormatException（いまのデータ・端末の保存・同期の記録には何も触っていない）
  //   2) メモリの中身を差し替え、取り込む前の全キーを「復旧点」に書く。⚠️ 書けなければ上書きを始めない（中身を戻して例外）
  //   3) 取り込んだ状態を保存（一時保存 → 全キー）。成功で一時保存と復旧点を消す
  //   4) 3 が失敗したら、メモリを戻し、復旧点の値で端末も戻す。それも失敗したら「回復待ち」にして、
  //      次の起動で復旧点から戻す（復旧点は消さずに残る）
  //   💡 端末の保存を読めなかったとき（StartupPhase.failed）も取り込める。復旧点には、読めなかった値をそのまま残す
  //   ⚠️ 取り込みの間は家計データの変更を断る（DataLock）。成功しても失敗しても最後に外す。
  //   [lock]: 呼び出し側が先に鍵を取っているとき（ドライブ: 取得から取り込みまでを 1 つの処理にする）
  Future<void> importJson(String text, {DataLock? lock, String label = 'データを取り込んでいます'}) =>
      _logged(LogKind.restore, _import(text, lock: lock, label: label, byUser: true));

  /// ドライブの内容で全データを置き換える（鍵は、取得の前から呼び出し側が持つ）。
  /// 💡 以前の版のアプリが書いた内容なら、その版が捨てた項目をこの端末から戻す（docs/architecture-plan.md §15 A7）
  /// 戻り値: 戻した項目があったか（取り込んだ中身が、ドライブの内容と違う）
  Future<bool> importFromDrive(String text, {required DataLock lock}) =>
      _logged(LogKind.driveReceive, _import(text, lock: lock, label: 'ドライブから取り込んでいます', byUser: false));

  int? _hashedRevision;
  String _contentHash = '';

  /// いまの中身のハッシュ（ドライブとそろえたときの中身と同じかを、時刻を使わずに決める）。
  /// 💡 先頭に形式の番号を付ける。アプリの更新で項目が増えただけのハッシュの違いを、変更と取り違えないため（番号が違えば比べない）
  String contentHash() {
    if (_hashedRevision != store.revision) {
      _contentHash = '$kContentHashPrefix${contentHashOf(HouseholdCodec.toExport(store.state))}';
      _hashedRevision = store.revision;
    }
    return _contentHash;
  }

  static const String kContentHashPrefix = 'v$kBackupVersion:';

  Future<bool> _import(String text, {required DataLock? lock, required String label, required bool byUser}) {
    if (lock != null && !store.gate.holds(lock)) {
      return Future.error(StateError('取り込みの鍵が有効ではありません'));
    }
    // 💡 取り込めないものは、鍵を取る前に断る（何も変えない・表示も切り替えない）
    final _Incoming incoming;
    try {
      if (store.phase == StartupPhase.loading) throw HouseholdNotReadyException(store.phase);
      incoming = _read(text, byUser: byUser);
    } catch (e) {
      return Future.error(e);
    }
    Future<bool> replace() async {
      await _replaceAll(incoming.state, byUser: byUser);
      // 本人が選んだ中身に入れ替えたら、前に取っておいた控えは、もう当てはまらない
      if (byUser || incoming.setAside != null) await setAside.put(incoming.setAside);
      return incoming.isChanged;
    }

    if (lock != null) return replace();
    final DataLock own;
    try {
      own = acquireDataLock(label);
    } catch (e) {
      return Future.error(e); // 二重の取り込み → 後から来た方を断る（先の取り込みはそのまま続く）
    }
    // 💡 中身の確認から差し替えまでは同じ同期区間で行う（間に他の変更が入らない）
    return replace().whenComplete(() => releaseDataLock(own));
  }

  // 取り込む全文 [text] を、いまのデータとは別の入れ物に読んで、いまの版の記録とそろえる（どこにも書かない。読めなければ例外）
  _Incoming _read(String text, {required bool byUser}) {
    final parsed = parseHouseholdBackup(text), isOlder = parsed.version < kBackupVersion;
    final (kept: records, setAside: unused) = keptRecordsFor(parsed, byUser || !store.isLoaded ? null : store.state);
    final filled = records == null ? null : parsed.withRecordsFrom(records);
    final backup = filled ?? parsed;
    final next = backup.toState(store.isLoaded ? store.copyState() : _unexportedFromStorage);
    final setAside = unused == null ? null : SetAsideRecords.of(next.copy().view(), unused, backup.exportedAt, clock());
    _repair(next); // 起動時と同じ自己修復（B8）。保存はこの後まとめて行う
    migrateSalaryRecords(next, writtenBy: backup.exportedAt); // 以前の版のファイルなら、給料の記録を新しい形へ移す
    final settled = isOlder &&
        settleOlderRecords(next, clock(), kept: records, lostLinks: parsed.kept == null && !parsed.hasLinks, newId: newId);
    return (state: next, isChanged: filled != null || settled, setAside: setAside);
  }

  /// [text] を取り込んだときの計算（試しに見るだけ。どこにも書かない）
  HouseholdCalc calcOf(String text) => HouseholdCalc(_read(text, byUser: true).state.view(), clock());

  /// 自動バックアップのファイルから全データを置き換える
  Future<void> restoreFromBackup(File file) async {
    final text = await file.readAsString();
    await importJson(text, label: 'バックアップから復元しています');
  }

  /// 書き出す中身が同じか（ID・記録まで含めた全項目。書き出しに入らない端末の設定は見ない）
  static bool _sameContent(HouseholdData a, HouseholdData b) =>
      jsonEncode(HouseholdCodec.toExport(a)) == jsonEncode(HouseholdCodec.toExport(b));

  Future<void> _replaceAll(HouseholdState next, {required bool byUser}) async {
    // 💡 利用者が復元した内容は「この端末での変更」。変更時刻も取り込む値の 1 つとして一緒に保存する
    //   （失敗して元に戻すとき・途中で終了して復旧点から戻すときも、中身と時刻が必ずそろう）。
    //   ⚠️ いまと同じ中身なら変えない（同期済みのまま）。読めなかった端末の復元は、比べる元が無いので変更とみなす
    if (byUser && !(store.isLoaded && _sameContent(store.state, next.view()))) {
      next.dataUpdatedAt = store.issueStamp();
    }
    final afterValues = HouseholdCodec.toStorage(next.view());
    final loadedValues = store.isLoaded ? store.persistedValues() : null;
    final previous = store.replaceState(next);
    _lockSnapshot = store.copyState();
    final Map<String, Object> beforeValues;
    // ⚠️ 取り込み前に始まっていた保存を終わらせてから復旧点を書く。
    //   走っている保存は成功すると復旧点を消すので、先に書くと「戻す先」が消えて、
    //   取り込みの保存が途中で止まったときに取り込む前の状態へ戻せなくなる。
    //   （書く値はその保存を頼んだ時点のものなので、取り込んだ内容とは混ざらない。
    //    失敗しても、取り込む前の状態は beforeValues として復旧点に入る）
    await store.drain();
    try {
      // ⚠️ 読めなかった端末の保存は、メモリ（空）ではなく、端末にある値をそのまま「取り込む前」とする
      beforeValues = loadedValues ?? await store.rawStoredValues();
      await store.writeRestorePoint(before: beforeValues, after: afterValues);
    } catch (_) {
      store.replaceState(previous);
      rethrow; // StorageWriteFailure（復旧点の保存）。⚠️ 上書きは始めていない
    }
    try {
      await store.writeImported(afterValues);
    } catch (_) {
      store.replaceState(previous);
      // 端末も取り込む前へ戻す。戻せなければ回復待ち（復旧点が残る → 次の起動で戻す）。
      // ⚠️ 回復不能（元が混ざっている可能性）なら書き戻さず、そのまま
      await store.rollbackFailedImport(before: beforeValues, after: afterValues);
      rethrow;
    }
    store.markImportSaved(); // 💡 取り込み直し・復元が保存まで成功した＝整った状態になった
    if (byUser) forecastBaseline.forget(); // 復元した中身を、復元の前の見込みと比べない（鍵を外すときに取り直す）
    _loadError = null; // 読めなかった端末の保存も、確かめた中身で置き換わった
    _importSucceededUnderLock = true;
    // 💡 画面への通知は、鍵を外すとき（releaseDataLock）にまとめて行う
  }

  // ════════════════ 取り込み中の変更の停止 ════════════════
  // 💡 鍵と世代は HouseholdStore.gate（lib/data/stores/import_gate.dart。取り込み中は変更を断る・自動の処理は待つ）。
  //   ここは家計データの側（鍵を持っている間の正しい中身・画面への通知・終わったあとの自動バックアップ）を持つ。
  //   ⚠️ 変更を受け付けてから巻き戻すと、入力した内容が黙って消える（GPT 再レビューの残件）。
  HouseholdState? _lockSnapshot; // 鍵を持っている間の正しい中身（安全網の巻き戻し用）
  bool _importSucceededUnderLock = false;

  /// 取り込み中なら true（画面はこれで全体を覆う）
  bool get dataLocked => store.gate.locked;

  /// いま何をしているか（取り込み中でなければ null）
  String? get dataLockLabel => store.gate.label;

  /// 鍵を取る。もう取り込み中なら DataLockedException（二重の取り込みを断る）。
  DataLock acquireDataLock(String label) {
    final lock = store.gate.acquire(label);
    _lockSnapshot = store.copyState();
    _importSucceededUnderLock = false;
    notifyListeners();
    return lock;
  }

  /// 鍵を外す（成功でも失敗でも必ず呼ぶ）。待っていた自動の処理を動かす。
  void releaseDataLock(DataLock lock) {
    if (!store.gate.release(lock)) return;
    _lockSnapshot = null;
    _onStoreChanged(); // 💡 ドライブの自動保存・不足の見込みの書き直しは、この通知でまた予約される
    if (_importSucceededUnderLock) {
      _importSucceededUnderLock = false;
      autoBackup.runIfDue(); // 取り込みの保存の直後は鍵を持っていて見送ったため
    }
  }

  /// 鍵を持ったまま処理する（ドライブの取り込み: 取得 → 判定 → 取り込み を 1 つの処理にする）
  Future<T> runWithDataLock<T>(String label, Future<T> Function(DataLock lock) body) async {
    final lock = acquireDataLock(label);
    try {
      return await body(lock);
    } finally {
      releaseDataLock(lock);
    }
  }

  // ════════════════ 別のタブで開いているとき（Phase 6a） ════════════════
  // 💡 端末の保存は全部のタブで共有。編集・保存・同期できるのは 1 つのタブだけにする（lib/data/stores/tab_coordinator.dart）。
  //   別のタブが引き受けたら、取り込みと同じ鍵を持ったままにする。だから、変更は断り、自動の処理は待ち、
  //   ドライブへの保存・自動バックアップはせず、画面は全体を覆う（取り込み中の仕組みをそのまま使う）。
  DataLock? _otherTabLock;

  /// 別のタブで開いているので、このタブを止めているか
  bool get stoppedForOtherTab => _otherTabLock != null;

  static const String kOtherTabMessage = '別のタブで開いているため、このタブでは変更できません';

  void _stopForOtherTab() {
    // 取り込みの途中なら、それが終わる（端末には書けずに元へ戻る）のを待ってから止める
    unawaited(store.gate.runWhenEditable(() {
      if (!store.tabs.lost || _otherTabLock != null) return; // 待っている間に、このタブが引き受け直した
      _otherTabLock = store.gate.acquire('別のタブで開いています', message: kOtherTabMessage);
      _lockSnapshot = store.copyState();
      _importSucceededUnderLock = false;
      notifyListeners();
    }));
  }

  /// 画面に戻ってきたときに、別のタブが引き受けていないかを確かめる
  Future<void> checkOtherTabs() => store.checkOtherTabs();

  /// 「このタブで続ける」: 別のタブが保存した最新の中身を読み直してから、このタブが引き受ける（別のタブは止まる）。
  /// ⚠️ このタブで保存できていなかった変更は捨てる（古い中身の上の変更なので、重ねると別のタブの変更を消す）
  Future<void> continueInThisTab() async {
    final lock = _otherTabLock;
    if (lock == null || _loading != null) return;
    await store.drain(); // 断られる保存が残っていれば、終わらせてから読む
    try {
      await (_loading = _reload().whenComplete(() => _loading = null));
    } finally {
      _otherTabLock = null;
      releaseDataLock(lock);
    }
  }

  // 読み直し（鍵を持ったまま）。読めるまで今の中身を正本にしておく（読めなければ読込の失敗の画面へ）
  Future<void> _reload() async {
    _loadError = null;
    try {
      await _loadDataInner();
      eventLog.add(LogKind.otherTab, store.uploadsBlocked ? LogResult.damaged : LogResult.ok);
    } catch (e) {
      _loadError = e;
      store.markLoadFailed();
      eventLog.add(LogKind.otherTab, LogResult.failed);
      rethrow;
    }
  }

  /// 自動の処理の変更は、取り込みが終わるまで待ってから行う（断らずに保留する）。
  Future<T> runWhenEditable<T>(T Function() action) => store.gate.runWhenEditable(action);

  /// 取り込み中なら DataLockedException、読み終えていなければ HouseholdNotReadyException（保存する操作の最初に呼ぶ）
  void ensureEditable() => store.ensureEditable();

  // ════════════════ 保存 ════════════════
  // 💡 保存は「全部そろったときだけ有効」にする（一時保存 → 全キー → 一時保存を消す）。
  //   仕組みは HouseholdStore（lib/data/stores/persistence_engine.dart・startup_recovery.dart）。

  /// 保存データが整っていない可能性がある間・読めていない間は、正常なコピー（ドライブ・バックアップ・カレンダー）を上書きしない
  bool get uploadsBlocked => store.uploadsBlocked;

  // 💡 廃止した機能（メールから予定を探す。2026-12 に削除）の保存キー。
  //   読まない・書かない・書き出さない・消さない（設計 §13 Q5）。端末に残っている値はそのまま残る。
  //   ⚠️ 保存する値（HouseholdCodec.toStorage）に戻さないこと（戻すと空の値で上書きされる）。登録済みの予定・シフトは saved_events・saved_shifts にあり、
  //     提案への参照を持たないので影響しない。test/retired_mail_schedule_test.dart で固定。
  static const List<String> kRetiredKeys = [
    'saved_schedule_suggestions',
    'saved_mail_entity_links',
    'local_mail_schedule_rules',
    'local_mail_schedule_scan_at',
  ];

  Future<void> saveData({bool markModified = true}) {
    if (markModified && dataLocked) {
      // ⚠️ 安全網: 取り込み中に、断る確認（ensureEditable）を通らずに書き換えた経路がある。
      //   その変更は保存せず、取り込み中の正しい中身へ戻して断る（取り込みの保存に混ぜない）。
      //   ここに来るのは不具合なので、見つけたら書き換える側に ensureEditable / runWhenEditable を足す。
      final label = dataLockLabel!;
      final snap = _lockSnapshot;
      if (snap != null) {
        store.replaceState(snap);
        _lockSnapshot = store.copyState();
        notifyListeners();
      }
      final f = Future<void>.error(DataLockedException(label));
      f.catchError((_) {});
      return f;
    }
    if (!store.isLoaded) {
      // ⚠️ 読み終えていない・読めなかった。空の中身で端末の保存を上書きしない
      final f = Future<void>.error(HouseholdNotReadyException(store.phase));
      f.catchError((_) {});
      return f;
    }
    // 💡 変更時刻を進め、リビジョンを上げて保存の列に並べる（HouseholdStore.commit）。
    // ⚠️ 呼び出し側の多くは待たない。失敗は storageIssue で画面に出すので、未処理の例外にしない
    //   （待っている呼び出し側には、そのまま例外が届く）。
    return store.commit(markModified: markModified); // 成功したら自動バックアップを予約（afterCommitSucceeded）
  }

  /// 保存をやり直す（保存に失敗・回復待ちのとき、画面のボタンから）。成功したら true。
  Future<bool> retryStorage() async {
    if (dataLocked) return false; // 取り込み中は取り込みの保存を待つ
    // 💡 変更時刻は新しくしないが、いまの値（保存に失敗した変更の時刻）は必ず一緒に書く（HouseholdStore.commit）
    try {
      await saveData(markModified: false);
      return true;
    } catch (_) {
      return false;
    }
  }

  // ════════════════ 起動時の読込 ════════════════
  // 💡 起動の段階（StartupPhase。lib/data/stores/household_store.dart）: 読込中 → 正常・回復待ち／読めなかった。
  // ⚠️ 読み終える前の画面は初期値（残高0円・明細なし）なので、そのまま出すと
  //   「0円→実際の金額」と一瞬切り替わって見える。読み終えるまで待つ。
  //   起動時の同期（Gmail・ドライブ）も、読み終えてから始める（空の状態に重ねないため）。
  // ⚠️ 読めなかったときは「読み終えた」にしない（GPT 第 2 回レビュー。以前は途中の例外でも正常として起動し、
  //   次の 1 回の変更で、読めなかった項目を空の値で端末とドライブに上書きできた）。
  //   画面は読込の失敗の画面だけを出し（lib/widgets/app_gate.dart）、読み直し・復元・診断ができる。

  StartupPhase get phase => store.phase;

  /// 家計データを読めているか（正常・回復待ち）
  bool get isLoaded => store.isLoaded;

  /// 読めなかった理由（読めたら null）。⚠️ 値が混じることがあるので、そのまま画面に出さない（種類だけ使う）
  Object? get loadError => _loadError;
  Object? _loadError;

  final Completer<void> _firstLoad = Completer<void>();

  /// 最初の読込が終わるまで待つ。⚠️ 読めなくても必ず終わる（待っている側が止まったままにならない）。
  /// 読めたかは [isLoaded] で確かめる
  Future<void> get ready => _firstLoad.future;

  Future<void>? _loading;

  /// 端末の保存を読む。起動時と、読めなかったときの「もう一度読み込む」で呼ぶ。読めなければ例外（段階は failed になる）
  Future<void> load() => _loading ??= _load().whenComplete(() => _loading = null);

  Future<void> _load() async {
    if (dataLocked) throw DataLockedException(dataLockLabel!); // 取り込みの途中で読み直さない
    store.beginLoad();
    _loadError = null;
    try {
      await _loadDataInner();
      eventLog.add(
        LogKind.startup,
        store.uploadsBlocked ? LogResult.damaged : (store.recoveredOnStartup ? LogResult.recovered : LogResult.ok),
      );
    } catch (e) {
      _loadError = e;
      store.markLoadFailed();
      eventLog.add(LogKind.startup, LogResult.failed);
      rethrow;
    } finally {
      if (!_firstLoad.isCompleted) _firstLoad.complete();
      notifyListeners();
    }
  }

  // 💡 一度きりの移行（2026-08 までの給料を受け取り済みにする）の済み印。端末ごとの印で、家計データではない
  static const String _kSalaryMigrationFlag = 'migrated_salary_paid_through_202608';

  // 読めなかったときに取り込む土台（バックアップに入れていない項目＝変更時刻・カレンダーへの自動書き出しだけを、読めれば読む）
  HouseholdState _unexportedFromStorage = HouseholdState();

  Future<void> _loadDataInner() async {
    // 💡 前回の保存・取り込みが途中で止まっていたら、まず整った状態へ戻す（HouseholdStore.openForLoad）
    final pv = await store.openForLoad();
    _loggedIssue = store.storageIssue; // 起動の結果として記録する
    // ── 端末ごとの設定・ドライブ同期の記録（家計データではない。書き出し・ドライブ同期に入らない） ──
    // 💡 家計データより先に読む（家計データを読めなくても、ドライブからの復元で同期の設定を既定値で上書きしない）。
    //   ⚠️ これが読めなくても家計データは読む（既定値のまま。設定の値 1 つで家計簿を開けなくしない）
    for (final read in [deviceSettings.load, driveSyncRecord.load, forecastBaseline.load, setAside.load, eventLog.load]) {
      try {
        read(pv);
      } catch (_) {}
    }
    _unexportedFromStorage = HouseholdCodec.readUnexported(pv);
    // ⚠️ 出したことのある時刻より前の変更時刻を出さない（端末の時計が戻っていると、変更が「同期済み」に見える）
    store.seedStamp(_unexportedFromStorage.dataUpdatedAt);
    store.seedStamp(driveSyncRecord.syncedAt);

    // ⚠️ 読込の途中では保存しない。保存する値はその瞬間の全項目なので、読み終える前に保存すると
    //   まだ読んでいない項目（残高・定期支払いなど）を空の値で端末に書いてしまう（2026-12-18 に見つけた。
    //   ID が重なった旧データの振り直しで、再起動すると残高が 0 円になった。test/data/startup_writes_test.dart）。
    //   直したもの・初回の書き込みは印だけ付けて、読み終えてから 1 回だけ保存する。
    // 💡 新しい入れ物に読む（途中で例外になっても、正本に読みかけの中身が残らない）
    final next = HouseholdState();
    var repaired = false; // 直した（＝この端末での変更として保存する）
    var firstWrite = false; // 初回の既定のカード・記録の移行（変更時刻は変えずに保存する）
    var salaryMigration = false;

    // 💡 家計データ（HouseholdCodec.readStorage）。ここでは保存しない（直したこと・初回の書き込みは印だけ）
    final report = HouseholdCodec.readStorage(next, pv, newId: newId);
    if (report.reassignedIds) repaired = true; // 旧データの重複した明細の ID を振り直した
    if (report.seededCards) firstWrite = true; // 初回起動: 既定のカードを書き込んだ
    // 💡 一度だけの移行: 2026年8月までの給料は受け取り済みとして扱う
    //   （既存ユーザーは8月分まで入金済みのため、9月分から選択肢に出す）
    //   ⚠️ 家計のキーは保存の列で書く（以前は直接書いていて、一時保存を飛ばしていた）。済み印は保存が成功してから書く
    if (!(pv.getBool(_kSalaryMigrationFlag) ?? false)) {
      next.salaryPaidThroughMonth ??= DateTime(2026, 8);
      firstWrite = true;
      salaryMigration = true;
    }

    // 💡 使わなかった控えは、直す前の中身と一緒に取っておく（本人が選ぶ）。⚠️ 家計データの保存で、控えのキーは上書きされる。先に書き終える
    if (report.older?.setAside case final unused?) {
      final records = SetAsideRecords.of(next.copy().view(), unused, next.dataUpdatedAt, clock());
      if (records != null) await setAside.put(records);
    }
    if (_repair(next)) repaired = true;
    // 💡 給料の受け取りの記録を新しい形へ移す（以前の版のデータ・以前の版が保存し直したデータ）。
    //   移しただけでは「この端末での変更」に数えない（全部の端末が更新しても、移行だけでは同期の競合にならない）
    if (migrateSalaryRecords(next)) firstWrite = true;
    // 💡 以前の版のアプリが保存したデータ（更新する前・以前の版が書き戻した）。書いた版の印を付け直すために、直すものが無くても保存する
    if (report.older case (:final kept, :final lostLinks, setAside: _) when !report.seededCards) {
      settleOlderRecords(next, clock(), kept: kept, lostLinks: lostLinks, newId: newId);
      firstWrite = true;
    }
    // 💡 IDの無い旧シフトに採番したIDを保存する（次の起動で別のIDにならないように）
    //   ⚠️ legacyId は読み込んだ時点の印なので、起動時だけ見る（自己修復に入れると冪等でなくなる）
    if (next.shifts.values.any((l) => l.any((s) => s.legacyId))) repaired = true;

    // ── ここまで全部読めたら、正本にする ──
    store.replaceState(next);
    store.markLoaded();
    // 💡 「このタブで続ける」の読み直しは鍵を持ったまま行う（安全網で古い中身へ巻き戻さない）
    if (dataLocked) _lockSnapshot = store.copyState();
    if (repaired) {
      // 直した＝この端末での変更（以前と同じ。自動バックアップの予約も含む）。
      // ⚠️ saveData ではなく commit（saveData は鍵を持っている間の変更を断る）
      final saved = store.commit();
      if (firstWrite) await _afterFirstWrite(saved, salaryMigration: salaryMigration);
    } else if (firstWrite) {
      // 💡 初回の書き込みは「この端末での編集」に数えない（変更時刻を変えない。以前の直接の書き込みと同じ）。
      //   自動バックアップも予約しない（空のデータでその日のバックアップを使い切らないため）
      await _afterFirstWrite(store.write(store.persistedValues()), salaryMigration: salaryMigration);
    }
  }

  // 初回の書き込みの保存が終わるまで待つ（読み終える前に済ませる。以前も直接の書き込みを待っていた）。
  // 一度きりの移行の済み印は、保存が成功したときだけ書く。
  // ⚠️ 失敗したら印を書かない（次の起動でもう一度移行する。`??=` なので結果は同じ）。失敗は storageIssue に出る
  Future<void> _afterFirstWrite(Future<void> saved, {required bool salaryMigration}) async {
    try {
      await saved;
      if (salaryMigration) await store.putDeviceValue(_kSalaryMigrationFlag, true);
    } catch (_) {}
  }

  // ───── 読めなかったときの診断・退避 ─────

  /// 読めなかった保存データの説明（どの項目が読めないか・大きさ）。⚠️ 中身（金額・名前）は入れない
  Future<String> startupDiagnosis() async {
    final sb = StringBuffer()
      ..writeln('起動の状態: ${phase.name}')
      ..writeln('読めなかった理由の種類: ${_loadError == null ? 'なし' : _loadError.runtimeType}');
    try {
      final stored = await store.rawStoredValues();
      sb.writeln('端末にある家計データの項目: ${stored.length} 件');
      final unreadable = HouseholdCodec.unreadableKeys(stored);
      sb.writeln(unreadable.isEmpty ? '読めない項目: なし' : '読めない項目:');
      for (final k in unreadable) {
        sb.writeln('  $k（${'${stored[k]}'.length} 文字）');
      }
    } catch (e) {
      sb.writeln('端末の保存を開けません（${e.runtimeType}）');
    }
    if (eventLog.entries.isNotEmpty) sb.write('────────────\n最近の動作の記録:\n${describeLog(eventLog.entries, limit: 20)}');
    return sb.toString();
  }

  /// 端末にある保存データを、読み解かずにそのまま書き出す（直す・調べるための退避。
  /// ⚠️ バックアップの形ではないので、このアプリでは取り込めない）
  Future<String> exportRawStorage() async => const JsonEncoder.withIndent('  ')
      .convert({'rawStorageOf': 'pocket_maid', 'savedAt': clock().toIso8601String(), 'values': await store.rawStoredValues()});

  // ───── 自己修復 ─────
  // 💡 古いデータの形をいまの形にそろえる。中身は lib/domain/household/repair.dart（Phase 4-4）。
  //   起動時の読込と、取り込み（ドライブ・バックアップ）の両方でここを通す（B8）。どちらも、まだ正本でない入れ物に当てる。
  //   ・何度走らせても結果が同じ（2回目は何も変えず false を返す）
  //   ・失った情報を推測で作らない（例: 消えた予定のIDは戻さない）
  //   戻り値: 何か直したら true（呼び出し側が保存する）
  bool _repair(HouseholdState h) => [_repairRows(h), keepPaidAmounts(h)].contains(true);

  bool _repairRows(HouseholdState h) => repair.repairHousehold(
        repair.RepairTarget(
          shifts: h.shifts,
          workplaces: h.workplaces,
          payments: h.payments,
          installments: h.installments,
          loans: h.loans,
          plannedExpenses: h.plannedExpenses,
          handledDrawIds: h.handledDrawIds,
          paidPlannedExpenseKeys: h.paidPlannedExpenseKeys,
        ),
        billing: HouseholdCalc(h.view(), clock()).billing,
        workplacePalette: _workplacePalette,
        newWorkplaceId: newWorkplaceId,
      );

  /// いまの家計データに自己修復を当てる（テスト用。起動・取り込みと同じ中身）
  @visibleForTesting
  bool repairData() {
    final next = store.copyState();
    final changed = [_repair(next), migrateSalaryRecords(next)].contains(true);
    if (changed) store.replaceState(next);
    return changed;
  }
}
