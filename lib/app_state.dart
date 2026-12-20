import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart' show kIsWeb, visibleForTesting;
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';
import 'card_styles.dart';
import 'domain/forecast/forecast.dart';
import 'workplace_styles.dart';
import 'domain/models/calendar_items.dart';
import 'domain/models/money.dart';
import 'domain/models/shift.dart';
import 'domain/models/workplace.dart';
import 'domain/expense/expense.dart';
import 'domain/forecast/forecast_engine.dart';
import 'domain/gmail/reconcile.dart';
import 'domain/household/household_calc.dart';
import 'domain/household/household_codec.dart';
import 'domain/household/household_data.dart';
import 'domain/household/keys.dart';
import 'domain/pending/pending.dart';
import 'domain/rules/billing_rules.dart';
import 'domain/shifts/shift_csv.dart';
import 'domain/rules/installment_rules.dart' as installment;
import 'domain/household/repair.dart' as repair;
import 'data/repositories/balance_repository_local.dart';
import 'data/repositories/budget_repository_local.dart';
import 'data/repositories/calendar_item_repository_local.dart';
import 'data/repositories/card_repository_local.dart';
import 'data/repositories/commitment_repository_local.dart';
import 'data/repositories/shift_repository_local.dart';
import 'data/stores/household_store.dart';
import 'app/calendar_export.dart';
import 'domain/rules/calendar_reminders.dart';
import 'domain/repositories/balance_repository.dart';
import 'domain/repositories/budget_repository.dart';
import 'domain/repositories/calendar_item_repository.dart';
import 'domain/repositories/card_repository.dart';
import 'domain/repositories/commitment_repository.dart';
import 'domain/repositories/shift_repository.dart';
// 💡 データ型と計算の結果の型は lib/domain/ にある。今までどおり app_state.dart だけを import すれば使えるよう再 export する。
export 'domain/models/calendar_items.dart';
export 'domain/models/money.dart';
export 'domain/models/shift.dart';
export 'domain/models/workplace.dart';
export 'domain/forecast/forecast.dart' show ForecastLine, MonthForecast, Certainty, CertaintyLabel, ForecastKind;
export 'domain/expense/expense.dart' show ExpenseKind;
export 'domain/forecast/forecast_engine.dart' show CashEvent;
export 'domain/pending/pending.dart' show HomeNotice, HomeNoticeKind, DrawReflection;
export 'domain/rules/billing_rules.dart' show BillMonthStatus;
export 'domain/gmail/reconcile.dart' show MailPayment;
export 'domain/shifts/shift_csv.dart' show CsvImportResult;
// 💡 保存の状態・取り込みの鍵は lib/data/stores（Phase 4-4）。画面からは今までどおり app_state.dart で使える。
export 'data/stores/household_store.dart' show StorageIssue, StorageWriteFailure, DataLock, DataLockedException;
// 💡 カレンダーへの書き出しの段取りとフック（Phase 5-4a で lib/app/calendar_export.dart へ移した）、通知の決まり（lib/domain/rules）
export 'app/calendar_export.dart' show CalendarSyncHook;
export 'domain/rules/calendar_reminders.dart';

// 💡 シフト・予定・やることを日ごとに入れる箱のキー（"2026-10-22"）。
//   画面ごとに作ると書式がずれたときに別の日の箱を見てしまうので、ここ1か所で作る。
String dateKey(DateTime d) => DateFormat('yyyy-MM-dd').format(d);

class AppState extends ChangeNotifier {
  Map<String, List<ShiftData>> get shifts => _h.shifts;
  List<Workplace> get workplaces => _h.workplaces;
  Map<String, List<EventData>> get events => _h.events;

  // カレンダー自動連携（ON/OFF）。フックと書き出しの段取りは下の calendarExport
  bool get calendarAutoSync => _h.calendarAutoSync;
  @visibleForTesting
  set calendarAutoSync(bool v) => _h.calendarAutoSync = v;
  // 給料日・引き落とし日のカレンダーイベントID（key="payday_WPID_YYYYMM" or "payment_CARDNAME_YYYYMM"）
  Map<String, String> get specialCalendarIds => _h.specialCalendarIds;

  // 自動バックアップ
  bool autoBackupEnabled = true;
  DateTime? lastAutoBackupAt;

  // 翌々月の予想残高を表示するか（#3 非表示にできる）
  bool showMonthAfterNext = true;

  // 財布の現金機能を表示するか（設定でON/OFF）
  bool showWalletCash = true;

  // アプリの背景テーマ（グラデーションのキー）。既定はピンク。
  String backgroundTheme = 'pink';

  // 💡 カード別引き落とし日。**初期値をここに埋め込まない**。
  //   埋め込むと (1)既定のカードを二度と削除できない
  //   (2)別端末で消したカードが同期のたびに復活する、という不具合になる。
  //   代わりに、初回起動時だけ下の種をデータとして書き込む。
  Map<String, int> get cardPaymentDays => _h.cardPaymentDays;
  @visibleForTesting
  set cardPaymentDays(Map<String, int> v) => _h.cardPaymentDays = v;

  // 初回起動時にだけ配る初期カード（以後はただのデータ。削除も同期もできる）
  static const Map<String, int> kSeedCardPaymentDays = HouseholdCodec.kSeedCardPaymentDays;

  // ───── Googleドライブ同期 ─────
  // 💡 家計データなので「新しい方で黙って上書き」はしない。
  //   dataUpdatedAt（この端末で最後に変更した時刻）と
  //   driveSyncedAt（最後にドライブとそろえた時刻）を比べて
  //   「こちらだけ変わった／向こうだけ変わった／両方変わった」を判定する。
  bool driveSyncEnabled = false;
  // 💡 起動時にGoogleログインを求めるか（ONだとログイン後にドライブから復元される）。
  //   ⚠️ 他人からデータを守る仕組みではない（データはこの端末の中にある）。
  //     端末を他人が触るのを防ぎたいときはパスコードロック（LockService）を使う。
  bool requireGoogleLogin = false;
  DateTime? get dataUpdatedAt => _h.dataUpdatedAt; // この端末のデータが最後に変わった時刻
  @visibleForTesting
  set dataUpdatedAt(DateTime? v) => _h.dataUpdatedAt = v;
  DateTime? driveSyncedAt; // 最後にドライブとそろえた時刻
  DateTime? driveKnownRemoteAt; // そのときのドライブ側の更新時刻

  // 同期の表示に使う端末名（どの端末が書いたか分かるように）
  String get deviceLabel {
    if (kIsWeb) return 'ブラウザ（Web版）';
    return Platform.isIOS ? 'iPhone/iPad' : 'この端末';
  }

  Future<void> markDriveSynced({required DateTime localAt, required DateTime remoteAt}) async {
    driveSyncedAt = localAt;
    driveKnownRemoteAt = remoteAt;
    notifyListeners();
    await _saveDriveSyncState();
  }

  // ⚠️ 端末に保存できなければ例外（呼び出し側が知らせる）。値は変えたまま画面にも知らせる
  //   （以前は例外で知らせが飛ばされ、この起動の間は ON なのに画面は OFF のまま、と食い違っていた）
  Future<void> setRequireGoogleLogin(bool on) async {
    requireGoogleLogin = on;
    try {
      await _saveDriveSyncState();
    } finally {
      notifyListeners();
    }
  }

  Future<void> setDriveSyncEnabled(bool on) async {
    driveSyncEnabled = on;
    try {
      await _saveDriveSyncState();
    } finally {
      notifyListeners();
    }
  }

  // 💡 ドライブ同期の記録（端末ごと。家計データではない）。false も失敗（例外）にする。
  //   ⚠️ 同期済みの記録を残せなかったのに「最新」と見せない（ドライブの保存・取り込みは失敗として返る）。
  Future<void> _saveDriveSyncState() async {
    await _store.putDeviceValue('saved_drive_sync_enabled', driveSyncEnabled);
    await _store.putDeviceValue('saved_require_google_login', requireGoogleLogin);
    // ⚠️ saved_data_updated_at（家計データの変更時刻）は saveData の列だけが書く（ここで書くと順序が崩れる）
    await _store.putDeviceValue('saved_drive_synced_at', driveSyncedAt?.toIso8601String() ?? '');
    await _store.putDeviceValue('saved_drive_remote_at', driveKnownRemoteAt?.toIso8601String() ?? '');
  }

  // 💡 端末ごとの表示・通知の設定を書く（家計データではない。書き出し・ドライブ同期に入らない）。
  //   ⚠️ 保存に失敗しても（false も）画面の値は変えたまま進める。続きの処理（画面の更新・カレンダーの書き直し）を
  //     止めない。保存できていなければ次の起動で前の値に戻る（以前と同じ）。以前は例外のときに続きが止まっていた
  Future<void> _saveDeviceSetting(String key, Object value) async {
    try {
      await _store.putDeviceValue(key, value);
    } catch (_) {}
  }

  // 💡 カード別の締め日（1〜28、31＝月末締め）。未設定＝31（従来どおり暦月で集計）。
  //   締め日を月末以外にすると、その月の引き落としは
  //   「前々月の締め日の翌日 〜 前月の締め日」の利用ぶんになる。
  Map<String, int> get cardClosingDays => _h.cardClosingDays;
  @visibleForTesting
  set cardClosingDays(Map<String, int> v) => _h.cardClosingDays = v;
  // 💡 カードごとの自分の画像（アイコン用に縮小した PNG を base64 で）。無いカードは既定のマーク。
  //   キーはカード名（名前を変える・まとめると付け替わる）。書き出し・ドライブ同期にも入る。
  Map<String, String> get cardIcons => _h.cardIcons;
  @visibleForTesting
  set cardIcons(Map<String, String> v) => _h.cardIcons = v;

