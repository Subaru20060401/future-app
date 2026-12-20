// 💡 家計の部品をまとめる側（Phase 5-7b で AppState から移した。設計 §2・§11）。
//   家計データの正本と保存の仕組み（Store）・家計データを変える窓口（Repository）・カレンダーへの書き出し・
//   端末ごとの設定・ドライブ同期の記録・自動バックアップを 1 つずつ作り、起動時の読込・書き出しと取り込み・
//   取り込みの鍵・保存のやり直しの手順を持つ。中身（いつ保存するか・鍵・復旧点・自己修復）は以前の AppState と同じ。
//   ⚠️ 移行中は AppState がこれを作り、同じ名前のメソッドはここを呼ぶ（まだ移していない画面・テストのため）。
//     Riverpod の Provider（lib/app/providers.dart）もここから Store・Repository を取る。5-8 で AppState を外す
//   ⚠️ 計算はしない（lib/domain の HouseholdCalc）。外への副作用（カレンダー）は CalendarExport の段取りを通す
import 'dart:async';
import 'dart:convert';
import 'dart:io' show Directory, File, Platform;

import 'package:flutter/foundation.dart' show ChangeNotifier, kIsWeb;

import '../data/repositories/balance_repository_local.dart';
import '../data/repositories/budget_repository_local.dart';
import '../data/repositories/calendar_item_repository_local.dart';
import '../data/repositories/card_repository_local.dart';
import '../data/repositories/commitment_repository_local.dart';
import '../data/repositories/shift_repository_local.dart';
import '../data/stores/household_store.dart';
import '../domain/household/household_calc.dart';
import '../domain/household/household_codec.dart';
import '../domain/household/repair.dart' as repair;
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

class HouseholdSession extends ChangeNotifier {
  /// [clock]: 今の日時（テストで固定する）。⚠️ 計算・判定は必ずこれを使う（DateTime.now() を直接読まない）。
  /// [_backupDirectory]・[_backupSupported]: 自動バックアップの書く場所と、書ける端末か（テストで差し替える）
  HouseholdSession({DateTime Function()? clock, this._backupDirectory, this._backupSupported})
      : clock = clock ?? DateTime.now;

  /// 今の日時（注入した時計）
  final DateTime Function() clock;
  final Future<Directory> Function()? _backupDirectory;
  final bool? _backupSupported;

  // ════════════════ 部品 ════════════════

  // 💡 家計データの正本・保存の列・一時保存・復旧点・起動時の回復・取り込みの鍵と世代・変更時刻（lib/data/stores。Phase 4-4・4-6a）。
  //   保存する値・読み方・書き出しの形は HouseholdCodec（lib/domain/household/household_codec.dart）。
  //   ⚠️ 自動バックアップは関数で包む（ここで autoBackup を作ると、端末の設定 → store と循環して初期化できない）
  late final HouseholdStore store = HouseholdStore(clock: clock, onChanged: notifyListeners)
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
  late final DriveSyncRecord driveSyncRecord = DriveSyncRecord(store.putDeviceValue)..addListener(notifyListeners);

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
  HouseholdCalc get calc => HouseholdCalc(store.state.view(), clock());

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
  String exportJson() {
    final map = {
      'version': 1,
      'exportedAt': clock().toIso8601String(),
      ...HouseholdCodec.toExport(store.state),
    };
    return const JsonEncoder.withIndent('  ').convert(map);
  }

