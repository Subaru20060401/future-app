import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:google_sign_in/google_sign_in.dart' show GoogleSignInAccount;
import 'package:googleapis/calendar/v3.dart' as gcal;
import 'package:googleapis/drive/v3.dart' as drive;
import 'package:googleapis/gmail/v1.dart' as gmail;
import 'money_format.dart';
import 'data/services/google/gmail_api.dart';
import 'data/services/key_value_store.dart';
import 'data/services/google/google_auth_recovery.dart';
import 'data/services/google/google_auth_service.dart';
// 💡 Google の認証は lib/data/services/google（Phase 4-5）。今までどおり gmail_service.dart から使えるよう再 export する。
export 'data/services/google/google_auth_recovery.dart';
export 'data/services/google/google_auth_service.dart'
    show GoogleAuthService, shouldTrySilentAuth, silentAuthOnCooldown, kSilentAuthCooldown;
import 'domain/gmail/mail_models.dart';
import 'domain/gmail/mail_parser.dart';
// 💡 メールの解析と、その結果の型は lib/domain/gmail（Phase 4-5）。今までどおり gmail_service.dart から使えるよう再 export する。
export 'domain/gmail/mail_models.dart';
export 'domain/gmail/mail_parser.dart' show parsePayPayTransferText, MailParser;

// 💡 メール1通ぶんの解析結果キャッシュ。金額をそのまま持つので、
//   往復（toJson/fromJson）が壊れると明細が化ける。test/gmail_cache_test.dart で担保する。
//   payments が空でも「解析済み（何も出なかった）」という意味を持つので保存する。
class GmailCacheEntry {
  final int epochMs; // メールの受信日時（古いものを間引くときに使う）
  final List<ParsedPayment> payments;
  final AmazonFact? amazon; // Amazonの突合用の中間データ

  const GmailCacheEntry({
    required this.epochMs,
    this.payments = const [],
    this.amazon,
  });

  Map<String, dynamic> toJson() => {
        't': epochMs,
        if (payments.isNotEmpty)
          'p': [
            for (final p in payments)
              {
                'c': p.cardName,
                'm': p.amount,
                'd': p.date.millisecondsSinceEpoch,
                's': p.snippet.length > 120 ? p.snippet.substring(0, 120) : p.snippet,
                'k': p.kind.index,
                'i': p.sourceId,
                'n': p.note,
              }
          ],
        if (amazon != null) 'a': amazon!.toJson(),
      };

  static GmailCacheEntry? fromJson(Map<String, dynamic> j) {
    final t = j['t'];
    if (t is! int) return null;
    return GmailCacheEntry(
      epochMs: t,
      payments: [
        for (final e in (j['p'] as List? ?? const []))
          ParsedPayment(
            cardName: e['c'] as String? ?? '',
            amount: e['m'] as int? ?? 0,
            date: DateTime.fromMillisecondsSinceEpoch(e['d'] as int? ?? t),
            snippet: e['s'] as String? ?? '',
            kind: MailKind.values[(e['k'] as int? ?? 0).clamp(0, MailKind.values.length - 1)],
            sourceId: e['i'] as String? ?? '',
            note: e['n'] as String? ?? '',
          )
      ],
      amazon: j['a'] is Map<String, dynamic>
          ? AmazonFact.fromJson(j['a'] as Map<String, dynamic>)
          : null,
    );
  }
}

// 💡 カードごとの検索ルール（Gmailの検索クエリ + 表示名）
class _CardRule {
  final String name;
  final String query; // Gmail検索構文
  const _CardRule(this.name, this.query);
}

