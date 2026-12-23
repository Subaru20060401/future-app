// 💡 Google カレンダーの API の呼び出しだけ（専用カレンダー「ポケットメイド」の用意・予定の作成/更新/削除）。
//   Phase 4-5 で google_calendar_sync.dart から分けた。中身は移しただけ。
//   何を書き出すか（シフト・予定・お金の予定）と、作った予定の ID の記録は google_calendar_sync.dart 側。
import 'package:googleapis/calendar/v3.dart' as gcal;

import 'google_auth_recovery.dart';
import '../key_value_store.dart';
import 'google_auth_service.dart';

/// 予定がもう無い、という返事か（404＝見つからない・410＝削除済み）
bool isAlreadyGone(Object e) => e is gcal.DetailedApiRequestError && (e.status == 404 || e.status == 410);

class GoogleCalendarApi {
  static const String _calendarName = 'ポケットメイド';
  static const String _kCalendarId = 'saved_gcal_id';

  String? _calendarId;
  String? lastError;
  // 💡 専用カレンダーの ID は端末の保存（KeyValueStore）へ。保存できなくても次は名前で探し直せるので tryPut
  final KeyValueStore _storage = const KeyValueStore();

  // 専用カレンダーを用意する（無ければ作る）。使えるようになったら true。
  Future<bool> ensureCalendar() async {
    if (_calendarId != null) return true;
    final api = await GoogleAuthService.instance.calendarApi();
    if (api == null) {
      lastError = 'Googleに連携されていません';
      return false;
    }
    try {
      final prefs = await _storage.open();
      final saved = prefs.getString(_kCalendarId);
      if (saved != null && saved.isNotEmpty) {
        // 消されていないか確認する（消えていたら作り直す）
        try {
          await api.calendars.get(saved);
          _calendarId = saved;
          return true;
        } catch (_) {
          await prefs.tryRemove(_kCalendarId);
        }
      }

      // 同じ名前のカレンダーが既にあれば使い回す
      final list = await api.calendarList.list();
      for (final c in list.items ?? const <gcal.CalendarListEntry>[]) {
        if (c.summary == _calendarName && c.id != null) {
          _calendarId = c.id;
          await prefs.tryPut(_kCalendarId, c.id!);
          return true;
        }
      }

      final created = await api.calendars.insert(
        gcal.Calendar()
          ..summary = _calendarName
          ..description = 'ポケットメイドのシフト・予定・お金の予定'
          ..timeZone = 'Asia/Tokyo',
      );
      if (created.id == null) {
        lastError = 'カレンダーを作れませんでした';
        return false;
      }
      _calendarId = created.id;
      await prefs.tryPut(_kCalendarId, created.id!);
      return true;
    } catch (e) {
      lastError = _describe(e);
      return false;
    }
  }

  String _describe(Object e) {
    final s = e.toString();
    // 💡 トークン拒否（401）。捨てておき、次の書き出しで取り直させる。
    //   ⚠️ ここでは取り直さない（ページ移動が起きうるため、同期の流れに任せる）。
    if (isRejectedTokenError(e)) {
      GoogleAuthService.instance.invalidateRejectedToken();
      return 'Googleとの連携を更新してください（設定→Google連携で「連携し直す」）';
    }
    if (s.contains('has not been used') || s.contains('is disabled')) {
      return 'カレンダーの利用が有効になっていません。'
          'Google CloudでGoogle Calendar APIを有効にしてください。';
    }
    if (s.contains('insufficient') || s.contains('403')) {
      return 'カレンダーへのアクセスが許可されていません。'
          '設定→Google連携で「連携し直す」を押してください。';
    }
    return s;
  }

  gcal.EventDateTime _at(DateTime d, {required bool allDay}) {
    if (allDay) {
      return gcal.EventDateTime()..date = DateTime(d.year, d.month, d.day);
    }
    return gcal.EventDateTime()
      ..dateTime = d
      ..timeZone = 'Asia/Tokyo';
  }

  // 作成または更新。成功したらイベントIDを返す。
  Future<String?> createOrUpdate({
    String? existingId,
    required String title,
    required DateTime start,
    required DateTime end,
    bool allDay = false,
    String location = '',
    String description = '',
    List<int>? reminderMinutes, // null＝カレンダーの既定どおり
  }) async {
    if (!await ensureCalendar()) return existingId;
    final api = await GoogleAuthService.instance.calendarApi();
    if (api == null) return existingId;

    final safeEnd = end.isAfter(start) ? end : start.add(const Duration(hours: 1));
    final body = gcal.Event()
      ..summary = title
      ..location = location.isEmpty ? null : location
      ..description = description.isEmpty ? null : description
      ..start = _at(start, allDay: allDay)
      // 終日予定の終了日は「翌日」を指す決まりになっている
      ..end = _at(allDay ? safeEnd.add(const Duration(days: 1)) : safeEnd,
          allDay: allDay);
    if (reminderMinutes != null) {
      body.reminders = gcal.EventReminders()
        ..useDefault = false
        ..overrides = [
          for (final m in reminderMinutes)
            gcal.EventReminder()
              ..method = 'popup'
              ..minutes = m,
        ];
    }

    try {
      if (existingId != null && existingId.isNotEmpty) {
        final updated = await api.events.update(body, _calendarId!, existingId);
        return updated.id ?? existingId;
      }
      final created = await api.events.insert(body, _calendarId!);
      return created.id ?? existingId;
    } catch (e) {
      // 向こうで消されていたら、作り直す
      if (existingId != null && existingId.isNotEmpty) {
        try {
          final created = await api.events.insert(body, _calendarId!);
          return created.id ?? existingId;
        } catch (e2) {
          lastError = _describe(e2);
          return null;
        }
      }
      lastError = _describe(e);
      return existingId;
    }
  }

  /// 予定を消す。カレンダーにもう無ければ true（消した・既に消えていた）。
  /// ⚠️ false（通信の失敗など）なら、まだ残っている。ID を忘れると、二度と消せない
  Future<bool> deleteEvent(String calendarEventId) async {
    if (!await ensureCalendar()) return false;
    final api = await GoogleAuthService.instance.calendarApi();
    if (api == null) return false;
    try {
      await api.events.delete(_calendarId!, calendarEventId);
      return true;
    } catch (e) {
      return isAlreadyGone(e);
    }
  }
}
