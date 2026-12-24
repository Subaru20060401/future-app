// 💡 Google カレンダーへの書き出しの段取り（Phase 5-4a で AppState から移した。中身は以前のまま）。
//   ・家計データを変えるのは Repository（Store の取引）。カレンダーへの書き出し（外部への副作用）はここ
//     （Repository は外部への副作用をしない決まり。戻り値＝消した予定の ID などを見て、ここで書き出す）
//   ・給料日・残高不足の通知の予定: 同時に 2 回走らせない（走っている間に頼まれたら、終わってからもう一度だけ）。
//     作った予定の ID は取り込み中なら終わるまで待ってから記録し、取り込みで中身が変わっていたらやり直す
//     （`_recordSpecialEvent`。二重に作らない・要らない予定を残さない）
//   ・画面の操作のうち書き出しを伴うもの（勤務先・予定の保存）は CalendarLinkedActions（このクラスが実装）を通す
//   作るのは家計の部品をまとめる側（HouseholdSession）。1 つだけにする（「走っている」の記録を分けない）
import 'package:intl/intl.dart';

import '../data/stores/household_store.dart';
import '../domain/household/household_calc.dart';
import '../domain/income/income.dart' show SalaryOnPayday;
import '../domain/models/calendar_items.dart';
import '../domain/models/shift.dart';
import '../domain/models/workplace.dart';
import '../domain/repositories/calendar_item_repository.dart';
import '../domain/repositories/shift_repository.dart';
import '../domain/rules/calendar_reminders.dart';
import '../domain/rules/date_keys.dart';
import '../domain/shifts/shift_csv.dart' show CsvImportResult;
import '../money_format.dart';
import 'calendar_linked_actions.dart';

// 💡 カレンダー連携のフック。実装は lib/google_calendar_sync.dart（Googleカレンダー）。
//   段取りはプラットフォーム依存を持たないよう、この抽象だけ参照する（テストでは null か偽物）。
abstract class CalendarSyncHook {
  Future<bool> enableAndSyncAll();
  // 💡 うまくいかなかったときの理由（連携を ON にできなかったときに画面へ出す。無ければ null）
  String? get lastError;
  void upsertShift(DateTime date, ShiftData shift);
  // 💡 待てる版（通知の設定を変えたときに、先のシフトを1件ずつ書き直す）
  Future<void> syncShiftNow(DateTime date, ShiftData shift);
  void upsertEvent(EventData event);
  /// 予定を消す。カレンダーにもう無ければ true（通信の失敗などで残っているかもしれなければ false）
  Future<bool> deleteEvent(String calendarEventId);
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

class CalendarExport implements CalendarLinkedActions {
  CalendarExport({
    required this._store,
    required ShiftRepository shifts,
    required this._items,
    required this._calc,
    required this._clock,
    required this._shiftReminder,
    required this._shortfallAlerts,
  }) : _shiftRepo = shifts;

  final HouseholdStore _store;
  final ShiftRepository _shiftRepo;
  final CalendarItemRepository _items;
  final HouseholdCalc Function() _calc;
  final DateTime Function() _clock;
  // 💡 端末ごとの設定（シフトの通知・残高不足の通知）。持ち主は DeviceSettingsStore（呼ぶたびに今の値を読む）
  final ShiftReminder Function() _shiftReminder;
  final bool Function() _shortfallAlerts;

  /// 書き出し先（Google カレンダー）。テストでは null か偽物
  CalendarSyncHook? hook;

  HouseholdData get _s => _store.state;
  int get _dataGeneration => _store.gate.generation;

  /// カレンダーへ自動で書き出すか（家計の設定。ON/OFF の記録は予定とやることの Repository）。
  /// ⚠️ 家計データを読み終えていない・読めなかった間は書き出さない（空の中身で、置いてある予定を変えない・消さない）
  bool get autoSync => _store.isLoaded && _s.calendarAutoSync;

  // 💡 いまの中身から「要る予定・要らない予定」を決める自動の書き出し（給料日・残高不足・通知の時刻）をしてよいか。
  //   ⚠️ 端末の保存が混ざっているかもしれない間（uploadsBlocked）は、正しい予定を動かす・消すおそれがあるのでしない。
  //     直れば次の起動・次の変更でそろう。1 件ずつの操作（シフトの追加・削除など）はその場で書き出す
  //   ⚠️ 別のタブが引き受けた後もしない（こちらの中身は古い。作った予定の ID も記録できず、同じ予定が 2 つになる）
  bool get _canSyncAll => autoSync && !_store.uploadsBlocked && !_store.tabs.lost;