// 💡 同期処理（app/sync/gmail_sync.dart）が使うGmail側の窓口。
//   テストで偽物に差し替えて「取りこぼしたら反映しない」などを確かめるため。
abstract interface class GmailSyncSource {
  Future<GoogleAccessState> ensureAccess();
  Future<T> withFreshToken<T>(Future<T> Function() run);
  Future<void> invalidateRejectedToken({String? used});
  Future<List<ParsedPayment>> fetchCardPayments({DateTime? since});
  // 直近の fetchCardPayments で本文を取れなかったメール数
  int get lastFetchFailures;
  // 直近の fetchCardPayments で、件数の上限に達して取り切れなかった検索の数
  int get lastFetchTruncated;
  // 💡 今回確認したメールの受信日時。解析結果が0件でも更新対象にする。
  //   Amazonだけは複数メールを突合するため、注文単位の sourceId をキーにする。
  Map<String, DateTime> get lastMailReceivedAt;
  // 起動してからの取りこぼし（本文の失敗＋上限での打ち切り）の累計。
  //   入金通知など、カード以外の取得で取りこぼしたかを前後の差で調べる
  int get missTotal;
  Future<List<({String sourceId, DateTime date})>> fetchDepositNotices({DateTime? since});
  Future<List<PayPayTransferMail>> fetchPayPayTransfers({DateTime? since});
}

class GmailService implements GmailSyncSource, SyncAuth {
  GmailService._();
  static final GmailService instance = GmailService._();

  @override
  final Map<String, DateTime> lastMailReceivedAt = {};


  // ───── Google の認証（中身は lib/data/services/google/google_auth_service.dart）─────
  // 💡 画面・同期は今までどおり GmailService.instance から使う（Phase 5 で ViewModel・Repository 経由に替える）
  final GoogleAuthService _auth = GoogleAuthService.instance;
  // 💡 Gmail API の呼び出し（ペース配分・再試行・ページング）。1 つだけ作る（予約を全部の呼び出しで共有する）
  final GmailApiService _gmailApi = GmailApiService();

  String? get lastAuthError => _auth.lastAuthError;
  @override
  bool get signedInOnce => _auth.signedInOnce;
  String? get savedEmail => _auth.savedEmail;
  @override
  bool get isRedirecting => _auth.isRedirecting;
  @override
  void stayedOnPage() => _auth.stayedOnPage();
  @override
  set mayLeavePage(bool Function() value) => _auth.mayLeavePage = value;
  @override
  Listenable get linkChanges => _auth.linkChanges;
  GoogleSignInAccount? get account => _auth.account;
  String? get displayEmail => _auth.displayEmail;
  bool get isSignedIn => _auth.isSignedIn;
  Future<bool> get isUsable => _auth.isUsable;
  Future<void> saveRedirectToken(String token, DateTime expiry) => _auth.saveRedirectToken(token, expiry);
  bool startRedirectSignIn({bool silent = false}) => _auth.startRedirectSignIn(silent: silent);
  @override
  Future<bool> tryRestoreSilently() => _auth.tryRestoreSilently();
  void noteRedirectError(String code) => _auth.noteRedirectError(code);
  @override
  Future<void> invalidateRejectedToken({String? used}) => _auth.invalidateRejectedToken(used: used);
  @override
  Future<T> withFreshToken<T>(Future<T> Function() run) => _auth.withFreshToken(run);
  @override
  Future<GoogleAccessState> ensureAccess() => _auth.ensureAccess();
  Future<String> authDiagnostics() => _auth.authDiagnostics();
  Future<void> loadAuthState() => _auth.loadAuthState();
  Future<bool> hasGmailAccess() => _auth.hasGmailAccess();
  Future<bool> requestGmailAccess() => _auth.requestGmailAccess();
  Future<GoogleSignInAccount?> signIn() => _auth.signIn();
  Future<drive.DriveApi?> driveApi() => _auth.driveApi();
  Future<gcal.CalendarApi?> calendarApi() => _auth.calendarApi();
  Future<void> signOut() => _auth.signOut();
  Future<bool> signInSilently() => _auth.signInSilently();