  Map<String, List<TodoData>> get todos => _h.todos;
  List<Payment> get payments => _h.payments;
  @visibleForTesting
  set payments(List<Payment> v) => _h.payments = v;
  List<Installment> get installments => _h.installments;
  @visibleForTesting
  set installments(List<Installment> v) => _h.installments = v;
  List<Subscription> get subscriptions => _h.subscriptions;
  @visibleForTesting
  set subscriptions(List<Subscription> v) => _h.subscriptions = v;
  List<Loan> get loans => _h.loans;
  @visibleForTesting
  set loans(List<Loan> v) => _h.loans = v;
  List<PlannedExpense> get plannedExpenses => _h.plannedExpenses;
  @visibleForTesting
  set plannedExpenses(List<PlannedExpense> v) => _h.plannedExpenses = v;
  Set<String> get paidPlannedExpenseKeys => _h.paidPlannedExpenseKeys;
  List<Withdrawal> get withdrawals => _h.withdrawals;
  @visibleForTesting
  set withdrawals(List<Withdrawal> v) => _h.withdrawals = v;

  int get currentBalance => _h.currentBalance;
  @visibleForTesting
  set currentBalance(int v) => _h.currentBalance = v;
  // 財布の中の現金（手動編集）。口座残高とは別に保持し、予想残高の起点に加える。
  int get walletCash => _h.walletCash;
  @visibleForTesting
  set walletCash(int v) => _h.walletCash = v;
  // #6 残高を最後に編集した日時。これより後のイベント（デビット/引き落とし/給料）だけ
  //    予測に反映する（編集時点の残高には過去分が既に含まれているため二重計上を防ぐ）。
  DateTime? get balanceUpdatedAt => _h.balanceUpdatedAt;
  @visibleForTesting
  set balanceUpdatedAt(DateTime? v) => _h.balanceUpdatedAt = v;
  // 💡 利用者が通帳・アプリの残高を見て「残高そのもの」を入力した時刻。
  //   balanceUpdatedAt（予想のゲート）は入金・引き落としの反映でも進むので、
  //   「この引き落としは入力した残高に含まれているか」の判断には使えない
  //   （1件引いただけで、他の引き落としまで含まれているように見えてしまう）。
  //   旧データには無い（null＝判断できない）。
  DateTime? get balanceEnteredAt => _h.balanceEnteredAt;
  @visibleForTesting
  set balanceEnteredAt(DateTime? v) => _h.balanceEnteredAt = v;

  // カードごとの分割金利（年率%）
  Map<String, double> get cardInterestRates => _h.cardInterestRates;
  double interestRateOf(String card) => installment.cardInterestRateOf(cardInterestRates, card);
  void setInterestRate(String card, double rate) => _cardRepo.setInterestRate(card, rate);

  // 初回の全期間取得が済んだか（2回目以降は先月+今月だけ取得）
  bool get gmailFirstSyncDone => _h.gmailFirstSyncDone;
  @visibleForTesting
  set gmailFirstSyncDone(bool v) => _h.gmailFirstSyncDone = v;
  void markGmailSynced() => _cardRepo.markGmailSynced();

  // 分割へ変換済みの明細（再取得で復活させないため）。
  //   dupKey（カード|金額|日時|種別）は日時・金額が変わると外れるので、
  //   メール由来の一意キー(sourceId)でも照合する（削除の墓石と同じ二重構え）。
  Set<String> get convertedPaymentKeys => _h.convertedPaymentKeys;
  Set<String> get convertedSourceIds => _h.convertedSourceIds;

  // 💡 残高へ畳み込み済みのデビット（もう差し引かない）。
  // ⚠️ 基準日(balanceUpdatedAt)は「日付」単位なので、同じ日のデビットは
  //   畳み込んだ後もまだ「基準日より後」と判定される。記録しておかないと
  //   二重に引かれる。キーは削除の墓石と同じ dupKey（取り込みの作り直しで
  //   明細のidが変わっても外れないように）。
  Set<String> get foldedDebitKeys => _h.foldedDebitKeys;

  // ───── ゴミ箱（削除した支払い）と墓石（更新で復活させない）─────
  // 削除した支払いを退避するフォルダ（PCのゴミ箱と同じ。復元可能）。
  List<Payment> get trashedPayments => _h.trashedPayments;
  @visibleForTesting
  set trashedPayments(List<Payment> v) => _h.trashedPayments = v;
  // 更新(Gmail取込)で再追加させないための墓石。
  //   sourceId（メール由来の一意キー）と dupKey（カード|金額|日時|種別）の両方で照合。
  Set<String> get deletedSourceIds => _h.deletedSourceIds;
  Set<String> get deletedDupKeys => _h.deletedDupKeys;

  // 💡 時計を差し替えられるようにする（テストで「今日」を固定するため）。
  //   ⚠️ 計算・判定は必ず clockNow() を使う。DateTime.now() を直接読むと、
  //     テストの日付と食い違い、実行した日によって結果が変わるテストになる。
  //     ID の採番（_id など）だけは時計と無関係に一意であればよいので DateTime.now() のまま。
  AppState({DateTime Function()? clock}) : _clock = clock ?? DateTime.now {
    loadData();
  }

  final DateTime Function() _clock;

  // いまの日時（注入した時計）
  DateTime clockNow() => _clock();

  // 💡 家計データの正本・保存の列・一時保存・復旧点・起動時の回復・取り込みの鍵と世代・変更時刻（lib/data/stores。Phase 4-4・4-6a）。
  //   保存する値・読み方・書き出しの形は HouseholdCodec（lib/domain/household/household_codec.dart）。
  late final HouseholdStore _store = HouseholdStore(clock: _clock, onChanged: notifyListeners)
    ..afterCommitSucceeded = _maybeAutoBackup;
  // 💡 家計データを変える窓口（Phase 4-6。Store の取引を使う）。画面は今は AppState の同じ名前のメソッドを呼ぶ。
  //   ⚠️ カレンダーへの書き出しなどの外部への副作用は AppState に残した（Repository の戻り値で何をするか決める）
  late final ShiftRepository _shiftRepo =
      ShiftRepositoryLocal(_store, newWorkplaceId: newWorkplaceId, workplacePalette: _workplacePalette);
  late final CalendarItemRepository _calendarItemRepo = CalendarItemRepositoryLocal(_store, _id);
  late final CardRepository _cardRepo = CardRepositoryLocal(_store, _id);
  late final CommitmentRepository _commitmentRepo = CommitmentRepositoryLocal(_store, _id);
  late final BalanceRepository _balanceRepo = BalanceRepositoryLocal(_store, _id);
  late final BudgetRepository _budgetRepo = BudgetRepositoryLocal(_store);

  // 💡 Phase 5 の橋渡し: Riverpod の Provider（lib/app/providers.dart）が同じ Store・Repository を使うために出す。
  //   ⚠️ 画面から直接使わない（ViewModel が Provider を通して使う）。Phase 5 の最後に Provider の側で作る形にして消す
  HouseholdStore get store => _store;
  ShiftRepository get shiftRepository => _shiftRepo;
  CalendarItemRepository get calendarItemRepository => _calendarItemRepo;
  CardRepository get cardRepository => _cardRepo;
  CommitmentRepository get commitmentRepository => _commitmentRepo;
  BalanceRepository get balanceRepository => _balanceRepo;
  BudgetRepository get budgetRepository => _budgetRepo;

  // 💡 家計データの正本（Store が持つ。Phase 4-6a）。上の同じ名前の項目はここを指す
  HouseholdState get _h => _store.state;

  /// 家計データが変わるたびに増える番号（取引・取り込み・読込。画面だけの通知では増えない）
  int get revision => _store.revision;

  // 💡 端末に保存したデータを読み終えたか。
  // ⚠️ 読み終える前の画面は初期値（残高0円・明細なし）なので、そのまま出すと
  //   「0円→実際の金額」と一瞬切り替わって見える。ホームは読み終えるまで待つ。
  //   起動時の同期（Gmail・ドライブ）も、読み終えてから始める（空の状態に重ねないため）。
  bool isLoaded = false;
  final Completer<void> _loaded = Completer<void>();
  Future<void> get ready => _loaded.future;

  // 💡 一括追加でも衝突しないユニークID（マイクロ秒＋連番）
  int _idCounter = 0;
  String _id() => '${DateTime.now().microsecondsSinceEpoch}-${_idCounter++}';

  // ───── カレンダーへの書き出し（段取りは lib/app/calendar_export.dart。Phase 5-4a で移した。中身は変えていない）─────
  // 💡 移行中は AppState が作り、同じ名前のメソッドはそこを呼ぶ（まだ移していない画面・テストのため）
  late final CalendarExport _calendarExport = CalendarExport(
    store: _store,
    shifts: _shiftRepo,
    items: _calendarItemRepo,
    calc: () => _calc,
    clock: clockNow,
    shiftReminder: () => shiftReminder,
    shortfallAlerts: () => shortfallAlerts,
  );
  CalendarExport get calendarExport => _calendarExport;

  // カレンダー自動連携のフック（実装は lib/google_calendar_sync.dart。テストでは null か偽物）
  CalendarSyncHook? get calendarSync => _calendarExport.hook;
  set calendarSync(CalendarSyncHook? v) => _calendarExport.hook = v;

  Future<bool> setCalendarAutoSync(bool on) => _calendarExport.setAutoSync(on);

  Map<String, String> get specialCalendarSigs => _h.specialCalendarSigs;

  Future<void> syncPaydaysToCalendar({DateTime? now}) => _calendarExport.syncPaydays(now: now);

  // ───── シフト前の通知（端末ごとの設定） ─────
  ShiftReminder shiftReminder = ShiftReminder.calendarDefault;

  List<int>? shiftReminderFor(ShiftData s) => _calendarExport.reminderFor(s);

  // 💡 変えたら、まだ始まっていないシフトのカレンダー予定を書き直す（通知の時刻を揃える）
  Future<void> setShiftReminder(ShiftReminder mode) async {
    shiftReminder = mode;
    await _saveDeviceSetting('saved_shift_reminder', mode.index);
    notifyListeners();
    await _calendarExport.rewriteUpcomingShifts();
  }

  // ───── 残高不足の通知（端末ごとの設定） ─────
  bool shortfallAlerts = true;

  Future<void> setShortfallAlerts(bool on) async {
    shortfallAlerts = on;
    await _saveDeviceSetting('saved_shortfall_alerts', on);
    notifyListeners();
    await syncShortfallsToCalendar();
  }

  Future<void> syncShortfallsToCalendar({DateTime? now}) => _calendarExport.syncShortfalls(now: now);

  // ───── シフト ─────
  void addShift(DateTime date, ShiftData shift) => _calendarExport.addShift(date, shift);