  // エクスポートしたJSONを取り込んで全データを置き換える。
  // 💡 保存が終わるまで待つ（Future）。呼び出し側（ドライブの取り込み・復元）は、
  //   保存まで成功したときだけ「同期済み」「復元しました」にする。
  //   手順:
  //   1) メモリで読み込む（壊れていたらメモリを戻して終わり。端末には何も書かない）
  //   2) 取り込む前の全キーを「復旧点」に書く。⚠️ 書けなければ上書きを始めない（メモリを戻して例外）
  //   3) 取り込んだ状態を保存（一時保存 → 全キー）。成功で一時保存と復旧点を消す
  //   4) 3 が失敗したら、メモリを戻し、復旧点の値で端末も戻す。それも失敗したら「回復待ち」にして、
  //      次の起動で復旧点から戻す（復旧点は消さずに残る）
  //   ⚠️ 取り込みの間は家計データの変更を断る（DataLock）。成功しても失敗しても最後に外す。
  //   [lock]: 呼び出し側が先に鍵を取っているとき（ドライブ: 取得から取り込みまでを 1 つの処理にする）
  Future<void> importJson(String text, {DataLock? lock, String label = 'データを取り込んでいます'}) {
    if (lock != null) {
      if (!store.gate.holds(lock)) {
        return Future.error(StateError('取り込みの鍵が有効ではありません'));
      }
      return _importJsonLocked(text);
    }
    // 💡 JSON として読めないものは、鍵を取る前に断る（何も変えない・表示も切り替えない）
    try {
      if (jsonDecode(text) is! Map) throw const FormatException('取り込むデータの形が違います');
    } catch (e) {
      return Future.error(e);
    }
    final DataLock own;
    try {
      own = acquireDataLock(label);
    } catch (e) {
      return Future.error(e); // 二重の取り込み → 後から来た方を断る（先の取り込みはそのまま続く）
    }
    // 💡 鍵の取得とメモリでの読み込みは同じ同期区間で行う（間に他の変更が入らない）
    return _importJsonLocked(text).whenComplete(() => releaseDataLock(own));
  }

  /// 自動バックアップのファイルから全データを置き換える
  Future<void> restoreFromBackup(File file) async {
    final text = await file.readAsString();
    await importJson(text, label: 'バックアップから復元しています');
  }

  Future<void> _importJsonLocked(String text) async {
    final beforeJson = exportJson();
    final beforeValues = store.persistedValues(includeUpdatedAt: true);
    try {
      _importJson(text);
    } catch (_) {
      _importJson(beforeJson, repair: false);
      rethrow;
    }
    _lockSnapshot = exportJson();
    // 💡 成功した取り込みも「この端末での編集」には数えない（更新時刻は変えない）
    final afterValues = store.persistedValues(includeUpdatedAt: false);
    // ⚠️ 取り込み前に始まっていた保存を終わらせてから復旧点を書く。
    //   走っている保存は成功すると復旧点を消すので、先に書くと「戻す先」が消えて、
    //   取り込みの保存が途中で止まったときに取り込む前の状態へ戻せなくなる。
    //   （書く値はその保存を頼んだ時点のものなので、取り込んだ内容とは混ざらない。
    //    失敗しても、取り込む前の状態は beforeValues として復旧点に入る）
    await store.drain();
    try {
      await store.writeRestorePoint(before: beforeValues, after: afterValues);
    } catch (_) {
      _importJson(beforeJson, repair: false);
      rethrow; // StorageWriteFailure（復旧点の保存）。⚠️ 上書きは始めていない
    }
    try {
      await saveData(markModified: false);
    } catch (_) {
      _importJson(beforeJson, repair: false);
      // 端末も取り込む前へ戻す。戻せなければ回復待ち（復旧点が残る → 次の起動で戻す）。
      // ⚠️ 回復不能（元が混ざっている可能性）なら書き戻さず、そのまま
      await store.rollbackFailedImport(beforeValues);
      rethrow;
    }
    store.markImportSaved(); // 💡 取り込み直し・復元が保存まで成功した＝整った状態になった
    _importSucceededUnderLock = true;
    // 💡 画面への通知は、鍵を外すとき（releaseDataLock）にまとめて行う
  }

  // [repair]: 取り込んだ後に自己修復するか。⚠️ 失敗時の巻き戻しでは修復しない（元の状態にそのまま戻す）
  void _importJson(String text, {bool repair = true}) {
    final map = jsonDecode(text) as Map<String, dynamic>;
    // 💡 置き換え（マージしない）。中身は HouseholdCodec.readExport（lib/domain/household/household_codec.dart）
    HouseholdCodec.readExport(store.state, map);
    store.bumpRevision();
    if (repair) repairData(); // 起動時と同じ自己修復（B8）。保存は importJson がまとめて行う
  }