  // 💡 APIのエラーを「次に何をすればいいか」が分かる文言に直す。
  //   403は原因が複数あるので、メッセージで切り分ける。
  Object _describeApiError(Object e) {
    final text = e.toString();
    final is403 =
        (e is gmail.DetailedApiRequestError && e.status == 403) ||
        text.contains('403');
    if (!is403) return e;
    final lower = text.toLowerCase();
    if (lower.contains('quota') || lower.contains('rate limit')) {
      return Exception(
        'Gmailの取得が混み合っています（403 クォータ超過）。'
        '1〜2分ほど待ってから、もう一度更新してください。',
      );
    }
    if (lower.contains('scope') || lower.contains('insufficient')) {
      _auth.markScopeMissing();
      return Exception(
        'Gmailの読み取りが許可されていません（403）。'
        '「Gmailのアクセスを許可」を押して、Googleの画面で許可してください。',
      );
    }
    if (lower.contains('has not been used') || lower.contains('disabled')) {
      return Exception(
        'Gmail APIが無効になっています（403）。'
        'Google CloudでGmail APIを有効にしてください。',
      );
    }
    return Exception('Gmailにアクセスできませんでした（403）。$text');
  }

  // 各カードの検索ルール。
  // 💡 キーワード一致だと1通が複数カードに混入するため、送信元(from:)だけで絞る
  static const List<_CardRule> _rules = [
    _CardRule('三井住友', 'from:vpass.ne.jp OR from:smbc-card.com'),
    _CardRule('楽天カード', 'from:rakuten-card.co.jp OR from:mail.rakuten-card.co.jp'),
    _CardRule('PayPayカード', 'from:paypay-card.co.jp OR from:paypay-card.com'),
    _CardRule('メルカード', 'from:mercari.com OR from:mercari.jp'),
  ];

  // 🔧 デバッグ: 指定クエリの最新メールの「件名＋正規化本文」を返す（パーサーが見るテキスト）
  Future<String> debugRawBody(String query) async {
    final client = await _auth.authClient();
    if (client == null) return '未連携です';
    final api = gmail.GmailApi(client);
    final ids = await _listIds(api, '$query newer_than:120d');
    if (ids.isEmpty) return '該当メールなし: $query';
    final msgs = await _getByIds(api, [ids.first]);
    if (msgs.isEmpty) return '本文取得失敗';
    final m = msgs.first;
    return '［件名］${_subject(m)}\n\n［本文(正規化)］\n${MailParser.normalizeText(_extractBody(m))}';
  }

  // 🔧 デバッグ: Amazonの取得・突合状況を要約して返す
  Future<String> debugAmazonSummary() async {
    final client = await _auth.authClient();
    if (client == null) return '未連携です';
    final api = gmail.GmailApi(client);
    _window = 'newer_than:2y';
    final shipIds = await _listIds(api, 'from:shipment-tracking@amazon.co.jp $_window');
    final orderIds = await _listIds(api, 'from:auto-confirm@amazon.co.jp $_window');
    final parsed = await _fetchAmazon(api);
    final sb = StringBuffer()
      ..writeln('発送メール: ${shipIds.length}件')
      ..writeln('注文メール: ${orderIds.length}件')
      ..writeln('抽出された支払い: ${parsed.length}件')
      ..writeln('────────────');
    for (final p in parsed.take(60)) {
      sb.writeln('${p.date.toString().substring(0, 10)}  ¥${yenNum(p.amount)}  ${p.sourceId}');
    }
    return sb.toString();
  }

  // 銀行（三井住友銀行）の引き落とし事前お知らせ
  static const String _bankQuery = 'from:dn.smbc.co.jp 口座引き落とし';

  // 銀行（三井住友銀行）の「振込入金のお知らせ」。
  //   本文に金額が載らない（SMBCダイレクトで確認する形式）ので、日付だけ拾って
  //   アプリ側で金額をユーザーに入力してもらう。
  static const String _depositQuery = 'from:smbc.co.jp 振込入金';