  List<({String dateKey, ShiftData shift})> addShiftsBatch(
    Workplace w,
    Iterable<({DateTime date, DateTime start, DateTime end, int breakMinutes})> items,
  ) =>
      _calendarExport.addShiftsBatch(w, items);

  bool recordShiftCalendarId(ShiftData s, String calendarId) => _calendarExport.recordShiftCalendarId(s, calendarId);
  bool recordEventCalendarId(EventData e, String calendarId) => _calendarExport.recordEventCalendarId(e, calendarId);

  int undoShiftsBatch(List<({String dateKey, ShiftData shift})> added) => _calendarExport.undoShiftsBatch(added);

  void removeShift(String dateKey, int index) => _calendarExport.removeShift(dateKey, index);

  void updateShift(String dateKey, int index, ShiftData newShift) =>
      _calendarExport.updateShift(dateKey, index, newShift);

  // 💡 過去のシフトから定型（勤務先＋時刻＋休憩）を新しい順に重複なく抽出（中身は HouseholdCalc。Phase 4-8）
  List<({String? workplaceId, String workplace, int hourlyWage, int startHour, int startMinute, int endHour, int endMinute, int breakMinutes})>
      recentShiftTemplates({int limit = 8}) => _calc.recentShiftTemplates(limit: limit);

  // 💡 複数日のシフトをまとめて追加（繰り返し入力用。保存・通知は1回だけ）
  void addShiftsBulk(Iterable<({DateTime date, ShiftData shift})> entries) => _calendarExport.addShiftsBulk(entries);

  // ───── 勤務先マスタ ─────
  String newWorkplaceId() => 'wp-${_id()}';

  void addWorkplace(Workplace w) => _calendarExport.addWorkplace(w);

  // 既存の勤務先を丸ごと差し替え（編集画面の「保存する」用）
  void updateWorkplace(Workplace w) => _calendarExport.updateWorkplace(w);

  void removeWorkplace(String id) => _calendarExport.removeWorkplace(id);

  // 勤務先＋勤務日＋時刻から、給料情報をスナップショットした ShiftData を生成（中身は IncomeCalc。Phase 4-8）。
  // 後から勤務先設定を変えても過去のシフト給与は変わらない。
  ShiftData buildShiftFromWorkplace(Workplace w, DateTime date, DateTime start, DateTime end,
          {int breakMinutes = 0, int? overrideWage}) =>
      _calc.income.buildShiftFromWorkplace(w, date, start, end, breakMinutes: breakMinutes, overrideWage: overrideWage);

  // ───── 予定 ─────
  String newEventId() => _calendarItemRepo.newEventId();

  // 予定の追加/更新（idで照合）。開始日が変わってもバケットを移動する。
  void upsertEvent(EventData event) => _calendarExport.upsertEvent(event);

  void removeEvent(String dateKey, int index) => _calendarExport.removeEvent(dateKey, index);

  // ───── Todo ─────
  void addTodo(TodoData todo) => _calendarItemRepo.addTodo(todo);

  void toggleTodo(TodoData todo) => _calendarItemRepo.toggleTodo(todo.id);

  // 💡 [edit] は取引の中で当てる（画面はやることを直接書き換えない。Phase 4-7）
  void updateTodo(String oldKey, String id, void Function(TodoData todo) edit) =>
      _calendarItemRepo.updateTodo(oldKey, id, edit);

  void removeTodo(String dateKey, String id) => _calendarItemRepo.removeTodo(dateKey, id);

  List<TodoData> get allTodos =>
      todos.values.expand((list) => list).toList()
        ..sort((a, b) => a.deadline.compareTo(b.deadline));

  // ───── カード支払い ─────
  void addPayment({
    required String cardName,
    required int amount,
    required DateTime date,
    PaymentSource source = PaymentSource.manual,
    String note = '', // 利用先（例: Amazonで購入）
  }) =>
      _cardRepo.addPayment(cardName: cardName, amount: amount, date: date, source: source, note: note);

  // 💡 メール由来の明細に書いたメモは、次の取り込みで自動データが作り直されると
  //   消えてしまう。sourceId をキーに別で覚えておき、reconcile 後に貼り直す。
  Map<String, String> get paymentNotes => _h.paymentNotes;

  // ───── Amazonの明細（支払いカードが分からない問題）─────
  // 💡 Amazonの注文・発送メールには「どのカードで払ったか」が書いていない。
  //   既定では Amazonマスター の支出として計上し、
  //   別のカードで払ったと分かったときだけ手で付け替える。
  //   同じカード・同じ日・同じ金額の本物の明細が来たときだけ、
  //   同じ買い物の二重計上になるので infoOnly（記録するが足さない）に落とす。
  // ───── カード名の別名 ─────
  // 💡 銀行の引落確定メールは、カード名を銀行の請求元表記でよこす
  //   （例: 「ミツビシUFJニコス」）。自分が設定で付けた名前（例: 「三菱UFJカード」）
  //   とは一致しないため、同じカードが2つに割れてしまう。
  //   取り込んだ名前 → まとめ先の名前 を覚えて突き合わせる。
  Map<String, String> get cardAliases => _h.cardAliases;

  void linkBankBillingToLoan(String name, String loanId) => _commitmentRepo.linkBankBillingToLoan(name, loanId);

  void unlinkBankBillingFromLoan(String loanId, String name) =>
      _commitmentRepo.unlinkBankBillingFromLoan(loanId, name);

  // ════════════ 引き落としの「請求の月」 ════════════
  // 💡 実際の引落日と「何月の請求か」は別の概念。決め方は BillingRules.billMonthOfLabel（lib/domain/rules/billing_rules.dart）。
  Map<String, String> get bankBillMonths => _h.bankBillMonths; // 明細のキー → 'yyyy-MM'（利用者が選んだ請求の月）

  /// 請求の月を利用者が選ぶ（判定できない銀行確定のため）。null で選択を取り消す。
  void setBankBillMonth(Payment p, DateTime? billMonth) => _cardRepo.setBankBillMonth(p, billMonth);

  // 💡 既存の行も起動時・取り込み時に照合する。銀行の行は消さず正本として残す（中身は lib/domain/household/repair.dart）。
  //   自動紐づけは名前が一致する場合か、表記が既知のジャックスに限定する。
  //   同社のローンが複数ある場合や、金額・予定日が合わない場合は選んでもらう。
  // ⚠️ 取引の外で正本を書き換える（保存しない）。テストで照合の結果を見るためだけに残す（アプリは repairData を通る）
  @visibleForTesting
  bool repairLoanBillingLinks() => repair.repairLoanBillingLinks(payments, loans, billing: _calc.billing);

  // 💡 設定に登録されていないカード名で入っている明細（＝割れている候補）。中身は HouseholdCalc（Phase 4-8）
  List<({String name, int count})> get unregisteredCardNames => _calc.unregisteredCardNames;

  // 💡 割れているカード名を1つにまとめる（銀行表記 → 自分が付けた名前）。
  void mergeCardName(String from, String to) => renameOrMergeCard(from, to);

  // 💡 カード名を変える／2枚を1枚にまとめる。
  //   to が未登録なら「名前の変更」（締め日と引き落とし日を引き継ぐ）、
  //   登録済みなら「まとめる」になる。
  // ⚠️ カード名は明細・分割・定期・ローン・予算・重複防止キーに
  //   「文字列として」散らばっている。1か所でも取りこぼすと、
  //   金額が予想から消えたり、削除した明細が次の取り込みで復活したりする。
  //   （test/card_alias_test.dart で全部の行き先を固定している）
  void renameOrMergeCard(String from, String to) => _cardRepo.renameOrMergeCard(from, to);

  bool isAmazonPayment(Payment p) => isAmazonSourceId(p.sourceId);

  // sourceId → 付け替え先のカード名
  Map<String, String> get amazonCardOverrides => _h.amazonCardOverrides;

  // 💡 Amazonの明細を「実際に使ったカード」へ付け替える。
  //   すでに同じ日・同じ金額の明細がそのカードにあるなら、二重になるので付け替えない。
  //   戻り値: 付け替えたら true、重複していて見送ったら false。
  bool moveAmazonPaymentTo(String paymentId, String cardName) => _cardRepo.moveAmazonPaymentTo(paymentId, cardName);

  void setPaymentNote(String paymentId, String note) => _cardRepo.setPaymentNote(paymentId, note);

  // 💡 分割払いへ移したはずの決済がカード側にも残っていたら取り除く（二重計上の自己修復）。
  //   旧バージョンで変換した明細は sourceId の記録が無く復活しうるため、
  //   起動時と取り込み時に既存の分割払いと突き合わせて掃除する。手動追加は対象外。
  // ⚠️ 取引の外で正本を書き換える（保存しない）。テストで掃除の結果を見るためだけに残す（アプリは repairData を通る）
  @visibleForTesting
  int cleanupInstallmentDuplicates() => repair.cleanupInstallmentDuplicates(payments, installments);

  // 💡 Gmailの取得結果を正本として、確認できた範囲の自動明細を作り直す（照合の本体は lib/domain/gmail/reconcile.dart。
  //   反映はカードの Repository の取引。Phase 4-6f）。戻り値は自動明細の (追加, 削除)。
  ({int added, int removed}) reconcilePayments(Iterable<MailPayment> rawItems,
          {DateTime? since, Map<String, DateTime>? mailReceivedAt}) =>
      _cardRepo.reconcilePayments(rawItems, since: since, mailReceivedAt: mailReceivedAt);

  void togglePaid(String id) => _cardRepo.togglePaid(id);

  // 削除＝ゴミ箱へ退避＋墓石を記録（更新で復活しない）。
  void removePayment(String id) => _cardRepo.removePayment(id);

  // ゴミ箱から復元（墓石も解除し、再び更新対象に戻す）。
  void restorePayment(String id) => _cardRepo.restorePayment(id);

  // ゴミ箱から完全削除（墓石は残す＝更新でも復活させない）。
  void deleteFromTrash(String id) => _cardRepo.deleteFromTrash(id);

  // ゴミ箱を空にする（墓石は残す）。
  void emptyTrash() => _cardRepo.emptyTrash();

