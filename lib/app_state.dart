import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart' show kIsWeb, visibleForTesting;
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:crypto/crypto.dart';
import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';
import 'card_styles.dart';
import 'domain/forecast/forecast.dart';
import 'domain/rules/japanese_holidays.dart';
import 'workplace_styles.dart';
import 'domain/models/calendar_items.dart';
import 'domain/models/money.dart';
import 'domain/models/shift.dart';
import 'domain/models/workplace.dart';
import 'domain/expense/expense.dart';
import 'domain/forecast/forecast_engine.dart';
import 'domain/household/household_calc.dart';
import 'domain/household/household_data.dart';
import 'domain/household/keys.dart';
import 'domain/pending/draw_ids.dart';
import 'domain/pending/pending.dart';
import 'domain/rules/billing_rules.dart';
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
import 'money_format.dart';

// ───────────────────────── CSV取り込み用の補助 ─────────────────────────
// シフトCSVの1行（給与列を「答え」として持ち、設定の逆算に使う）
class _CsvShiftRow {
  final String workplace;
  final DateTime start;
  final DateTime end;
  final int breakMinutes;
  final int hourlyWage;
  final int earnings;

  _CsvShiftRow({
    required this.workplace,
    required this.start,
    required this.end,
    required this.breakMinutes,
    required this.hourlyWage,
    required this.earnings,
  });

  double get hours {
    final m = end.difference(start).inMinutes - breakMinutes;
    return m <= 0 ? 0 : m / 60.0;
  }

  double get nightHours => nightOverlapMinutes(start, end) / 60.0;

  bool get isWeekend =>
      start.weekday == DateTime.saturday || start.weekday == DateTime.sunday;

  // ShiftData.wageEarnings と同じ計算（交通費は含めない）
  int wageWith(double nm, double om, double hm) {
    final h = hours;
    if (h <= 0) return 0;
    var total = hourlyWage * h;
    if (nm > 1.0) total += nightHours * hourlyWage * (nm - 1.0);
    if (om > 1.0 && h > 8) total += (h - 8) * hourlyWage * (om - 1.0);
    if (hm > 1.0 && isWeekend) total += h * hourlyWage * (hm - 1.0);
    return total.round();
  }
}

// 逆算で求めた勤務先の給料設定
class _WageFit {
  final int transportPerDay;
  final double nightMultiplier;
  final double overtimeMultiplier;
  final double holidayMultiplier;

  const _WageFit({
    this.transportPerDay = 0,
    this.nightMultiplier = 1.0,
    this.overtimeMultiplier = 1.0,
    this.holidayMultiplier = 1.0,
  });
}

// CSV取り込みの結果（画面に出す件数のまとめ）
class CsvImportResult {
  final int imported; // 取り込んだ件数
  final int skipped; // 同じシフトが既にあってスキップした件数
  final int failed; // 行として読めなかった件数
  final int mismatched; // 給与を再現できなかった件数

  const CsvImportResult({
    this.imported = 0,
    this.skipped = 0,
    this.failed = 0,
    this.mismatched = 0,
  });
}

// カンマ区切りを1行ぶん分解する（"" のエスケープに対応）
List<String> _splitCsvLine(String line) {
  final out = <String>[];
  final buf = StringBuffer();
  var inQuotes = false;
  for (var i = 0; i < line.length; i++) {
    final c = line[i];
    if (inQuotes) {
      if (c == '"') {
        if (i + 1 < line.length && line[i + 1] == '"') {
          buf.write('"');
          i++;
        } else {
          inQuotes = false;
        }
      } else {
        buf.write(c);
      }
    } else if (c == '"') {
      inQuotes = true;
    } else if (c == ',') {
      out.add(buf.toString());
      buf.clear();
    } else {
      buf.write(c);
    }
  }
  out.add(buf.toString());
  return out;
}

// 💡 カレンダー連携のフック。実装は lib/google_calendar_sync.dart（Googleカレンダー）。
//   AppState はプラットフォーム依存を持たないよう、この抽象だけ参照する（テストでは null）。
abstract class CalendarSyncHook {
  Future<bool> enableAndSyncAll();
  void upsertShift(DateTime date, ShiftData shift);
  // 💡 待てる版（通知の設定を変えたときに、先のシフトを1件ずつ書き直す）
  Future<void> syncShiftNow(DateTime date, ShiftData shift);
  void upsertEvent(EventData event);
  void deleteEvent(String calendarEventId);
  // 給料日・引き落とし日などの特殊イベント同期。keyは内部管理用(カレンダーIDを返す)。
  // remind=true なら、その日に通知が出るようにする（カレンダー側の既定任せにしない）。
  Future<String?> upsertSpecialEvent({
    required String existingCalId,
    required String title,
    required DateTime date,
    required String description,
    bool remind = false,
    // 💡 通知の時刻を細かく決めたいとき（その日の0時から何分前か）。remind より優先
    List<int>? reminderMinutes,
  });
}

// 💡 シフトの通知をいつ出すか（Googleカレンダーの通知として書き出す）
enum ShiftReminder {
  calendarDefault, // カレンダーの既定のまま（以前の動き）
  none, // 通知しない
  hourBefore, // 1時間前
  eveningBefore, // 前日の21時
  both, // 前日の21時と1時間前
}

// 💡 シフトの開始時刻から、カレンダーの通知（開始の何分前か）を決める。
//   null＝カレンダーの既定に任せる、空＝通知しない。
List<int>? shiftReminderMinutes(ShiftReminder mode, DateTime start) {
  int evening() => start
      .difference(DateTime(start.year, start.month, start.day - 1, 21))
      .inMinutes;
  switch (mode) {
    case ShiftReminder.calendarDefault:
      return null;
    case ShiftReminder.none:
      return const [];
    case ShiftReminder.hourBefore:
      return const [60];
    case ShiftReminder.eveningBefore:
      return [evening()];
    case ShiftReminder.both:
      return [evening(), 60];
  }
}

// 💡 残高不足の通知の時刻（終日の予定なので「その日の0時から何分前か」）。
//   3日前の9時と前日の9時。ずらす・入金するなどの手を打てる余裕を持たせる。
const List<int> kShortfallReminderMinutes = [3 * 1440 - 9 * 60, 1440 - 9 * 60];

// 💡 シフト・予定・やることを日ごとに入れる箱のキー（"2026-10-22"）。
//   画面ごとに作ると書式がずれたときに別の日の箱を見てしまうので、ここ1か所で作る。
String dateKey(DateTime d) => DateFormat('yyyy-MM-dd').format(d);

// 保存の状態（null＝正常）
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

// 💡 取り込み中（ドライブ・バックアップ・貼り付け）は家計データの変更を受け付けない。
//   ⚠️ 受け付けてから取り込みの失敗で巻き戻すと「入力できたのに消えた」になる。変更は始める前に断る。
class DataLockedException implements Exception {
  DataLockedException(this.label);
  final String label; // いま何をしているか（「ドライブから取り込んでいます」など）
  @override
  String toString() => '$label。終わるまで変更できません';
}

/// 取り込みの間だけ持つ鍵。持っている処理（取り込み本体）だけが家計データを書き換えられる。
class DataLock {
  DataLock._(this.label);
  final String label;
}

// 💡 起動時の読み込み用: 戻すべき記録（一時保存・復旧点）を端末に書き戻せなかったときは、
//   その記録の値を優先して読む（混ざった保存を正常なデータとして読まない）。
class _PrefsView {
  _PrefsView(this.prefs, this.overlay);
  final SharedPreferences prefs;
  final Map<String, Object>? overlay;
  Object? _o(String k) => overlay?[k];
  String? getString(String k) => overlay != null && overlay!.containsKey(k) ? _o(k) as String? : prefs.getString(k);
  int? getInt(String k) => overlay != null && overlay!.containsKey(k) ? _o(k) as int? : prefs.getInt(k);
  bool? getBool(String k) => overlay != null && overlay!.containsKey(k) ? _o(k) as bool? : prefs.getBool(k);
  List<String>? getStringList(String k) => overlay != null && overlay!.containsKey(k)
      ? [for (final e in (_o(k) as List)) '$e']
      : prefs.getStringList(k);
}

class AppState extends ChangeNotifier {
  final Map<String, List<ShiftData>> shifts = {};
  final List<Workplace> workplaces = [];
  final Map<String, List<EventData>> events = {};

  // Appleカレンダー自動連携（ON/OFF）と、その実装フック。
  bool calendarAutoSync = false;
  CalendarSyncHook? calendarSync;
  // 給料日・引き落とし日のカレンダーイベントID（key="payday_WPID_YYYYMM" or "payment_CARDNAME_YYYYMM"）
  final Map<String, String> specialCalendarIds = {};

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
  Map<String, int> cardPaymentDays = {};

  // 初回起動時にだけ配る初期カード（以後はただのデータ。削除も同期もできる）
  static const Map<String, int> kSeedCardPaymentDays = {
    '三井OLIVE': 26,
    '楽天カード': 29,
    'PayPayカード': 27,
    'Amazonマスター': 26, // 三井と同じ
    'メルカード': 26, // 三井と同じ
  };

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
  DateTime? dataUpdatedAt; // この端末のデータが最後に変わった時刻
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

  Future<void> setRequireGoogleLogin(bool on) async {
    requireGoogleLogin = on;
    await _saveDriveSyncState();
    notifyListeners();
  }

  Future<void> setDriveSyncEnabled(bool on) async {
    driveSyncEnabled = on;
    await _saveDriveSyncState();
    notifyListeners();
  }