  // 💡 入金通知メールを取得（メールIDと入金日だけ）。
  @override
  Future<List<({String sourceId, DateTime date})>> fetchDepositNotices({DateTime? since}) async {
    try {
      return await _fetchDepositNotices(since: since);
    } catch (e) {
      throw _describeApiError(e);
    }
  }

  Future<List<({String sourceId, DateTime date})>> _fetchDepositNotices({DateTime? since}) async {
    final from = since?.subtract(const Duration(days: 1));
    final window =
        from != null ? 'after:${from.year}/${from.month}/${from.day}' : 'newer_than:90d';
    final client = await _auth.authClient();
    if (client == null) return const [];
    final api = gmail.GmailApi(client);
    final ids = await _listIds(api, '($_depositQuery) $window');
    final out = <({String sourceId, DateTime date})>[];
    for (final full in await _getByIds(api, ids)) {
      final id = full.id;
      if (id == null) continue;
      // 宣伝メールは除外（「振込入金のお知らせ」以外を拾わないよう件名でも確認）
      final subject = _subject(full);
      if (MailParser.isPromotional(subject)) continue;
      if (!subject.contains('入金')) continue;
      out.add((sourceId: id, date: _internalDate(full) ?? DateTime.now()));
    }
    return out;
  }

  // 💡 PayPay残高から銀行への出金メール（＝口座への入金予定）。
  //   PayPayカード（paypay-card.co.jp）とは別の差出人（paypay-corp.co.jp）。
  static const String _paypayTransferQuery =
      'from:paypay-corp.co.jp subject:出金を受け付けました';

  @override
  Future<List<PayPayTransferMail>> fetchPayPayTransfers({DateTime? since}) async {
    try {
      final from = since?.subtract(const Duration(days: 1));
      final window =
          from != null ? 'after:${from.year}/${from.month}/${from.day}' : 'newer_than:90d';
      final client = await _auth.authClient();
      if (client == null) return const [];
      final api = gmail.GmailApi(client);
      final ids = await _listIds(api, '($_paypayTransferQuery) $window');
      final out = <PayPayTransferMail>[];
      for (final full in await _getByIds(api, ids)) {
        final id = full.id;
        if (id == null) continue;
        final t = parsePayPayTransferText(MailParser.toHalf(_extractBody(full)), messageId: id);
        if (t != null) out.add(t);
      }
      return out;
    } catch (e) {
      throw _describeApiError(e);
    }
  }

  // 取得対象期間。since 指定時はその日付以降（差分更新）、未指定は過去2年
  late String _window;

  // 💡 カード関連メール＋銀行の引落確定メールを取得して支払い候補を抽出
  //   since を渡すとその日付以降だけ取得（2回目以降の差分更新用）
  @override
  Future<List<ParsedPayment>> fetchCardPayments({DateTime? since}) async {
    try {
      return await _fetchCardPayments(since: since);
    } catch (e) {
      throw _describeApiError(e);
    }
  }