  // ───── 分割払い ─────
  void addInstallment({
    required String name,
    required int totalAmount,
    required int count,
    String cardName = '',
    double interestRate = 0,
    DateTime? startDate,
  }) =>
      _commitmentRepo.addInstallment(
          name: name,
          totalAmount: totalAmount,
          count: count,
          cardName: cardName,
          interestRate: interestRate,
          startDate: startDate);

  // カード規則を考慮した実効金利（Amazonの2・3回は無料）
  double effectiveRateFor(String cardName, int count) =>
      installment.effectiveInstallmentRate(cardInterestRates, cardName, count);

  // 💡 そのカード・回数で分割したときの条件（金利・手数料無料か・月額）。画面の見込みと保存（Repository）が同じ規則を使う
  //   （lib/domain/rules/installment_rules.dart）
  ({double rate, bool free, int monthly}) installmentPlanOf(String cardName, int principal, int count) =>
      installment.installmentPlanOf(cardInterestRates, cardName, principal, count);

  // 回数を編集して月額を再計算（金利はカード規則で自動判定）
  void editInstallment(String id, {required int count, String? cardName}) =>
      _commitmentRepo.editInstallment(id, count: count, cardName: cardName);

  void removeInstallment(String id) => _commitmentRepo.removeInstallment(id);

  // 💡 カード請求を分割払いへ変換（カードからは外す）。金利はそのカードの設定値。
  void convertPaymentToInstallment(String paymentId, int count) =>
      _commitmentRepo.convertPaymentToInstallment(paymentId, count);

  // ───── 定期支払い ─────
  // 💡 startMonth: 最初の利用月。登録画面は今月を初期値にする（null＝未設定は以前の版のデータ用）
  void addSubscription({
    required String title,
    required int amount,
    required int payDay,
    String method = '',
    DateTime? startMonth,
  }) =>
      _commitmentRepo.addSubscription(
          title: title, amount: amount, payDay: payDay, method: method, startMonth: startMonth);

  // 定期支払いの開始月を変える（null で未設定に戻す＝どの月にも載せる）
  void setSubscriptionStartMonth(String id, DateTime? startMonth) =>
      editSubscription(id, method: subscriptions.firstWhere((e) => e.id == id).method, startMonth: startMonth);

  // 定期支払いの編集画面の保存（支払い方法と開始月を 1 回で保存する）
  void editSubscription(String id, {required String method, required DateTime? startMonth}) =>
      _commitmentRepo.editSubscription(id, method: method, startMonth: startMonth);

  // 定期支払いの支払い方法を変更（口座振替 / カード名）
  void setSubscriptionMethod(String id, String method) => _commitmentRepo.setSubscriptionMethod(id, method);

  void removeSubscription(String id) => _commitmentRepo.removeSubscription(id);

  // ───── ATM引き出し ─────
  // 💡 ATM で引き出した＝口座のお金が財布へ移る。口座残高から引き、財布に足す（入出金の履歴にも残す）。
  //   支出の内訳の「ATM」には、これまでどおり引き出した月の支出として出す。
  //   ⚠️ 財布の現金は口座の予想に入らないので、口座の見込みは引き出した分だけ減る。
  void addWithdrawal({required DateTime date, required int amount, String memo = ''}) =>
      _balanceRepo.addWithdrawal(date: date, amount: amount, memo: memo);

  // 💡 引き出しを消したら、口座と財布も元に戻す（登録したときに動かした分だけ）。
  void removeWithdrawal(String id) => _balanceRepo.removeWithdrawal(id);

  // 💡 手で書いた残高は通帳の値＝その時点までのデビットは既に引かれている（引かずに「済み」とだけ記録する）
  void updateBalance(int balance) => _balanceRepo.updateBalance(balance);

  void updateWalletCash(int amount) => _balanceRepo.updateWalletCash(amount);

  // ════════════ 予定入金 ════════════
  List<PlannedIncome> get plannedIncomes => _h.plannedIncomes;
  @visibleForTesting
  set plannedIncomes(List<PlannedIncome> v) => _h.plannedIncomes = v;
  // 受け取り済みの予定入金（キー: "id|yyyy-MM"）
  Set<String> get receivedPlannedKeys => _h.receivedPlannedKeys;

  void addPlannedIncome({required String title, required int amount, required DateTime date, bool monthly = false}) =>
      _balanceRepo.addPlannedIncome(title: title, amount: amount, date: date, monthly: monthly);

  void updatePlannedIncome(String id, {String? title, int? amount, DateTime? date, bool? monthly}) =>
      _balanceRepo.updatePlannedIncome(id, title: title, amount: amount, date: date, monthly: monthly);

  void removePlannedIncome(String id) => _balanceRepo.removePlannedIncome(id);

  // 予定入金を受け取った → 残高に加算して履歴に残す
  void receivePlannedIncome(String id, int amount, DateTime date) => _balanceRepo.receivePlannedIncome(id, amount, date);

  // 予定入金を「受け取らなかった」ことにする（残高は変えない）
  void skipPlannedIncome(String id, DateTime date) => _balanceRepo.skipPlannedIncome(id, date);

  // ════════════ 残高の増減履歴 ════════════
  List<BalanceEntry> get balanceHistory => _h.balanceHistory;
  @visibleForTesting
  set balanceHistory(List<BalanceEntry> v) => _h.balanceHistory = v;

  // 💡 給料を受け取り済みの「勤務先×支払月」（キー: "wpId|yyyy-MM"）。
  //   入金の選択肢から、もう入金済みのバイトを外すために使う。
  Set<String> get paidSalaryKeys => _h.paidSalaryKeys;
  // この月までの給料はすべて受け取り済みとみなす（初期移行用）。
  DateTime? get salaryPaidThroughMonth => _h.salaryPaidThroughMonth;
  @visibleForTesting
  set salaryPaidThroughMonth(DateTime? v) => _h.salaryPaidThroughMonth = v;

  /// 給料を受け取った → 残高に足して、その月の給料を受け取り済みにする（実給料にも記録）。
  /// [amount] が 0 以下なら、残高は変えずに受け取り済みだけにする。
  void receiveSalary(String workplaceId, DateTime payDate, int amount) =>
      _balanceRepo.receiveSalary(workplaceId, payDate, amount);

  /// 給料はもう入力した残高に入っている → 残高は変えず、受け取り済みにする（予想でも二重に足さない）。
  void markSalaryIncluded(String workplaceId, DateTime payDate) => _balanceRepo.markSalaryIncluded(workplaceId, payDate);

  // 💡 入出金の一覧（入出金の履歴＋デビットの明細。中身は lib/domain/household/household_calc.dart。Phase 4-8）
  List<LedgerRow> balanceLedger() => _calc.balanceLedger();

  // 💡 過去の入金・引き落としを履歴だけに書き足す（残高は変えない）。
  //   履歴機能を付ける前に反映した分を、後から記録として残すために使う。
  void addPastBalanceEntry({
    required BalanceEntryKind kind,
    required String label,
    required int amount,
    required DateTime at,
    String? workplaceId,
  }) =>
      _balanceRepo.addPastBalanceEntry(kind: kind, label: label, amount: amount, at: at, workplaceId: workplaceId);

  // 💡 履歴を取り消して残高を元に戻す（入力ミスの修正用）。
  //   元の通知も未処理に戻すので、もう一度入力し直せる。
  void undoBalanceEntry(String entryId) => _balanceRepo.undoBalanceEntry(entryId);

  // ════════════ 口座への入金 ════════════
  // 未処理の入金通知（アプリ起動時にポップアップで金額を聞く）
  List<DepositNotice> get pendingDeposits => _h.pendingDeposits;
  @visibleForTesting
  set pendingDeposits(List<DepositNotice> v) => _h.pendingDeposits = v;
  // 入力済み/スキップ済みのメールID（同じ通知を何度も出さない）
  Set<String> get handledDepositIds => _h.handledDepositIds;

  // ───── PayPayからの出金（口座への入金予定） ─────
  List<PayPayTransfer> get paypayTransfers => _h.paypayTransfers;
  // 💡 受け取り済みにした出金 → そのとき反映した入金の識別子（取り消しで戻すため）
  Map<String, String> get receivedTransfers => _h.receivedTransfers;

  // 💡 Gmailから読んだ出金を足す。
  // ⚠️ 取り込みの「作り直し」はしない（取得に失敗したときに消えないよう、足すだけ）。
  //   同じ取引番号は1件として扱う。古いもの（振込予定日から120日超）は掃除する。
  void addPayPayTransfers(Iterable<PayPayTransfer> list) => _balanceRepo.addPayPayTransfers(list);

  // 💡 入金を口座残高へ加算する（手入力・通知どちらも共通）。
  //   残高の編集日時も更新するので、この入金が予想残高で二重計上されない。
  void addDeposit(int amount, {String? workplaceId, DateTime? date, String? sourceKey, String? label}) =>
      _balanceRepo.addDeposit(amount, workplaceId: workplaceId, date: date, sourceKey: sourceKey, label: label);

  // メールから見つけた入金通知を取り込む（処理済み・既存は無視）
  int addDepositNotices(Iterable<({String sourceId, DateTime date})> notices) => _balanceRepo.addDepositNotices(notices);

  // 入金通知に金額を入力して残高へ反映
  void applyDepositNotice(String sourceId, int amount, {String? workplaceId, String? transferId}) =>
      _balanceRepo.applyDepositNotice(sourceId, amount, workplaceId: workplaceId, transferId: transferId);

  // ════════════ 口座からの引き落とし ════════════
  // 反映済み/スキップ済みの引き落としID（同じものを何度も聞かない）
  Set<String> get handledDrawIds => _h.handledDrawIds;

  // 💡 ホームに出す「今日・直近の予定」（シフトと予定をまとめて時刻順。中身は HouseholdCalc。Phase 4-8）
  List<({DateTime start, DateTime? end, String title, bool isShift, bool allDay})>
      upcomingSchedule({int days = 3, DateTime? from}) => _calc.upcomingSchedule(days: days, from: from);

  // 💡 確認待ちの引き落としを残高から引く（残高の編集日時も更新するので二重計上しない）。戻り値: 実際に引いたら true。
  // ⚠️ 同じ引き落とし（同じ ID）は一度だけ。処理済みなら何もしない（連打・古い画面からの再操作・
  //   再起動後の再操作で二重に引かない）。判定は画面ではなく BalanceRepository の取引の中で行う。
  bool applyDraw(String id, int amount, {String? label}) => _balanceRepo.applyDraw(id, amount, label: label);