  Future<void> _saveDriveSyncState() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('saved_drive_sync_enabled', driveSyncEnabled);
    await prefs.setBool('saved_require_google_login', requireGoogleLogin);
    // ⚠️ saved_data_updated_at（家計データの変更時刻）は saveData の列だけが書く（ここで書くと順序が崩れる）
    await prefs.setString('saved_drive_synced_at', driveSyncedAt?.toIso8601String() ?? '');
    await prefs.setString(
        'saved_drive_remote_at', driveKnownRemoteAt?.toIso8601String() ?? '');
  }

  // 💡 カード別の締め日（1〜28、31＝月末締め）。未設定＝31（従来どおり暦月で集計）。
  //   締め日を月末以外にすると、その月の引き落としは
  //   「前々月の締め日の翌日 〜 前月の締め日」の利用ぶんになる。
  Map<String, int> cardClosingDays = {};
  // 💡 カードごとの自分の画像（アイコン用に縮小した PNG を base64 で）。無いカードは既定のマーク。
  //   キーはカード名（名前を変える・まとめると付け替わる）。書き出し・ドライブ同期にも入る。
  Map<String, String> cardIcons = {};

  final Map<String, List<TodoData>> todos = {};
  List<Payment> payments = [];
  List<Installment> installments = [];
  List<Subscription> subscriptions = [];
  List<Loan> loans = [];
  List<PlannedExpense> plannedExpenses = [];
  final Set<String> paidPlannedExpenseKeys = {};
  List<Withdrawal> withdrawals = [];

  int currentBalance = 0;
  // 財布の中の現金（手動編集）。口座残高とは別に保持し、予想残高の起点に加える。
  int walletCash = 0;
  // #6 残高を最後に編集した日時。これより後のイベント（デビット/引き落とし/給料）だけ
  //    予測に反映する（編集時点の残高には過去分が既に含まれているため二重計上を防ぐ）。
  DateTime? balanceUpdatedAt;
  // 💡 利用者が通帳・アプリの残高を見て「残高そのもの」を入力した時刻。
  //   balanceUpdatedAt（予想のゲート）は入金・引き落としの反映でも進むので、
  //   「この引き落としは入力した残高に含まれているか」の判断には使えない
  //   （1件引いただけで、他の引き落としまで含まれているように見えてしまう）。
  //   旧データには無い（null＝判断できない）。
  DateTime? balanceEnteredAt;

  // カードごとの分割金利（年率%）
  final Map<String, double> cardInterestRates = {};
  double interestRateOf(String card) => cardInterestRates[card] ?? 15.0;
  void setInterestRate(String card, double rate) {
    _ensureEditable();
    cardInterestRates[card] = rate;
    saveData();
    notifyListeners();
  }

  // 初回の全期間取得が済んだか（2回目以降は先月+今月だけ取得）
  bool gmailFirstSyncDone = false;
  void markGmailSynced() {
    _ensureEditable();
    if (!gmailFirstSyncDone) {
      gmailFirstSyncDone = true;
      saveData();
    }
  }

  // 分割へ変換済みの明細（再取得で復活させないため）。
  //   dupKey（カード|金額|日時|種別）は日時・金額が変わると外れるので、
  //   メール由来の一意キー(sourceId)でも照合する（削除の墓石と同じ二重構え）。
  final Set<String> convertedPaymentKeys = {};
  final Set<String> convertedSourceIds = {};

  // 💡 残高へ畳み込み済みのデビット（もう差し引かない）。
  // ⚠️ 基準日(balanceUpdatedAt)は「日付」単位なので、同じ日のデビットは
  //   畳み込んだ後もまだ「基準日より後」と判定される。記録しておかないと
  //   二重に引かれる。キーは削除の墓石と同じ dupKey（取り込みの作り直しで
  //   明細のidが変わっても外れないように）。
  final Set<String> foldedDebitKeys = {};

  // ───── ゴミ箱（削除した支払い）と墓石（更新で復活させない）─────
  // 削除した支払いを退避するフォルダ（PCのゴミ箱と同じ。復元可能）。
  List<Payment> trashedPayments = [];
  // 更新(Gmail取込)で再追加させないための墓石。
  //   sourceId（メール由来の一意キー）と dupKey（カード|金額|日時|種別）の両方で照合。
  final Set<String> deletedSourceIds = {};
  final Set<String> deletedDupKeys = {};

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

  // 💡 端末に保存したデータを読み終えたか。
  // ⚠️ 読み終える前の画面は初期値（残高0円・明細なし）なので、そのまま出すと
  //   「0円→実際の金額」と一瞬切り替わって見える。ホームは読み終えるまで待つ。
  //   起動時の同期（Gmail・ドライブ）も、読み終えてから始める（空の状態に重ねないため）。
  bool isLoaded = false;
  final Completer<void> _loaded = Completer<void>();
  Future<void> get ready => _loaded.future;

  String _formatDate(DateTime date) => dateKey(date);

  // 💡 一括追加でも衝突しないユニークID（マイクロ秒＋連番）
  int _idCounter = 0;
  String _id() => '${DateTime.now().microsecondsSinceEpoch}-${_idCounter++}';

  // Appleカレンダー自動連携のON/OFF。ON時は権限取得＋既存を全同期。
  Future<bool> setCalendarAutoSync(bool on) async {
    _ensureEditable();
    calendarAutoSync = on;
    saveData();
    notifyListeners();
    if (on && calendarSync != null) {
      final ok = await calendarSync!.enableAndSyncAll();
      if (!ok) {
        // 権限が得られなければOFFへ戻す
        calendarAutoSync = false;
        saveData();
        notifyListeners();
      } else {
        await syncPaydaysToCalendar(); // 給料日も書き出す
        await syncShortfallsToCalendar(); // 残高不足の見込みも
      }
      return ok;
    }
    return true;
  }

  // ───── 給料日をGoogleカレンダーへ（「💰 給料日」の通知） ─────
  // ⚠️ 以前の syncSpecialEventsToCalendar はどこからも呼ばれておらず、
  //   設定に「給料日を書き出し」とあるのに一度もイベントが作られていなかった。
  //   さらにイベントIDを保存していなかったので、動いていたら起動のたびに重複していた。
  //   （引き落としの部分は「利用日」まで引き落としとして書く作りだったので、使わずに外した）
  // 💡 キー＝勤務先×労働月。そこに置いたイベントのIDと「置いた日付・内容」を覚える。
  //   ・給料日を変えたら、まだ来ていない給料日のイベントは新しい日付へ移す
  //   ・もう来た給料日（その日付で通知済み）は動かさない（同じ月の通知が二度出るため）
  //   ・日付も内容も同じなら書き直さない（API節約）
  final Map<String, String> specialCalendarSigs = {};
  bool _paydaySyncRunning = false;
  bool _paydaySyncAgain = false;

  // 置いた日付・内容の記録（"2026-10-25|タイトル|説明"）から日付だけ取り出す
  static DateTime? _sigDate(String? sig) =>
      sig == null ? null : DateTime.tryParse(sig.split('|').first);

  Future<void> syncPaydaysToCalendar({DateTime? now}) async {
    if (!calendarAutoSync || calendarSync == null) return;
    // ⚠️ 同時に2回走ると、どちらも「まだ無い」と判断して同じ給料日を2つ作る。
    //   走っている間に頼まれたら、終わってからもう一度だけ回す。
    if (_paydaySyncRunning) {
      _paydaySyncAgain = true;
      return;
    }
    _paydaySyncRunning = true;
    try {
      do {
        _paydaySyncAgain = false;
        await _syncPaydaysOnce(now ?? clockNow());
      } while (_paydaySyncAgain);
    } finally {
      _paydaySyncRunning = false;
    }
  }

  Future<void> _syncPaydaysOnce(DateTime now) async {
    final today = DateTime(now.year, now.month, now.day);
    final gen = _dataGeneration; // 💡 この回が見ている中身（取り込みで置き換わったら、やり直す）
    // 先月〜3か月先の労働月ぶん（給料日はそれぞれの入金月に来る）
    for (var dm = -1; dm <= 3; dm++) {
      final m = DateTime(now.year, now.month + dm);
      for (final entry in paydaysInMonth(m)) {
        final key = 'payday_${entry.workplace.id}_${DateFormat('yyyyMM').format(m)}';
        final existingId = specialCalendarIds[key] ?? '';
        final placed = _sigDate(specialCalendarSigs[key]);
        // ⚠️ もう来た給料日は動かさない（その日付で通知済み）
        if (existingId.isNotEmpty && placed != null && placed.isBefore(today)) continue;
        final title = '💰 給料日（${entry.workplace.name}）';
        final desc = '${m.month}月分 ¥${yenNum(entry.amount)}';
        final sig = '${dateKey(entry.date)}|$title|$desc';
        if (existingId.isNotEmpty && specialCalendarSigs[key] == sig) continue;
        final calId = await calendarSync!.upsertSpecialEvent(
          existingCalId: existingId,
          title: title,
          date: entry.date,
          description: desc,
          remind: true, // 給料日の当日に通知する
        );
        // 💡 作った予定の ID は、取り込み中なら終わるまで待ってから記録する（捨てると次に重複して作る）
        if (calId != null &&
            !await _recordSpecialEvent(key, calId, sig, gen,
                stillWanted: () => _paydayKeysOf(now).contains(key))) {
          _paydaySyncAgain = true; // 取り込みで中身が変わった → 新しい中身でやり直す
          return;
        }
      }
    }
    if (gen != _dataGeneration) _paydaySyncAgain = true;
  }

  // いまの中身で給料日の通知を置くキー（勤務先×労働月。_syncPaydaysOnce と同じ範囲）
  Set<String> _paydayKeysOf(DateTime now) => {
        for (var dm = -1; dm <= 3; dm++)
          for (final entry in paydaysInMonth(DateTime(now.year, now.month + dm)))
            'payday_${entry.workplace.id}_${DateFormat('yyyyMM').format(DateTime(now.year, now.month + dm))}',
      };

  // 自動の処理（カレンダーへの書き出し）の記録。取り込み中は終わるまで待つ（runWhenEditable）。
  // 戻り値: この回の中身のまま記録できたら true。取り込みで中身が変わっていたら false（呼び出し側はやり直す）。
  // ⚠️ 中身が変わっていたら、作った予定の扱いは取り込んだ中身で決める:
  //   ・取り込んだ中身に同じキーの別の予定がある → こちらで作った予定を消す（二重にしない。取り込んだ方は残す）
  //   ・無い、かつ取り込んだ中身でもそのキーの通知が要る（stillWanted） → 記録する（内容はやり直しで決め直す）
  //   ・無い、かつ要らない（勤務先が消えた・足りるようになった など） → 作った予定を消し、記録しない
  //   ⚠️ 以前は「無ければ記録し、やり直しで片付ける」だったが、給料日にはその片付けが無く、
  //     消した勤務先のキーと通知が残っていた（GPT 再レビュー f8a716c）。片付けに頼らず、ここで判定する。
  Future<bool> _recordSpecialEvent(String key, String calId, String sig, int gen,
          {required bool Function() stillWanted}) =>
      runWhenEditable(() {
        if (gen != _dataGeneration) {
          final existing = specialCalendarIds[key] ?? '';
          if (existing.isNotEmpty && existing != calId) {
            calendarSync?.deleteEvent(calId);
          } else if (existing.isEmpty) {
            if (stillWanted()) {
              specialCalendarIds[key] = calId;
              specialCalendarSigs.remove(key); // 内容は新しい中身で決め直す（やり直しで書き直される）
              saveData();
            } else {
              calendarSync?.deleteEvent(calId);
            }
          }
          return false;
        }
        specialCalendarIds[key] = calId;
        specialCalendarSigs[key] = sig;
        saveData();
        return true;
      });

  // 💡 勤務先を消したら、まだ来ていない給料日のイベントも消す（通知が残らないように）
  void _removePaydayEventsOf(String workplaceId, DateTime today) {
    final prefix = 'payday_${workplaceId}_';
    for (final key in specialCalendarIds.keys.where((k) => k.startsWith(prefix)).toList()) {
      final placed = _sigDate(specialCalendarSigs[key]);
      if (calendarAutoSync && (placed == null || !placed.isBefore(today))) {
        calendarSync?.deleteEvent(specialCalendarIds[key]!);
      }
      specialCalendarIds.remove(key);
      specialCalendarSigs.remove(key);
    }
  }

  // ───── シフト前の通知 ─────
  ShiftReminder shiftReminder = ShiftReminder.calendarDefault;

  List<int>? shiftReminderFor(ShiftData s) => shiftReminderMinutes(shiftReminder, s.start);

  // 💡 変えたら、まだ始まっていないシフトのカレンダー予定を書き直す（通知の時刻を揃える）。
  //   ⚠️ 終わったシフトは触らない（通知済み・API節約）。1件ずつ待つ（まとめて投げると混み合う）。
  Future<void> setShiftReminder(ShiftReminder mode) async {
    shiftReminder = mode;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt('saved_shift_reminder', mode.index);
    notifyListeners();
    final sync = calendarSync;
    if (!calendarAutoSync || sync == null) return;
    final now = clockNow();
    for (final entry in shifts.entries) {
      final d = DateTime.tryParse(entry.key);
      if (d == null) continue;
      for (final shift in List<ShiftData>.of(entry.value)) {
        if (shift.start.isAfter(now)) await sync.syncShiftNow(d, shift);
      }
    }
  }

  // ───── 残高不足の通知 ─────
  // 💡 引き落としで残高が足りなくなる見込みの日を、カレンダーに通知付きで置く。
  //   サーバーが無いので、アプリを閉じていても届くのはカレンダーの通知だけ。
  //   ・見込みが無くなったら（入金・残高更新など）まだ来ていない予定は消す
  //   ・不足額が変わったら書き直す。同じ内容なら書かない（API節約）
  //   ・もう来た日は動かさない（通知済み）
  //   ⚠️ タイトルに金額を入れない（ロック画面の通知に出るため）。金額は説明欄へ。
  bool shortfallAlerts = true;
  bool _shortfallSyncRunning = false;
  bool _shortfallSyncAgain = false;

  Future<void> setShortfallAlerts(bool on) async {
    shortfallAlerts = on;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('saved_shortfall_alerts', on);
    notifyListeners();
    await syncShortfallsToCalendar();
  }

  Future<void> syncShortfallsToCalendar({DateTime? now}) async {
    if (!calendarAutoSync || calendarSync == null) return;
    // ⚠️ 同時に2回走ると同じ日の予定を2つ作る。走っている間は後でもう一度だけ回す。
    if (_shortfallSyncRunning) {
      _shortfallSyncAgain = true;
      return;
    }
    _shortfallSyncRunning = true;
    try {
      do {
        _shortfallSyncAgain = false;
        await _syncShortfallsOnce(now ?? clockNow());
      } while (_shortfallSyncAgain);
    } finally {
      _shortfallSyncRunning = false;
    }
  }

  static const _shortfallPrefix = 'shortfall_';

  // いまの中身で不足の通知を置くキー（_syncShortfallsOnce と同じ）
  Set<String> _shortfallKeysOf() => {
        if (shortfallAlerts)
          for (final day in shortfallDaysAhead())
            '$_shortfallPrefix${DateFormat('yyyyMMdd').format(day.date)}',
      };

  Future<void> _syncShortfallsOnce(DateTime now) async {
    final today = DateTime(now.year, now.month, now.day);
    final gen = _dataGeneration; // 💡 この回が見ている中身（取り込みで置き換わったら、やり直す）
    final wanted = <String>{};
    if (shortfallAlerts) {
      for (final day in shortfallDaysAhead()) {
        final key = '$_shortfallPrefix${DateFormat('yyyyMMdd').format(day.date)}';
        wanted.add(key);
        final existingId = specialCalendarIds[key] ?? '';
        const title = '⚠️ 引き落としで残高が足りない見込み';
        final desc = '${day.labels.join('・')}の引き落としで '
            '¥${yenNum(-day.balance)} 足りない見込みです'
            '（ポケットメイドの予想）。入金や支払いの見直しを。';
        final sig = '${dateKey(day.date)}|$title|$desc';
        if (existingId.isNotEmpty && specialCalendarSigs[key] == sig) continue;
        final calId = await calendarSync!.upsertSpecialEvent(
          existingCalId: existingId,
          title: title,
          date: day.date,
          description: desc,
          reminderMinutes: kShortfallReminderMinutes,
        );
        if (calId != null &&
            !await _recordSpecialEvent(key, calId, sig, gen,
                stillWanted: () => _shortfallKeysOf().contains(key))) {
          _shortfallSyncAgain = true; // 取り込みで中身が変わった → 新しい中身でやり直す
          return;
        }
      }
    }
    // 見込みが無くなった日を片付ける（取り込み中なら終わってから）
    // ⚠️ 「要らない日」はこの回の中身で求めたもの。待っている間に取り込みで中身が変わったら、
    //   取り込んだ中身では必要な通知を消してしまうので片付けず、新しい中身でやり直す（GPT 再レビュー 6880887）。
    await runWhenEditable(() {
      if (gen != _dataGeneration) {
        _shortfallSyncAgain = true;
        return;
      }
      var changed = false;
      for (final key in specialCalendarIds.keys
          .where((k) => k.startsWith(_shortfallPrefix) && !wanted.contains(k))
          .toList()) {
        final placed = _sigDate(specialCalendarSigs[key]);
        // ⚠️ もう来た日は通知済み。予定は記録として残し、管理からだけ外す
        if (placed == null || !placed.isBefore(today)) {
          calendarSync!.deleteEvent(specialCalendarIds[key]!);
        }
        specialCalendarIds.remove(key);
        specialCalendarSigs.remove(key);
        changed = true;
      }
      if (changed) saveData();
    });
  }

  // ───── シフト ─────
  void addShift(DateTime date, ShiftData shift) {
    _ensureEditable();
    shifts.putIfAbsent(_formatDate(date), () => []).add(shift);
    saveData();
    notifyListeners();
    if (calendarAutoSync) calendarSync?.upsertShift(date, shift);
  }

  // 💡 画像から読み取ったシフトをまとめて登録する（確認画面で選んだものだけ）。
  //   給与は勤務先の設定でスナップショットする（AIには計算させない）。
  //   保存と画面の更新は最後に1回。戻り値は「元に戻す」に使う。
  List<({String dateKey, ShiftData shift})> addShiftsBatch(
    Workplace w,
    Iterable<({DateTime date, DateTime start, DateTime end, int breakMinutes})> items,
  ) {
    final added = <({String dateKey, ShiftData shift})>[];
    for (final it in items) {
      final shift = buildShiftFromWorkplace(w, it.date, it.start, it.end,
          breakMinutes: it.breakMinutes);
      final key = _formatDate(it.date);
      shifts.putIfAbsent(key, () => []).add(shift);
      added.add((dateKey: key, shift: shift));
    }
    if (added.isEmpty) return added;
    saveData();
    notifyListeners();
    if (calendarAutoSync) {
      for (final a in added) {
        calendarSync?.upsertShift(DateTime.parse(a.dateKey), a.shift);
      }
    }
    return added;
  }

  // そのシフト（同じもの）がまだ登録されているか
  bool hasShift(ShiftData s) => shifts.values.any((l) => l.any((x) => identical(x, s)));

  // 💡 まとめて登録したものだけを取り消す。
  //   ⚠️ 位置（index）ではなく、そのシフト自体で探す（元からあったシフトを巻き込まない）。
  int undoShiftsBatch(List<({String dateKey, ShiftData shift})> added) {
    _ensureEditable();
    var removed = 0;
    final calIds = <String>[];
    for (final a in added) {
      final list = shifts[a.dateKey];
      if (list == null) continue;
      final i = list.indexWhere((x) => identical(x, a.shift));
      if (i < 0) continue;
      final calId = list[i].calendarEventId;
      if (calId != null) calIds.add(calId);
      list.removeAt(i);
      if (list.isEmpty) shifts.remove(a.dateKey);
      removed++;
    }
    if (removed == 0) return 0;
    saveData();
    notifyListeners();
    if (calendarAutoSync) {
      for (final id in calIds) {
        calendarSync?.deleteEvent(id);
      }
    }
    return removed;
  }

  void removeShift(String dateKey, int index) {
    _ensureEditable();
    final list = shifts[dateKey];
    final calId = (list != null && index < list.length) ? list[index].calendarEventId : null;
    list?.removeAt(index);
    if (shifts[dateKey]?.isEmpty ?? true) shifts.remove(dateKey);
    saveData();
    notifyListeners();
    if (calendarAutoSync && calId != null) calendarSync?.deleteEvent(calId);
  }

  void updateShift(String dateKey, int index, ShiftData newShift) {
    _ensureEditable();
    final list = shifts[dateKey];
    if (list == null || index < 0 || index >= list.length) return;
    final old = list[index];
    newShift.calendarEventId = old.calendarEventId;
    newShift.id = old.id; // 💡 編集しても同じシフト（メール由来の変更・取消が当てられるように）
    list[index] = newShift;
    saveData();
    notifyListeners();
    if (calendarAutoSync) {
      final date = DateTime.tryParse(dateKey) ?? clockNow();
      calendarSync?.upsertShift(date, newShift);
    }
  }

  // 💡 過去のシフトから定型（勤務先＋時刻＋休憩）を新しい順に重複なく抽出。
  //   「履歴から追加」でワンタップ再入力するために使う。
  List<({String? workplaceId, String workplace, int hourlyWage, int startHour, int startMinute, int endHour, int endMinute, int breakMinutes})>
      recentShiftTemplates({int limit = 8}) {
    // 日付キー新しい順に走査
    final keys = shifts.keys.toList()..sort((a, b) => b.compareTo(a));
    final seen = <String>{};
    final out = <({String? workplaceId, String workplace, int hourlyWage, int startHour, int startMinute, int endHour, int endMinute, int breakMinutes})>[];
    for (final k in keys) {
      for (final s in shifts[k]!) {
        final sig = '${s.workplaceId ?? s.workplace}|${s.start.hour}:${s.start.minute}'
            '|${s.end.hour}:${s.end.minute}|${s.breakMinutes}';
        if (!seen.add(sig)) continue;
        out.add((
          workplaceId: s.workplaceId,
          workplace: s.workplace,
          hourlyWage: s.hourlyWage,
          startHour: s.start.hour,
          startMinute: s.start.minute,
          endHour: s.end.hour,
          endMinute: s.end.minute,
          breakMinutes: s.breakMinutes,
        ));
        if (out.length >= limit) return out;
      }
    }
    return out;
  }

  // 💡 複数日のシフトをまとめて追加（繰り返し入力用。保存・通知は1回だけ）
  void addShiftsBulk(Iterable<({DateTime date, ShiftData shift})> entries) {
    _ensureEditable();
    for (final e in entries) {
      shifts.putIfAbsent(_formatDate(e.date), () => []).add(e.shift);
    }
    saveData();
    notifyListeners();
    if (calendarAutoSync) {
      for (final e in entries) {
        calendarSync?.upsertShift(e.date, e.shift);
      }
    }
  }

  // ───── 勤務先マスタ ─────
  String newWorkplaceId() => 'wp-${_id()}';

  void addWorkplace(Workplace w) {
    _ensureEditable();
    w.sortWagePeriods();
    workplaces.add(w);
    saveData();
    notifyListeners();
    syncPaydaysToCalendar(); // 給料日をカレンダーへ（自動連携ONのときだけ動く）
  }

  // 既存の勤務先を丸ごと差し替え（編集画面の「保存する」用）
  void updateWorkplace(Workplace w) {
    _ensureEditable();
    final i = workplaces.indexWhere((e) => e.id == w.id);
    if (i < 0) return;
    w.sortWagePeriods();
    workplaces[i] = w;
    saveData();
    notifyListeners();
    // 💡 給料日を変えたら、まだ来ていない給料日のカレンダー通知を新しい日へ移す
    syncPaydaysToCalendar();
  }

  void removeWorkplace(String id) {
    _ensureEditable();
    _removePaydayEventsOf(id, clockNow());
    workplaces.removeWhere((e) => e.id == id);
    // 削除した勤務先に紐づくデータも掃除（入金の選択肢や集計に残らないように）
    actualSalariesByWp.removeWhere((k, _) => k.endsWith('|$id'));
    paidSalaryKeys.removeWhere((k) => k.startsWith('$id|'));
    saveData();
    notifyListeners();
  }

  // 勤務先＋勤務日＋時刻から、給料情報をスナップショットした ShiftData を生成。
  // 後から勤務先設定を変えても過去のシフト給与は変わらない。
  ShiftData buildShiftFromWorkplace(
    Workplace w,
    DateTime date,
    DateTime start,
    DateTime end, {
    int breakMinutes = 0,
    int? overrideWage,
  }) {
    final period = wagePeriodFor(w, date);
    return ShiftData(
      workplace: w.name,
      workplaceId: w.id,
      hourlyWage: overrideWage ?? period?.hourlyWage ?? 0,
      start: start,
      end: end,
      breakMinutes: breakMinutes,
      transportPerDay: period?.transportPerDay ?? 0,
      transportMonthlyCap: period?.transportMonthlyCap ?? 0,
      nightMultiplier: period?.nightMultiplier ?? 1.0,
      overtimeMultiplier: period?.overtimeMultiplier ?? 1.0,
      holidayMultiplier: period?.holidayMultiplier ?? 1.0,
    );
  }

  // ───── 予定 ─────
  String newEventId() => 'ev-${_id()}';

  // 予定の追加/更新（idで照合）。開始日が変わってもバケットを移動する。
  void upsertEvent(EventData event) {
    _ensureEditable();
    // 既存idを全バケットから除去
    events.forEach((k, list) => list.removeWhere((x) => x.id == event.id));
    events.removeWhere((k, list) => list.isEmpty);
    final d = event.start ?? clockNow();
    events.putIfAbsent(_formatDate(d), () => []).add(event);
    saveData();
    notifyListeners();
    if (calendarAutoSync) calendarSync?.upsertEvent(event);
  }

  void removeEvent(String dateKey, int index) {
    _ensureEditable();
    final list = events[dateKey];
    final calId = (list != null && index < list.length) ? list[index].calendarEventId : null;
    list?.removeAt(index);
    if (events[dateKey]?.isEmpty ?? true) events.remove(dateKey);
    saveData();
    notifyListeners();
    if (calendarAutoSync && calId != null) calendarSync?.deleteEvent(calId);
  }

  // ───── Todo ─────
  void addTodo(TodoData todo) {
    _ensureEditable();
    final key = _formatDate(todo.deadline);
    todos.putIfAbsent(key, () => []).add(todo);
    saveData();
    notifyListeners();
  }

  void toggleTodo(TodoData todo) {
    _ensureEditable();
    todo.completed = !todo.completed;
    saveData();
    notifyListeners();
  }

  void updateTodo(String oldKey, TodoData todo) {
    _ensureEditable();
    todos[oldKey]?.removeWhere((t) => t.id == todo.id);
    if (todos[oldKey]?.isEmpty ?? false) todos.remove(oldKey);
    addTodo(todo);
  }

  void removeTodo(String dateKey, String id) {
    _ensureEditable();
    todos[dateKey]?.removeWhere((t) => t.id == id);
    if (todos[dateKey]?.isEmpty ?? true) todos.remove(dateKey);
    saveData();
    notifyListeners();
  }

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
  }) {
    _ensureEditable();
    payments.add(Payment(
        id: _id(),
        cardName: cardName,
        amount: amount,
        paymentDate: date,
        source: source,
        note: note.trim()));
    saveData();
    notifyListeners();
  }

  // 💡 メール由来の明細に書いたメモは、次の取り込みで自動データが作り直されると
  //   消えてしまう。sourceId をキーに別で覚えておき、reconcile 後に貼り直す。
  final Map<String, String> paymentNotes = {};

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
  final Map<String, String> cardAliases = {};

  void linkBankBillingToLoan(String name, String loanId) {
    _ensureEditable();
    final loan = loans.firstWhere((l) => l.id == loanId);
    if (!loan.isFromAccount && !loan.isDownPaymentFromAccount) return;
    final key = billingNameKey(resolveCardName(name));
    for (final l in loans) {
      l.bankBillingNames.removeWhere((n) => billingNameKey(resolveCardName(n)) == key);
    }
    loan.bankBillingNames.add(name);
    saveData();
    notifyListeners();
  }

  void unlinkBankBillingFromLoan(String loanId, String name) {
    _ensureEditable();
    final loan = loans.firstWhere((l) => l.id == loanId);
    loan.bankBillingNames.remove(name);
    // 💡 外したものを次の起動・取り込みで自動的に戻さない。
    loan.autoLinkBankBills = false;
    saveData();
    notifyListeners();
  }

  // ════════════ 引き落としの「請求の月」 ════════════
  // 💡 実際の引落日と「何月の請求か」は別の概念。決め方は BillingRules.billMonthOfLabel（lib/domain/rules/billing_rules.dart）。
  final Map<String, String> bankBillMonths = {}; // 明細のキー → 'yyyy-MM'（利用者が選んだ請求の月）

  /// 請求の月を利用者が選ぶ（判定できない銀行確定のため）。null で選択を取り消す。
  void setBankBillMonth(Payment p, DateTime? billMonth) {
    _ensureEditable();
    final key = billRecordKey(p);
    if (billMonth == null) {
      bankBillMonths.remove(key);
    } else {
      bankBillMonths[key] = DateFormat('yyyy-MM').format(billMonth);
    }
    saveData();
    notifyListeners();
  }

  // 💡 既存の行も起動時・取り込み時に照合する。銀行の行は消さず正本として残す。
  //   自動紐づけは名前が一致する場合か、表記が既知のジャックスに限定する。
  //   同社のローンが複数ある場合や、金額・予定日が合わない場合は選んでもらう。
  bool repairLoanBillingLinks() {
    var changed = false;
    for (final p in payments) {
      if (p.source != PaymentSource.bank || p.infoOnly) continue;
      if (loanForBankBillingName(p.cardName) != null) continue;
      final name = resolveCardName(p.cardName);
      if (cardPaymentDays.containsKey(name)) continue;
      final key = billingNameKey(name);
      if (key.isEmpty) continue;
      final candidates = loans.where((l) {
        final lk = billingNameKey(l.name);
        return l.isFromAccount && (lk == key ||
            (key == 'jaccs' && lk.contains('jaccs')));
      }).toList();
      if (candidates.length != 1) continue;
      final l = candidates.single;
      if (!l.autoLinkBankBills) continue;
      final payMonth = DateTime(p.paymentDate.year, p.paymentDate.month);
      final useMonth = DateTime(payMonth.year, payMonth.month - 1);
      final last = DateTime(payMonth.year, payMonth.month + 1, 0).day;
      final expectedDate = nextBusinessDay(DateTime(payMonth.year, payMonth.month,
          l.payDay.clamp(1, last)));
      final actualDate = DateTime(p.paymentDate.year, p.paymentDate.month, p.paymentDate.day);
      final repaymentMatches = expectedDate == actualDate &&
          l.amountIn(useMonth) > 0 && l.amountIn(useMonth) == p.amount;
      final downMatches = l.hasDownPayment && l.isDownPaymentFromAccount &&
          nextBusinessDay(l.downPaymentDate!) == actualDate && l.downPayment == p.amount;
      if (!repaymentMatches && !downMatches) continue;
      l.bankBillingNames.add(name);
      changed = true;
    }
    return changed;
  }

  // 💡 設定に登録されていないカード名で入っている明細（＝割れている候補）。
  List<({String name, int count})> get unregisteredCardNames {
    final counts = <String, int>{};
    for (final p in payments) {
      final n = p.cardName.trim();
      if (n.isEmpty || n == kOtherCard) continue;
      if (cardPaymentDays.containsKey(n)) continue;
      if (loanForBankBillingName(n) != null) continue;
      counts[n] = (counts[n] ?? 0) + 1;
    }
    final out = [for (final e in counts.entries) (name: e.key, count: e.value)];
    out.sort((a, b) => b.count.compareTo(a.count));
    return out;
  }

  // 💡 割れているカード名を1つにまとめる（銀行表記 → 自分が付けた名前）。
  void mergeCardName(String from, String to) => renameOrMergeCard(from, to);

  // 💡 カード名を変える／2枚を1枚にまとめる。
  //   to が未登録なら「名前の変更」（締め日と引き落とし日を引き継ぐ）、
  //   登録済みなら「まとめる」になる。
  // ⚠️ カード名は明細・分割・定期・ローン・予算・重複防止キーに
  //   「文字列として」散らばっている。1か所でも取りこぼすと、
  //   金額が予想から消えたり、削除した明細が次の取り込みで復活したりする。
  //   （test/card_alias_test.dart で全部の行き先を固定している）
  void renameOrMergeCard(String from, String to) {
    _ensureEditable();
    final target = to.trim();
    if (from == target || from.trim().isEmpty || target.isEmpty) return;

    // 未登録の名前へ＝名前の変更。引き落とし日と締め日を持って行く。
    if (!cardPaymentDays.containsKey(target) &&
        cardPaymentDays.containsKey(from)) {
      cardPaymentDays[target] = cardPaymentDays[from]!;
      final closing = cardClosingDays[from];
      if (closing != null) cardClosingDays[target] = closing;
    }

    // 次の取り込みで同じ名前が来ても、まとめ先に寄せる
    cardAliases[from] = target;
    // 前にまとめた名前が from を指していたら、その行き先も付け替える
    for (final k in cardAliases.keys.toList()) {
      if (cardAliases[k] == from) cardAliases[k] = target;
    }

    for (final p in payments) {
      if (p.cardName == from) p.cardName = target;
    }
    for (final i in installments) {
      if (i.cardName == from) i.cardName = target;
    }
    for (final s in subscriptions) {
      if (s.method == from) s.method = target;
    }
    // ローンは「カード払い」のときだけカード名を持つ（'' は口座払い）
    for (final l in loans) {
      if (l.method == from) l.method = target;
      if (l.downPaymentMethod == from) l.downPaymentMethod = target;
    }
    // Amazon明細の付け替え先
    for (final k in amazonCardOverrides.keys.toList()) {
      if (amazonCardOverrides[k] == from) amazonCardOverrides[k] = target;
    }
    // 予算はラベル（＝カード名）がキー。両方にあれば足す
    final budget = budgets.remove(from);
    if (budget != null) budgets[target] = (budgets[target] ?? 0) + budget;
    // 分割の金利（まとめ先に設定があればそちらを優先）
    final rate = cardInterestRates.remove(from);
    if (rate != null) cardInterestRates.putIfAbsent(target, () => rate);
    // ⚠️ 重複防止キーはカード名を含む（_dupKey）。張り替えないと、
    //   削除した明細が復活し、分割へ移した明細がカードに戻る。
    _renameInDupKeys(deletedDupKeys, from, target);
    _renameInDupKeys(convertedPaymentKeys, from, target);

    // 自分の画像: まとめ先に画像が無ければ持って行く（まとめ先の画像があればそれを使う）
    final icon = cardIcons.remove(from);
    if (icon != null) cardIcons.putIfAbsent(target, () => icon);

    // 設定側にも残っていたら消す（まとめ先へ寄せる）
    cardPaymentDays.remove(from);
    cardClosingDays.remove(from);
    saveData();
    _saveCardPaymentDays();
    notifyListeners();
  }

  void _renameInDupKeys(Set<String> keys, String from, String to) {
    final moved = <String>[];
    keys.removeWhere((k) {
      if (!k.startsWith('$from|')) return false;
      moved.add('$to|${k.substring(from.length + 1)}');
      return true;
    });
    keys.addAll(moved);
  }

  static const String kAmazonSourcePrefix = 'amazon#';

  bool isAmazonPayment(Payment p) => p.sourceId.startsWith(kAmazonSourcePrefix);

  // sourceId → 付け替え先のカード名
  final Map<String, String> amazonCardOverrides = {};

  // 💡 同じカード・同じ日・同じ金額の「本物の明細」が既にあるか。
  //   あるならカード会社の通知が来たということなので、手の付け替えは不要になる。
  bool _hasRealChargeLike(String card, DateTime date, int amount,
      {String? exceptId}) {
    final day = _formatDate(date);
    return payments.any((p) =>
        p.id != exceptId &&
        !isAmazonPayment(p) &&
        p.cardName == card &&
        p.amount == amount &&
        _formatDate(p.paymentDate) == day);
  }

  // 💡 Amazonの明細を「実際に使ったカード」へ付け替える。
  //   すでに同じ日・同じ金額の明細がそのカードにあるなら、二重になるので付け替えない。
  //   戻り値: 付け替えたら true、重複していて見送ったら false。
  bool moveAmazonPaymentTo(String paymentId, String cardName) {
    _ensureEditable();
    final i = payments.indexWhere((e) => e.id == paymentId);
    if (i < 0) return false;
    final p = payments[i];
    if (!isAmazonPayment(p)) return false;

    if (_hasRealChargeLike(cardName, p.paymentDate, p.amount, exceptId: p.id)) {
      // カード会社の通知で既に計上済み。付け替えを取り消して情報のみに戻す。
      amazonCardOverrides.remove(p.sourceId);
      p.cardName = 'Amazonマスター';
      p.infoOnly = true;
      saveData();
      notifyListeners();
      return false;
    }

    amazonCardOverrides[p.sourceId] = cardName;
    p.cardName = cardName;
    p.infoOnly = false;
    saveData();
    notifyListeners();
    return true;
  }

  void setPaymentNote(String paymentId, String note) {
    _ensureEditable();
    final i = payments.indexWhere((p) => p.id == paymentId);
    if (i < 0) return;
    final p = payments[i];
    p.note = note.trim();
    if (p.sourceId.isNotEmpty) {
      if (p.note.isEmpty) {
        paymentNotes.remove(p.sourceId);
      } else {
        paymentNotes[p.sourceId] = p.note;
      }
    }
    saveData();
    notifyListeners();
  }

  // 同じカード名・金額・日付の支払いが既にあるか
  bool hasPayment(String cardName, int amount, DateTime date) {
    return payments.any((p) =>
        p.cardName == cardName &&
        p.amount == amount &&
        _formatDate(p.paymentDate) == _formatDate(date));
  }

  String _ym(DateTime d) => '${d.year}-${d.month}';

  // 💡 すでに分割払いへ登録済みの決済と一致するか（カード・金額・利用日が同じ）。
  //   分割に移した明細がGmail再取得で復活して二重計上になるのを防ぐ。
  //   ＝分割払いは元の決済そのものなので、カード側にも残ると同じ買い物を2回計上してしまう。
  bool _matchesInstallment(String card, int amount, DateTime date) {
    return installments.any((i) =>
        i.cardName == card &&
        i.totalAmount == amount &&
        i.startDate != null &&
        _formatDate(i.startDate!) == _formatDate(date));
  }

  // 💡 分割払いへ移したはずの決済がカード側にも残っていたら取り除く（二重計上の自己修復）。
  //   旧バージョンで変換した明細は sourceId の記録が無く復活しうるため、
  //   起動時と取り込み時に既存の分割払いと突き合わせて掃除する。手動追加は対象外。
  // ⚠️ 取り込み・起動時の自己修復（repairData）からも呼ぶので、取り込み中でも断らない（保存はしない）
  int cleanupInstallmentDuplicates() {
    if (installments.isEmpty) return 0;
    final before = payments.length;
    payments.removeWhere((p) =>
        p.source != PaymentSource.manual &&
        _matchesInstallment(p.cardName, p.amount, p.paymentDate));
    return before - payments.length;
  }

  // 💡 Gmailの取得結果を正本として、確認できた範囲の自動明細を作り直す。
  //   ・重複は「カード＋金額＋利用日時」で1件に統合
  //   ・銀行確定(bank)が同カード・同月の請求予定(billing)を上書き
  //   ・同日・同額で付け替え先のカード通知と重複したAmazon明細は記録のみ残す
  //   ・支払済み(paid)は引き継ぎ、手動追加(manual)・変換済みは保持
  //   戻り値は (追加, 削除)。
  ({int added, int removed}) reconcilePayments(
      Iterable<({String cardName, int amount, DateTime date, PaymentSource source, String sourceId, String note})> rawItems,
      {DateTime? since, Map<String, DateTime>? mailReceivedAt}) {
    _ensureEditable();
    bool inWindow(DateTime d) => since == null || !d.isBefore(since);
    String mailId(String sourceId) => sourceId.startsWith(kAmazonSourcePrefix)
        ? sourceId
        : sourceId.split('#').first;

    // 💡 銀行表記などの別名を、自分が付けたカード名に寄せてから照合する
    final items = rawItems.map((it) => (
          cardName: resolveCardName(it.cardName),
          amount: it.amount,
          date: it.date,
          source: it.source,
          sourceId: it.sourceId,
          note: it.note,
        )).toList();

    // ⚠️ 請求予定の引落日は受信日より後になる。明細の日付で削除すると、
    //   検索範囲外のメールから作った明細まで消える。受信日時と確認済みIDで範囲を決める。
    //   受信日時の無い旧データは、元メールを再取得できるまで保持する。
    final checkedIds = {
      ...?mailReceivedAt?.keys,
      for (final it in items)
        if (it.sourceId.isNotEmpty) mailId(it.sourceId),
    };
    bool replace(Payment p) {
      if (p.source == PaymentSource.manual) return false;
      if (checkedIds.contains(mailId(p.sourceId))) return true;
      if (mailReceivedAt == null) return inWindow(p.paymentDate);
      return p.mailReceivedAt != null && inWindow(p.mailReceivedAt!);
    }
    final retained = payments.where((p) =>
        p.source != PaymentSource.manual && !replace(p)).toList();

    // 銀行確定があるカード月（請求予定を抑制）
    // 💡 「カード|請求の月」。日付の月ではなく請求の月で比べる（休みで翌月にずれた引落の
    //   銀行確定が、翌月の別の請求予定を消さないように）。
    String billKeyOf(String card, DateTime date, String sourceId) =>
        '$card|${_ym(_billMonthOf(card, date, key: sourceId.isEmpty ? null : sourceId).month)}';
    final bankKeys = <String>{
      for (final p in retained.where((p) => p.source == PaymentSource.bank))
        '${resolveCardName(p.cardName)}|${_ym(billMonthOf(p).month)}',
    };
    for (final it in items.where((e) => e.source == PaymentSource.bank)) {
      bankKeys.add(billKeyOf(it.cardName, it.date, it.sourceId));
    }

    // 望ましい自動集合を構築（重複・変換済み・銀行に上書きされた予測を除外）
    final desired = <({String cardName, int amount, DateTime date, PaymentSource source, String sourceId, String note})>[];
    final seen = <String>{
      // ⚠️ Amazonは後でカード通知と照合する。ここで通知を落とすと正本が入らない。
      for (final p in retained.where((p) => !isAmazonPayment(p)))
        _dupKey(resolveCardName(p.cardName), p.amount, p.paymentDate, p.source),
    };
    for (final it in items) {
      // 💡 取得できた明細は日付にかかわらず追加する。since は既存明細を消す範囲だけ。
      final key = _dupKey(it.cardName, it.amount, it.date, it.source);
      // 💡 分割へ移動済みは復活させない。dupKey（日時・金額が変われば外れる）に加え、
      //   sourceId と「既存の分割払いと一致するか」でも照合して取りこぼしを防ぐ。
      if (convertedPaymentKeys.contains(key)) continue;
      if (it.sourceId.isNotEmpty && convertedSourceIds.contains(it.sourceId)) continue;
      if (_matchesInstallment(it.cardName, it.amount, it.date)) continue;
      // 💡 ユーザーが削除した明細は更新で復活させない（墓石照合）。
      if (deletedDupKeys.contains(key)) continue;
      if (it.sourceId.isNotEmpty && deletedSourceIds.contains(it.sourceId)) continue;
      if (it.source == PaymentSource.billing &&
          bankKeys.contains(billKeyOf(it.cardName, it.date, it.sourceId))) {
        continue; // 銀行確定が優先
      }
      if (!seen.add(key)) continue; // 同内容（同時刻）は1件に統合
      desired.add(it);
    }

    // 💡 手動追加と「同じカード・同じ年月日・同じ金額」の正式取り込み(メール確認)が来たら、
    //   重複しないよう手動の方を削除し、正式の明細に置き換える（メール受信が遅いカード対策）。
    String dayKey(String card, int amount, DateTime d) =>
        '$card|${_formatDate(d)}|$amount';
    final officialDayKeys = <String>{
      for (final it in desired) dayKey(it.cardName, it.amount, it.date),
    };
    payments.removeWhere((p) =>
        p.source == PaymentSource.manual &&
        officialDayKeys.contains(dayKey(p.cardName, p.amount, p.paymentDate)));

    // 既存の自動データ: paid を引き継ぐ
    final paidByKey = <String, bool>{};
    final infoOnlyBySource = <String, bool>{};
    final receivedBySource = <String, DateTime?>{};
    final beforeKeys = <String>{};
    for (final p in payments
        .where((p) => p.source != PaymentSource.manual)) {
      final k = _dupKey(p.cardName, p.amount, p.paymentDate, p.source);
      paidByKey[k] = p.paid;
      if (p.sourceId.isNotEmpty) {
        infoOnlyBySource[p.sourceId] = p.infoOnly;
        receivedBySource[p.sourceId] = p.mailReceivedAt;
      }
      beforeKeys.add(k);
    }

    // 💡 確認できる範囲だけ入れ替え、保持した請求予定も銀行確定があれば除く。
    payments.removeWhere((p) => replace(p) ||
        (p.source == PaymentSource.billing &&
         bankKeys.contains(
             '${resolveCardName(p.cardName)}|${_ym(_billMonthOf(resolveCardName(p.cardName), p.paymentDate, key: p.sourceId.isEmpty ? null : p.sourceId).month)}')));
    for (final it in desired) {
      final k = _dupKey(it.cardName, it.amount, it.date, it.source);
      final card = amazonCardOverrides[it.sourceId] ?? it.cardName;
      payments.add(Payment(
        id: _id(),
        cardName: card,
        amount: it.amount,
        paymentDate: it.date,
        source: it.source,
        paid: paidByKey[k] ?? false,
        sourceId: it.sourceId,
        mailReceivedAt: mailReceivedAt?[mailId(it.sourceId)] ?? receivedBySource[it.sourceId],
        // 手で書いたメモがあれば、メール由来の利用先より優先して残す
        note: paymentNotes[it.sourceId] ?? it.note,
        infoOnly: infoOnlyBySource[it.sourceId] ?? false,
      ));
    }

    // 💡 期間外として保持したAmazon明細も、今回届いたカード通知と突き合わせる。
    //   付け替え時と同じ判定を使い、重複分は記録だけ残す。
    for (final p in payments.where(isAmazonPayment)) {
      if (_hasRealChargeLike(p.cardName, p.paymentDate, p.amount, exceptId: p.id)) {
        amazonCardOverrides.remove(p.sourceId);
        p.cardName = 'Amazonマスター';
        p.infoOnly = true;
      }
    }
    cleanupInstallmentDuplicates(); // 分割へ移した決済が残っていれば取り除く
    repairLoanBillingLinks();
    final desiredKeys = {
      for (final p in payments.where((p) => p.source != PaymentSource.manual))
        _dupKey(p.cardName, p.amount, p.paymentDate, p.source),
    };
    final added = desiredKeys.difference(beforeKeys).length;
    final removed = beforeKeys.difference(desiredKeys).length;
    saveData();
    notifyListeners();
    return (added: added, removed: removed);
  }

  void togglePaid(String id) {
    _ensureEditable();
    final p = payments.firstWhere((e) => e.id == id);
    p.paid = !p.paid;
    saveData();
    notifyListeners();
  }

  // 削除＝ゴミ箱へ退避＋墓石を記録（更新で復活しない）。
  void removePayment(String id) {
    _ensureEditable();
    final idx = payments.indexWhere((e) => e.id == id);
    if (idx < 0) return;
    final p = payments[idx];
    trashedPayments.insert(0, p); // 新しい削除を先頭に
    if (p.sourceId.isNotEmpty) deletedSourceIds.add(p.sourceId);
    deletedDupKeys.add(_dupKey(p.cardName, p.amount, p.paymentDate, p.source));
    payments.removeAt(idx);
    saveData();
    notifyListeners();
  }

  // ゴミ箱から復元（墓石も解除し、再び更新対象に戻す）。
  void restorePayment(String id) {
    _ensureEditable();
    final idx = trashedPayments.indexWhere((e) => e.id == id);
    if (idx < 0) return;
    final p = trashedPayments.removeAt(idx);
    deletedSourceIds.remove(p.sourceId);
    deletedDupKeys.remove(_dupKey(p.cardName, p.amount, p.paymentDate, p.source));
    payments.add(p);
    saveData();
    notifyListeners();
  }

  // ゴミ箱から完全削除（墓石は残す＝更新でも復活させない）。
  void deleteFromTrash(String id) {
    _ensureEditable();
    trashedPayments.removeWhere((e) => e.id == id);
    saveData();
    notifyListeners();
  }

  // ゴミ箱を空にする（墓石は残す）。
  void emptyTrash() {
    _ensureEditable();
    trashedPayments.clear();
    saveData();
    notifyListeners();
  }

  // ───── 分割払い ─────
  void addInstallment({
    required String name,
    required int totalAmount,
    required int count,
    String cardName = '',
    double interestRate = 0,
    DateTime? startDate,
  }) {
    _ensureEditable();
    final start = startDate ?? clockNow();
    // 💡 同一取引の二重登録を防止（カード・総額・回数・利用日が同じものは追加しない）。
    final dup = installments.any((i) =>
        i.cardName == cardName &&
        i.totalAmount == totalAmount &&
        i.installmentCount == count &&
        i.startDate != null &&
        _formatDate(i.startDate!) == _formatDate(start));
    if (dup) return;
    installments.add(Installment(
      id: _id(),
      name: name,
      cardName: cardName,
      totalAmount: totalAmount,
      installmentCount: count,
      remainingMonths: count,
      monthlyAmount: computeInstallmentMonthly(totalAmount, count, interestRate),
      interestRate: interestRate,
      startDate: start,
    ));
    saveData();
    notifyListeners();
  }

  // カード規則を考慮した実効金利（Amazonの2・3回は無料）
  double effectiveRateFor(String cardName, int count) =>
      isInstallmentInterestFree(cardName, count) ? 0.0 : interestRateOf(cardName);

  // 💡 そのカード・回数で分割したときの条件（金利・手数料無料か・月額）。
  //   画面に出す見込みと、保存（変換・編集）の両方がこれを使う。
  //   ⚠️ 以前は「分割払いを編集」の見込みが元のカードの金利で計算していて、
  //     カードを変えると保存後の月額（新しいカードの金利）と食い違っていた。
  ({double rate, bool free, int monthly}) installmentPlanOf(
      String cardName, int principal, int count) {
    final rate = effectiveRateFor(cardName, count);
    return (
      rate: rate,
      free: isInstallmentInterestFree(cardName, count),
      monthly: computeInstallmentMonthly(principal, count, rate),
    );
  }

  // 回数を編集して月額を再計算（金利はカード規則で自動判定）
  void editInstallment(String id, {required int count, String? cardName}) {
    _ensureEditable();
    final inst = installments.firstWhere((e) => e.id == id);
    if (cardName != null) inst.cardName = cardName;
    inst.installmentCount = count;
    inst.remainingMonths = count;
    final plan = installmentPlanOf(inst.cardName, inst.totalAmount, count);
    inst.interestRate = plan.rate;
    inst.monthlyAmount = plan.monthly;
    saveData();
    notifyListeners();
  }

  void removeInstallment(String id) {
    _ensureEditable();
    installments.removeWhere((e) => e.id == id);
    saveData();
    notifyListeners();
  }

  // 💡 カード請求を分割払いへ変換（カードからは外す）。金利はそのカードの設定値。
  void convertPaymentToInstallment(String paymentId, int count) {
    _ensureEditable();
    final idx = payments.indexWhere((e) => e.id == paymentId);
    if (idx < 0) return;
    final p = payments[idx];
    if (!canInstallment(p.cardName, p.amount)) return; // 最低金額未満は不可
    final rate = effectiveRateFor(p.cardName, count);
    // 再取得で復活しないよう変換済みとして記録。
    //   dupKey は日時・金額が変わると外れるため、sourceId でも記録する。
    //   （例: Amazonは発送メールの受信日時が日付になるので、再同期で時刻がズレうる）
    convertedPaymentKeys.add(_dupKey(p.cardName, p.amount, p.paymentDate, p.source));
    if (p.sourceId.isNotEmpty) convertedSourceIds.add(p.sourceId);
    addInstallment(
      name: '${p.cardName} (${_formatDate(p.paymentDate)})',
      totalAmount: p.amount,
      count: count,
      cardName: p.cardName,
      interestRate: rate,
      startDate: p.paymentDate,
    );
    payments.removeAt(idx);
    saveData();
    notifyListeners();
  }

  // ───── 定期支払い ─────
  // 💡 startMonth: 最初の利用月。登録画面は今月を初期値にする（null＝未設定は以前の版のデータ用）
  void addSubscription({
    required String title,
    required int amount,
    required int payDay,
    String method = '',
    DateTime? startMonth,
  }) {
    _ensureEditable();
    subscriptions.add(Subscription(
        id: _id(), title: title, amount: amount, payDay: payDay, method: method, startMonth: startMonth));
    saveData();
    notifyListeners();
  }

  // 定期支払いの開始月を変える（null で未設定に戻す＝どの月にも載せる）
  void setSubscriptionStartMonth(String id, DateTime? startMonth) =>
      editSubscription(id, method: subscriptions.firstWhere((e) => e.id == id).method, startMonth: startMonth);

  // 定期支払いの編集画面の保存（支払い方法と開始月を 1 回で保存する）
  void editSubscription(String id, {required String method, required DateTime? startMonth}) {
    _ensureEditable();
    final i = subscriptions.indexWhere((e) => e.id == id);
    if (i < 0) return;
    subscriptions[i].method = method;
    subscriptions[i].startMonth =
        startMonth == null ? null : DateTime(startMonth.year, startMonth.month);
    saveData();
    notifyListeners();
  }

  // 定期支払いの支払い方法を変更（口座振替 / カード名）
  void setSubscriptionMethod(String id, String method) {
    _ensureEditable();
    final i = subscriptions.indexWhere((e) => e.id == id);
    if (i < 0) return;
    subscriptions[i].method = method;
    saveData();
    notifyListeners();
  }

  void removeSubscription(String id) {
    _ensureEditable();
    subscriptions.removeWhere((e) => e.id == id);
    saveData();
    notifyListeners();
  }

  // ───── ATM引き出し ─────
  // 💡 ATM で引き出した＝口座のお金が財布へ移る。口座残高から引き、財布に足す（入出金の履歴にも残す）。
  //   支出の内訳の「ATM」には、これまでどおり引き出した月の支出として出す。
  //   ⚠️ 財布の現金は口座の予想に入らないので、口座の見込みは引き出した分だけ減る。
  void addWithdrawal({required DateTime date, required int amount, String memo = ''}) {
    _ensureEditable();
    final w = Withdrawal(id: _id(), date: date, amount: amount, memo: memo, movedToWallet: amount > 0);
    withdrawals.add(w);
    if (amount > 0) {
      _foldDebitsIntoBalance();
      currentBalance -= amount;
      walletCash += amount;
      balanceUpdatedAt = clockNow();
      _recordBalanceEntry(
        kind: BalanceEntryKind.draw,
        label: 'ATM引き出し',
        amount: amount,
        sourceKey: _atmKey(w.id),
      );
    }
    saveData();
    notifyListeners();
  }

  static String _atmKey(String withdrawalId) => 'atm:$withdrawalId';

  // 💡 引き出しを消したら、口座と財布も元に戻す（登録したときに動かした分だけ）。
  void removeWithdrawal(String id) {
    _ensureEditable();
    final i = withdrawals.indexWhere((e) => e.id == id);
    if (i < 0) return;
    final w = withdrawals.removeAt(i);
    if (w.movedToWallet) {
      _foldDebitsIntoBalance();
      currentBalance += w.amount;
      walletCash -= w.amount;
      balanceUpdatedAt = clockNow();
      balanceHistory.removeWhere((e) => e.sourceKey == _atmKey(w.id));
    }
    saveData();
    notifyListeners();
  }

  void updateBalance(int balance) {
    _ensureEditable();
    // 💡 手で書いた残高は通帳の値＝その時点までのデビットは既に引かれている。
    //   金額は動かさず「済み」とだけ記録する（引くと二重になる）。
    _markDebitsAccounted();
    currentBalance = balance;
    balanceUpdatedAt = clockNow(); // #6 編集日時を記録
    balanceEnteredAt = balanceUpdatedAt;
    saveData();
    notifyListeners();
  }

  // 💡 残高を「増減で」動かす前に、それまでのデビット利用を残高へ畳み込む。
  // ⚠️ 基準日(balanceUpdatedAt)が進むと、それより前のデビットは「反映済み」と
  //   みなされて差し引かれなくなる。畳み込まずに基準日だけ進めると、
  //   使ったはずのデビットが消えて残高が増えて見える。
  //   （手入力の updateBalance では呼ばないこと＝二重に引くため）
  // 💡 いま時点までのデビットを「残高に入っている」ことにする（金額は動かさない）。
  //   手で残高を書き直したときに使う。
  void _markDebitsAccounted() {
    final now = clockNow();
    for (final p in payments) {
      if (!_isDebit(p.cardName)) continue;
      if (p.paymentDate.isAfter(now)) continue; // これから使うぶんは対象外
      foldedDebitKeys.add(_debitKey(p));
    }
  }

  void _foldDebitsIntoBalance() {
    var spent = 0;
    for (final p in payments) {
      if (!_isDebit(p.cardName) || !_afterSnapshot(p.paymentDate)) continue;
      final k = _debitKey(p);
      if (foldedDebitKeys.contains(k)) continue;
      spent += p.amount;
      foldedDebitKeys.add(k); // 二度と引かない
    }
    if (spent > 0) currentBalance -= spent;
  }

  void updateWalletCash(int amount) {
    _ensureEditable();
    walletCash = amount;
    saveData();
    notifyListeners();
  }

  // ════════════ 予定入金 ════════════
  List<PlannedIncome> plannedIncomes = [];
  // 受け取り済みの予定入金（キー: "id|yyyy-MM"）
  final Set<String> receivedPlannedKeys = {};

  void addPlannedIncome(
      {required String title, required int amount, required DateTime date, bool monthly = false}) {
    _ensureEditable();
    plannedIncomes.add(PlannedIncome(
        id: _id(), title: title, amount: amount, date: date, monthly: monthly));
    saveData();
    notifyListeners();
  }

  void updatePlannedIncome(String id,
      {String? title, int? amount, DateTime? date, bool? monthly}) {
    _ensureEditable();
    final i = plannedIncomes.indexWhere((e) => e.id == id);
    if (i < 0) return;
    final p = plannedIncomes[i];
    if (title != null) p.title = title;
    if (amount != null) p.amount = amount;
    if (date != null) p.date = date;
    if (monthly != null) p.monthly = monthly;
    saveData();
    notifyListeners();
  }

  void removePlannedIncome(String id) {
    _ensureEditable();
    plannedIncomes.removeWhere((e) => e.id == id);
    receivedPlannedKeys.removeWhere((k) => k.startsWith('$id|'));
    saveData();
    notifyListeners();
  }

  // 予定入金を受け取った → 残高に加算して履歴に残す
  void receivePlannedIncome(String id, int amount, DateTime date) {
    _ensureEditable();
    final p = plannedIncomes.firstWhere((e) => e.id == id,
        orElse: () => PlannedIncome(id: '', title: '入金', amount: 0, date: date));
    receivedPlannedKeys.add(_plannedKey(id, date));
    if (amount > 0) {
      _foldDebitsIntoBalance();
      currentBalance += amount;
      balanceUpdatedAt = clockNow();
      _recordBalanceEntry(
        kind: BalanceEntryKind.deposit,
        label: p.title.isEmpty ? '予定入金' : p.title,
        amount: amount,
      );
    }
    saveData();
    notifyListeners();
  }

  // 予定入金を「受け取らなかった」ことにする（残高は変えない）
  void skipPlannedIncome(String id, DateTime date) {
    _ensureEditable();
    receivedPlannedKeys.add(_plannedKey(id, date));
    saveData();
    notifyListeners();
  }

  // ════════════ 残高の増減履歴 ════════════
  List<BalanceEntry> balanceHistory = [];

  // 💡 給料を受け取り済みの「勤務先×支払月」（キー: "wpId|yyyy-MM"）。
  //   入金の選択肢から、もう入金済みのバイトを外すために使う。
  final Set<String> paidSalaryKeys = {};
  // この月までの給料はすべて受け取り済みとみなす（初期移行用）。
  DateTime? salaryPaidThroughMonth;

  /// 給料を受け取った → 残高に足して、その月の給料を受け取り済みにする（実給料にも記録）。
  /// [amount] が 0 以下なら、残高は変えずに受け取り済みだけにする。
  void receiveSalary(String workplaceId, DateTime payDate, int amount) {
    _ensureEditable();
    if (amount <= 0) {
      markSalaryIncluded(workplaceId, payDate);
      return;
    }
    addDeposit(amount, workplaceId: workplaceId, date: payDate);
  }

  /// 給料はもう入力した残高に入っている → 残高は変えず、受け取り済みにする（予想でも二重に足さない）。
  void markSalaryIncluded(String workplaceId, DateTime payDate) {
    _ensureEditable();
    paidSalaryKeys.add(_paidKey(workplaceId, payDate));
    saveData();
    notifyListeners();
  }

  void _recordBalanceEntry({
    required BalanceEntryKind kind,
    required String label,
    required int amount,
    String? workplaceId,
    String? sourceKey,
  }) {
    balanceHistory.insert(
      0,
      BalanceEntry(
        id: _id(),
        kind: kind,
        label: label,
        amount: amount,
        at: clockNow(),
        balanceAfter: currentBalance,
        workplaceId: workplaceId,
        sourceKey: sourceKey,
      ),
    );
    // 履歴が増えすぎないよう直近300件まで
    if (balanceHistory.length > 300) {
      balanceHistory = balanceHistory.sublist(0, 300);
    }
  }

  // 💡 入出金の履歴に並べるものを1本化する。
  //   デビットは口座から即時に出ていくお金なのに、残高そのものを書き換えない
  //   （予想の起点で差し引く方式）ため、履歴に出てこなかった。
  // ⚠️ デビットを BalanceEntry として保存してはいけない。
  //   Gmailの取り込みは「自動明細の作り直し」なので、明細が変わったときに
  //   履歴だけが残ってズレる。表示のたびに明細から作ること。
  List<LedgerRow> balanceLedger() {
    final out = <LedgerRow>[
      for (final e in balanceHistory)
        LedgerRow(
          at: e.at,
          label: e.label,
          amount: e.amount,
          isDeposit: e.kind == BalanceEntryKind.deposit,
          entry: e,
          balanceAfter: e.balanceAfter,
        ),
      for (final p in payments)
        if (_isDebit(p.cardName) && !p.infoOnly)
          LedgerRow(
            at: p.paymentDate,
            label: p.note.isEmpty ? p.cardName : '${p.cardName}（${p.note}）',
            amount: p.amount,
            isDeposit: false,
          ),
    ];
    out.sort((a, b) => b.at.compareTo(a.at)); // 新しい順
    return out;
  }

  // 💡 過去の入金・引き落としを履歴だけに書き足す（残高は変えない）。
  //   履歴機能を付ける前に反映した分を、後から記録として残すために使う。
  void addPastBalanceEntry({
    required BalanceEntryKind kind,
    required String label,
    required int amount,
    required DateTime at,
    String? workplaceId,
  }) {
    _ensureEditable();
    if (amount <= 0) return;
    balanceHistory.add(BalanceEntry(
      id: _id(),
      kind: kind,
      label: label,
      amount: amount,
      at: at,
      balanceAfter: currentBalance, // 残高は動かさない（記録のみ）
      workplaceId: workplaceId,
    ));
    balanceHistory.sort((a, b) => b.at.compareTo(a.at)); // 新しい順
    saveData();
    notifyListeners();
  }

  // 💡 履歴を取り消して残高を元に戻す（入力ミスの修正用）。
  //   元の通知も未処理に戻すので、もう一度入力し直せる。
  void undoBalanceEntry(String entryId) {
    _ensureEditable();
    final i = balanceHistory.indexWhere((e) => e.id == entryId);
    if (i < 0) return;
    final e = balanceHistory[i];
    _foldDebitsIntoBalance();
    currentBalance -= e.signedAmount; // 反映を打ち消す
    balanceUpdatedAt = clockNow();
    balanceHistory.removeAt(i);
    final key = e.sourceKey;
    // 💡 ATM 引き出しの取り消し: 財布に足した分も戻し、引き出しの記録も消す（口座だけ戻ると二重になる）
    if (key != null && key.startsWith('atm:')) {
      final wi = withdrawals.indexWhere((w) => _atmKey(w.id) == key);
      if (wi >= 0) {
        final w = withdrawals.removeAt(wi);
        if (w.movedToWallet) walletCash -= w.amount;
      }
    }
    if (key != null && key.isNotEmpty) {
      final planned = _plannedKeyOfDrawId(key);
      if (planned != null) paidPlannedExpenseKeys.remove(planned); // 予定支出は未払いに戻る
      handledDrawIds.remove(key);
      handledDepositIds.remove(key);
      pendingDeposits.removeWhere((d) => d.sourceId == key);
      // PayPayの出金を受け取り済みにしていたら、未着に戻す（予想にまた入る）
      receivedTransfers.removeWhere((_, src) => src == key);
    }
    // 給料入金の取り消しなら「受け取り済み」も解除
    final wp = e.workplaceId;
    if (wp != null) {
      paidSalaryKeys.remove(_paidKey(wp, e.at));
      paidSalaryKeys.removeWhere((k) => k.startsWith('$wp|'));
    }
    saveData();
    notifyListeners();
  }

  // ════════════ 口座への入金 ════════════
  // 未処理の入金通知（アプリ起動時にポップアップで金額を聞く）
  List<DepositNotice> pendingDeposits = [];
  // 入力済み/スキップ済みのメールID（同じ通知を何度も出さない）
  final Set<String> handledDepositIds = {};

  // ───── PayPayからの出金（口座への入金予定） ─────
  final List<PayPayTransfer> paypayTransfers = [];
  // 💡 受け取り済みにした出金 → そのとき反映した入金の識別子（取り消しで戻すため）
  final Map<String, String> receivedTransfers = {};

  // 💡 口座として追っているのは三井住友銀行だけ（それ以外への出金は残高に関係しない）
  static bool _isTrackedBank(String bank) => bank.contains('三井住友');

  // 💡 Gmailから読んだ出金を足す。
  // ⚠️ 取り込みの「作り直し」はしない（取得に失敗したときに消えないよう、足すだけ）。
  //   同じ取引番号は1件として扱う。古いもの（振込予定日から120日超）は掃除する。
  void addPayPayTransfers(Iterable<PayPayTransfer> list) {
    _ensureEditable();
    var changed = false;
    for (final t in list) {
      if (!_isTrackedBank(t.bank)) continue;
      if (paypayTransfers.any((e) => e.id == t.id)) continue;
      paypayTransfers.add(t);
      changed = true;
    }
    final oldest = clockNow().subtract(const Duration(days: 120));
    final before = paypayTransfers.length;
    paypayTransfers.removeWhere((t) => t.scheduledDate.isBefore(oldest));
    receivedTransfers.removeWhere((id, _) => !paypayTransfers.any((t) => t.id == id));
    if (changed || before != paypayTransfers.length) {
      saveData();
      notifyListeners();
    }
  }

  // 💡 保存・書き出しから読み戻す（端末の保存とドライブ同期の両方で使う）。
  //   置き換え（マージしない）。古いバックアップには項目が無いので空になる。
  void _loadTransfers(Object? list, Object? received) {
    paypayTransfers
      ..clear()
      ..addAll([
        for (final e in (list is List ? list : const []))
          if (e is Map<String, dynamic>) PayPayTransfer.fromJson(e),
      ].whereType<PayPayTransfer>());
    receivedTransfers
      ..clear()
      ..addAll({
        if (received is Map)
          for (final e in received.entries) '${e.key}': '${e.value}',
      });
  }

  // 💡 入金を口座残高へ加算する（手入力・通知どちらも共通）。
  //   残高の編集日時も更新するので、この入金が予想残高で二重計上されない。
  void addDeposit(int amount,
      {String? workplaceId, DateTime? date, String? sourceKey, String? label}) {
    _ensureEditable();
    if (amount == 0) return;
    _foldDebitsIntoBalance();
    currentBalance += amount;
    balanceUpdatedAt = clockNow();
    final d = date ?? clockNow();
    // バイトの給料として入力された場合は、その労働月の実給料にも反映する
    final w = workplaceById(workplaceId);
    if (w != null) {
      setActualSalaryOfWorkplace(workMonthForPayday(w, d), w.id, amount);
      paidSalaryKeys.add(_paidKey(w.id, d)); // この月はもう受け取った
    }
    _recordBalanceEntry(
      kind: BalanceEntryKind.deposit,
      label: w?.name ?? label ?? 'その他の入金',
      amount: amount,
      workplaceId: w?.id,
      sourceKey: sourceKey,
    );
    saveData();
    notifyListeners();
  }

  // メールから見つけた入金通知を取り込む（処理済み・既存は無視）
  int addDepositNotices(Iterable<({String sourceId, DateTime date})> notices) {
    _ensureEditable();
    var added = 0;
    for (final n in notices) {
      if (n.sourceId.isEmpty) continue;
      if (handledDepositIds.contains(n.sourceId)) continue;
      if (pendingDeposits.any((e) => e.sourceId == n.sourceId)) continue;
      pendingDeposits.add(DepositNotice(sourceId: n.sourceId, date: n.date));
      added++;
    }
    if (added > 0) {
      pendingDeposits.sort((a, b) => a.date.compareTo(b.date));
      saveData();
      notifyListeners();
    }
    return added;
  }

  // 入金通知に金額を入力して残高へ反映
  void applyDepositNotice(String sourceId, int amount,
      {String? workplaceId, String? transferId}) {
    _ensureEditable();
    final idx = pendingDeposits.indexWhere((e) => e.sourceId == sourceId);
    final date = idx >= 0 ? pendingDeposits[idx].date : clockNow();
    if (idx >= 0) pendingDeposits.removeAt(idx);
    handledDepositIds.add(sourceId);
    // 💡 PayPayの出金の着金なら「受け取り済み」にする。
    //   ⚠️ しないと、予定日がまだ先のとき予想でもう一度足してしまう。
    if (transferId != null) receivedTransfers[transferId] = sourceId;
    addDeposit(amount,
        workplaceId: workplaceId,
        date: date,
        sourceKey: sourceId,
        label: transferId != null ? 'PayPayからの入金' : null);
  }

  // ════════════ 口座からの引き落とし ════════════
  // 反映済み/スキップ済みの引き落としID（同じものを何度も聞かない）
  final Set<String> handledDrawIds = {};

  // 💡 ホームに出す「今日・直近の予定」（シフトと予定をまとめて時刻順）。
  //   終わったものは出さない。終日の予定はその日の先頭に置く。
  List<({DateTime start, DateTime? end, String title, bool isShift, bool allDay})>
      upcomingSchedule({int days = 3, DateTime? from}) {
    final now = from ?? clockNow();
    final today = DateTime(now.year, now.month, now.day);
    final out = <({DateTime start, DateTime? end, String title, bool isShift, bool allDay})>[];
    for (var i = 0; i < days; i++) {
      final day = today.add(Duration(days: i));
      final key = dateKey(day);
      for (final s in shifts[key] ?? const <ShiftData>[]) {
        if (s.end.isBefore(now)) continue;
        out.add((start: s.start, end: s.end, title: s.workplace, isShift: true, allDay: false));
      }
      for (final e in events[key] ?? const <EventData>[]) {
        final start = e.allDay || e.start == null ? day : e.start!;
        final end = e.end;
        if (!e.allDay && end != null && end.isBefore(now)) continue;
        out.add((start: start, end: e.allDay ? null : end, title: e.title, isShift: false, allDay: e.allDay));
      }
    }
    out.sort((a, b) => a.start.compareTo(b.start));
    return out;
  }

  // 💡 引き落としを口座残高から引く（残高の編集日時も更新するので二重計上しない）
  // 💡 確認待ちの引き落としを残高から引く。戻り値: 実際に引いたら true。
  // ⚠️ 同じ引き落とし（同じ ID）は一度だけ。処理済みなら何もしない（連打・古い画面からの再操作・
  //   再起動後の再操作で二重に引かない）。判定は画面ではなくここで行う。
  bool applyDraw(String id, int amount, {String? label}) {
    _ensureEditable();
    if (handledDrawIds.contains(id)) return false;
    if (amount != 0) {
      _foldDebitsIntoBalance();
      currentBalance -= amount;
      balanceUpdatedAt = clockNow();
      _recordBalanceEntry(
        kind: BalanceEntryKind.draw,
        label: label ?? '引き落とし',
        amount: amount,
        sourceKey: id,
      );
    }
    handledDrawIds.add(id);
    // 💡 予定支出は「払い済み」にもする（予定の一覧と予想から外れる。基準日が進まなくても二重に引かない）
    final planned = _plannedKeyOfDrawId(id);
    if (planned != null) paidPlannedExpenseKeys.add(planned);
    saveData();
    notifyListeners();
    return true;
  }

  // 引き落としを「確認した」にする（残高は変えない。同じものは二度と出さない）。
  // 💡 入力した残高に含まれている可能性があるときの基本の操作。戻り値: 状態を変えたら true。
  bool skipDraw(String id) {
    _ensureEditable();
    if (!handledDrawIds.add(id)) return false;
    final planned = _plannedKeyOfDrawId(id);
    if (planned != null) paidPlannedExpenseKeys.add(planned);
    saveData();
    notifyListeners();
    return true;
  }

  // 💡 未反映の見込みの引き落としだけをまとめて引く（含まれている可能性があるもの・判断できないものは引かない）。
  //   戻り値: 引いた件数と金額。
  ({int count, int amount}) applyLikelyNotIncludedDraws() {
    _ensureEditable();
    var count = 0, amount = 0;
    for (final d in List.of(pendingDraws)) {
      if (drawReflectionOf(d.date) != DrawReflection.likelyNotIncluded) continue;
      if (applyDraw(d.id, d.amount, label: d.label)) {
        count++;
        amount += d.amount;
      }
    }
    return (count: count, amount: amount);
  }

  // 未反映の引き落としをまとめてスキップ（過去分の一括整理用）
  void skipAllDraws() {
    _ensureEditable();
    for (final d in pendingDraws) {
      handledDrawIds.add(d.id);
    }
    saveData();
    notifyListeners();
  }

  // 口座からの支払いを手入力で引く（引き落とし・現金払いなど）
  void subtractFromBalance(int amount, {String label = '手入力'}) {
    _ensureEditable();
    if (amount == 0) return;
    _foldDebitsIntoBalance();
    currentBalance -= amount;
    balanceUpdatedAt = clockNow();
    _recordBalanceEntry(
      kind: BalanceEntryKind.draw,
      label: label,
      amount: amount,
    );
    saveData();
    notifyListeners();
  }

  // 入金通知をスキップ（残高は変えない。同じ通知は二度と出さない）
  void skipDepositNotice(String sourceId) {
    _ensureEditable();
    pendingDeposits.removeWhere((e) => e.sourceId == sourceId);
    handledDepositIds.add(sourceId);
    saveData();
    notifyListeners();
  }

  // ════════════════ 計算（lib/domain へ移した。ここは呼ぶだけ） ════════════════
  // 💡 Phase 4-3: 予想・確認待ち・支出・収入・請求の計算は lib/domain の純粋な計算のクラスにある。
  //   AppState は呼ぶたびに今の値で家計データの見え方（HouseholdData）を作り、計算に渡すだけ。
  //   ⚠️ 計算の規則を変えるときは lib/domain の側を変える（ここに計算を書き足さない）。
  HouseholdData _householdData() => HouseholdData(
        shifts: shifts,
        workplaces: workplaces,
        cardPaymentDays: cardPaymentDays,
        cardClosingDays: cardClosingDays,
        payments: payments,
        installments: installments,
        subscriptions: subscriptions,
        loans: loans,
        plannedExpenses: plannedExpenses,
        paidPlannedExpenseKeys: paidPlannedExpenseKeys,
        withdrawals: withdrawals,
        currentBalance: currentBalance,
        balanceUpdatedAt: balanceUpdatedAt,
        balanceEnteredAt: balanceEnteredAt,
        foldedDebitKeys: foldedDebitKeys,
        cardAliases: cardAliases,
        bankBillMonths: bankBillMonths,
        plannedIncomes: plannedIncomes,
        receivedPlannedKeys: receivedPlannedKeys,
        paidSalaryKeys: paidSalaryKeys,
        salaryPaidThroughMonth: salaryPaidThroughMonth,
        pendingDeposits: pendingDeposits,
        paypayTransfers: paypayTransfers,
        receivedTransfers: receivedTransfers,
        handledDrawIds: handledDrawIds,
        budgets: budgets,
        goalAmount: goalAmount,
        goalDate: goalDate,
        actualSalaries: actualSalaries,
        actualSalariesByWp: actualSalariesByWp,
      );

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
  ({DateTime month, BillMonthStatus status}) _billMonthOf(String label, DateTime date,
      {String? key}) => _calc.billing.billMonthOfLabel(label, date, key: key);
  ({DateTime month, BillMonthStatus status}) billMonthOf(Payment p) => _calc.billing.billMonthOf(p);
  List<({DateTime month, DateTime expectedDate})> billMonthCandidatesOf(Payment p) => _calc.billing.billMonthCandidatesOf(p);
  List<Payment> get unresolvedBankBills => _calc.billing.unresolvedBankBills;
  DateTime? subscriptionFirstDrawMonth(String method, DateTime? startMonth) => _calc.billing.subscriptionFirstDrawMonth(method, startMonth);
  bool _isDebit(String card) => _calc.billing.isDebitCard(card);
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
  bool _afterSnapshot(DateTime d) => _calc.forecast.afterSnapshot(d);
  int debitsAfterSnapshot() => _calc.forecast.debitsAfterSnapshot();
  String _debitKey(Payment p) => _calc.forecast.debitKey(p);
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

  // ── 記録のキー（lib/domain/household/keys.dart） ──
  String _dupKey(String card, int amount, DateTime date, PaymentSource source) => paymentDupKey(card, amount, date, source);
  String _plannedKey(String id, DateTime date) => plannedIncomeKey(id, date);
  String _paidKey(String wpId, DateTime payDate) => salaryPaidKey(wpId, payDate);
  String _wpSalKey(DateTime m, String wpKey) => workplaceSalaryKey(m, wpKey);
  String _plannedExpenseKey(String id, DateTime date) => plannedExpenseKey(id, date);

  // ── 確認待ちの ID（lib/domain/pending/draw_ids.dart） ──
  static String _plannedDrawId(String expenseId, DateTime date) => plannedDrawId(expenseId, date);
  static String? _plannedKeyOfDrawId(String drawId) => plannedKeyOfDrawId(drawId);

  // ───── 予算（カテゴリ別の月上限。カテゴリ名＝支出内訳のラベル）─────
  final Map<String, int> budgets = {};
  void setBudget(String category, int amount) {
    _ensureEditable();
    if (amount <= 0) {
      budgets.remove(category);
    } else {
      budgets[category] = amount;
    }
    saveData();
    notifyListeners();
  }

  // ───── 目標貯金（目標額＋目標年月）─────
  int goalAmount = 0; // 0 = 未設定
  DateTime? goalDate; // 目標年月（その月末までに達成したい）
  void setGoal(int amount, DateTime? date) {
    _ensureEditable();
    goalAmount = amount;
    goalDate = date;
    saveData();
    notifyListeners();
  }

  // ───── 実給料（手入力）─────
  // 旧: 月合計（yyyy-MM → 金額）。後方互換のため残す。
  final Map<String, int> actualSalaries = {};
  // 新: 勤務先別（"yyyy-MM|wpKey" → 金額）。#3
  final Map<String, int> actualSalariesByWp = {};

  void setActualSalaryOfWorkplace(DateTime month, String wpKey, int? amount) {
    _ensureEditable();
    final key = _wpSalKey(month, wpKey);
    if (amount == null || amount <= 0) {
      actualSalariesByWp.remove(key);
    } else {
      actualSalariesByWp[key] = amount;
    }
    saveData();
    notifyListeners();
  }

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
  }) {
    _ensureEditable();
    loans.add(Loan(
      id: _id(),
      name: name.trim(),
      principal: principal,
      totalCount: totalCount < 1 ? 1 : totalCount,
      startMonth: DateTime(startMonth.year, startMonth.month),
      interestRate: interestRate,
      payDay: payDay.clamp(1, 31),
      method: method,
      monthlyOverride: monthlyOverride,
      firstPaymentAmount: firstPaymentAmount,
    ));
    repairLoanBillingLinks();
    saveData();
    notifyListeners();
  }

  void updateLoan(Loan loan) {
    _ensureEditable();
    repairLoanBillingLinks();
    saveData();
    notifyListeners();
  }

  // ───── 予定支出（一時的な出費）─────
  // 💡 ローンの月々や定期支払いと違い、決まった日に一度だけ出ていく。
  //   引き落としの「n月＝n-1月の利用ぶん」の月ズレは当てはまらないので、
  //   その日付の月にそのまま引く。
  void addPlannedExpense(
      {required String title,
      required int amount,
      required DateTime date,
      bool monthly = false}) {
    _ensureEditable();
    plannedExpenses.add(PlannedExpense(
        id: _id(), title: title.trim(), amount: amount, date: date, monthly: monthly));
    saveData();
    notifyListeners();
  }

  void removePlannedExpense(String id) {
    _ensureEditable();
    plannedExpenses.removeWhere((e) => e.id == id);
    paidPlannedExpenseKeys.removeWhere((k) => k.startsWith('$id|'));
    saveData();
    notifyListeners();
  }

  void updatePlannedExpense(String id, {
    required String title,
    required int amount,
    required DateTime date,
    required bool monthly,
  }) {
    _ensureEditable();
    final expense = plannedExpenses.firstWhere((e) => e.id == id);
    expense
      ..title = title.trim()
      ..amount = amount
      ..date = date
      ..monthly = monthly;
    saveData();
    notifyListeners();
  }

  // 支払い済みにする（残高からは既に引かれているので、予想では二重に引かない）
  // 💡 予定日より前に払ったとき用。予定日を過ぎていれば、残高を書き直した時点で
  //   二重計上ゲート（_forecastInclude）が外すので、ここを使わなくても二重にはならない。
  void markPlannedExpensePaid(String id, DateTime date) {
    _ensureEditable();
    paidPlannedExpenseKeys.add(_plannedExpenseKey(id, date));
    saveData();
    notifyListeners();
  }

  /// 予定支出を払った（一覧の「払った」・予定日より前に払ったときも）。
  /// [subtract] が true なら残高から引く（確認待ちの「引く」と同じ。入出金の履歴に残る）。
  /// false なら、もう残高に入っているとして払い済みにだけする。どちらも予想から外れる。
  /// 💡 確認待ちと同じ ID で処理するので、確認待ちにも二度と出ない（二重に引かない）。
  bool payPlannedExpense(String id, DateTime date, {required bool subtract, int? amount}) {
    _ensureEditable();
    final e = plannedExpenses.where((x) => x.id == id).firstOrNull;
    if (e == null) return false;
    final drawId = _plannedDrawId(id, date);
    if (!subtract) {
      final changed = skipDraw(drawId);
      paidPlannedExpenseKeys.add(_plannedExpenseKey(id, date));
      return changed;
    }
    return applyDraw(drawId, amount ?? e.amount, label: '${e.title}（予定支出）');
  }

  // 払い済みを取り消す（押し間違えたとき）。
  // 💡 「払った」で残高から引いていたら、その引いた分も戻す（入出金の履歴の取り消しと同じ）。
  void unmarkPlannedExpensePaid(String id, DateTime date) {
    _ensureEditable();
    final drawId = _plannedDrawId(id, date);
    final entry = balanceHistory.where((e) => e.sourceKey == drawId).firstOrNull;
    if (entry != null) {
      undoBalanceEntry(entry.id); // 残高を戻し、未払い・未処理に戻す
      return;
    }
    paidPlannedExpenseKeys.remove(_plannedExpenseKey(id, date));
    handledDrawIds.remove(drawId);
    saveData();
    notifyListeners();
  }

  void removeLoan(String id) {
    _ensureEditable();
    loans.removeWhere((l) => l.id == id);
    saveData();
    notifyListeners();
  }

  // 財布の現金（機能ONのときだけ表示する）。
  // ⚠️ 口座の予想には入れない（財布のお金は口座の引き落としに使えないため）。表示だけに使う。
  int get effectiveWalletCash => showWalletCash ? walletCash : 0;

  Future<void> setShowMonthAfterNext(bool on) async {
    showMonthAfterNext = on;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('saved_show_month_after_next', on);
    notifyListeners();
  }

  Future<void> setShowWalletCash(bool on) async {
    showWalletCash = on;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('saved_show_wallet_cash', on);
    notifyListeners();
  }

  Future<void> setBackgroundTheme(String key) async {
    backgroundTheme = key;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('saved_background_theme', key);
    notifyListeners();
  }

  void setCardPaymentDay(String cardName, int day) {
    _ensureEditable();
    cardPaymentDays[cardName] = day;
    _saveCardPaymentDays();
    notifyListeners();
  }

  // 💡 カード設定の保存も、ふつうの保存（saveData）の列を通す。
  // ⚠️ 以前はここだけ SharedPreferences に直接書いていたため、ふつうの保存の途中で設定を変えると、
  //   後から書かれた古い値で上書きされ、再起動すると変更前の引落日に戻っていた（GPT 実装レビュー P1）。
  //   保存の入口は saveData 1 つにする（一時保存・直列化・失敗の扱いがそろう）。
  Future<void> _saveCardPaymentDays() => saveData();

  // カード選択の「その他」（cardChoices の最後に必ず付く）
  static const String kOtherCard = BillingRules.kOtherCard;

  // 💡 カードを設定から外す。明細は消さない（過去の記録は残す）。
  //   cardChoices は明細に出てくるカード名も拾うので、過去データの表示は壊れない。
  void removeCard(String cardName) {
    _ensureEditable();
    cardPaymentDays.remove(cardName);
    cardClosingDays.remove(cardName);
    _saveCardPaymentDays();
    notifyListeners();
  }

  /// カードのアイコン（自分の画像）。null なら既定のマーク。
  String? cardIconOf(String cardName) => cardIcons[cardName];

  /// 自分の画像を設定する（[pngBase64] が null なら既定のマークに戻す）。保存まで成功したら true。
  /// ⚠️ 保存に失敗したら（容量不足など）、メモリを前のアイコンに戻して false を返す。
  ///   保存は「全部そろったときだけ有効」なので、端末の家計データ・元のアイコンは壊れない。
  Future<bool> setCardIcon(String cardName, String? pngBase64) async {
    _ensureEditable();
    final before = cardIcons[cardName];
    if (pngBase64 == null || pngBase64.isEmpty) {
      cardIcons.remove(cardName);
    } else {
      cardIcons[cardName] = pngBase64;
    }
    notifyListeners();
    try {
      await saveData();
      return true;
    } catch (_) {
      if (before == null) {
        cardIcons.remove(cardName);
      } else {
        cardIcons[cardName] = before;
      }
      notifyListeners();
      // 💡 戻した状態で保存し直す（これも失敗したら storageIssue のまま。前の整った保存は残っている）
      try {
        await saveData();
      } catch (_) {}
      return false;
    }
  }

  void setCardClosingDay(String cardName, int day) {
    _ensureEditable();
    cardClosingDays[cardName] = day.clamp(1, 31);
    _saveCardPaymentDays();
    notifyListeners();
  }

  // ════════════════ バックアップ（エクスポート/インポート）════════════════
  // 全データを1つのJSON文字列に書き出す（機種変・バックアップ用）。
  String exportJson() {
    final map = {
      'version': 1,
      'exportedAt': clockNow().toIso8601String(),
      'shifts': shifts.map((k, v) => MapEntry(k, v.map((e) => e.toJson()).toList())),
      'workplaces': workplaces.map((e) => e.toJson()).toList(),
      'actualSalaries': actualSalaries,
      'actualSalariesByWp': actualSalariesByWp,
      'balanceUpdatedAt': balanceUpdatedAt?.toIso8601String(),
      'balanceEnteredAt': balanceEnteredAt?.toIso8601String(),
      'paymentNotes': paymentNotes,
      'amazonCardOverrides': amazonCardOverrides,
      'cardAliases': cardAliases,
      'bankBillMonths': bankBillMonths,
      // 💡 カレンダーのイベントIDは同じGoogleアカウントで共通。別の端末で同じ給料日を
      //   二重に作らないよう、同期データにも入れる。
      'specialCalendarIds': specialCalendarIds,
      'specialCalendarSigs': specialCalendarSigs,
      'cardPaymentDays': cardPaymentDays,
      'cardClosingDays': cardClosingDays,
      'cardIcons': cardIcons,
      'events': events.map((k, v) => MapEntry(k, v.map((e) => e.toJson()).toList())),
      'todos': todos.map((k, v) => MapEntry(k, v.map((e) => e.toJson()).toList())),
      'payments': payments.map((e) => e.toJson()).toList(),
      'installments': installments.map((e) => e.toJson()).toList(),
      'subscriptions': subscriptions.map((e) => e.toJson()).toList(),
      'loans': loans.map((e) => e.toJson()).toList(),
      'plannedExpenses': plannedExpenses.map((e) => e.toJson()).toList(),
      'paidPlannedExpenseKeys': paidPlannedExpenseKeys.toList(),
      'withdrawals': withdrawals.map((e) => e.toJson()).toList(),
      'currentBalance': currentBalance,
      'walletCash': walletCash,
      'pendingDeposits': pendingDeposits.map((e) => e.toJson()).toList(),
      'paypayTransfers': paypayTransfers.map((e) => e.toJson()).toList(),
      'receivedTransfers': receivedTransfers,
      'handledDepositIds': handledDepositIds.toList(),
      'handledDrawIds': handledDrawIds.toList(),
      'balanceHistory': balanceHistory.map((e) => e.toJson()).toList(),
      'paidSalaryKeys': paidSalaryKeys.toList(),
      'plannedIncomes': plannedIncomes.map((e) => e.toJson()).toList(),
      'receivedPlannedKeys': receivedPlannedKeys.toList(),
      'salaryPaidThroughMonth': salaryPaidThroughMonth?.toIso8601String(),
      'cardInterestRates': cardInterestRates,
      'convertedPaymentKeys': convertedPaymentKeys.toList(),
      'foldedDebitKeys': foldedDebitKeys.toList(),
      'convertedSourceIds': convertedSourceIds.toList(),
      'trashedPayments': trashedPayments.map((e) => e.toJson()).toList(),
      'deletedSourceIds': deletedSourceIds.toList(),
      'deletedDupKeys': deletedDupKeys.toList(),
      'gmailFirstSyncDone': gmailFirstSyncDone,
      'goalAmount': goalAmount,
      'goalDate': goalDate?.toIso8601String(),
      'budgets': budgets,
    };
    return const JsonEncoder.withIndent('  ').convert(map);
  }

  // CSV（シフトの実績一覧）を書き出す。表計算で見たい人向けの簡易版。
  String exportShiftsCsv() {
    final rows = <String>['日付,勤務先,開始,終了,休憩(分),時給,給与'];
    final keys = shifts.keys.toList()..sort();
    for (final k in keys) {
      for (final s in shifts[k]!) {
        rows.add('$k,${s.workplace},${s.start.toIso8601String()},'
            '${s.end.toIso8601String()},${s.breakMinutes},${s.hourlyWage},${s.earnings}');
      }
    }
    return rows.join('\n');
  }

  // ────── CSVインポート ──────
  // exportShiftsCsv() が書き出した形式のシフトCSVを取り込む。
  // 💡 CSVには交通費・深夜/残業/休日の割増が載らないので、「給与」列から逆算して
  //    復元する（そうしないと取り込んだ月の収入がズレる）。
  CsvImportResult importShiftsCsv(String text, {bool replace = false}) {
    _ensureEditable();
    final lines = const LineSplitter()
        .convert(text.replaceAll('﻿', ''))
        .where((l) => l.trim().isNotEmpty)
        .toList();
    if (lines.isEmpty) return const CsvImportResult();

    // ヘッダー列名 → 位置。未知のヘッダーなら書き出し順の固定位置にフォールバック。
    const names = ['日付', '勤務先', '開始', '終了', '休憩(分)', '時給', '給与'];
    final header = _splitCsvLine(lines.first).map((e) => e.trim()).toList();
    final idx = <String, int>{};
    for (var i = 0; i < header.length; i++) {
      idx[header[i]] = i;
    }
    final hasHeader = idx.containsKey('日付') && idx.containsKey('開始');
    for (var i = 0; i < names.length; i++) {
      idx.putIfAbsent(names[i], () => i);
    }

    var failed = 0;
    final parsed = <_CsvShiftRow>[];
    for (final line in lines.skip(hasHeader ? 1 : 0)) {
      final f = _splitCsvLine(line);
      String cell(String name) {
        final i = idx[name]!;
        return i < f.length ? f[i].trim() : '';
      }

      final start = DateTime.tryParse(cell('開始'));
      final end = DateTime.tryParse(cell('終了'));
      final wp = cell('勤務先');
      if (start == null || end == null || wp.isEmpty || !end.isAfter(start)) {
        failed++;
        continue;
      }
      parsed.add(_CsvShiftRow(
        workplace: wp,
        start: start,
        end: end,
        breakMinutes: int.tryParse(cell('休憩(分)')) ?? 0,
        hourlyWage: int.tryParse(cell('時給')) ?? 0,
        earnings: int.tryParse(cell('給与')) ?? 0,
      ));
    }
    if (parsed.isEmpty) return CsvImportResult(failed: failed);

    // 勤務先ごとに交通費・割増を推定
    final byWorkplace = <String, List<_CsvShiftRow>>{};
    for (final r in parsed) {
      byWorkplace.putIfAbsent(r.workplace, () => []).add(r);
    }
    final fits = {
      for (final e in byWorkplace.entries) e.key: _fitWageSettings(e.value)
    };

    if (replace) shifts.clear();

    // 既存シフトの重複判定キー（日付+勤務先+開始+終了）
    String keyOf(String dateKey, ShiftData s) =>
        '$dateKey|${s.workplace}|${s.start.toIso8601String()}|${s.end.toIso8601String()}';
    final existing = <String>{};
    shifts.forEach((k, list) {
      for (final s in list) {
        existing.add(keyOf(k, s));
      }
    });

    var imported = 0, skipped = 0, mismatched = 0;
    for (final r in parsed) {
      final fit = fits[r.workplace]!;
      final s = ShiftData(
        workplace: r.workplace,
        hourlyWage: r.hourlyWage,
        start: r.start,
        end: r.end,
        breakMinutes: r.breakMinutes,
        transportPerDay: fit.transportPerDay,
        nightMultiplier: fit.nightMultiplier,
        overtimeMultiplier: fit.overtimeMultiplier,
        holidayMultiplier: fit.holidayMultiplier,
      );
      final key = dateKey(r.start);
      final k = keyOf(key, s);
      if (existing.contains(k)) {
        skipped++;
        continue;
      }
      existing.add(k);
      shifts.putIfAbsent(key, () => []).add(s);
      imported++;
      if (r.earnings > 0 && s.earnings != r.earnings) mismatched++;
    }

    // 新しい勤務先は推定した給料情報つきで作る（以後の手入力にも効く）
    for (final entry in byWorkplace.entries) {
      if (workplaces.any((w) => w.name == entry.key)) continue;
      final fit = fits[entry.key]!;
      final latest = entry.value.reduce((a, b) => a.start.isAfter(b.start) ? a : b);
      workplaces.add(Workplace(
        id: newWorkplaceId(),
        name: entry.key,
        colorValue:
            workplaceColorPalette[workplaces.length % workplaceColorPalette.length]
                .toARGB32(),
        wagePeriods: [
          WagePeriod(
            hourlyWage: latest.hourlyWage,
            transportPerDay: fit.transportPerDay,
            nightMultiplier: fit.nightMultiplier,
            overtimeMultiplier: fit.overtimeMultiplier,
            holidayMultiplier: fit.holidayMultiplier,
          ),
        ],
      ));
    }

    _migrateWorkplaces(); // workplaceId の紐付け
    saveData();
    notifyListeners();
    return CsvImportResult(
      imported: imported,
      skipped: skipped,
      failed: failed,
      mismatched: mismatched,
    );
  }

  // 💡 給与列に一致するように交通費と各割増を総当たりで推定する。
  //    倍率は 1.00〜2.00 の 0.05 刻み。該当行が無い項目はループごと省くので軽い。
  _WageFit _fitWageSettings(List<_CsvShiftRow> rows) {
    final hasNight = rows.any((r) => r.nightHours > 0);
    final hasOvertime = rows.any((r) => r.hours > 8);
    final hasHoliday = rows.any((r) => r.isWeekend);
    const steps = 21; // 1.00, 1.05, ... 2.00

    _WageFit? best;
    var bestHits = -1, bestSimple = 99, bestTransport = 1 << 30;
    for (var a = 0; a < (hasNight ? steps : 1); a++) {
      final nm = 1.0 + a * 0.05;
      for (var b = 0; b < (hasOvertime ? steps : 1); b++) {
        final om = 1.0 + b * 0.05;
        for (var c = 0; c < (hasHoliday ? steps : 1); c++) {
          final hm = 1.0 + c * 0.05;
          // 残差（= 交通費の候補）の最頻値をとる
          final counts = <int, int>{};
          for (final r in rows) {
            final diff = r.earnings - r.wageWith(nm, om, hm);
            if (diff < 0) continue;
            counts[diff] = (counts[diff] ?? 0) + 1;
          }
          if (counts.isEmpty) continue;
          var tp = 0, hits = 0;
          counts.forEach((k, v) {
            if (v > hits || (v == hits && k < tp)) {
              tp = k;
              hits = v;
            }
          });
          final simple = (nm > 1.0001 ? 1 : 0) +
              (om > 1.0001 ? 1 : 0) +
              (hm > 1.0001 ? 1 : 0);
          // 一致数が多い → 設定が単純 → 交通費が小さい、の順に良いとみなす
          final better = hits > bestHits ||
              (hits == bestHits &&
                  (simple < bestSimple ||
                      (simple == bestSimple && tp < bestTransport)));
          if (!better) continue;
          bestHits = hits;
          bestSimple = simple;
          bestTransport = tp;
          best = _WageFit(
            transportPerDay: tp,
            nightMultiplier: nm,
            overtimeMultiplier: om,
            holidayMultiplier: hm,
          );
        }
      }
    }
    return best ?? const _WageFit();
  }

  // ────── 自動バックアップ ──────
  // 1日1回、アプリのDocumentsディレクトリにJSONを保存。直近7件を保持。
  Future<void> doAutoBackup() async {
    if (kIsWeb) return; // Webはファイル保存できない（設定→書き出しで手動保存）
    if (!autoBackupEnabled) return;
    if (_dataLock != null || uploadsBlocked) return; // ⚠️ 取り込み中・保存が整っていない間は書き出さない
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
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('saved_last_backup_at', lastAutoBackupAt!.toIso8601String());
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
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('saved_auto_backup_enabled', on);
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
      if (!identical(lock, _dataLock)) {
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
    await _drainWrites();
    final prefs = await SharedPreferences.getInstance();
    try {
      await _putRecord(
          prefs,
          kRestorePointKey,
          jsonEncode({
            'v': 1,
            'before': beforeValues,
            'afterKeys': afterValues.keys.toList(),
            'afterHash': _fingerprint(afterValues),
          }));
    } catch (e) {
      _importJson(beforeJson, repair: false);
      throw StorageWriteFailure('復旧点の保存', e);
    }
    try {
      await saveData(markModified: false);
    } catch (_) {
      final wasUnrecoverable = storageIssue == StorageIssue.unrecoverable;
      _importJson(beforeJson, repair: false);
      try {
        if (wasUnrecoverable) rethrow; // 元が混ざっている可能性 → 書き戻さず、そのまま
        for (final e in beforeValues.entries) {
          await _putValue(prefs, e.key, e.value);
        }
        await _remove(prefs, kPendingWriteKey);
        await _remove(prefs, kRestorePointKey);
        storageIssue = null;
      } catch (_) {
        if (!wasUnrecoverable) storageIssue = StorageIssue.recoveryPending; // 復旧点が残る → 次の起動で戻す
      }
      rethrow;
    }
    storageIssue = null; // 💡 取り込み直し・復元が保存まで成功した＝整った状態になった
    _importSucceededUnderLock = true;
    // 💡 画面への通知は、鍵を外すとき（releaseDataLock）にまとめて行う
  }

  // ════════════════ 取り込み中の変更の停止 ════════════════
  // 💡 取り込みの間（鍵を持っている間）は:
  //   ・画面: 全体を「取り込み中」の表示で覆い、操作できなくする（DataLockOverlay）
  //   ・AppState の変更（追加・削除・残高の入力など）: 始める前に DataLockedException で断る（_ensureEditable）
  //   ・自動の処理（Gmail の反映・カレンダーの記録）: 取り込みが終わるまで待ってから行う（runWhenEditable）
  //   ・ドライブへの保存・自動バックアップ: 行わない（終わったあとの変更通知でまた予約される）
  //   ・二重の取り込み: 後から来た方を断る
  //   ⚠️ 変更を受け付けてから巻き戻すと、入力した内容が黙って消える（GPT 再レビューの残件）。
  DataLock? _dataLock;
  // 💡 取り込みの始まりと終わりで増える。自動の処理は、始めたときの値と比べて「中身が置き換わったか」を知る
  int _dataGeneration = 0;
  String? _lockSnapshot; // 鍵を持っている間の正しい中身（安全網の巻き戻し用）
  bool _importSucceededUnderLock = false;
  Completer<void>? _unlocked;

  /// 取り込み中なら true（画面はこれで全体を覆う）
  bool get dataLocked => _dataLock != null;

  /// いま何をしているか（取り込み中でなければ null）
  String? get dataLockLabel => _dataLock?.label;

  /// 鍵を取る。もう取り込み中なら DataLockedException（二重の取り込みを断る）。
  DataLock acquireDataLock(String label) {
    final held = _dataLock;
    if (held != null) throw DataLockedException(held.label);
    final lock = _dataLock = DataLock._(label);
    _dataGeneration++;
    _lockSnapshot = exportJson();
    _importSucceededUnderLock = false;
    _unlocked = Completer<void>();
    notifyListeners();
    return lock;
  }

  /// 鍵を外す（成功でも失敗でも必ず呼ぶ）。待っていた自動の処理を動かす。
  void releaseDataLock(DataLock lock) {
    if (!identical(lock, _dataLock)) return;
    _dataLock = null;
    _dataGeneration++; // 失敗で巻き戻した場合も、中身の物は作り直されている
    _lockSnapshot = null;
    final waiting = _unlocked;
    _unlocked = null;
    waiting?.complete();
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
  /// 💡 「取り込み中でない」の確認と変更を同じ同期区間で行う（間に取り込みが始まらない）。
  Future<T> runWhenEditable<T>(T Function() action) async {
    while (_dataLock != null) {
      await _unlocked!.future;
    }
    return action();
  }

  void _ensureEditable() {
    final held = _dataLock;
    if (held != null) throw DataLockedException(held.label);
  }

  // 走っている保存・並んでいる保存が全部終わるまで待つ（失敗は storageIssue に出る）。
  // ⚠️ 鍵を持っている間に呼ぶ（新しい保存が並ばないので、必ず終わる）
  Future<void> _drainWrites() async {
    while (true) {
      final waiting = _queuedDone?.future ?? _runningWrite;
      if (waiting == null) return;
      try {
        await waiting;
      } catch (_) {}
    }
  }

  // [repair]: 取り込んだ後に自己修復するか。⚠️ 失敗時の巻き戻しでは修復しない（元の状態にそのまま戻す）
  void _importJson(String text, {bool repair = true}) {
    final map = jsonDecode(text) as Map<String, dynamic>;

    shifts.clear();
    (map['shifts'] as Map?)?.forEach((k, v) =>
        shifts[k] = (v as List).map((e) => ShiftData.fromJson(e)).toList());

    workplaces
      ..clear()
      ..addAll((map['workplaces'] as List? ?? []).map((e) => Workplace.fromJson(e)));

    actualSalaries.clear();
    (map['actualSalaries'] as Map?)?.forEach((k, v) {
      if (v is int) actualSalaries[k] = v;
    });
    actualSalariesByWp.clear();
    (map['actualSalariesByWp'] as Map?)?.forEach((k, v) {
      if (v is int) actualSalariesByWp[k] = v;
    });
    final buaStr = map['balanceUpdatedAt'] as String?;
    balanceUpdatedAt = (buaStr != null && buaStr.isNotEmpty) ? DateTime.tryParse(buaStr) : null;
    // 💡 旧版の書き出しには無い → null（含まれているか判断できない＝利用者に聞く）
    final beaStr = map['balanceEnteredAt'] as String?;
    balanceEnteredAt = (beaStr != null && beaStr.isNotEmpty) ? DateTime.tryParse(beaStr) : null;
    paymentNotes.clear();
    (map['paymentNotes'] as Map?)?.forEach((k, v) {
      if (v is String) paymentNotes['$k'] = v;
    });
    amazonCardOverrides.clear();
    (map['amazonCardOverrides'] as Map?)?.forEach((k, v) {
      if (v is String) amazonCardOverrides['$k'] = v;
    });
    cardAliases.clear();
    (map['cardAliases'] as Map?)?.forEach((k, v) {
      if (v is String) cardAliases['$k'] = v;
    });
    bankBillMonths.clear();
    (map['bankBillMonths'] as Map?)?.forEach((k, v) {
      if (v is String) bankBillMonths['$k'] = v;
    });
    specialCalendarIds.clear();
    (map['specialCalendarIds'] as Map?)?.forEach((k, v) {
      if (v is String) specialCalendarIds['$k'] = v;
    });
    specialCalendarSigs.clear();
    (map['specialCalendarSigs'] as Map?)?.forEach((k, v) {
      if (v is String) specialCalendarSigs['$k'] = v;
    });
    // 💡 マージだと、別端末で削除したカードが取り込みのたびに復活する。置き換える。
    final cpd = map['cardPaymentDays'] as Map?;
    if (cpd != null) {
      cardPaymentDays.clear();
      cpd.forEach((k, v) {
        if (v is int) cardPaymentDays['$k'] = v;
      });
    }
    cardClosingDays.clear();
    (map['cardClosingDays'] as Map?)?.forEach((k, v) {
      if (v is int) cardClosingDays[k] = v;
    });
    cardIcons.clear();
    (map['cardIcons'] as Map?)?.forEach((k, v) {
      if (v is String && v.isNotEmpty) cardIcons['$k'] = v;
    });

    events.clear();
    (map['events'] as Map?)?.forEach((k, v) =>
        events[k] = (v as List).map((e) => EventData.fromJson(e)).toList());

    todos.clear();
    (map['todos'] as Map?)?.forEach((k, v) =>
        todos[k] = (v as List).map((e) => TodoData.fromJson(e)).toList());

    payments = (map['payments'] as List? ?? []).map((e) => Payment.fromJson(e)).toList();
    installments =
        (map['installments'] as List? ?? []).map((e) => Installment.fromJson(e)).toList();
    subscriptions =
        (map['subscriptions'] as List? ?? []).map((e) => Subscription.fromJson(e)).toList();
    loans = (map['loans'] as List? ?? []).map((e) => Loan.fromJson(e)).toList();
    plannedExpenses = (map['plannedExpenses'] as List? ?? [])
        .map((e) => PlannedExpense.fromJson(e))
        .toList();
    paidPlannedExpenseKeys
      ..clear()
      ..addAll((map['paidPlannedExpenseKeys'] as List? ?? []).map((e) => '$e'));
    withdrawals =
        (map['withdrawals'] as List? ?? []).map((e) => Withdrawal.fromJson(e)).toList();

    currentBalance = map['currentBalance'] ?? currentBalance;
    walletCash = map['walletCash'] ?? walletCash;
    pendingDeposits = (map['pendingDeposits'] as List? ?? [])
        .map((e) => DepositNotice.fromJson(e))
        .toList();
    _loadTransfers(map['paypayTransfers'], map['receivedTransfers']);
    handledDepositIds
      ..clear()
      ..addAll((map['handledDepositIds'] as List? ?? []).map((e) => e.toString()));
    handledDrawIds
      ..clear()
      ..addAll((map['handledDrawIds'] as List? ?? []).map((e) => e.toString()));
    balanceHistory = (map['balanceHistory'] as List? ?? [])
        .map((e) => BalanceEntry.fromJson(e))
        .toList();
    paidSalaryKeys
      ..clear()
      ..addAll((map['paidSalaryKeys'] as List? ?? []).map((e) => e.toString()));
    plannedIncomes = (map['plannedIncomes'] as List? ?? [])
        .map((e) => PlannedIncome.fromJson(e))
        .toList();
    receivedPlannedKeys
      ..clear()
      ..addAll((map['receivedPlannedKeys'] as List? ?? []).map((e) => e.toString()));
    final sptStr = map['salaryPaidThroughMonth'] as String?;
    salaryPaidThroughMonth =
        (sptStr != null && sptStr.isNotEmpty) ? DateTime.tryParse(sptStr) : null;

    cardInterestRates.clear();
    (map['cardInterestRates'] as Map?)?.forEach((k, v) {
      cardInterestRates[k] = (v as num).toDouble();
    });

    convertedPaymentKeys
      ..clear()
      ..addAll((map['convertedPaymentKeys'] as List? ?? []).map((e) => e.toString()));
    foldedDebitKeys
      ..clear()
      ..addAll((map['foldedDebitKeys'] as List? ?? []).map((e) => e.toString()));
    convertedSourceIds
      ..clear()
      ..addAll((map['convertedSourceIds'] as List? ?? []).map((e) => e.toString()));

    trashedPayments =
        (map['trashedPayments'] as List? ?? []).map((e) => Payment.fromJson(e)).toList();
    deletedSourceIds
      ..clear()
      ..addAll((map['deletedSourceIds'] as List? ?? []).map((e) => e.toString()));
    deletedDupKeys
      ..clear()
      ..addAll((map['deletedDupKeys'] as List? ?? []).map((e) => e.toString()));

    gmailFirstSyncDone = map['gmailFirstSyncDone'] ?? gmailFirstSyncDone;
    goalAmount = map['goalAmount'] ?? 0;
    final gd = map['goalDate'] as String?;
    goalDate = (gd != null && gd.isNotEmpty) ? DateTime.tryParse(gd) : null;

    budgets.clear();
    (map['budgets'] as Map?)?.forEach((k, v) {
      if (v is int) budgets[k] = v;
    });
    if (repair) repairData(); // 起動時と同じ自己修復（B8）。保存は importJson がまとめて行う
  }

  // ════════════════ 保存・読込 ════════════════
  // 💡 保存は「全部そろったときだけ有効」にする（保存キーと JSON の形は以前のまま）。
  //   1) 書く値を同じ瞬間にまとめて作る（途中で状態が変わっても混ざらない）
  //   2) その全部を一時保存（saved_pending_write）に書く。⚠️ 書けなければ既存のキーの上書きを始めない
  //   3) 各キーを書く → 4) 一時保存を消す
  //   途中で失敗・アプリ終了しても、次の起動で一時保存から全キーを書き直す（_recoverInterruptedWrite）。
  //   ⚠️ 以前は各キーを順に書くだけで、途中で失敗し続けると新旧のキーが混ざったまま残った
  //     （docs/prepublish-review-plan.md §3）。
  static const String kPendingWriteKey = 'saved_pending_write';
  // 💡 取り込み（ドライブ・バックアップ・貼り付け）の前の状態。取り込みの保存が終わる前に止まったら、
  //   次の起動でこの状態に戻す（取り込みは「失敗」と伝えているので、その前の状態が正しい）。
  static const String kRestorePointKey = 'saved_restore_point';

  // 💡 保存の状態（null＝正常）。正常でない間は、ドライブへの保存・自動バックアップを止める（uploadsBlocked）。
  StorageIssue? storageIssue;
  // 前回の保存が途中で止まっていて、起動時に整った状態へ戻したか（ホームで一度知らせる）
  bool recoveredOnStartup = false;

  // 💡 容量が足りないときに、作り直せるもの（Gmail の解析キャッシュなど）を消す。main.dart から渡す。
  //   ⚠️ 補助策。空きができる保証は無いので、これに頼らず「書けなければ上書きしない」で守る。
  Future<void> Function()? freeStorageSpace;

  /// 保存データが整っていない可能性がある間は、正常なコピー（ドライブ・バックアップ）を上書きしない
  bool get uploadsBlocked =>
      storageIssue == StorageIssue.recoveryPending || storageIssue == StorageIssue.unrecoverable;

  // 保存する全キーと値（この瞬間の状態）。キー・型は以前の saveData と同じ。
  // 💡 廃止した機能（メールから予定を探す。2026-12 に削除）の保存キー。
  //   読まない・書かない・書き出さない・消さない（設計 §13 Q5）。端末に残っている値はそのまま残る。
  //   ⚠️ _persistedValues に戻さないこと（戻すと空の値で上書きされる）。登録済みの予定・シフトは saved_events・saved_shifts にあり、
  //     提案への参照を持たないので影響しない。test/retired_mail_schedule_test.dart で固定。
  static const List<String> kRetiredKeys = [
    'saved_schedule_suggestions',
    'saved_mail_entity_links',
    'local_mail_schedule_rules',
    'local_mail_schedule_scan_at',
  ];

  Map<String, Object> _persistedValues({required bool includeUpdatedAt}) => {
        if (includeUpdatedAt && dataUpdatedAt != null)
          'saved_data_updated_at': dataUpdatedAt!.toIso8601String(),
      'saved_shifts': jsonEncode(shifts),
      'saved_payment_notes': jsonEncode(paymentNotes),
      'saved_amazon_overrides': jsonEncode(amazonCardOverrides),
      'saved_card_aliases': jsonEncode(cardAliases),
      'saved_bank_bill_months': jsonEncode(bankBillMonths),
      'saved_special_calendar_ids': jsonEncode(specialCalendarIds),
      'saved_special_calendar_sigs': jsonEncode(specialCalendarSigs),
      'saved_actual_salaries': jsonEncode(actualSalaries),
      'saved_actual_salaries_by_wp': jsonEncode(actualSalariesByWp),
      'saved_balance_updated_at': balanceUpdatedAt?.toIso8601String() ?? '',
      'saved_balance_entered_at': balanceEnteredAt?.toIso8601String() ?? '',
      'saved_goal_amount': goalAmount,
      'saved_goal_date': goalDate?.toIso8601String() ?? '',
      'saved_budgets': jsonEncode(budgets),
      'saved_workplaces': jsonEncode(workplaces.map((e) => e.toJson()).toList()),
      'saved_events': jsonEncode(events),
      'saved_todos': jsonEncode(todos.map( (k, v) => MapEntry(k, v.map((t) => t.toJson()).toList()))),
      'saved_payments': jsonEncode(payments.map((e) => e.toJson()).toList()),
      'saved_installments': jsonEncode(installments.map((e) => e.toJson()).toList()),
      'saved_subscriptions': jsonEncode(subscriptions.map((e) => e.toJson()).toList()),
      'saved_loans': jsonEncode(loans.map((e) => e.toJson()).toList()),
      'saved_planned_expenses': jsonEncode(plannedExpenses.map((e) => e.toJson()).toList()),
      'saved_paid_planned_expenses': paidPlannedExpenseKeys.toList(),
      'saved_withdrawals': jsonEncode(withdrawals.map((e) => e.toJson()).toList()),
      'saved_balance': currentBalance,
      'saved_wallet_cash': walletCash,
      'saved_pending_deposits': jsonEncode(pendingDeposits.map((e) => e.toJson()).toList()),
      'saved_handled_deposit_ids': handledDepositIds.toList(),
      'saved_paypay_transfers': jsonEncode(paypayTransfers.map((e) => e.toJson()).toList()),
      'saved_received_transfers': jsonEncode(receivedTransfers),
      'saved_handled_draw_ids': handledDrawIds.toList(),
      'saved_balance_history': jsonEncode(balanceHistory.map((e) => e.toJson()).toList()),
      'saved_paid_salary_keys': paidSalaryKeys.toList(),
      'saved_planned_incomes': jsonEncode(plannedIncomes.map((e) => e.toJson()).toList()),
      'saved_received_planned_keys': receivedPlannedKeys.toList(),
      'saved_salary_paid_through': salaryPaidThroughMonth?.toIso8601String() ?? '',
      'saved_card_rates': jsonEncode(cardInterestRates),
      'saved_converted_keys': convertedPaymentKeys.toList(),
      'saved_folded_debit_keys': foldedDebitKeys.toList(),
      'saved_converted_source_ids': convertedSourceIds.toList(),
      'saved_trashed_payments': jsonEncode(trashedPayments.map((e) => e.toJson()).toList()),
      'saved_deleted_source_ids': deletedSourceIds.toList(),
      'saved_deleted_dup_keys': deletedDupKeys.toList(),
      'saved_calendar_autosync': calendarAutoSync,
      'saved_first_sync': gmailFirstSyncDone,
        // ⚠️ カードの引落日・締め日も毎回書く（B1）。空でもキーを書く（無いと初回起動とみなされる）
        'saved_card_payment_days': jsonEncode(cardPaymentDays),
        'saved_card_closing_days': jsonEncode(cardClosingDays),
        'saved_card_icons': jsonEncode(cardIcons),
      };

  // ⚠️ SharedPreferences の保存・削除は、失敗を例外ではなく false で返すことがある（API の約束）。
  //   false を見落とすと、復旧点を書けていないのに上書きを始めたり、保存できていないのに成功扱いにしたりする
  //   （GPT 実装レビュー P2）。保存・削除はすべてここを通し、false は例外にする。
  static Future<void> _checked(Future<bool> op, String what) async {
    if (!await op) throw StateError('保存先が失敗を返しました: $what');
  }

  static Future<void> _remove(SharedPreferences prefs, String key) =>
      _checked(prefs.remove(key), '$key の削除');

  static Future<void> _putValue(SharedPreferences prefs, String key, Object value) {
    if (value is int) return _checked(prefs.setInt(key, value), key);
    if (value is bool) return _checked(prefs.setBool(key, value), key);
    if (value is List) {
      return _checked(prefs.setStringList(key, [for (final e in value) '$e']), key);
    }
    return _checked(prefs.setString(key, value as String), key);
  }

  // 1つのキーに全部を書く（一時保存・復旧点）。書けなければ空きを作って一度だけやり直す。
  Future<void> _putRecord(SharedPreferences prefs, String key, String json) async {
    try {
      await _checked(prefs.setString(key, json), key);
    } catch (_) {
      final free = freeStorageSpace;
      if (free == null) rethrow;
      try {
        await free();
      } catch (_) {}
      await _checked(prefs.setString(key, json), key);
    }
  }

  // 一時保存 → 全キー → 一時保存を消す。成功したら、残っていた復旧点も消す（端末の保存＝いまの状態になったため）。
  Future<void> _writeValues(Map<String, Object> values) async {
    final prefs = await SharedPreferences.getInstance();
    try {
      await _putRecord(prefs, kPendingWriteKey, jsonEncode({'v': 1, 'values': values}));
    } catch (e) {
      throw StorageWriteFailure('一時保存', e); // ⚠️ 既存のキーは何も書き換えていない
    }
    try {
      for (final e in values.entries) {
        await _putValue(prefs, e.key, e.value);
      }
      await _remove(prefs, kPendingWriteKey);
      await _remove(prefs, kRestorePointKey);
    } catch (e) {
      throw StorageWriteFailure('保存', e); // 一時保存が残るので、次の起動で書き直せる
    }
  }

  // 💡 保存は1つずつ順に行い、待っている間に頼まれた分は1回にまとめる（書く値は新しい方）。
  Map<String, Object>? _queuedValues;
  Completer<void>? _queuedDone;
  Future<void>? _runningWrite;

  Future<void> _enqueueWrite(Map<String, Object> values) {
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
        _onWriteSucceeded();
      } catch (e, st) {
        _onWriteFailed();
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

  void _onWriteSucceeded() {
    // ⚠️ 回復不能（混ざっている可能性）は、ふつうの保存が成功しても解消しない。
    //   取り込み直し・復元（importJson の成功）でだけ解消する。
    if (storageIssue != null && storageIssue != StorageIssue.unrecoverable) {
      storageIssue = null;
      notifyListeners();
    }
  }

  void _onWriteFailed() {
    // 回復待ち・回復不能のときはそのまま（保存の失敗より重い状態）
    if (storageIssue == null) {
      storageIssue = StorageIssue.saveFailed;
      notifyListeners();
    }
  }

  // 💡 変更時刻・同期の基準時刻は、時計が同じ値を返しても必ず増える値にする。
  //   ⚠️ 取り込みを始めた時刻と、その後の編集の時刻が同じだと、編集が「同期済み」に紛れる（GPT 実装レビュー P1）。
  DateTime? _lastStamp;
  DateTime issueStamp() {
    var t = clockNow();
    final last = _lastStamp;
    if (last != null && !t.isAfter(last)) t = last.add(const Duration(microseconds: 1));
    _lastStamp = t;
    return t;
  }

  Future<void> saveData({bool markModified = true}) {
    if (markModified && _dataLock != null) {
      // ⚠️ 安全網: 取り込み中に、断る確認（_ensureEditable）を通らずに書き換えた経路がある。
      //   その変更は保存せず、取り込み中の正しい中身へ戻して断る（取り込みの保存に混ぜない）。
      //   ここに来るのは不具合なので、見つけたら書き換える側に _ensureEditable / runWhenEditable を足す。
      final label = _dataLock!.label;
      final snap = _lockSnapshot;
      if (snap != null) {
        _importJson(snap, repair: false);
        notifyListeners();
      }
      final f = Future<void>.error(DataLockedException(label));
      f.catchError((_) {});
      return f;
    }
    if (markModified) dataUpdatedAt = issueStamp();
    final f = _enqueueWrite(_persistedValues(includeUpdatedAt: markModified));
    // ⚠️ 呼び出し側の多くは待たない。失敗は storageIssue で画面に出すので、未処理の例外にしない
    //   （待っている呼び出し側には、そのまま例外が届く）。
    f.catchError((_) {});
    f.then((_) => _maybeAutoBackup(), onError: (_) {});
    return f;
  }

  /// 保存をやり直す（保存に失敗・回復待ちのとき、画面のボタンから）。成功したら true。
  Future<bool> retryStorage() async {
    if (_dataLock != null) return false; // 取り込み中は取り込みの保存を待つ
    try {
      await saveData(markModified: false);
      return true;
    } catch (_) {
      return false;
    }
  }

  void _maybeAutoBackup() {
    // ⚠️ 取り込み中は書き出さない（保存が終わる前の中身をバックアップにしない）。終わったら releaseDataLock から呼ぶ
    if (_dataLock != null) return;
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

  static Map<String, Object> _decodeValues(Object? raw) {
    final m = (raw as Map).cast<String, Object?>();
    return {
      for (final e in m.entries)
        if (e.value != null) e.key: e.value is List ? [for (final x in e.value as List) '$x'] : e.value!,
    };
  }

  static String _fingerprint(Map<String, Object> values) =>
      sha256.convert(utf8.encode(jsonEncode(values))).toString();

  // 今の端末の保存から、指定したキーの値を読み直す（復旧点の照合用）
  static Map<String, Object> _currentValues(SharedPreferences prefs, Iterable<String> keys) => {
        for (final k in keys)
          if (prefs.get(k) != null) k: prefs.get(k) is List ? [for (final x in prefs.get(k) as List) '$x'] : prefs.get(k)!,
      };

  // 💡 起動時に、途中で止まった保存・取り込みを整った状態へ戻す。
  //   ・復旧点があり、取り込み後の保存が最後まで終わっていない → 取り込む前の状態へ戻す
  //   ・復旧点があるが、端末の保存が取り込み後の状態と一致 → 取り込みは終わっていた（記録を消すだけ）
  //   ・一時保存だけがある → その状態（最後に保存しようとした状態）を書き直す
  //   書き戻せなかったら、記録を残したまま「回復待ち」にし、記録の値で読む（戻り値）。
  Future<Map<String, Object>?> _recoverInterruptedWrite(SharedPreferences prefs) async {
    final rpRaw = prefs.getString(kRestorePointKey);
    final walRaw = prefs.getString(kPendingWriteKey);
    if (rpRaw == null && walRaw == null) return null;
    Map<String, Object> target;
    try {
      if (rpRaw != null) {
        final rp = jsonDecode(rpRaw) as Map<String, dynamic>;
        final afterKeys = [for (final k in (rp['afterKeys'] as List)) '$k'];
        final done = walRaw == null &&
            _fingerprint(_currentValues(prefs, afterKeys)) == rp['afterHash'];
        if (done) {
          await _remove(prefs, kRestorePointKey);
          return null;
        }
        target = _decodeValues(rp['before']);
      } else {
        target = _decodeValues((jsonDecode(walRaw!) as Map<String, dynamic>)['values']);
      }
    } catch (_) {
      // ⚠️ 記録が壊れている。端末の保存は混ざっている可能性がある（正常なデータとして扱わない）
      storageIssue = StorageIssue.unrecoverable;
      return null;
    }
    try {
      for (final e in target.entries) {
        await _putValue(prefs, e.key, e.value);
      }
      await _remove(prefs, kPendingWriteKey);
      await _remove(prefs, kRestorePointKey);
      recoveredOnStartup = true;
      return null;
    } catch (_) {
      storageIssue = StorageIssue.recoveryPending;
      return target;
    }
  }

  Future<void> _loadDataInner() async {
    final prefs = await SharedPreferences.getInstance();
    // 💡 前回の保存・取り込みが途中で止まっていたら、まず整った状態へ戻す
    final pv = _PrefsView(prefs, await _recoverInterruptedWrite(prefs));

    final shiftsStr = pv.getString('saved_shifts');
    if (shiftsStr != null) {
      (jsonDecode(shiftsStr) as Map<String, dynamic>).forEach((k, v) {
        shifts[k] = (v as List).map((e) => ShiftData.fromJson(e)).toList();
      });
    }

    final actualSalStr = pv.getString('saved_actual_salaries');
    if (actualSalStr != null) {
      (jsonDecode(actualSalStr) as Map<String, dynamic>).forEach((k, v) {
        if (v is int) actualSalaries[k] = v;
      });
    }
    final actualSalWpStr = pv.getString('saved_actual_salaries_by_wp');
    if (actualSalWpStr != null) {
      (jsonDecode(actualSalWpStr) as Map<String, dynamic>).forEach((k, v) {
        if (v is int) actualSalariesByWp[k] = v;
      });
    }
    final buaStr = pv.getString('saved_balance_updated_at');
    balanceUpdatedAt = (buaStr != null && buaStr.isNotEmpty) ? DateTime.tryParse(buaStr) : null;
    final beaStr = pv.getString('saved_balance_entered_at');
    balanceEnteredAt = (beaStr != null && beaStr.isNotEmpty) ? DateTime.tryParse(beaStr) : null;
    goalAmount = pv.getInt('saved_goal_amount') ?? 0;
    final goalStr = pv.getString('saved_goal_date');
    goalDate = (goalStr != null && goalStr.isNotEmpty) ? DateTime.tryParse(goalStr) : null;
    final budgetsStr = pv.getString('saved_budgets');
    if (budgetsStr != null) {
      (jsonDecode(budgetsStr) as Map<String, dynamic>).forEach((k, v) {
        if (v is int) budgets[k] = v;
      });
    }

    final workplacesStr = pv.getString('saved_workplaces');
    if (workplacesStr != null) {
      workplaces
        ..clear()
        ..addAll((jsonDecode(workplacesStr) as List)
            .map((e) => Workplace.fromJson(e)));
    }

    final eventsStr = pv.getString('saved_events');
    if (eventsStr != null) {
      (jsonDecode(eventsStr) as Map<String, dynamic>).forEach((k, v) {
        events[k] = (v as List).map((e) => EventData.fromJson(e)).toList();
      });
    }

    final todosStr = pv.getString('saved_todos');
    if (todosStr != null) {
      (jsonDecode(todosStr) as Map<String, dynamic>).forEach((k, v) {
        todos[k] = (v as List).map((e) => TodoData.fromJson(e)).toList();
      });
    }

    final paymentsStr = pv.getString('saved_payments');
    if (paymentsStr != null) {
      payments = (jsonDecode(paymentsStr) as List)
          .map((e) => Payment.fromJson(e))
          .toList();
      // 旧データの重複IDを振り直し（Keyの衝突・巻き込み削除を防ぐ）
      final seen = <String>{};
      var dedupped = false;
      for (final p in payments) {
        if (!seen.add(p.id)) {
          p.id = _id();
          dedupped = true;
        }
      }
      if (dedupped) saveData();
    }

    final installStr = pv.getString('saved_installments');
    if (installStr != null) {
      installments = (jsonDecode(installStr) as List)
          .map((e) => Installment.fromJson(e))
          .toList();
    }

    final subsStr = pv.getString('saved_subscriptions');
    if (subsStr != null) {
      subscriptions = (jsonDecode(subsStr) as List)
          .map((e) => Subscription.fromJson(e))
          .toList();
    }

    final loanStr = pv.getString('saved_loans');
    if (loanStr != null) {
      loans = (jsonDecode(loanStr) as List).map((e) => Loan.fromJson(e)).toList();
    }

    final peStr = pv.getString('saved_planned_expenses');
    if (peStr != null) {
      plannedExpenses = (jsonDecode(peStr) as List)
          .map((e) => PlannedExpense.fromJson(e))
          .toList();
    }
    paidPlannedExpenseKeys
      ..clear()
      ..addAll(pv.getStringList('saved_paid_planned_expenses') ?? []);

    final wdStr = pv.getString('saved_withdrawals');
    if (wdStr != null) {
      withdrawals = (jsonDecode(wdStr) as List)
          .map((e) => Withdrawal.fromJson(e))
          .toList();
    }

    currentBalance = pv.getInt('saved_balance') ?? 0;
    walletCash = pv.getInt('saved_wallet_cash') ?? 0;
    final ptStr = pv.getString('saved_paypay_transfers');
    final rtStr = pv.getString('saved_received_transfers');
    _loadTransfers(ptStr == null ? null : jsonDecode(ptStr),
        rtStr == null ? null : jsonDecode(rtStr));
    final pdStr = pv.getString('saved_pending_deposits');
    if (pdStr != null) {
      pendingDeposits =
          (jsonDecode(pdStr) as List).map((e) => DepositNotice.fromJson(e)).toList();
    }
    handledDepositIds
      ..clear()
      ..addAll(pv.getStringList('saved_handled_deposit_ids') ?? const []);
    handledDrawIds
      ..clear()
      ..addAll(pv.getStringList('saved_handled_draw_ids') ?? const []);
    final histStr = pv.getString('saved_balance_history');
    if (histStr != null) {
      balanceHistory =
          (jsonDecode(histStr) as List).map((e) => BalanceEntry.fromJson(e)).toList();
    }
    paidSalaryKeys
      ..clear()
      ..addAll(pv.getStringList('saved_paid_salary_keys') ?? const []);
    final planStr = pv.getString('saved_planned_incomes');
    if (planStr != null) {
      plannedIncomes =
          (jsonDecode(planStr) as List).map((e) => PlannedIncome.fromJson(e)).toList();
    }
    receivedPlannedKeys
      ..clear()
      ..addAll(pv.getStringList('saved_received_planned_keys') ?? const []);
    final sptStr = pv.getString('saved_salary_paid_through');
    salaryPaidThroughMonth =
        (sptStr != null && sptStr.isNotEmpty) ? DateTime.tryParse(sptStr) : null;
    // 💡 一度だけの移行: 2026年8月までの給料は受け取り済みとして扱う
    //   （既存ユーザーは8月分まで入金済みのため、9月分から選択肢に出す）
    if (!(pv.getBool('migrated_salary_paid_through_202608') ?? false)) {
      salaryPaidThroughMonth ??= DateTime(2026, 8);
      await prefs.setString(
          'saved_salary_paid_through', salaryPaidThroughMonth!.toIso8601String());
      await prefs.setBool('migrated_salary_paid_through_202608', true);
    }

    final ratesStr = pv.getString('saved_card_rates');
    if (ratesStr != null) {
      (jsonDecode(ratesStr) as Map<String, dynamic>).forEach((k, v) {
        cardInterestRates[k] = (v as num).toDouble();
      });
    }
    convertedPaymentKeys
      ..clear()
      ..addAll(pv.getStringList('saved_converted_keys') ?? const []);
    foldedDebitKeys
      ..clear()
      ..addAll(pv.getStringList('saved_folded_debit_keys') ?? const []);
    convertedSourceIds
      ..clear()
      ..addAll(pv.getStringList('saved_converted_source_ids') ?? const []);

    final trashStr = pv.getString('saved_trashed_payments');
    if (trashStr != null) {
      trashedPayments =
          (jsonDecode(trashStr) as List).map((e) => Payment.fromJson(e)).toList();
    }
    deletedSourceIds
      ..clear()
      ..addAll(pv.getStringList('saved_deleted_source_ids') ?? const []);
    deletedDupKeys
      ..clear()
      ..addAll(pv.getStringList('saved_deleted_dup_keys') ?? const []);
    calendarAutoSync = pv.getBool('saved_calendar_autosync') ?? false;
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
    final cpdStr = pv.getString('saved_card_payment_days');
    if (cpdStr == null) {
      // 初回起動：種をデータとして書き込む（以後はここを通らない）
      cardPaymentDays = Map<String, int>.from(kSeedCardPaymentDays);
      await prefs.setString('saved_card_payment_days', jsonEncode(cardPaymentDays));
    } else {
      // 保存済みの内容で「置き換える」。消したカードが復活しないように。
      cardPaymentDays
        ..clear()
        ..addAll({
          for (final e in (jsonDecode(cpdStr) as Map<String, dynamic>).entries)
            if (e.value is int) e.key: e.value as int
        });
    }
    final bbmStr = pv.getString('saved_bank_bill_months');
    if (bbmStr != null) {
      (jsonDecode(bbmStr) as Map<String, dynamic>).forEach((k, v) {
        if (v is String) bankBillMonths[k] = v;
      });
    }
    final caStr = pv.getString('saved_card_aliases');
    if (caStr != null) {
      (jsonDecode(caStr) as Map<String, dynamic>).forEach((k, v) {
        if (v is String) cardAliases[k] = v;
      });
    }
    for (final (key, target) in [
      ('saved_special_calendar_ids', specialCalendarIds),
      ('saved_special_calendar_sigs', specialCalendarSigs),
    ]) {
      final s = pv.getString(key);
      if (s == null) continue;
      (jsonDecode(s) as Map<String, dynamic>).forEach((k, v) {
        if (v is String) target[k] = v;
      });
    }
    final aoStr = pv.getString('saved_amazon_overrides');
    if (aoStr != null) {
      (jsonDecode(aoStr) as Map<String, dynamic>).forEach((k, v) {
        if (v is String) amazonCardOverrides[k] = v;
      });
    }
    final pnStr = pv.getString('saved_payment_notes');
    if (pnStr != null) {
      (jsonDecode(pnStr) as Map<String, dynamic>).forEach((k, v) {
        if (v is String) paymentNotes[k] = v;
      });
    }
    final iconStr = pv.getString('saved_card_icons');
    if (iconStr != null) {
      (jsonDecode(iconStr) as Map<String, dynamic>).forEach((k, v) {
        if (v is String && v.isNotEmpty) cardIcons[k] = v;
      });
    }
    final ccdStr = pv.getString('saved_card_closing_days');
    if (ccdStr != null) {
      (jsonDecode(ccdStr) as Map<String, dynamic>).forEach((k, v) {
        if (v is int) cardClosingDays[k] = v;
      });
    }
    final lbaStr = pv.getString('saved_last_backup_at');
    if (lbaStr != null && lbaStr.isNotEmpty) lastAutoBackupAt = DateTime.tryParse(lbaStr);

    gmailFirstSyncDone = pv.getBool('saved_first_sync') ?? false;

    driveSyncEnabled = pv.getBool('saved_drive_sync_enabled') ?? false;
    requireGoogleLogin = pv.getBool('saved_require_google_login') ?? false;
    DateTime? readAt(String key) {
      final s = pv.getString(key);
      return (s == null || s.isEmpty) ? null : DateTime.tryParse(s);
    }

    dataUpdatedAt = readAt('saved_data_updated_at');
    driveSyncedAt = readAt('saved_drive_synced_at');
    driveKnownRemoteAt = readAt('saved_drive_remote_at');

    var migrated = repairData();
    // 💡 IDの無い旧シフトに採番したIDを保存する（次の起動で別のIDにならないように）
    //   ⚠️ legacyId は読み込んだ時点の印なので、起動時だけ見る（repairData に入れると冪等でなくなる）
    if (shifts.values.any((l) => l.any((s) => s.legacyId))) migrated = true;
    if (migrated) saveData();

    notifyListeners();
  }

  // 💡 自己修復（古いデータの形をいまの形にそろえる）。起動時の読込と、取り込み（ドライブ・
  //   バックアップ）の両方でここを通す。⚠️ 以前は取り込み時にローンの紐づけしか直しておらず、
  //   古い端末が上げたデータは次の起動まで直らないまま計算されていた（B8）。
  //   ・何度走らせても結果が同じ（2回目は何も変えず false を返す）
  //   ・失った情報を推測で作らない（例: 消えた予定のIDは戻さない）
  //   戻り値: 何か直したら true（呼び出し側が保存する）
  @visibleForTesting
  bool repairData() {
    // 💡 「三井住友」は「三井OLIVE」に統合
    var changed = false;
    for (final p in payments) {
      if (p.cardName == '三井住友') {
        p.cardName = '三井OLIVE';
        changed = true;
      }
    }
    for (final i in installments) {
      if (i.cardName == '三井住友') {
        i.cardName = '三井OLIVE';
        changed = true;
      }
      // 旧データ: startDate が無ければ名前内の日付 "(2026-03-11)" から復元
      if (i.startDate == null) {
        final m = RegExp(r'(\d{4})-(\d{1,2})-(\d{1,2})').firstMatch(i.name);
        if (m != null) {
          i.startDate =
              DateTime(int.parse(m.group(1)!), int.parse(m.group(2)!), int.parse(m.group(3)!));
          changed = true;
        }
      }
    }
    if (_migrateWorkplaces()) changed = true;
    // 分割へ移した決済がカード側に残っていたら掃除（旧バージョンの取りこぼしを自己修復）
    if (cleanupInstallmentDuplicates() > 0) changed = true;
    if (repairLoanBillingLinks()) changed = true;
    return changed;
  }

  // 💡 既存の手入力シフト（workplace文字列）から勤務先マスタを自動生成し、
  //    各シフトに workplaceId を紐付ける。戻り値: 変更があれば true。
  bool _migrateWorkplaces() {
    var changed = false;
    // 既存の勤務先名→id
    final byName = <String, Workplace>{for (final w in workplaces) w.name: w};

    // シフトに登場する勤務先名と「最新シフトの時給」を集める
    final latestWageByName = <String, ({DateTime date, int wage})>{};
    shifts.forEach((dateKey, list) {
      final d = DateTime.tryParse(dateKey);
      for (final s in list) {
        final name = s.workplace.trim();
        if (name.isEmpty) continue;
        if (d != null) {
          final cur = latestWageByName[name];
          if (cur == null || d.isAfter(cur.date)) {
            latestWageByName[name] = (date: d, wage: s.hourlyWage);
          }
        }
        latestWageByName.putIfAbsent(name, () => (date: DateTime(2000), wage: s.hourlyWage));
      }
    });

    // 未登録の勤務先を生成
    for (final entry in latestWageByName.entries) {
      if (byName.containsKey(entry.key)) continue;
      final color = workplaceColorPalette[
          workplaces.length % workplaceColorPalette.length];
      final w = Workplace(
        id: newWorkplaceId(),
        name: entry.key,
        colorValue: color.toARGB32(),
        wagePeriods: [WagePeriod(hourlyWage: entry.value.wage)],
      );
      workplaces.add(w);
      byName[entry.key] = w;
      changed = true;
    }

    // シフトに workplaceId を紐付け（未設定のものだけ）
    shifts.forEach((dateKey, list) {
      for (var i = 0; i < list.length; i++) {
        final s = list[i];
        if (s.workplaceId != null) continue;
        final w = byName[s.workplace.trim()];
        if (w == null) continue;
        // ⚠️ ID と予定のIDを引き継ぐ。以前は作り直しで新しいIDになり、予定IDも消えていた
        //   （カレンダーに同じ予定が二重にでき、メールの予定提案との対応も外れる＝B2）。
        list[i] = ShiftData(
          id: s.id,
          legacyId: s.legacyId,
          calendarEventId: s.calendarEventId,
          workplace: s.workplace,
          workplaceId: w.id,
          hourlyWage: s.hourlyWage,
          start: s.start,
          end: s.end,
          breakMinutes: s.breakMinutes,
          transportPerDay: s.transportPerDay,
          transportMonthlyCap: s.transportMonthlyCap,
          nightMultiplier: s.nightMultiplier,
          overtimeMultiplier: s.overtimeMultiplier,
          holidayMultiplier: s.holidayMultiplier,
        );
        changed = true;
      }
    });

    return changed;
  }
}