  Future<List<ParsedPayment>> _fetchCardPayments({DateTime? since}) async {
    // after: の境界で取りこぼさないよう1日前から検索
    final from = since?.subtract(const Duration(days: 1));
    _window = from != null
        ? 'after:${from.year}/${from.month}/${from.day}'
        : 'newer_than:2y';
    final client = await _auth.authClient();
    if (client == null) {
      throw Exception('Googleの認証に失敗しました。再ログインしてください。');
    }
    final api = gmail.GmailApi(client);
    final parser = MailParser(DateTime.now()); // 💡 解析の「今」は取得 1 回につき 1 つ
    final results = <ParsedPayment>[];
    _fetchFailures = 0; // 今回の取りこぼし件数を数え直す
    _fetchTruncated = 0;
    lastMailReceivedAt.clear();
    await _loadCache();

    // ① 各カード・銀行：期間内の全メールIDをページングで取得（並列）
    final listed = await Future.wait([
      ..._rules.map((r) => _listIds(api, '(${r.query}) $_window')),
      _listIds(api, '($_bankQuery) $_window'),
    ]);
    final ruleIds = listed.sublist(0, _rules.length);
    final bankIds = listed.last;
    // 💡 反映できないと分かった時点で止め、数千通の本文を無駄に取りに行かない。
    if (_fetchTruncated > 0) return results;

    // ② 未キャッシュのメールだけ本文を取って解析（ここが唯一の重い処理）
    for (var ri = 0; ri < _rules.length; ri++) {
      final rule = _rules[ri];
      await _fillCache(api, ruleIds[ri], '', (full) {
        final m = _mailText(full, parser.now);
        return GmailCacheEntry(
          epochMs: m.receivedAt.millisecondsSinceEpoch,
          payments: parser.parseCardMail(rule.name, m),
        );
      });
      results.addAll(_cachedPayments(ruleIds[ri]));
      _recordMailDates(ruleIds[ri], '');
    }

    // ③ 銀行の引落確定メール（複数カードの明細を含む。正本）
    await _fillCache(api, bankIds, 'b', (full) => GmailCacheEntry(
          epochMs: (_internalDate(full) ?? parser.now).millisecondsSinceEpoch,
          payments: parser.parseBankMail(
              _extractBody(full), (full.snippet ?? '').trim(), full.id ?? ''),
        ));
    results.addAll(_cachedPayments(bankIds, 'b'));
    _recordMailDates(bankIds, 'b');

    // ④ Amazon（注文メールの金額 ＋ 発送メールの日付 を注文番号で突合）
    results.addAll(await _fetchAmazon(api));

    await _saveCache();
    return results;
  }


  // ───────── 解析結果のキャッシュ（更新を速くする本体） ─────────
  // 💡 更新のたびに同じ1〜2ヶ月分の本文を丸ごと再取得していたのが遅さの原因。
  //   メールIDごとに「解析結果」を保存しておき、2回目以降はID一覧だけ取り直して
  //   新着ぶんの本文だけ取得する。抽出できなかったメールも「空」で覚えて再取得を防ぐ。
  // ⚠️ 解析を変えたら番号を上げ、前の番号を _retiredCacheKeys に足す（古い解析結果を使わない・端末の容量を残さない）
  //   v2（2026-12-18）: 銀行の引落確定の「内容」が次の明細まで読む不具合・年の無い日付の年の決め方を直した
  static const String _cacheKey = 'saved_gmail_msg_cache_v2';
  static const List<String> _retiredCacheKeys = ['saved_gmail_msg_cache_v1'];
  static const int _cacheMaxEntries = 4000;
  // 💡 解析キャッシュは端末の保存（KeyValueStore）へ。保存できなくても次に取り直すだけなので tryPut（以前と同じく失敗は無視）
  final KeyValueStore _storage = const KeyValueStore();
  final Map<String, GmailCacheEntry> _cache = {};
  bool _cacheLoaded = false;
  bool _cacheDirty = false;

  Future<void> _loadCache() async {
    if (_cacheLoaded) return;
    _cacheLoaded = true;
    try {
      final prefs = await _storage.open();
      await _removeRetiredCaches(prefs);
      final raw = prefs.getString(_cacheKey);
      if (raw == null) return;
      final map = jsonDecode(raw) as Map<String, dynamic>;
      map.forEach((k, v) {
        final e = GmailCacheEntry.fromJson(v as Map<String, dynamic>);
        if (e != null) _cache[k] = e;
      });
    } catch (_) {
      _cache.clear(); // 壊れていたら捨てて取り直す
    }
  }

