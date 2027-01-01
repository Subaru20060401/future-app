// 💡 Gmail API の呼び出しだけ（ペース配分・再試行・ページング・本文の取り出し）。Phase 4-5 で gmail_service.dart から分けた。
//   中身は移しただけ。解析（lib/domain/gmail）と、取りこぼしの数え方・解析キャッシュは gmail_service.dart 側。
//   ⚠️ 1 つのアプリで 1 つだけ作る（ペース配分の予約 _nextSlot を全部の呼び出しで共有するため）。
import 'dart:convert';

import 'package:googleapis/gmail/v1.dart' as gmail;

class GmailApiService {
  // ───────── レート制限（403 Quota exceeded 対策） ─────────
  // 💡 Gmail APIは「1分あたり15,000ユニット/ユーザー」。messages.list も get も
  //   1回5ユニットなので 3,000リクエスト/分（=50/秒）が上限。
  //   並列で投げっぱなしにすると軽く超えて同期ごと403で落ちるため、
  //   上限の6割ほど（30回/秒＝9,000ユニット/分）に抑えて流す。
  static const int _maxRequestsPerSecond = 30;
  DateTime _nextSlot = DateTime.fromMillisecondsSinceEpoch(0);

  // 呼び出し順に一定間隔のスロットを予約してから実行する
  Future<T> _throttled<T>(Future<T> Function() op) async {
    const gap = Duration(microseconds: 1000000 ~/ _maxRequestsPerSecond);
    final now = DateTime.now();
    final slot = _nextSlot.isAfter(now) ? _nextSlot : now;
    _nextSlot = slot.add(gap);
    final wait = slot.difference(now);
    if (wait > Duration.zero) await Future<void>.delayed(wait);
    return _withRetry(op);
  }

  // クォータ超過・一時エラーは待ってから再試行（待つ間は後続の発行も止める）
  Future<T> _withRetry<T>(Future<T> Function() op, {int attempts = 5}) async {
    var delay = const Duration(milliseconds: 800);
    for (var i = 0;; i++) {
      try {
        return await op();
      } catch (e) {
        if (i >= attempts - 1 || !_isRateLimit(e)) rethrow;
        // 混み合っているので、以降のリクエストのペースごと落とす。
        // ただし並列ぶんだけ重ねて伸ばすと止まって見えるので、既に先の予約があれば触らない。
        final until = DateTime.now().add(delay);
        if (until.isAfter(_nextSlot)) _nextSlot = until;
        await Future<void>.delayed(delay);
        if (delay < const Duration(seconds: 8)) delay *= 2;
      }
    }
  }

  bool _isRateLimit(Object e) {
    if (e is gmail.DetailedApiRequestError) {
      if (e.status == 429 || e.status == 500 || e.status == 503) return true;
      if (e.status == 403) {
        final m = (e.message ?? '').toLowerCase();
        return m.contains('quota') || m.contains('rate limit');
      }
      return false;
    }
    final s = e.toString().toLowerCase();
    return s.contains('quota exceeded') || s.contains('ratelimitexceeded');
  }

  // 💡 期間内の全メッセージIDをページングで取得（漏れなく拾う）。
  //   truncated: 続きがあるのに上限（cap）で止めた＝取り切れていない。
  //   ⚠️ 以前は黙って成功扱いにしていたので、続きのメールの明細が作り直しで消えうる（呼び出し側で数える）
  Future<({List<String> ids, bool truncated})> listIds(gmail.GmailApi api, String query,
      {int cap = 3000}) async {
    final ids = <String>[];
    String? token;
    do {
      final resp = await _throttled(() =>
          api.users.messages.list('me', q: query, maxResults: 500, pageToken: token));
      ids.addAll((resp.messages ?? []).where((m) => m.id != null).map((m) => m.id!));
      token = resp.nextPageToken;
    } while (token != null && ids.length < cap);
    return (ids: ids, truncated: token != null);
  }

  // 💡 IDリストの本文を並列取得（同時実行数を制限）。
  //   1通の取得・解析で失敗しても全体を止めない（その1通だけスキップ）。
  //   failed: 最後まで取れなかった件数。取りこぼしたまま同期すると、その明細が消えて残高がブレるため、
  //   呼び出し側はこれを数えて、0 でないときは反映を中止する。
  //   同時実行数はスロットリング(_throttled)が実質の上限になるよう少し多めにとる。
  Future<({List<gmail.Message> messages, int failed})> getByIds(gmail.GmailApi api, List<String> ids,
      {int concurrency = 12}) async {
    final out = <gmail.Message>[];
    final failed = <String>[];

    Future<gmail.Message?> fetch(String id) async {
      try {
        return await _throttled(() => api.users.messages.get('me', id, format: 'full'));
      } catch (_) {
        return null;
      }
    }

    // 1周目: ワーカー方式で常に concurrency 本を走らせる。
    // 💡 以前は chunk ごとに Future.wait していたため、1本の遅延で毎回全員が待たされ、
    //   実効速度がスロットリングの上限まで届かなかった。
    if (ids.isEmpty) return (messages: out, failed: 0);
    var next = 0;
    Future<void> worker() async {
      while (true) {
        final i = next++;
        if (i >= ids.length) return;
        final m = await fetch(ids[i]);
        if (m != null) {
          out.add(m);
        } else {
          failed.add(ids[i]);
        }
      }
    }

    final workers = concurrency < ids.length ? concurrency : ids.length;
    await Future.wait(List.generate(workers, (_) => worker()));

    // 2周目以降: 失敗分を間隔をあけて再試行（一時的なエラー・レート制限対策）
    for (var attempt = 1; attempt <= 3 && failed.isNotEmpty; attempt++) {
      await Future<void>.delayed(Duration(milliseconds: 400 * attempt));
      final retry = List<String>.from(failed);
      failed.clear();
      for (final id in retry) {
        final m = await fetch(id);
        if (m != null) {
          out.add(m);
        } else {
          failed.add(id);
        }
      }
    }
    return (messages: out, failed: failed.length);
  }

  // 件名(Subject)を取得
  static String subjectOf(gmail.Message m) {
    for (final h in m.payload?.headers ?? const <gmail.MessagePartHeader>[]) {
      if ((h.name ?? '').toLowerCase() == 'subject') return h.value ?? '';
    }
    return '';
  }

  // ───── 本文の取り出し（base64url）─────
  static String bodyOf(gmail.Message msg) {
    final payload = msg.payload;
    if (payload == null) return '';
    final buffer = StringBuffer();
    _walkParts(payload, buffer);
    return buffer.toString();
  }

  static void _walkParts(gmail.MessagePart part, StringBuffer buffer) {
    final data = part.body?.data;
    if (data != null && (part.mimeType?.startsWith('text/') ?? false)) {
      try {
        buffer.writeln(utf8.decode(base64Url.decode(_normalize(data))));
      } catch (_) {}
    }
    for (final p in part.parts ?? <gmail.MessagePart>[]) {
      _walkParts(p, buffer);
    }
  }

  static String _normalize(String b64) {
    var s = b64.replaceAll('-', '+').replaceAll('_', '/');
    while (s.length % 4 != 0) {
      s += '=';
    }
    return base64.normalize(s);
  }

  // 受信日時（Gmail の internalDate）。無ければ null
  static DateTime? internalDateOf(gmail.Message msg) {
    final ms = msg.internalDate;
    if (ms == null) return null;
    return DateTime.fromMillisecondsSinceEpoch(int.tryParse(ms) ?? 0);
  }
}
