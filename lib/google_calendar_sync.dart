// 💡 アプリ → Googleカレンダー の一方向同期。
//   専用カレンダー「ポケットメイド」を作り、そこにだけ書く。
//   Google側で編集してもアプリには取り込まない（アプリが「元」）。
//
//   Googleカレンダーに入れておけば、iPhoneやMacの純正カレンダーには
//   端末側でGoogleアカウントを追加するだけで自動的に届く。
//   （device_calendar と違い、Web版でも動くのが利点）
import 'app_state.dart';
import 'data/services/google/calendar_api.dart';
import 'money_format.dart';

class GoogleCalendarSync implements CalendarSyncHook {
  GoogleCalendarSync(this.appState);
  final AppState appState;

  // 💡 API の呼び出しは lib/data/services/google/calendar_api.dart（Phase 4-5）。カレンダーの ID は 1 つの書き出し先ごとに覚える
  final GoogleCalendarApi _api = GoogleCalendarApi();
  String? get lastError => _api.lastError;

  Future<void> _syncShift(DateTime date, ShiftData s) async {
    final id = await _api.createOrUpdate(
      existingId: s.calendarEventId,
      title: '${s.workplace}（バイト）',
      start: s.start,
      end: s.end,
      description: '時給¥${yenNum(s.hourlyWage)} / 休憩${s.breakMinutes}分 / 給与¥${yenNum(s.earnings)}',
      // 💡 設定の「シフトの通知」（前日の夜・1時間前など）
      reminderMinutes: appState.shiftReminderFor(s),
    );
    if (id != null && id != s.calendarEventId) {
      // 💡 取り込み中なら、終わるまで待ってから記録する（取り込みの保存に混ぜない）
      await appState.runWhenEditable(() {
        // ⚠️ 書き出している間に取り消された（まとめて登録→すぐ「元に戻す」）・取り込みで置き換わったなら、
        //   作った予定を消す。IDが付く前に消されると予定だけが残ってしまうため。
        if (!appState.hasShift(s)) {
          deleteEvent(id);
          return;
        }
        s.calendarEventId = id;
        appState.saveData();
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
      await appState.runWhenEditable(() {
        // 取り込みで置き換わった予定（もうデータに無い）には記録しない
        if (!appState.events.values.any((l) => l.any((x) => identical(x, e)))) return;
        e.calendarEventId = id;
        appState.saveData();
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
  void deleteEvent(String calendarEventId) {
    _api.deleteEvent(calendarEventId);
  }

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
    for (final entry in appState.shifts.entries) {
      final d = DateTime.tryParse(entry.key) ?? DateTime.now();
      for (final s in entry.value) {
        await _syncShift(d, s);
      }
    }
    for (final list in appState.events.values) {
      for (final e in list) {
        await _syncEvent(e);
      }
    }
    return true;
  }
}