  Map<String, List<ShiftData>> get shifts => _s.shifts;
  Map<String, List<EventData>> get events => _s.events;

  /// 取り込み中なら終わるまで待ってから行う（カレンダーへ書き出した予定の ID の記録に使う）
  Future<T> runWhenEditable<T>(T Function() action) => _store.gate.runWhenEditable(action);

  // 💡 カレンダーへ書き出した予定の ID を記録する（lib/google_calendar_sync.dart から。取り込み中は runWhenEditable の中で呼ぶ）。
  //   そのシフト・予定がもうデータに無ければ記録せず false（呼び出し側が作った予定を消す）
  bool recordShiftCalendarId(ShiftData s, String calendarId) => _items.recordShiftCalendarId(s, calendarId);
  bool recordEventCalendarId(EventData e, String calendarId) => _items.recordEventCalendarId(e, calendarId);

  /// シフトの予定に付ける通知（設定の「シフトの通知」）
  List<int>? reminderFor(ShiftData s) => shiftReminderMinutes(_shiftReminder(), s.start);

  // カレンダー自動連携のON/OFF。ON時は権限取得＋既存を全同期。
  // 💡 ON/OFF の記録は予定とやることの Repository（Phase 4-6f）。書き出し（外部への副作用）はここ。
  Future<bool> setAutoSync(bool on) async {
    _items.setCalendarAutoSync(on);
    if (on && hook != null) {
      final ok = await hook!.enableAndSyncAll();
      if (!ok) {
        // 権限が得られなければOFFへ戻す。
        // ⚠️ 待っている間に取り込みが始まっていたら戻さない（取り込みが中身を置き換える。以前は保存の安全網で
        //   取り込み前の中身へ巻き戻していた＝不具合の経路。カードの画像を戻すときと同じ扱いにした）
        if (!_store.gate.locked) _items.setCalendarAutoSync(false);
      } else {
        await syncPaydays(); // 給料日も書き出す
        await syncShortfalls(); // 残高不足の見込みも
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
  bool _paydaySyncRunning = false;
  bool _paydaySyncAgain = false;

  // 置いた日付・内容の記録（"2026-10-25|タイトル|説明"）から日付だけ取り出す
  static DateTime? sigDate(String? sig) => sig == null ? null : DateTime.tryParse(sig.split('|').first);

  Future<void> syncPaydays({DateTime? now}) async {
    if (!_canSyncAll || hook == null) return;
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
        await _syncPaydaysOnce(now ?? _clock());
      } while (_paydaySyncAgain);
    } finally {
      _paydaySyncRunning = false;
    }
  }

  Future<void> _syncPaydaysOnce(DateTime now) async {
    final today = DateTime(now.year, now.month, now.day);
    final gen = _dataGeneration; // 💡 この回が見ている中身（取り込みで置き換わったら、やり直す）
    for (final entry in _paydaysToNotify(now)) {
      final key = _paydayKey(entry);
      final existingId = _s.specialCalendarIds[key] ?? '';
      final placed = sigDate(_s.specialCalendarSigs[key]);
      // ⚠️ もう来た給料日は動かさない（その日付で通知済み）
      if (existingId.isNotEmpty && placed != null && placed.isBefore(today)) continue;
      final title = '💰 給料日（${entry.workplace.name}）';
      final desc = '${entry.workMonth.month}月分 ¥${yenNum(entry.amount)}';
      final sig = '${dayKey(entry.date)}|$title|$desc';
      if (existingId.isNotEmpty && _s.specialCalendarSigs[key] == sig) continue;
      final calId = await hook!.upsertSpecialEvent(
        existingCalId: existingId,
        title: title,
        date: entry.date,
        description: desc,
        remind: true, // 給料日の当日に通知する
      );
      // 💡 作った予定の ID は、取り込み中なら終わるまで待ってから記録する（捨てると次に重複して作る）
      if (calId != null &&
          !await _recordSpecialEvent(key, calId, sig, gen,
              stillWanted: () => _paydaysToNotify(now).any((e) => _paydayKey(e) == key))) {
        _paydaySyncAgain = true; // 取り込みで中身が変わった → 新しい中身でやり直す
        return;
      }
    }
    if (gen != _dataGeneration) _paydaySyncAgain = true;
  }

  // 給料日の通知を置く給料: 先月〜3 か月先の勤務月の分と、それより前の勤務月で、給料日がまだ来ていないもの。
  // 💡 翌々月払いだと、今月入る給料は 2〜3 か月前の勤務月の分（12/31 が休みで 1/4 に入る 10 月分など）。以前はここに入らなかった
  List<SalaryOnPayday> _paydaysToNotify(DateTime now) {
    final income = _calc().income;
    final first = DateTime(now.year, now.month - 1);
    return [
      for (var m = 0; m <= 4; m++) ...income.paydaysInMonth(DateTime(first.year, first.month + m)),
      for (final e in income.paydaysWithin(DateTime(now.year, now.month, now.day), DateTime(now.year, now.month + 2, 0)))
        if (e.workMonth.isBefore(first)) e,
    ];
  }

  // ⚠️ 予定の記録のキー（勤務先×勤務月）は変えない（変えると、置いてある予定がもう 1 つできる）
  static String _paydayKey(SalaryOnPayday e) => 'payday_${e.workplace.id}_${DateFormat('yyyyMM').format(e.workMonth)}';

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
          final existing = _s.specialCalendarIds[key] ?? '';
          if (existing.isNotEmpty && existing != calId) {
            hook?.deleteEvent(calId);
          } else if (existing.isEmpty) {
            if (stillWanted()) {
              // 内容は新しい中身で決め直す（やり直しで書き直される）
              _items.recordSpecialEvent(key, calId, null);
            } else {
              hook?.deleteEvent(calId);
            }
          }
          return false;
        }
        _items.recordSpecialEvent(key, calId, sig);
        return true;
      });

  // ───── シフト前の通知 ─────
  // 💡 変えたら、まだ始まっていないシフトのカレンダー予定を書き直す（通知の時刻を揃える）。
  //   ⚠️ 終わったシフトは触らない（通知済み・API節約）。1件ずつ待つ（まとめて投げると混み合う）。
  //   設定そのものの保存は呼ぶ側（端末の設定）
  Future<void> rewriteUpcomingShifts() async {
    final sync = hook;
    if (!_canSyncAll || sync == null) return;
    final now = _clock();
    for (final entry in _s.shifts.entries) {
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
  bool _shortfallSyncRunning = false;
  bool _shortfallSyncAgain = false;

  Future<void> syncShortfalls({DateTime? now}) async {
    if (!_canSyncAll || hook == null) return;
    // ⚠️ 同時に2回走ると同じ日の予定を2つ作る。走っている間は後でもう一度だけ回す。
    if (_shortfallSyncRunning) {
      _shortfallSyncAgain = true;
      return;
    }
    _shortfallSyncRunning = true;
    try {
      do {
        _shortfallSyncAgain = false;
        await _syncShortfallsOnce(now ?? _clock());
      } while (_shortfallSyncAgain);
    } finally {
      _shortfallSyncRunning = false;
    }
  }

  static const _shortfallPrefix = 'shortfall_';

  List<({DateTime date, int balance, List<String> labels})> _shortfallDaysAhead() =>
      _calc().forecast.shortfallDaysAhead(monthsAhead: 2);

  // いまの中身で不足の通知を置くキー（_syncShortfallsOnce と同じ）
  Set<String> _shortfallKeysOf() => {
        if (_shortfallAlerts())
          for (final day in _shortfallDaysAhead()) '$_shortfallPrefix${DateFormat('yyyyMMdd').format(day.date)}',
      };

  Future<void> _syncShortfallsOnce(DateTime now) async {
    final today = DateTime(now.year, now.month, now.day);
    final gen = _dataGeneration; // 💡 この回が見ている中身（取り込みで置き換わったら、やり直す）
    final wanted = <String>{};
    if (_shortfallAlerts()) {
      for (final day in _shortfallDaysAhead()) {
        final key = '$_shortfallPrefix${DateFormat('yyyyMMdd').format(day.date)}';
        wanted.add(key);
        final existingId = _s.specialCalendarIds[key] ?? '';
        const title = '⚠️ 引き落としで残高が足りない見込み';
        final desc = '${day.labels.join('・')}の引き落としで '
            '¥${yenNum(-day.balance)} 足りない見込みです'
            '（ポケットメイドの予想）。入金や支払いの見直しを。';
        final sig = '${dayKey(day.date)}|$title|$desc';
        if (existingId.isNotEmpty && _s.specialCalendarSigs[key] == sig) continue;
        final calId = await hook!.upsertSpecialEvent(
          existingCalId: existingId,
          title: title,
          date: day.date,
          description: desc,
          reminderMinutes: kShortfallReminderMinutes,
        );
        if (calId != null &&
            !await _recordSpecialEvent(key, calId, sig, gen, stillWanted: () => _shortfallKeysOf().contains(key))) {
          _shortfallSyncAgain = true; // 取り込みで中身が変わった → 新しい中身でやり直す
          return;
        }
      }
    }
    // 見込みが無くなった日を片付ける（取り込み中なら終わってから）
    // ⚠️ 「要らない日」はこの回の中身で求めたもの。待っている間に取り込みで中身が変わったら、
    //   取り込んだ中身では必要な通知を消してしまうので片付けず、新しい中身でやり直す（GPT 再レビュー 6880887）。
    final stale = await runWhenEditable(() {
      if (gen != _dataGeneration) {
        _shortfallSyncAgain = true;
        return const <String, String>{};
      }
      return {
        for (final MapEntry(:key, value: id) in _s.specialCalendarIds.entries)
          if (key.startsWith(_shortfallPrefix) && !wanted.contains(key)) key: id,
      };
    });
    final gone = <String, String>{};
    for (final MapEntry(:key, value: id) in stale.entries) {
      final placed = sigDate(_s.specialCalendarSigs[key]);
      // ⚠️ もう来た日は通知済み。予定は記録として残し、管理からだけ外す
      if (placed != null && placed.isBefore(today)) {
        gone[key] = id;
      } else if (await hook!.deleteEvent(id)) {
        // ⚠️ 消せなかったものは覚えておき、次の見直しでまた消す（以前は忘れて、「足りない見込み」の予定がずっと残った）
        gone[key] = id;
      }
    }
    if (gone.isEmpty) return;
    // 消している間に中身が変わっても、消した予定の ID は外す（残すと「もう置いてある」と思って、要る日に置かない）
    await runWhenEditable(() {
      _items.forgetSpecialEvents([for (final e in gone.entries) if (_s.specialCalendarIds[e.key] == e.value) e.key]);
      if (gen != _dataGeneration) _shortfallSyncAgain = true;
    });
  }

  // ───── シフト ─────
  @override
  void addShift(DateTime date, ShiftData shift) {
    _shiftRepo.addShift(date, shift);
    if (autoSync) hook?.upsertShift(date, shift);
  }

  // 💡 画像から読み取ったシフトをまとめて登録する（確認画面で選んだものだけ）。
  //   給与は勤務先の設定でスナップショットする（AIには計算させない）。
  //   保存と画面の更新は最後に1回。
  //   ⚠️ 取り込み中は断る（以前は断る確認が無く、保存の安全網で巻き戻されたシフトの予定までカレンダーに書いていた）
  @override
  int addShiftsBatch(
    Workplace w,
    Iterable<({DateTime date, DateTime start, DateTime end, int breakMinutes})> items,
  ) {
    final income = _calc().income;
    final entries = [
      for (final it in items)
        (
          date: it.date,
          shift: income.buildShiftFromWorkplace(w, it.date, it.start, it.end, breakMinutes: it.breakMinutes),
        ),
    ];
    addShiftsBulk(entries);
    return entries.length;
  }

  @override
  void removeShift(String dateKey, int index) {
    final calId = _shiftRepo.removeShift(dateKey, index)?.calendarEventId;
    if (autoSync && calId != null) _delete(calId);
  }

  @override
  void updateShift(String dateKey, int index, ShiftData newShift) {
    // 💡 書き出すのは保存した方（ID と、カレンダーの予定の ID を引き継いだもの。渡した方で書くと予定が 2 つになる）
    final saved = _shiftRepo.updateShift(dateKey, index, newShift);
    if (saved == null) return;
    if (autoSync) {
      final date = DateTime.tryParse(dateKey) ?? _clock();
      hook?.upsertShift(date, saved);
    }
  }

  // 💡 複数日のシフトをまとめて追加（繰り返し入力用。保存・通知は1回だけ）
  @override
  void addShiftsBulk(Iterable<({DateTime date, ShiftData shift})> entries) {
    final list = entries.toList();
    _shiftRepo.addShifts(list);
    if (autoSync) {
      for (final e in list) {
        hook?.upsertShift(e.date, e.shift);
      }
    }
  }

  /// シフトの CSV を取り込む。書き出してある予定のうち、置き換えで無くなったシフトのものは消し、変わったものは書き直す
  /// （新しく入ったシフトは書かない。別の端末の CSV なら、その端末が同じカレンダーに書いた予定と 2 つになる）
  CsvImportResult importShiftsCsv(String text, {required bool replace}) {
    final written = {
      for (final list in shifts.values)
        for (final s in list)
          if (s.calendarEventId != null) s.id: s,
    };
    final result = _shiftRepo.importShiftsCsv(text, replace: replace);
    if (autoSync) {
      for (final MapEntry(key: dateKey, value: list) in shifts.entries) {
        for (final s in list) {
          final old = written.remove(s.id);
          if (old != null && !identical(old, s)) hook?.upsertShift(DateTime.parse(dateKey), s);
        }
      }
      written.values.map((s) => s.calendarEventId!).forEach(_delete);
    }
    return result;
  }

  // ───── 勤務先マスタ ─────
  @override
  void addWorkplace(Workplace w) {
    _shiftRepo.addWorkplace(w);
    syncPaydays(); // 給料日をカレンダーへ（自動連携ONのときだけ動く）
  }

  // 既存の勤務先を丸ごと差し替え（編集画面の「保存する」用）
  @override
  void updateWorkplace(Workplace w) {
    if (!_shiftRepo.updateWorkplace(w)) return;
    // 💡 給料日を変えたら、まだ来ていない給料日のカレンダー通知を新しい日へ移す
    syncPaydays();
  }

  @override
  bool removeWorkplace(String id) {
    final today = _clock();
    final removed = _shiftRepo.removeWorkplace(id);
    if (removed == null) return false;
    // 💡 給料日の予定は、まだ来ていないものだけカレンダーから消す（もう来た日は通知済み。予定は記録として残す）
    for (final e in removed) {
      final placed = sigDate(e.sig);
      if (autoSync && (placed == null || !placed.isBefore(today))) {
        hook?.deleteEvent(e.calendarId);
      }
    }
    return true;
  }

  // ───── 予定 ─────
  // 予定の追加/更新（idで照合）。開始日が変わってもバケットを移動する。
  @override
  void upsertEvent(EventData event) {
    final saved = _items.upsertEvent(event); // 💡 書き出すのは保存した方（カレンダーの予定の ID を引き継いだもの）
    if (autoSync) hook?.upsertEvent(saved);
  }

  @override
  void removeEvent(String dateKey, int index) {
    final calId = _items.removeEvent(dateKey, index)?.calendarEventId;
    if (autoSync && calId != null) _delete(calId);
  }

  // ───── 元に戻す（lib/app/undo.dart） ─────
  // 💡 消すように頼んだシフト・予定の、カレンダーの予定の ID → カレンダーから消えたか
  final Map<String, Future<bool>> _deletions = {};

  void _delete(String calendarId) {
    final h = hook;
    if (h != null) _deletions[calendarId] = h.deleteEvent(calendarId);
  }

  /// 元に戻したシフト・予定を、カレンダーにも書き直す。
  /// ⚠️ 消した予定の ID を使い回さない（消えた予定を書き換えても、カレンダーには出てこない）。消えたのを確かめてから ID を外し、
  ///   作り直す。消えていなければ（通信の失敗など）、残っている予定を書き直す（外すと同じ予定が 2 つになる）
  void writeReverted(RevertedCalendarRows rows) {
    if (!autoSync || hook == null) return;
    rows.removedCalendarIds.forEach(_delete);
    for (final r in rows.shifts) {
      _rewrite(r.shift, r.shift.calendarEventId, _items.forgetShiftCalendarId,
          (s) => hook?.upsertShift(DateTime.parse(r.dateKey), s));
    }
    for (final e in rows.events) {
      _rewrite(e, e.calendarEventId, _items.forgetEventCalendarId, (e) => hook?.upsertEvent(e));
    }
  }

  Future<void> _rewrite<T>(T row, String? calendarId, T? Function(T row) forget, void Function(T row) write) async {
    final gone = await (_deletions[calendarId] ?? Future.value(false)).catchError((_) => false);
    // 取り込み中なら、終わるまで待ってから外す。null は、待っている間に変わった・消えた（変えた側が書き出す）
    final current = gone ? await runWhenEditable(() => forget(row)) : row;
    if (current != null) write(current);
  }
}