  Future<void> _saveCache() async {
    if (!_cacheDirty) return;
    _cacheDirty = false;
    try {
      // 古いものから間引いて上限に収める
      if (_cache.length > _cacheMaxEntries) {
        final keys = _cache.keys.toList()
          ..sort((a, b) => _cache[a]!.epochMs.compareTo(_cache[b]!.epochMs));
        for (final k in keys.take(_cache.length - _cacheMaxEntries)) {
          _cache.remove(k);
        }
      }
      final prefs = await _storage.open();
      await prefs.tryPut(_cacheKey, jsonEncode({for (final e in _cache.entries) e.key: e.value.toJson()}));
    } catch (_) {}
  }

  // キャッシュを捨てて次回に取り直す（設定の「取り込み直す」用）
  Future<void> clearCache() async {
    _cache.clear();
    _cacheLoaded = true;
    _cacheDirty = false;
    try {
      final prefs = await _storage.open();
      await prefs.tryRemove(_cacheKey);
      await _removeRetiredCaches(prefs);
    } catch (_) {}
  }

  // 前の番号の解析キャッシュを消す（使わないので端末の容量だけを取る）。消せなくても動作には影響しない
  Future<void> _removeRetiredCaches(KeyValueSession prefs) async {
    for (final k in _retiredCacheKeys) {
      if (prefs.contains(k)) await prefs.tryRemove(k);
    }
  }

  // 💡 未キャッシュのIDだけ本文を取得して解析し、結果をキャッシュに入れる。
  //   cacheKey は「同じメールを別の役割でも解析する」Amazon用に接頭辞を付けられる。
  Future<void> _fillCache(
    gmail.GmailApi api,
    List<String> ids,
    String prefix,
    GmailCacheEntry Function(gmail.Message full) parse,
  ) async {
    final missing = ids.where((id) => !_cache.containsKey('$prefix$id')).toList();
    if (missing.isEmpty) return;
    for (final full in await _getByIds(api, missing)) {
      final id = full.id;
      if (id == null) continue;
      _cache['$prefix$id'] = parse(full);
      _cacheDirty = true;
    }
  }

  List<ParsedPayment> _cachedPayments(List<String> ids, [String prefix = '']) => [
        for (final id in ids) ...(_cache['$prefix$id']?.payments ?? const [])
      ];

  void _recordMailDates(List<String> ids, String prefix) {
    for (final id in ids) {
      final entry = _cache['$prefix$id'];
      if (entry != null) {
        lastMailReceivedAt[id] = DateTime.fromMillisecondsSinceEpoch(entry.epochMs);
      }
    }
  }

  // ───────── 取りこぼしの数え方（API の呼び出しは lib/data/services/google/gmail_api.dart）─────────
  // 💡 取得に失敗したメール数（直近の fetchCardPayments 分）。
  //   取りこぼしたまま同期すると、その明細が消えて残高がブレるため、
  //   呼び出し側はこれが 0 でないときは反映を中止する。
  int _fetchFailures = 0;
  @override
  int get lastFetchFailures => _fetchFailures;
  int _fetchTruncated = 0;
  @override
  int get lastFetchTruncated => _fetchTruncated;
  int _missTotal = 0;
  @override
  int get missTotal => _missTotal;

  // 💡 期間内の全メッセージIDをページングで取得。続きがあるのに上限で止めた＝取り切れていない（数える）
  Future<List<String>> _listIds(gmail.GmailApi api, String query, {int cap = 3000}) async {
    final r = await _gmailApi.listIds(api, query, cap: cap);
    if (r.truncated) {
      _fetchTruncated++;
      _missTotal++;
    }
    return r.ids;
  }

  // 💡 IDリストの本文を取得。最後まで取れなかった件数を数える
  Future<List<gmail.Message>> _getByIds(gmail.GmailApi api, List<String> ids) async {
    final r = await _gmailApi.getByIds(api, ids);
    _fetchFailures += r.failed;
    _missTotal += r.failed;
    return r.messages;
  }