  // ════════════════ 取り込み中の変更の停止 ════════════════
  // 💡 鍵と世代は HouseholdStore.gate（lib/data/stores/import_gate.dart。取り込み中は変更を断る・自動の処理は待つ）。
  //   ここは家計データの側（鍵を持っている間の正しい中身・画面への通知・終わったあとの自動バックアップ）を持つ。
  //   ⚠️ 変更を受け付けてから巻き戻すと、入力した内容が黙って消える（GPT 再レビューの残件）。
  String? _lockSnapshot; // 鍵を持っている間の正しい中身（安全網の巻き戻し用）
  bool _importSucceededUnderLock = false;

  /// 取り込み中なら true（画面はこれで全体を覆う）
  bool get dataLocked => store.gate.locked;

  /// いま何をしているか（取り込み中でなければ null）
  String? get dataLockLabel => store.gate.label;

  /// 鍵を取る。もう取り込み中なら DataLockedException（二重の取り込みを断る）。
  DataLock acquireDataLock(String label) {
    final lock = store.gate.acquire(label);
    _lockSnapshot = exportJson();
    _importSucceededUnderLock = false;
    notifyListeners();
    return lock;
  }

  /// 鍵を外す（成功でも失敗でも必ず呼ぶ）。待っていた自動の処理を動かす。
  void releaseDataLock(DataLock lock) {
    if (!store.gate.release(lock)) return;
    _lockSnapshot = null;
    notifyListeners(); // 💡 ドライブの自動保存・不足の見込みの書き直しは、この通知でまた予約される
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

  /// 自動の処理の変更は、取り込みが終わるまで待ってから行う（断らずに保留する）。
  Future<T> runWhenEditable<T>(T Function() action) => store.gate.runWhenEditable(action);

  /// 取り込み中なら DataLockedException（保存する操作の最初に呼ぶ）
  void ensureEditable() => store.gate.ensureEditable();

  // ════════════════ 保存 ════════════════
  // 💡 保存は「全部そろったときだけ有効」にする（一時保存 → 全キー → 一時保存を消す）。
  //   仕組みは HouseholdStore（lib/data/stores/persistence_engine.dart・startup_recovery.dart）。

  /// 保存データが整っていない可能性がある間は、正常なコピー（ドライブ・バックアップ）を上書きしない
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
        _importJson(snap, repair: false);
        notifyListeners();
      }
      final f = Future<void>.error(DataLockedException(label));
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
    try {
      await saveData(markModified: false);
      return true;
    } catch (_) {
      return false;
    }
  }

  // ════════════════ 起動時の読込 ════════════════

  // 💡 端末に保存したデータを読み終えたか。
  // ⚠️ 読み終える前の画面は初期値（残高0円・明細なし）なので、そのまま出すと
  //   「0円→実際の金額」と一瞬切り替わって見える。ホームは読み終えるまで待つ。
  //   起動時の同期（Gmail・ドライブ）も、読み終えてから始める（空の状態に重ねないため）。
  bool _isLoaded = false;
  bool get isLoaded => _isLoaded;
  final Completer<void> _loaded = Completer<void>();
  Future<void> get ready => _loaded.future;

  Future<void> load() async {
    try {
      await _loadDataInner();
    } finally {
      // ⚠️ 読み込みの途中で例外が出ても「読み終えた」にする。
      //   そうしないとホームがずっと読み込み中のまま止まり、起動時の同期も始まらない。
      _isLoaded = true;
      if (!_loaded.isCompleted) _loaded.complete();
      notifyListeners();
    }
  }

  // 💡 一度きりの移行（2026-08 までの給料を受け取り済みにする）の済み印。端末ごとの印で、家計データではない
  static const String _kSalaryMigrationFlag = 'migrated_salary_paid_through_202608';

  Future<void> _loadDataInner() async {
    // 💡 前回の保存・取り込みが途中で止まっていたら、まず整った状態へ戻す（HouseholdStore.openForLoad）
    final pv = await store.openForLoad();
    // ⚠️ 読込の途中では保存しない。保存する値はその瞬間の全項目なので、読み終える前に保存すると
    //   まだ読んでいない項目（残高・定期支払いなど）を空の値で端末に書いてしまう（2026-12-18 に見つけた。
    //   ID が重なった旧データの振り直しで、再起動すると残高が 0 円になった。test/data/startup_writes_test.dart）。
    //   直したもの・初回の書き込みは印だけ付けて、読み終えてから 1 回だけ保存する。
    var repaired = false; // 直した（＝この端末での変更として保存する）
    var firstWrite = false; // 初回の既定のカード・一度きりの移行（変更時刻は変えずに保存する）
    var salaryMigration = false;

    // 💡 家計データ（HouseholdCodec.readStorage）。ここでは保存しない（直したこと・初回の書き込みは印だけ）
    final report = HouseholdCodec.readStorage(store.state, pv, newId: newId);
    if (report.reassignedIds) repaired = true; // 旧データの重複した明細の ID を振り直した
    if (report.seededCards) firstWrite = true; // 初回起動: 既定のカードを書き込んだ
    // 💡 一度だけの移行: 2026年8月までの給料は受け取り済みとして扱う
    //   （既存ユーザーは8月分まで入金済みのため、9月分から選択肢に出す）
    //   ⚠️ 家計のキーは保存の列で書く（以前は直接書いていて、一時保存を飛ばしていた）。済み印は保存が成功してから書く
    if (!(pv.getBool(_kSalaryMigrationFlag) ?? false)) {
      store.state.salaryPaidThroughMonth ??= DateTime(2026, 8);
      firstWrite = true;
      salaryMigration = true;
    }

    // ── 端末ごとの設定・ドライブ同期の記録（家計データではない。書き出し・ドライブ同期に入らない） ──
    deviceSettings.load(pv);
    driveSyncRecord.load(pv);
    store.bumpRevision();

    if (repairData()) repaired = true;
    // 💡 IDの無い旧シフトに採番したIDを保存する（次の起動で別のIDにならないように）
    //   ⚠️ legacyId は読み込んだ時点の印なので、起動時だけ見る（repairData に入れると冪等でなくなる）
    if (store.state.shifts.values.any((l) => l.any((s) => s.legacyId))) repaired = true;
    if (repaired) {
      final saved = saveData(); // 直した＝この端末での変更（以前と同じ。自動バックアップの予約も含む）
      if (firstWrite) await _afterFirstWrite(saved, salaryMigration: salaryMigration);
    } else if (firstWrite) {
      // 💡 初回の書き込みは「この端末での編集」に数えない（変更時刻を変えない。以前の直接の書き込みと同じ）。
      //   自動バックアップも予約しない（空のデータでその日のバックアップを使い切らないため）
      await _afterFirstWrite(store.write(store.persistedValues(includeUpdatedAt: false)),
          salaryMigration: salaryMigration);
    }

    notifyListeners();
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

  // 💡 自己修復（古いデータの形をいまの形にそろえる）。中身は lib/domain/household/repair.dart（Phase 4-4）。
  //   起動時の読込と、取り込み（ドライブ・バックアップ）の両方でここを通す（B8）。
  //   ・何度走らせても結果が同じ（2回目は何も変えず false を返す）
  //   ・失った情報を推測で作らない（例: 消えた予定のIDは戻さない）
  //   戻り値: 何か直したら true（呼び出し側が保存する）
  //   ⚠️ テストからも呼ぶ。移行中は AppState のテスト用の入口から呼ぶので印（@visibleForTesting）を付けていない（5-8 で付ける）
  bool repairData() {
    final h = store.state;
    return repair.repairHousehold(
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
      billing: calc.billing,
      workplacePalette: _workplacePalette,
      newWorkplaceId: newWorkplaceId,
    );
  }
}