  // 引き落としを「確認した」にする（残高は変えない。同じものは二度と出さない）。
  // 💡 入力した残高に含まれている可能性があるときの基本の操作。戻り値: 状態を変えたら true。
  bool skipDraw(String id) => _balanceRepo.skipDraw(id);

  // 💡 未反映の見込みの引き落としだけをまとめて引く（含まれている可能性があるもの・判断できないものは引かない）。
  //   戻り値: 引いた件数と金額。
  ({int count, int amount}) applyLikelyNotIncludedDraws() {
    _ensureEditable();
    // 💡 「含まれているか」の推定は残高を入力した時刻（balanceEnteredAt）で決まり、引いても変わらないので先に選んでよい
    return _balanceRepo.applyDraws([
      for (final d in pendingDraws)
        if (drawReflectionOf(d.date) == DrawReflection.likelyNotIncluded) (id: d.id, amount: d.amount, label: d.label),
    ]);
  }

  // 未反映の引き落としをまとめてスキップ（過去分の一括整理用）
  void skipAllDraws() {
    _ensureEditable();
    _balanceRepo.skipDraws([for (final d in pendingDraws) d.id]);
  }

  // 口座からの支払いを手入力で引く（引き落とし・現金払いなど）
  void subtractFromBalance(int amount, {String label = '手入力'}) => _balanceRepo.subtractFromBalance(amount, label: label);

  // 入金通知をスキップ（残高は変えない。同じ通知は二度と出さない）
  void skipDepositNotice(String sourceId) => _balanceRepo.skipDepositNotice(sourceId);

  // ════════════════ 計算（lib/domain へ移した。ここは呼ぶだけ） ════════════════
  // 💡 Phase 4-3: 予想・確認待ち・支出・収入・請求の計算は lib/domain の純粋な計算のクラスにある。
  //   AppState は呼ぶたびに今の値で家計データの見え方（HouseholdData）を作り、計算に渡すだけ。
  //   ⚠️ 計算の規則を変えるときは lib/domain の側を変える（ここに計算を書き足さない）。
  HouseholdData _householdData() => _h.view();

  HouseholdCalc get _calc => HouseholdCalc(_householdData(), clockNow());

  // 💡 支出の内訳の色は画面側の決まり（lib/domain は種類だけを返す）
  static List<({String label, int amount, int colorValue})> _withColor(
          List<({String label, int amount, ExpenseKind kind})> items) =>
      [for (final e in items) (label: e.label, amount: e.amount, colorValue: expenseColorValueOf(e.kind, e.label))];

  List<({String label, int amount, int colorValue})> expenseBreakdownOf(DateTime month) =>
      _withColor(_calc.expense.expenseBreakdownOf(month));

  List<({String label, int amount, int colorValue})> drawBreakdownOf(DateTime payMonth) =>
      _withColor(_calc.forecast.drawBreakdownOf(payMonth));

  // ── 請求の規則（BillingRules） ──
  String resolveCardName(String name) => _calc.billing.resolveCardName(name);
  static String billingNameKey(String name) => BillingRules.billingNameKey(name);
  static bool billingNamesSimilar(String a, String b) => BillingRules.billingNamesSimilar(a, b);
  Loan? loanForBankBillingName(String name) => _calc.billing.loanForBankBillingName(name);
  String billRecordKey(Payment p) => _calc.billing.billRecordKey(p);
  ({DateTime month, BillMonthStatus status}) billMonthOf(Payment p) => _calc.billing.billMonthOf(p);
  List<({DateTime month, DateTime expectedDate})> billMonthCandidatesOf(Payment p) => _calc.billing.billMonthCandidatesOf(p);
  List<Payment> get unresolvedBankBills => _calc.billing.unresolvedBankBills;
  DateTime? subscriptionFirstDrawMonth(String method, DateTime? startMonth) => _calc.billing.subscriptionFirstDrawMonth(method, startMonth);
  DateTime cardDrawDateOf(String cardName, DateTime month) => _calc.billing.cardDrawDateOf(cardName, month);
  DateTime drawDateOf(String label, DateTime payMonth) => _calc.billing.drawDateOf(label, payMonth);
  DateTime? drawDateForUsage(String cardName, DateTime usageDate) => _calc.billing.drawDateForUsage(cardName, usageDate);
  List<String> get cardChoices => _calc.billing.cardChoices;
  int closingDayOf(String cardName) => _calc.billing.closingDayOf(cardName);
  bool isMonthEndClosing(String cardName) => _calc.billing.isMonthEndClosing(cardName);
  String closingLabelOf(String cardName) => _calc.billing.closingLabelOf(cardName);
  String drawLabelOf(String label, DateTime payMonth) => _calc.billing.drawLabelOf(label, payMonth);
  ({DateTime start, DateTime end}) cardClosingPeriodOf(String cardName, DateTime payMonth) => _calc.billing.cardClosingPeriodOf(cardName, payMonth);

  // ── 収入（IncomeCalc） ──
  Workplace? workplaceById(String? id) => _calc.income.workplaceById(id);
  WagePeriod? wagePeriodFor(Workplace w, DateTime date) => _calc.income.wagePeriodFor(w, date);
  List<({PlannedIncome income, DateTime date})> plannedIncomesIn(DateTime month) => _calc.income.plannedIncomesIn(month);
  List<PlannedIncome> plannedIncomesOnDay(DateTime date) => _calc.income.plannedIncomesOnDay(date);
  bool isSalaryPaid(String wpId, DateTime payDate) => _calc.income.isSalaryPaid(wpId, payDate);
  List<Workplace> workplacesAwaitingSalary(DateTime payDate) => _calc.income.workplacesAwaitingSalary(payDate);
  List<PayPayTransfer> get pendingTransfers => _calc.income.pendingTransfers;
  PayPayTransfer? transferForDeposit(DepositNotice n) => _calc.income.transferForDeposit(n);
  DateTime workMonthForPayday(Workplace w, DateTime payDate) => _calc.income.workMonthForPayday(w, payDate);
  List<Workplace> workplacesWithPaydayNear(DateTime date, {int tolerance = 3}) => _calc.income.workplacesWithPaydayNear(date, tolerance: tolerance);
  int salaryOf(DateTime month) => _calc.income.salaryOf(month);
  double workHoursOf(DateTime month) => _calc.income.workHoursOf(month);
  double workHoursOfWorkplace(DateTime month, String workplaceName) => _calc.income.workHoursOfWorkplace(month, workplaceName);
  List<({String key, String name, int colorValue, int estimated, int? actual, double hours})>
      incomeByWorkplaceOf(DateTime month) => _calc.income.incomeByWorkplaceOf(month);
  int? actualSalaryOf(DateTime month) => _calc.income.actualSalaryOf(month);
  int? actualSalaryOfWorkplace(DateTime month, String wpKey) => _calc.income.actualSalaryOfWorkplace(month, wpKey);
  int estimatedSalaryOfWorkplace(DateTime month, String wpKey) => _calc.income.estimatedSalaryOfWorkplace(month, wpKey);
  int takeHomeOfWorkplace(DateTime month, String wpKey) => _calc.income.takeHomeOfWorkplace(month, wpKey);
  List<({String label, int amount, int colorValue})> incomeBreakdownOf(DateTime month) => _calc.income.incomeBreakdownOf(month);
  List<({String title, String subtitle, int amount})> incomeDetailOf(DateTime month, String label) => _calc.income.incomeDetailOf(month, label);
  ({int income, ({int amount, String label})? nextWall, int remaining}) incomeWallStatus(int year) => _calc.income.incomeWallStatus(year);
  int salaryOfYear(int year) => _calc.income.salaryOfYear(year);
  int estimatedSalaryOfYear(int year) => _calc.income.estimatedSalaryOfYear(year);
  int actualSalaryOfYear(int year) => _calc.income.actualSalaryOfYear(year);
  bool hasActualSalaryInYear(int year) => _calc.income.hasActualSalaryInYear(year);
  int get paydayOffsetMonths => _calc.income.paydayOffsetMonths;
  int takeHomeOf(DateTime month) => _calc.income.takeHomeOf(month);
  int incomeArrivingIn(DateTime payMonth) => _calc.income.incomeArrivingIn(payMonth);
  List<({DateTime date, Workplace workplace, int amount})> paydaysInMonth(DateTime month) => _calc.income.paydaysInMonth(month);
  List<({DateTime date, Workplace workplace, int amount})> paydaysNear(DateTime center, {int before = 2, int ahead = 3}) => _calc.income.paydaysNear(center, before: before, ahead: ahead);
  List<({Workplace workplace, int amount, DateTime date})> paydaysOnDay(DateTime date) => _calc.income.paydaysOnDay(date);