  // 💡 Amazonは「注文済み」で金額（ポイント適用後の合計）、「発送済み」で
  //    支払い確定日（発送日）が分かる。注文番号で突合し1件にまとめる。
  //    キャンセルメールが届いた注文は除外（更新時に取り消し）。
  Future<List<ParsedPayment>> _fetchAmazon(gmail.GmailApi api) async {
    // 4種類のIDをページングで取得（並列）
    final idLists = await Future.wait([
      _listIds(api, 'from:amazon.co.jp (キャンセル OR cancel) $_window'),
      _listIds(api, 'from:auto-confirm@amazon.co.jp $_window'),
      _listIds(api, 'from:shipment-tracking@amazon.co.jp $_window'),
      _listIds(api, 'from:digital-no-reply@amazon.co.jp $_window'), // 電子書籍・デジタル
    ]);

    if (_fetchTruncated > 0) return const [];
    // 💡 同じメールが複数の分類に該当しうるので、キャッシュキーは分類ごとに分ける。
    //   未キャッシュのぶんだけ本文を取って「突合の材料」に変換して覚える。
    final parser = MailParser(DateTime.now());
    for (var c = 0; c < idLists.length; c++) {
      await _fillCache(api, idLists[c], 'a$c', (full) {
        final m = _mailText(full, parser.now);
        return GmailCacheEntry(
          epochMs: m.receivedAt.millisecondsSinceEpoch,
          amazon: parser.parseAmazonMail(c, m),
        );
      });
    }

    List<AmazonFact> factsOf(int c) => [
          for (final id in idLists[c])
            if (_cache['a$c$id']?.amazon != null) _cache['a$c$id']!.amazon!
        ];

    // 💡 発送・デジタル・キャンセルで確認できた注文を更新対象にする。
    //   注文メールだけでは、検索期間より前に発送済みか判断できないので対象にしない。
    for (final c in [0, 2, 3]) {
      for (final id in idLists[c]) {
        final entry = _cache['a$c$id'];
        final order = entry?.amazon?.orderNo;
        if (entry == null || order == null || order.isEmpty) continue;
        final key = 'amazon#$order';
        final date = DateTime.fromMillisecondsSinceEpoch(entry.epochMs);
        final previous = lastMailReceivedAt[key];
        if (previous == null || date.isAfter(previous)) lastMailReceivedAt[key] = date;
      }
    }

    return MailParser.amazonPaymentsOf(
        cancelled: factsOf(0), orders: factsOf(1), shipped: factsOf(2), digital: factsOf(3));
  }

  String _subject(gmail.Message m) => GmailApiService.subjectOf(m);

  // ───── 解析へ渡す形 ─────
  // 💡 メールの解析は lib/domain/gmail/mail_parser.dart（純粋な関数）。ここは Gmail の型から文字と日時を取り出して渡すだけ。
  MailText _mailText(gmail.Message full, DateTime now) => MailText(
        id: full.id ?? '',
        subject: _subject(full),
        snippet: full.snippet ?? '',
        body: () => _extractBody(full),
        receivedAt: _internalDate(full) ?? now,
      );

  // 💡 カード専用の解析（テストから試す窓口。中身は MailParser）
  @visibleForTesting
  List<ParsedPayment> extractRakutenTransactions(String text, String msgId) =>
      MailParser(DateTime.now()).extractRakutenTransactions(text, msgId);

  @visibleForTesting
  ParsedPayment? extractMercariPurchase(String text, String msgId, DateTime received) =>
      MailParser(DateTime.now()).extractMercariPurchase(text, msgId, received);

  @visibleForTesting
  ParsedPayment? extractMercardUsage(String text, String msgId) =>
      MailParser(DateTime.now()).extractMercardUsage(text, msgId);

  String _extractBody(gmail.Message msg) => GmailApiService.bodyOf(msg);
  DateTime? _internalDate(gmail.Message msg) => GmailApiService.internalDateOf(msg);
}
