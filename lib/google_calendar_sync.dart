// 💡 アプリ → Googleカレンダー の一方向同期。
//   専用カレンダー「ポケットメイド」を作り、そこにだけ書く。
//   Google側で編集してもアプリには取り込まない（アプリが「元」）。
//
//   Googleカレンダーに入れておけば、iPhoneやMacの純正カレンダーには
//   端末側でGoogleアカウントを追加するだけで自動的に届く。
//   （device_calendar と違い、Web版でも動くのが利点）
import 'app/calendar_export.dart';
import 'data/services/google/calendar_api.dart';
import 'domain/models/calendar_items.dart';
import 'domain/models/shift.dart';
import 'money_format.dart';

// 💡 段取り（いつ・何を書くか、作った予定の ID の記録）は lib/app/calendar_export.dart の CalendarExport（Phase 5-4a）。
//   ここは Google カレンダーへの書き方だけ
class GoogleCalendarSync implements CalendarSyncHook {
  /// [api] はテストで差し替える
  GoogleCalendarSync(this.export, {GoogleCalendarApi? api}) : _api = api ?? GoogleCalendarApi();
  final CalendarExport export;

  // 💡 API の呼び出しは lib/data/services/google/calendar_api.dart（Phase 4-5）。カレンダーの ID は 1 つの書き出し先ごとに覚える
  final GoogleCalendarApi _api;
  @override
  String? get lastError => _api.lastError;

  Future<void> _syncShift(DateTime date, ShiftData s) async {
    final id = await _api.createOrUpdate(
      existingId: s.calendarEventId,
      title: '${s.workplace}（バイト）',
      start: s.start,
      end: s.end,
      description: '時給¥${yenNum(s.hourlyWage)} / 休憩${s.breakMinutes}分 / 給与¥${yenNum(s.earnings)}',
      // 💡 設定の「シフトの通知」（前日の夜・1時間前など）
      reminderMinutes: export.reminderFor(s),
    );
    if (id != null && id != s.calendarEventId) {
      // 💡 取り込み中なら、終わるまで待ってから記録する（取り込みの保存に混ぜない）
      await export.runWhenEditable(() {
        // ⚠️ 書き出している間に取り消された（まとめて登録→すぐ「元に戻す」）・取り込みで置き換わったなら、
        //   作った予定を消す。IDが付く前に消されると予定だけが残ってしまうため。
        if (!export.recordShiftCalendarId(s, id)) deleteEvent(id);
      });
    }
  }

  Future<void> _syncEvent(EventData e) async {
    final start = e.start;
    if (start == null) return;
    final id = await _api.createOrUpdate(
      existingId: e.calendarEventId,
      title: e.title,
      start: start,
      end: e.end ?? start.add(const Duration(hours: 1)),
      allDay: e.allDay,
      location: e.location,
      description: [e.memo, e.url].where((s) => s.isNotEmpty).join('\n'),
    );
    if (id != null && id != e.calendarEventId) {
      // 💡 取り込み中なら、終わるまで待ってから記録する
      await export.runWhenEditable(() {
        // ⚠️ 書き出している間に消された（追加してすぐ「元に戻す」）・直された・取り込みで置き換わったなら、作った予定を消す。
        //   以前はシフトだけ消していて、Google カレンダーにどこからも消せない予定が残っていた（直したときは同じ予定が 2 つになる）
        if (!export.recordEventCalendarId(e, id)) deleteEvent(id);
      });
    }
  }

  @override
  void upsertShift(DateTime date, ShiftData shift) {
    _syncShift(date, shift);
  }

  @override
  Future<void> syncShiftNow(DateTime date, ShiftData shift) => _syncShift(date, shift);

  @override
  void upsertEvent(EventData event) {
    _syncEvent(event);
  }

  @override
  Future<bool> deleteEvent(String calendarEventId) => _api.deleteEvent(calendarEventId);

  @override
  Future<String?> upsertSpecialEvent({
    required String existingCalId,
    required String title,
    required DateTime date,
    required String description,
    bool remind = false,
    List<int>? reminderMinutes,
  }) async {
    return _api.createOrUpdate(
      existingId: existingCalId.isNotEmpty ? existingCalId : null,
      title: title,
      start: date,
      end: date,
      allDay: true,
      description: description,
      // 💡 終日予定の通知は「その日の0時から何分前か」。0＝当日の0:00に通知。
      //   （新しく作ったカレンダーには既定の通知が無いことが多く、付けないと鳴らない）
      reminderMinutes: reminderMinutes ?? (remind ? const [0] : null),
    );
  }

  @override
  Future<bool> enableAndSyncAll() async {
    if (!await _api.ensureCalendar()) return false;
    for (final entry in export.shifts.entries) {
      final d = DateTime.tryParse(entry.key) ?? DateTime.now();
      for (final s in entry.value) {
        await _syncShift(d, s);
      }
    }
    for (final list in export.events.values) {
      for (final e in list) {
        await _syncEvent(e);
      }
    }
    return true;
  }
}