  // ── 利用月の支出（ExpenseCalc） ──
  int remainingMonthsOf(Installment i) => _calc.expense.remainingMonthsOf(i);
  List<({String label, int budget, int spent, bool over})> budgetStatus(DateTime month) => _calc.expense.budgetStatus(month);
  List<({String label, int budget, int spent, bool over})> get overBudgetThisMonth => _calc.expense.overBudgetThisMonth;
  bool isExpenseConfirmedByBank(DateTime month) => _calc.expense.isExpenseConfirmedByBank(month);
  bool isCardConfirmedByBank(String cardName, DateTime month) => _calc.expense.isCardConfirmedByBank(cardName, month);
  Map<String, int> paymentTotalsByCardOf(DateTime month) => _calc.expense.paymentTotalsByCardOf(month);
  int installmentTotalOf(DateTime month) => _calc.expense.installmentTotalOf(month);
  Map<String, int> installmentTotalByCardOf(DateTime month) => _calc.expense.installmentTotalByCardOf(month);
  int cardFoldedExtrasOf(String cardName, DateTime useMonth) => _calc.expense.cardFoldedExtrasOf(cardName, useMonth);
  ({int shownTotal, int installmentPart}) paymentListTotals({
    required DateTime month,
    required Iterable<Payment> shown,
    String? card,
    bool searching = false,
  }) => _calc.expense.paymentListTotals(month: month, shown: shown, card: card, searching: searching);
  int installmentFoldedInto(DateTime month) => _calc.expense.installmentFoldedInto(month);
  int unassignedInstallmentTotalOf(DateTime month) => _calc.expense.unassignedInstallmentTotalOf(month);
  List<Installment> get installmentsWithoutCard => _calc.expense.installmentsWithoutCard;
  ({int total, int fromSettings}) expenseSummaryOf(DateTime month) => _calc.expense.expenseSummaryOf(month);
  ({int total, int fromSettings}) expenseSummaryOfYear(int year) => _calc.expense.expenseSummaryOfYear(year);
  String sourceLabelOf(PaymentSource s) => _calc.expense.sourceLabelOf(s);
  List<({String title, String subtitle, int amount})> expenseDetailOf(DateTime month, String label) => _calc.expense.expenseDetailOf(month, label);
  int expenseOfYear(int year) => _calc.expense.expenseOfYear(year);
  int get subscriptionTotal => _calc.expense.subscriptionTotal;
  int subscriptionTotalOf(DateTime month) => _calc.expense.subscriptionTotalOf(month);
  List<Subscription> subscriptionsUsedIn(DateTime month) => _calc.expense.subscriptionsUsedIn(month);
  List<Loan> activeLoansIn(DateTime month) => _calc.expense.activeLoansIn(month);
  Map<String, int> loanTotalByCardOf(DateTime month) => _calc.expense.loanTotalByCardOf(month);
  bool isPlannedExpensePaid(String id, DateTime date) => _calc.expense.isPlannedExpensePaid(id, date);
  DateTime? nextUnpaidPlannedExpenseDate(PlannedExpense e, {DateTime? now}) => _calc.expense.nextUnpaidPlannedExpenseDate(e, now: now);
  List<({PlannedExpense expense, DateTime date})> plannedExpensesIn(DateTime month) => _calc.expense.plannedExpensesIn(month);
  Map<String, int> downPaymentByCardOf(DateTime month) => _calc.expense.downPaymentByCardOf(month);
  int withdrawalsOf(DateTime month) => _calc.expense.withdrawalsOf(month);

  // ── 残高の予想（ForecastEngine） ──
  int plannedIncomeForecastIn(DateTime month) => _calc.forecast.plannedIncomeForecastIn(month);
  List<PayPayTransfer> transfersForecastIn(DateTime month) => _calc.forecast.transfersForecastIn(month);
  int transferForecastIn(DateTime month) => _calc.forecast.transferForecastIn(month);
  int get monthlyNetPace => _calc.forecast.monthlyNetPace;
  ({int goal, DateTime date, int monthsLeft, int pace, int projected, bool achievable, int requiredMonthly})?
      savingsForecast() => _calc.forecast.savingsForecast();
  List<({Loan loan, int amount, DateTime date})> accountLoanDrawsIn(DateTime payMonth) => _calc.forecast.accountLoanDrawsIn(payMonth);
  List<({String label, int amount, DateTime date})> oneTimeExpensesIn(DateTime month) => _calc.forecast.oneTimeExpensesIn(month);
  int oneTimeExpenseForecastIn(DateTime month) => _calc.forecast.oneTimeExpenseForecastIn(month);
  int debitsAfterSnapshot() => _calc.forecast.debitsAfterSnapshot();
  int get effectiveBalance => _calc.forecast.effectiveBalance;
  int cardBillAmountOf(String card, DateTime payMonth) => _calc.forecast.cardBillAmountOf(card, payMonth);
  List<({String title, int amount, DateTime date})> subscriptionDrawsIn(DateTime payMonth) => _calc.forecast.subscriptionDrawsIn(payMonth);
  int drawnInMonth(DateTime payMonth) => _calc.forecast.drawnInMonth(payMonth);
  int installmentPartOfDraw(DateTime payMonth) => _calc.forecast.installmentPartOfDraw(payMonth);
  int incomeForecastIn(DateTime payMonth) => _calc.forecast.incomeForecastIn(payMonth);
  int get forecastStart => _calc.forecast.forecastStart;
  List<MonthForecast> forecastMonths({int count = 3}) => _calc.forecast.forecastMonths(count: count);
  int get thisMonthBalance => _calc.forecast.thisMonthBalance;
  int get nextMonthBalance => _calc.forecast.nextMonthBalance;
  int get monthAfterNextBalance => _calc.forecast.monthAfterNextBalance;
  List<CashEvent> cashEventsAhead({int monthsAhead = 2}) => _calc.forecast.cashEventsAhead(monthsAhead: monthsAhead);
  List<ForecastLine> forecastLinesAhead({int monthsAhead = 2}) => _calc.forecast.forecastLinesAhead(monthsAhead: monthsAhead);
  List<ForecastLine> upcomingOutflows({int days = 30}) => _calc.forecast.upcomingOutflows(days: days);
  int? get daysSinceBalanceUpdate => _calc.forecast.daysSinceBalanceUpdate;
  ({DateTime date, int balance})? lowestBalanceAhead({int monthsAhead = 2}) => _calc.forecast.lowestBalanceAhead(monthsAhead: monthsAhead);
  List<({DateTime date, int balance, List<String> labels})> shortfallDaysAhead(
          {int monthsAhead = 2}) => _calc.forecast.shortfallDaysAhead(monthsAhead: monthsAhead);
  List<({String cardName, int amount, bool isConfirmed})> cardPaymentSummaryOnDay(DateTime date) => _calc.forecast.cardPaymentSummaryOnDay(date);
  int cardUsageInClosingPeriod(String cardName, DateTime payMonth) => _calc.forecast.cardUsageInClosingPeriod(cardName, payMonth);
  Map<String, int> get thisMonthBreakdown => _calc.forecast.thisMonthBreakdown;
  Map<String, int> get nextMonthBreakdown => _calc.forecast.nextMonthBreakdown;
  Map<String, int> get monthAfterNextBreakdown => _calc.forecast.monthAfterNextBreakdown;

  // ── 確認待ち（PendingQueue） ──
  List<({PlannedIncome income, DateTime date})> get duePlannedIncomes => _calc.pending.duePlannedIncomes;
  List<({Workplace workplace, DateTime payDate, int amount})> get dueSalaries => _calc.pending.dueSalaries;
  List<({String id, String label, int amount, DateTime date})> get pendingDraws => _calc.pending.pendingDraws;
  List<({String id, String label, int amount, DateTime date})>
      get drawsAtRiskOnSnapshotAdvance => _calc.pending.drawsAtRiskOnSnapshotAdvance;
  List<HomeNotice> get homeNotices => _calc.pending.homeNotices;
  DrawReflection drawReflectionOf(DateTime drawDate) => _calc.pending.drawReflectionOf(drawDate);

  // ── まとめ（HouseholdCalc） ──
  List<int> get dataYears => _calc.dataYears;
  List<({DateTime month, int income, int expense})> monthlyTrend(int months) => _calc.monthlyTrend(months);

  // ───── 予算（カテゴリ別の月上限。カテゴリ名＝支出内訳のラベル）─────
  Map<String, int> get budgets => _h.budgets;
  void setBudget(String category, int amount) => _budgetRepo.setBudget(category, amount);

  // ───── 目標貯金（目標額＋目標年月）─────
  int get goalAmount => _h.goalAmount; // 0 = 未設定
  @visibleForTesting
  set goalAmount(int v) => _h.goalAmount = v;
  DateTime? get goalDate => _h.goalDate; // 目標年月（その月末までに達成したい）
  @visibleForTesting
  set goalDate(DateTime? v) => _h.goalDate = v;
  void setGoal(int amount, DateTime? date) => _budgetRepo.setGoal(amount, date);

  // ───── 実給料（手入力）─────
  // 旧: 月合計（yyyy-MM → 金額）。後方互換のため残す。
  Map<String, int> get actualSalaries => _h.actualSalaries;
  // 新: 勤務先別（"yyyy-MM|wpKey" → 金額）。#3
  Map<String, int> get actualSalariesByWp => _h.actualSalariesByWp;

  void setActualSalaryOfWorkplace(DateTime month, String wpKey, int? amount) =>
      _balanceRepo.setActualSalaryOfWorkplace(month, wpKey, amount);

  void addLoan({
    required String name,
    required int principal,
    required int totalCount,
    required DateTime startMonth,
    double interestRate = 0,
    int payDay = 27,
    String method = '',
    int monthlyOverride = 0,
    int firstPaymentAmount = 0,
    int downPayment = 0,
    DateTime? downPaymentDate,
    String downPaymentMethod = '',
  }) =>
      _commitmentRepo.addLoan(
          name: name,
          principal: principal,
          totalCount: totalCount,
          startMonth: startMonth,
          interestRate: interestRate,
          payDay: payDay,
          method: method,
          monthlyOverride: monthlyOverride,
          firstPaymentAmount: firstPaymentAmount,
          downPayment: downPayment,
          downPaymentDate: downPaymentDate,
          downPaymentMethod: downPaymentMethod);

  // 💡 [edit] は取引の中で当てる（画面はローンを直接書き換えない。Phase 4-7）
  void updateLoan(String id, void Function(Loan loan) edit) => _commitmentRepo.updateLoan(id, edit);

  // ───── 予定支出（一時的な出費）─────
  // 💡 ローンの月々や定期支払いと違い、決まった日に一度だけ出ていく。
  //   引き落としの「n月＝n-1月の利用ぶん」の月ズレは当てはまらないので、
  //   その日付の月にそのまま引く。
  void addPlannedExpense({required String title, required int amount, required DateTime date, bool monthly = false}) =>
      _commitmentRepo.addPlannedExpense(title: title, amount: amount, date: date, monthly: monthly);

  void removePlannedExpense(String id) => _commitmentRepo.removePlannedExpense(id);

  void updatePlannedExpense(String id,
          {required String title, required int amount, required DateTime date, required bool monthly}) =>
      _commitmentRepo.updatePlannedExpense(id, title: title, amount: amount, date: date, monthly: monthly);

  // 支払い済みにする（残高からは既に引かれているので、予想では二重に引かない）
  // 💡 予定日より前に払ったとき用。予定日を過ぎていれば、残高を書き直した時点で
  //   二重計上ゲート（_forecastInclude）が外すので、ここを使わなくても二重にはならない。
  void markPlannedExpensePaid(String id, DateTime date) => _commitmentRepo.markPlannedExpensePaid(id, date);

  /// 予定支出を払った（一覧の「払った」・予定日より前に払ったときも）。
  /// [subtract] が true なら残高から引く（確認待ちの「引く」と同じ。入出金の履歴に残る）。
  /// false なら、もう残高に入っているとして払い済みにだけする。どちらも予想から外れる。
  /// 💡 確認待ちと同じ ID で処理するので、確認待ちにも二度と出ない（二重に引かない）。
  bool payPlannedExpense(String id, DateTime date, {required bool subtract, int? amount}) =>
      _balanceRepo.payPlannedExpense(id, date, subtract: subtract, amount: amount);

  // 払い済みを取り消す（押し間違えたとき）。
  // 💡 「払った」で残高から引いていたら、その引いた分も戻す（入出金の履歴の取り消しと同じ）。
  void unmarkPlannedExpensePaid(String id, DateTime date) => _balanceRepo.unmarkPlannedExpensePaid(id, date);

  void removeLoan(String id) => _commitmentRepo.removeLoan(id);

  // 財布の現金（機能ONのときだけ表示する）。
  // ⚠️ 口座の予想には入れない（財布のお金は口座の引き落としに使えないため）。表示だけに使う。
  int get effectiveWalletCash => showWalletCash ? walletCash : 0;

  Future<void> setShowMonthAfterNext(bool on) async {
    showMonthAfterNext = on;
    await _saveDeviceSetting('saved_show_month_after_next', on);
    notifyListeners();
  }

  Future<void> setShowWalletCash(bool on) async {
    showWalletCash = on;
    await _saveDeviceSetting('saved_show_wallet_cash', on);
    notifyListeners();
  }

  Future<void> setBackgroundTheme(String key) async {
    backgroundTheme = key;
    await _saveDeviceSetting('saved_background_theme', key);
    notifyListeners();
  }

  void setCardPaymentDay(String cardName, int day) => _cardRepo.setCardPaymentDay(cardName, day);

  // 💡 カード設定の保存も、ふつうの保存の列（Store の取引）を通す。
  // ⚠️ 以前はここだけ SharedPreferences に直接書いていたため、ふつうの保存の途中で設定を変えると、
  //   後から書かれた古い値で上書きされ、再起動すると変更前の引落日に戻っていた（GPT 実装レビュー P1）。

  // カード選択の「その他」（cardChoices の最後に必ず付く）
  static const String kOtherCard = BillingRules.kOtherCard;

  // 💡 カードを設定から外す。明細は消さない（過去の記録は残す）。
  //   cardChoices は明細に出てくるカード名も拾うので、過去データの表示は壊れない。
  void removeCard(String cardName) => _cardRepo.removeCard(cardName);

  /// カードのアイコン（自分の画像）。null なら既定のマーク。
  String? cardIconOf(String cardName) => cardIcons[cardName];

  /// 自分の画像を設定する（[pngBase64] が null なら既定のマークに戻す）。保存まで成功したら true。
  /// ⚠️ 保存に失敗したら（容量不足など）、メモリを前のアイコンに戻して false を返す。
  ///   保存は「全部そろったときだけ有効」なので、端末の家計データ・元のアイコンは壊れない。
  Future<bool> setCardIcon(String cardName, String? pngBase64) => _cardRepo.setCardIcon(cardName, pngBase64);

  void setCardClosingDay(String cardName, int day) => _cardRepo.setCardClosingDay(cardName, day);

  // ════════════════ バックアップ（エクスポート/インポート）════════════════
  // 全データを1つのJSON文字列に書き出す（機種変・バックアップ用）。
  String exportJson() {
    final map = {
      'version': 1,
      'exportedAt': clockNow().toIso8601String(),
      ...HouseholdCodec.toExport(_h),
    };
    return const JsonEncoder.withIndent('  ').convert(map);
  }

  // CSV（シフトの実績一覧）を書き出す。表計算で見たい人向けの簡易版（lib/domain/shifts/shift_csv.dart）。
  String exportShiftsCsv() => shiftsToCsv(shifts);

  // ────── CSVインポート ──────
  // exportShiftsCsv() が書き出した形式のシフトCSVを取り込む（シフトの Repository。中身は lib/domain/shifts/shift_csv.dart）。
  // 💡 CSVには交通費・深夜/残業/休日の割増が載らないので、「給与」列から逆算して復元する。
  CsvImportResult importShiftsCsv(String text, {bool replace = false}) =>
      _shiftRepo.importShiftsCsv(text, replace: replace);

  // ────── 自動バックアップ ──────
  // 1日1回、アプリのDocumentsディレクトリにJSONを保存。直近7件を保持。
  Future<void> doAutoBackup() async {
    if (kIsWeb) return; // Webはファイル保存できない（設定→書き出しで手動保存）
    if (!autoBackupEnabled) return;
    if (dataLocked || uploadsBlocked) return; // ⚠️ 取り込み中・保存が整っていない間は書き出さない
    try {
      final dir = await getApplicationDocumentsDirectory();
      final backupDir = Directory('${dir.path}/backups');
      if (!await backupDir.exists()) await backupDir.create(recursive: true);
      final ts = DateFormat('yyyyMMdd_HHmmss').format(clockNow());
      final file = File('${backupDir.path}/pocket_maid_$ts.json');
      await file.writeAsString(exportJson());
      lastAutoBackupAt = clockNow();
      // 古い7件超えのバックアップを削除
      final files = (await backupDir.list().toList())
          .whereType<File>()
          .where((f) => f.path.endsWith('.json'))
          .toList()
        ..sort((a, b) => b.path.compareTo(a.path));
      for (var i = 7; i < files.length; i++) {
        await files[i].delete();
      }
      await _saveDeviceSetting('saved_last_backup_at', lastAutoBackupAt!.toIso8601String());
    } catch (_) {}
  }

  // バックアップファイルの一覧を返す（新しい順）。
  Future<List<File>> listBackupFiles() async {
    if (kIsWeb) return [];
    try {
      final dir = await getApplicationDocumentsDirectory();
      final backupDir = Directory('${dir.path}/backups');
      if (!await backupDir.exists()) return [];
      final files = (await backupDir.list().toList())
          .whereType<File>()
          .where((f) => f.path.endsWith('.json'))
          .toList()
        ..sort((a, b) => b.path.compareTo(a.path));
      return files;
    } catch (_) {
      return [];
    }
  }

  // バックアップファイルからリストア。
  Future<void> restoreFromBackup(File file) async {
    final text = await file.readAsString();
    await importJson(text, label: 'バックアップから復元しています');
  }

  Future<void> setAutoBackupEnabled(bool on) async {
    autoBackupEnabled = on;
    await _saveDeviceSetting('saved_auto_backup_enabled', on);
    notifyListeners();
    if (on) doAutoBackup();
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
      if (!_store.gate.holds(lock)) {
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

  Future<void> _importJsonLocked(String text) async {
    final beforeJson = exportJson();
    final beforeValues = _persistedValues(includeUpdatedAt: true);
    try {
      _importJson(text);
    } catch (_) {
      _importJson(beforeJson, repair: false);
      rethrow;
    }
    _lockSnapshot = exportJson();
    // 💡 成功した取り込みも「この端末での編集」には数えない（更新時刻は変えない）
    final afterValues = _persistedValues(includeUpdatedAt: false);
    // ⚠️ 取り込み前に始まっていた保存を終わらせてから復旧点を書く。
    //   走っている保存は成功すると復旧点を消すので、先に書くと「戻す先」が消えて、
    //   取り込みの保存が途中で止まったときに取り込む前の状態へ戻せなくなる。
    //   （書く値はその保存を頼んだ時点のものなので、取り込んだ内容とは混ざらない。
    //    失敗しても、取り込む前の状態は beforeValues として復旧点に入る）
    await _store.drain();
    try {
      await _store.writeRestorePoint(before: beforeValues, after: afterValues);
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
      await _store.rollbackFailedImport(beforeValues);
      rethrow;
    }
    _store.markImportSaved(); // 💡 取り込み直し・復元が保存まで成功した＝整った状態になった
    _importSucceededUnderLock = true;
    // 💡 画面への通知は、鍵を外すとき（releaseDataLock）にまとめて行う
  }

  // ════════════════ 取り込み中の変更の停止 ════════════════
  // 💡 鍵と世代は HouseholdStore.gate（lib/data/stores/import_gate.dart。取り込み中は変更を断る・自動の処理は待つ）。
  //   ここは家計データの側（鍵を持っている間の正しい中身・画面への通知・終わったあとの自動バックアップ）を持つ。
  //   ⚠️ 変更を受け付けてから巻き戻すと、入力した内容が黙って消える（GPT 再レビューの残件）。
  String? _lockSnapshot; // 鍵を持っている間の正しい中身（安全網の巻き戻し用）
  bool _importSucceededUnderLock = false;

  /// 取り込み中なら true（画面はこれで全体を覆う）
  bool get dataLocked => _store.gate.locked;

  /// いま何をしているか（取り込み中でなければ null）
  String? get dataLockLabel => _store.gate.label;

  /// 鍵を取る。もう取り込み中なら DataLockedException（二重の取り込みを断る）。
  DataLock acquireDataLock(String label) {
    final lock = _store.gate.acquire(label);
    _lockSnapshot = exportJson();
    _importSucceededUnderLock = false;
    notifyListeners();
    return lock;
  }

  /// 鍵を外す（成功でも失敗でも必ず呼ぶ）。待っていた自動の処理を動かす。
  void releaseDataLock(DataLock lock) {
    if (!_store.gate.release(lock)) return;
    _lockSnapshot = null;
    notifyListeners(); // 💡 ドライブの自動保存・不足の見込みの書き直しは、この通知でまた予約される
    if (_importSucceededUnderLock) {
      _importSucceededUnderLock = false;
      _maybeAutoBackup(); // 取り込みの保存の直後は鍵を持っていて見送ったため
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
  Future<T> runWhenEditable<T>(T Function() action) => _store.gate.runWhenEditable(action);

  void _ensureEditable() => _store.gate.ensureEditable();

  // [repair]: 取り込んだ後に自己修復するか。⚠️ 失敗時の巻き戻しでは修復しない（元の状態にそのまま戻す）
  void _importJson(String text, {bool repair = true}) {
    final map = jsonDecode(text) as Map<String, dynamic>;
    // 💡 置き換え（マージしない）。中身は HouseholdCodec.readExport（lib/domain/household/household_codec.dart）
    HouseholdCodec.readExport(_h, map);
    _store.bumpRevision();
    if (repair) repairData(); // 起動時と同じ自己修復（B8）。保存は importJson がまとめて行う
  }

  // ════════════════ 保存・読込 ════════════════
  // 💡 保存は「全部そろったときだけ有効」にする（一時保存 → 全キー → 一時保存を消す）。
  //   仕組みは HouseholdStore（lib/data/stores/persistence_engine.dart・startup_recovery.dart）。
  //   保存する値・読み方は HouseholdCodec。ここは端末ごとの設定の読込と、読込・取り込みの手順（いつ保存するか）を持つ。
  static const String kPendingWriteKey = PersistenceEngine.kPendingWriteKey;
  static const String kRestorePointKey = PersistenceEngine.kRestorePointKey;

  // 💡 保存の状態（null＝正常）。正常でない間は、ドライブへの保存・自動バックアップを止める（uploadsBlocked）。
  StorageIssue? get storageIssue => _store.storageIssue;
  @visibleForTesting
  set storageIssue(StorageIssue? issue) => _store.storageIssue = issue;
  // 前回の保存が途中で止まっていて、起動時に整った状態へ戻したか（ホームで一度知らせる）
  bool get recoveredOnStartup => _store.recoveredOnStartup;

  // 💡 容量が足りないときに、作り直せるもの（Gmail の解析キャッシュなど）を消す。main.dart から渡す。
  //   ⚠️ 補助策。空きができる保証は無いので、これに頼らず「書けなければ上書きしない」で守る。
  Future<void> Function()? get freeStorageSpace => _store.freeStorageSpace;
  set freeStorageSpace(Future<void> Function()? f) => _store.freeStorageSpace = f;

  /// 保存データが整っていない可能性がある間は、正常なコピー（ドライブ・バックアップ）を上書きしない
  bool get uploadsBlocked => _store.uploadsBlocked;

  // 保存する全キーと値（この瞬間の状態。HouseholdCodec.toStorage）。キー・型は以前の saveData と同じ。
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

  Map<String, Object> _persistedValues({required bool includeUpdatedAt}) =>
      _store.persistedValues(includeUpdatedAt: includeUpdatedAt);

  // 💡 変更時刻・同期の基準時刻は、時計が同じ値を返しても必ず増える値にする（HouseholdStore.issueStamp）。
  //   ⚠️ 取り込みを始めた時刻と、その後の編集の時刻が同じだと、編集が「同期済み」に紛れる（GPT 実装レビュー P1）。
  DateTime issueStamp() => _store.issueStamp();

  Future<void> saveData({bool markModified = true}) {
    if (markModified && dataLocked) {
      // ⚠️ 安全網: 取り込み中に、断る確認（_ensureEditable）を通らずに書き換えた経路がある。
      //   その変更は保存せず、取り込み中の正しい中身へ戻して断る（取り込みの保存に混ぜない）。
      //   ここに来るのは不具合なので、見つけたら書き換える側に _ensureEditable / runWhenEditable を足す。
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
    return _store.commit(markModified: markModified); // 成功したら自動バックアップを予約（afterCommitSucceeded）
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

  void _maybeAutoBackup() {
    // ⚠️ 取り込み中は書き出さない（保存が終わる前の中身をバックアップにしない）。終わったら releaseDataLock から呼ぶ
    if (dataLocked) return;
    if (uploadsBlocked) return; // ⚠️ 整っていない状態で、正常なバックアップを押し出さない
    // 自動バックアップ（1日1回）
    final now = clockNow();
    if (autoBackupEnabled &&
        (lastAutoBackupAt == null ||
            lastAutoBackupAt!.year != now.year ||
            lastAutoBackupAt!.month != now.month ||
            lastAutoBackupAt!.day != now.day)) {
      doAutoBackup();
    }
  }

  Future<void> loadData() async {
    try {
      await _loadDataInner();
    } finally {
      // ⚠️ 読み込みの途中で例外が出ても「読み終えた」にする。
      //   そうしないとホームがずっと読み込み中のまま止まり、起動時の同期も始まらない。
      isLoaded = true;
      if (!_loaded.isCompleted) _loaded.complete();
      notifyListeners();
    }
  }

  // 💡 一度きりの移行（2026-08 までの給料を受け取り済みにする）の済み印。端末ごとの印で、家計データではない
  static const String _kSalaryMigrationFlag = 'migrated_salary_paid_through_202608';

  Future<void> _loadDataInner() async {
    // 💡 前回の保存・取り込みが途中で止まっていたら、まず整った状態へ戻す（HouseholdStore.openForLoad）
    final pv = await _store.openForLoad();
    // ⚠️ 読込の途中では保存しない。保存する値はその瞬間の全項目なので、読み終える前に保存すると
    //   まだ読んでいない項目（残高・定期支払いなど）を空の値で端末に書いてしまう（2026-12-18 に見つけた。
    //   ID が重なった旧データの振り直しで、再起動すると残高が 0 円になった。test/data/startup_writes_test.dart）。
    //   直したもの・初回の書き込みは印だけ付けて、読み終えてから 1 回だけ保存する。
    var repaired = false; // 直した（＝この端末での変更として保存する）
    var firstWrite = false; // 初回の既定のカード・一度きりの移行（変更時刻は変えずに保存する）
    var salaryMigration = false;

    // 💡 家計データ（HouseholdCodec.readStorage）。ここでは保存しない（直したこと・初回の書き込みは印だけ）
    final report = HouseholdCodec.readStorage(_h, pv, newId: _id);
    if (report.reassignedIds) repaired = true; // 旧データの重複した明細の ID を振り直した
    if (report.seededCards) firstWrite = true; // 初回起動: 既定のカードを書き込んだ
    // 💡 一度だけの移行: 2026年8月までの給料は受け取り済みとして扱う
    //   （既存ユーザーは8月分まで入金済みのため、9月分から選択肢に出す）
    //   ⚠️ 家計のキーは保存の列で書く（以前は直接書いていて、一時保存を飛ばしていた）。済み印は保存が成功してから書く
    if (!(pv.getBool(_kSalaryMigrationFlag) ?? false)) {
      salaryPaidThroughMonth ??= DateTime(2026, 8);
      firstWrite = true;
      salaryMigration = true;
    }

    // ── 端末ごとの設定（家計データではない。書き出し・ドライブ同期に入らない） ──
    final reminderIdx = pv.getInt('saved_shift_reminder');
    shiftReminder = reminderIdx != null &&
            reminderIdx >= 0 &&
            reminderIdx < ShiftReminder.values.length
        ? ShiftReminder.values[reminderIdx]
        : ShiftReminder.calendarDefault;
    shortfallAlerts = pv.getBool('saved_shortfall_alerts') ?? true;
    autoBackupEnabled = pv.getBool('saved_auto_backup_enabled') ?? true;
    showMonthAfterNext = pv.getBool('saved_show_month_after_next') ?? true;
    showWalletCash = pv.getBool('saved_show_wallet_cash') ?? true;
    backgroundTheme = pv.getString('saved_background_theme') ?? 'pink';
    final lbaStr = pv.getString('saved_last_backup_at');
    if (lbaStr != null && lbaStr.isNotEmpty) lastAutoBackupAt = DateTime.tryParse(lbaStr);

    driveSyncEnabled = pv.getBool('saved_drive_sync_enabled') ?? false;
    requireGoogleLogin = pv.getBool('saved_require_google_login') ?? false;
    DateTime? readAt(String key) {
      final s = pv.getString(key);
      return (s == null || s.isEmpty) ? null : DateTime.tryParse(s);
    }

    driveSyncedAt = readAt('saved_drive_synced_at');
    driveKnownRemoteAt = readAt('saved_drive_remote_at');
    _store.bumpRevision();

    if (repairData()) repaired = true;
    // 💡 IDの無い旧シフトに採番したIDを保存する（次の起動で別のIDにならないように）
    //   ⚠️ legacyId は読み込んだ時点の印なので、起動時だけ見る（repairData に入れると冪等でなくなる）
    if (shifts.values.any((l) => l.any((s) => s.legacyId))) repaired = true;
    if (repaired) {
      final saved = saveData(); // 直した＝この端末での変更（以前と同じ。自動バックアップの予約も含む）
      if (firstWrite) await _afterFirstWrite(saved, salaryMigration: salaryMigration);
    } else if (firstWrite) {
      // 💡 初回の書き込みは「この端末での編集」に数えない（変更時刻を変えない。以前の直接の書き込みと同じ）。
      //   自動バックアップも予約しない（空のデータでその日のバックアップを使い切らないため）
      await _afterFirstWrite(_store.write(_persistedValues(includeUpdatedAt: false)),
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
      if (salaryMigration) await _store.putDeviceValue(_kSalaryMigrationFlag, true);
    } catch (_) {}
  }

  // 💡 自己修復（古いデータの形をいまの形にそろえる）。中身は lib/domain/household/repair.dart（Phase 4-4）。
  //   起動時の読込と、取り込み（ドライブ・バックアップ）の両方でここを通す（B8）。
  //   ・何度走らせても結果が同じ（2回目は何も変えず false を返す）
  //   ・失った情報を推測で作らない（例: 消えた予定のIDは戻さない）
  //   戻り値: 何か直したら true（呼び出し側が保存する）
  @visibleForTesting
  bool repairData() => repair.repairHousehold(
        repair.RepairTarget(
          shifts: shifts,
          workplaces: workplaces,
          payments: payments,
          installments: installments,
          loans: loans,
          plannedExpenses: plannedExpenses,
          handledDrawIds: handledDrawIds,
          paidPlannedExpenseKeys: paidPlannedExpenseKeys,
        ),
        billing: _calc.billing,
        workplacePalette: _workplacePalette,
        newWorkplaceId: newWorkplaceId,
      );

  // 自動で作る勤務先の色（ARGB。自己修復と CSV の取り込みで使う）。domain・data は Flutter の色を知らないので数値で渡す
  static List<int> get _workplacePalette => [for (final c in workplaceColorPalette) c.toARGB32()];
}
