import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:extension_google_sign_in_as_googleapis_auth/extension_google_sign_in_as_googleapis_auth.dart';
import 'package:googleapis_auth/googleapis_auth.dart' as gauth;
import 'package:http/http.dart' as http;
import 'google_redirect_auth.dart';
import 'google_auth_recovery.dart';
export 'google_auth_recovery.dart';
import 'package:googleapis/calendar/v3.dart' as gcal;
import 'package:googleapis/drive/v3.dart' as drive;
import 'package:googleapis/gmail/v1.dart' as gmail;
import 'package:shared_preferences/shared_preferences.dart';
import 'money_format.dart';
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

// 💡 起動時に「静かな再取得（prompt=none）」を試してよいかの判定。
//   ⚠️ 判断を間違えるとリダイレクトの無限ループか、逆に毎回の再連携になる。
//     ブラウザ無しで固定できるよう、純粋な関数にしてテストで担保する
//     （test/silent_auth_test.dart）。
bool shouldTrySilentAuth({
  required bool isWeb, // 端末アプリはリフレッシュトークンが効くので不要
  required bool canRedirect, // リダイレクト方式が使える環境か
  required bool signedInOnce, // 一度も連携していないなら、まず本人に押してもらう
  required bool hasValidToken, // まだ使えるトークンがあるなら飛ばない
  required bool alreadyTried, // さっき試したばかりなら繰り返さない
}) =>
    isWeb && canRedirect && signedInOnce && !hasValidToken && !alreadyTried;

// 💡 取り直しを試してよい間隔。
//   ⚠️ 短すぎるとリダイレクトのループに近づき、長すぎると
//     「アプリに戻ったのにまだ未連携」が続く。
const Duration kSilentAuthCooldown = Duration(minutes: 10);

// 💡 さっき試したばかりか。lastTriedMs が null＝まだ試していない。
bool silentAuthOnCooldown(int? lastTriedMs, DateTime now) {
  if (lastTriedMs == null) return false;
  final elapsed = now.millisecondsSinceEpoch - lastTriedMs;
  if (elapsed < 0) return true; // 時計が巻き戻ったときは飛ばさない側に倒す
  return elapsed < kSilentAuthCooldown.inMilliseconds;
}

// 💡 同期処理（gmail_sync.dart）が使うGmail側の窓口。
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

class GmailService implements GmailSyncSource {
  GmailService._();
  static final GmailService instance = GmailService._();

  @override
  final Map<String, DateTime> lastMailReceivedAt = {};

  // Gmail読み取り専用 ＋ Driveのアプリ専用フォルダ（端末間の同期用）。
  // 💡 drive.appdata はユーザーのDriveの「見えない領域」で、このアプリが作った
  //   ファイルしか読み書きできない。他のファイルには一切アクセスしない。
  static const List<String> _scopes = <String>[
    'https://www.googleapis.com/auth/userinfo.email',
    gmail.GmailApi.gmailReadonlyScope,
    drive.DriveApi.driveAppdataScope,
    // 💡 アプリの予定をGoogleカレンダーへ書き出すため。
    //   events は「予定の読み書き」のみで、カレンダーの作成・削除はできない。
    gcal.CalendarApi.calendarEventsScope,
    // 専用カレンダー「ポケットメイド」を作るために必要
    gcal.CalendarApi.calendarScope,
  ];
  final GoogleSignIn _googleSignIn = GoogleSignIn(scopes: _scopes);

  // 💡 Webは「サインイン（本人確認）」と「スコープ許可（Gmailの読み取り）」が別物。
  //   requestScopes はポップアップを開くので、ユーザーの操作の中からしか呼べない。
  //   自動同期の経路で黙って呼ぶとブロックされ、許可なしのトークンのまま
  //   API が 403 を返してしまうため、確認(hasGmailAccess)と要求(requestGmailAccess)を分ける。
  bool _scopeGranted = false;

  // 💡 一度許可が取れたら、アクセストークンが生きている間は再確認しない。
  //   確認・要求のたびにGoogleのウィンドウが一瞬開くので、更新のたびに光らせない。
  //   （アクセストークンの寿命は1時間なので、少し手前で切らす）
  DateTime? _scopeCheckedAt;
  static const Duration _scopeTtl = Duration(minutes: 45);

  // 💡 連携に失敗した理由。画面に出して原因を切り分けられるようにする。
  String? lastAuthError;

  // ───── アクセストークンの持ち回し ─────
  // 💡 ブラウザ版のGoogleログインは、アクセストークンをメモリにしか持たない。
  //   そのため再読み込みのたびに「未連携」に戻ってしまう（毎回ポップアップが必要）。
  //   トークンは1時間ほど有効なので、期限まで保存して使い回す。
  //   ⚠️ この認証方式には更新用トークンが無い。期限切れ時はまず
  //     自動で取り直し、Googleが操作を求めた場合だけ手動連携にする。
  static const String _kToken = 'saved_google_access_token';
  static const String _kTokenExpiry = 'saved_google_token_expiry';

  Future<void> _cacheToken() async {
    try {
      final client = await _googleSignIn.authenticatedClient();
      final token = client?.credentials.accessToken;
      if (token == null) return;
      // ⚠️ Googleに拒否されたトークンを保存し直さない（期限まで失敗が続く）
      if (_rejectedTokens.contains(token.data)) return;
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_kToken, token.data);
      await prefs.setString(_kTokenExpiry, token.expiry.toIso8601String());
    } catch (_) {}
  }

  // 💡 リダイレクト方式で受け取ったトークンを保存する（起動時に呼ぶ）。
  Future<void> saveRedirectToken(String token, DateTime expiry) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_kToken, token);
      await prefs.setString(_kTokenExpiry, expiry.toUtc().toIso8601String());
      _scopeGranted = true;
      _scopeCheckedAt = DateTime.now();
      lastAuthError = null;
      await _rememberSignedIn();
      // 💡 リダイレクトではプラグインのcurrentUserが無い。本人のメールを
      //   Googleから取得し、次回の取り直し先を固定する（明細は取得しない）。
      try {
        final response = await http
            .get(
              Uri.https('www.googleapis.com', '/oauth2/v2/userinfo'),
              headers: {'Authorization': 'Bearer $token'},
            )
            .timeout(const Duration(seconds: 5));
        if (response.statusCode == 200) {
          final info = jsonDecode(response.body) as Map<String, dynamic>;
          final email = info['email'];
          if (email is String && email.isNotEmpty) {
            savedEmail = email;
            await prefs.setString(_kEmail, email);
          }
        }
      } catch (_) {
        // ⚠️ 本人情報の取得失敗で、有効なAPIトークンは捨てない。
      }
    } catch (_) {}
  }

  // 💡 ページごと移動してGoogleの許可画面へ行く（ポップアップを使わない）。
  //   iOSはポップアップとFedCMが塞がれることがあり、これが唯一通る経路になる。
  bool startRedirectSignIn({bool silent = false}) {
    if (!kIsWeb || !canUseRedirectAuth) return false;
    final id = webClientId;
    final uri = redirectUri;
    if (id == null || uri == null) return false;
    _redirecting = true;
    startGoogleRedirect(
      id,
      uri,
      _scopes,
      silent: silent,
      loginHint: savedEmail,
    );
    return true;
  }

  // 💡 期限切れのトークンを、ボタンを押させずに取り直す（起動時に呼ぶ）。
  //   ブラウザではリフレッシュトークンが発行できないので、
  //   「ページごとGoogleへ行って prompt=none ですぐ戻る」のが唯一の代わりになる。
  //   許可済みのアカウントなら画面は一切出ない。戻り先で
  //   consumeRedirectResult() が新しいトークンを拾って保存する。
  //   true＝これからページが移動する（呼び出し側はそのつもりでいること）。
  Future<bool> tryRestoreSilently() async {
    if (_redirecting) return true;
    await loadAuthState();
    if (!shouldTrySilentAuth(
      isWeb: kIsWeb,
      canRedirect: canUseRedirectAuth,
      signedInOnce: signedInOnce,
      hasValidToken: await _cachedCredentials() != null,
      alreadyTried: silentAuthOnCooldown(silentAuthTriedAtMs, DateTime.now()),
    )) {
      return false;
    }
    // ⚠️ 飛ぶ前に記録する。戻ってこられなかったときに繰り返さないため。
    markSilentAuthTried();
    if (startRedirectSignIn(silent: true)) return true;
    return false;
  }

  // 💡 prompt=none で断られたときは、自動では直せない（本人の操作が要る）。
  //   画面に理由を出して「連携し直す」を押してもらう。
  void noteRedirectError(String code) {
    switch (code) {
      case 'interaction_required':
      case 'login_required':
      case 'consent_required':
        lastAuthError =
            '自動での更新ができませんでした（$code）。'
            '「連携し直す」を押してください。';
      default:
        lastAuthError = 'Googleから $code が返りました。';
    }
  }

  Future<void> _clearToken() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_kToken);
      await prefs.remove(_kTokenExpiry);
    } catch (_) {}
  }

  // 💡 Googleに拒否された（401 / invalid_token）トークン。開いている間だけ覚える。
  //   ⚠️ 期限だけ見ていると、拒否されたトークンを期限まで「使える」と判断し続ける。
  final Set<String> _rejectedTokens = {};

  Future<String?> _savedToken() async {
    try {
      return (await SharedPreferences.getInstance()).getString(_kToken);
    } catch (_) {
      return null;
    }
  }

  // 💡 APIが401を返したときに呼ぶ。保存トークンとプラグインの記憶を捨て、
  //   次の ensureAccess() で取り直させる。⚠️ 明細などのデータには一切触れない。
  //   used＝失敗した呼び出しが使っていたトークン。
  //   ⚠️ Gmail と Drive が同時に401を受けると、先に取り直した「新しいトークン」を
  //     後から来た方が捨ててしまう。保存トークンが既に入れ替わっていたら何もしない。
  @override
  Future<void> invalidateRejectedToken({String? used}) async {
    final saved = await _savedToken();
    if (used != null && saved != null && saved != used) return;
    final rejected = used ?? saved;
    if (rejected != null) _rejectedTokens.add(rejected);
    try {
      final client = await _googleSignIn.authenticatedClient();
      final token = client?.credentials.accessToken.data;
      if (token != null && (used == null || token == used)) {
        _rejectedTokens.add(token);
        await _googleSignIn.currentUser?.clearAuthCache();
      }
    } catch (_) {}
    await _clearToken();
    _scopeGranted = false;
    _scopeCheckedAt = null;
    lastAuthError = 'Googleがトークンを受け付けませんでした（401）。取り直します。';
  }

  // 💡 API呼び出しを、トークン拒否のときだけ「捨てて取り直して1回やり直す」で包む。
  //   取り直しがページ移動／本人の操作待ちになったら GoogleAuthRejected を投げる。
  @override
  Future<T> withFreshToken<T>(Future<T> Function() run) async {
    // 💡 呼び出し前に使うトークンを覚える（失敗時に「そのトークン」だけを捨てるため）
    await _authClient();
    final used = await _savedToken();
    return withTokenRecovery<T>(
      run: run,
      invalidate: () => invalidateRejectedToken(used: used),
      recover: ensureAccess,
      onUnrecovered: (state) => throw GoogleAuthRejected(state),
    );
  }

  // 保存したトークンがまだ使えるか（残り2分を切っていたら使わない）
  Future<gauth.AccessCredentials?> _cachedCredentials() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final data = prefs.getString(_kToken);
      final expiryStr = prefs.getString(_kTokenExpiry);
      if (data == null || expiryStr == null) return null;
      if (_rejectedTokens.contains(data)) return null;
      final expiry = DateTime.tryParse(expiryStr)?.toUtc();
      if (expiry == null) return null;
      if (expiry.isBefore(
        DateTime.now().toUtc().add(const Duration(minutes: 2)),
      )) {
        return null;
      }
      return gauth.AccessCredentials(
        gauth.AccessToken('Bearer', data, expiry),
        null, // ブラウザではリフレッシュトークンは発行されない
        _scopes,
      );
    } catch (_) {
      return null;
    }
  }

  // 💡 API呼び出しに使うクライアント。
  //   有効な保存トークンを優先し、期限切れならプラグインを確認する。
  Future<http.Client?> _authClient() async {
    // 💡 有効な保存トークンは先に使う。iPhoneで不要なJS認証を走らせない。
    final cached = await _cachedCredentials();
    if (cached != null) return gauth.authenticatedClient(http.Client(), cached);
    if (isPopupUnfriendly) return null;
    try {
      final client = await _googleSignIn.authenticatedClient();
      // ⚠️ プラグインが覚えている拒否済みのトークンは「使えない」として扱う
      if (client != null &&
          !_rejectedTokens.contains(client.credentials.accessToken.data)) {
        await _cacheToken();
        return client;
      }
    } catch (_) {}
    final creds = await _cachedCredentials();
    if (creds == null) return null;
    return gauth.authenticatedClient(http.Client(), creds);
  }

  // 💡 一度でも連携できたか（再読み込み後もログイン画面を出さないための記憶）。
  static const String _kSignedInOnce = 'saved_google_signed_in_once';
  static const String _kEmail = 'saved_google_email';
  bool signedInOnce = false;
  String? savedEmail;

  bool _redirecting = false;
  bool get isRedirecting => _redirecting;
  Future<GoogleAccessState>? _restoringAccess;

  // 💡 Gmail・Driveで同じ復帰経路を使い、同時更新は一度の認証にまとめる。
  @override
  Future<GoogleAccessState> ensureAccess() {
    return _restoringAccess ??= _restoreAccess().whenComplete(() {
      _restoringAccess = null;
    });
  }

  Future<GoogleAccessState> _restoreAccess() async {
    if (_redirecting) return GoogleAccessState.redirecting;
    await loadAuthState();
    return recoverGoogleAccess(
      isUsable: () => isUsable,
      restorePlugin: signInSilently,
      restoreRedirect: tryRestoreSilently,
      preferRedirect: isPopupUnfriendly,
    );
  }

  // 💡 いま本当にAPIを叩けるか。表示と実態を食い違わせないための判定。
  //   「連携したことがある」だけでは叩けない（トークンが切れている）。
  Future<bool> get isUsable async => (await _authClient()) != null;

  // 💡 連携まわりで何が起きているかの内訳。原因を推測せずに切り分けるため。
  Future<String> authDiagnostics() async {
    final sb = StringBuffer();
    sb.writeln('連携したことがある: ${signedInOnce ? 'はい' : 'いいえ'}');
    sb.writeln('アカウント: ${displayEmail ?? '—'}');
    sb.writeln(
      'currentUser: ${_googleSignIn.currentUser == null ? 'なし' : 'あり'}',
    );
    try {
      final prefs = await SharedPreferences.getInstance();
      final exp = prefs.getString(_kTokenExpiry);
      sb.writeln('保存トークン: ${prefs.getString(_kToken) == null ? 'なし' : 'あり'}');
      sb.writeln('トークン期限: ${exp ?? '—'}');
      sb.writeln('期限内か: ${await _cachedCredentials() != null ? 'はい' : 'いいえ'}');
    } catch (e) {
      sb.writeln('保存の読み取りに失敗: $e');
    }
    if (kIsWeb) {
      try {
        sb.writeln(
          'スコープ許可: ${await _googleSignIn.canAccessScopes(_scopes) ? 'あり' : 'なし'}',
        );
      } catch (e) {
        sb.writeln('スコープ確認に失敗: $e');
      }
    }
    try {
      final c = await _googleSignIn.authenticatedClient();
      sb.writeln('プラグインのクライアント: ${c == null ? '作れない' : '作れる'}');
    } catch (e) {
      sb.writeln('クライアント作成でエラー: $e');
    }
    sb.writeln('実際に使えるか: ${await isUsable ? 'はい' : 'いいえ'}');
    if (kIsWeb) {
      // 💡 redirect_uri_mismatch はここの文字列とGoogleの登録値の食い違い。
      sb.writeln('このアプリが送るリダイレクトURI:');
      sb.writeln('  ${redirectUri ?? '取得できません'}');
      sb.writeln('  ↑ これをGoogleの「承認済みのリダイレクトURI」に一字一句登録');
    }
    if (lastAuthError != null) sb.writeln('直近のエラー: $lastAuthError');
    return sb.toString();
  }

  Future<void> loadAuthState() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      signedInOnce = prefs.getBool(_kSignedInOnce) ?? false;
      savedEmail = prefs.getString(_kEmail);
    } catch (_) {}
  }

  Future<void> _rememberSignedIn() async {
    signedInOnce = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_kSignedInOnce, true);
      final mail = _googleSignIn.currentUser?.email;
      if (mail != null) {
        savedEmail = mail;
        await prefs.setString(_kEmail, mail);
      }
    } catch (_) {}
  }

  Future<void> _forgetSignedIn() async {
    signedInOnce = false;
    savedEmail = null;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_kSignedInOnce);
      await prefs.remove(_kEmail);
    } catch (_) {}
  }

  // Gmailを読める状態か（Webはスコープ許可まで確認する）
  Future<bool> hasGmailAccess() async {
    if (!kIsWeb) return _googleSignIn.currentUser != null;
    // 💡 保存したトークンが生きていれば、再読み込み直後でも連携中として扱う。
    //   これが無いと、開くたびに「未連携」に戻ってしまう。
    if (await _cachedCredentials() != null) {
      _scopeGranted = true;
      _scopeCheckedAt = DateTime.now();
      return true;
    }
    if (_googleSignIn.currentUser == null) return false;
    final at = _scopeCheckedAt;
    if (_scopeGranted &&
        at != null &&
        DateTime.now().difference(at) < _scopeTtl) {
      return true;
    }
    try {
      _scopeGranted = await _googleSignIn.canAccessScopes(_scopes);
    } catch (_) {
      _scopeGranted = false;
    }
    _scopeCheckedAt = _scopeGranted ? DateTime.now() : null;
    return _scopeGranted;
  }

  // 💡 スコープ許可を求める。必ずボタンなどユーザー操作から呼ぶこと。
  Future<bool> requestGmailAccess() async {
    if (!kIsWeb) {
      return _googleSignIn.currentUser != null ||
          await _googleSignIn.signIn() != null;
    }
    // ⚠️ iOS(WebKit)は「ユーザー操作の直後に開いたポップアップ」しか許可しない。
    //   先に await を挟むと操作とみなされなくなり、ポップアップがブロックされる。
    //   そのため、確認（signInSilently / canAccessScopes）より先に
    //   スコープ要求を投げる。ここが一番ブロックされにくい。
    lastAuthError = null;

    // 💡 iOSはポップアップもFedCMも塞がれるので、試すだけ無駄。
    //   最初からページ移動方式にする。
    if (isPopupUnfriendly && startRedirectSignIn()) {
      lastAuthError = 'Googleの画面へ移動しています…';
      return false;
    }

    // ⚠️ requestScopes は失敗しても例外ではなく false を返すことがある。
    //   ここで return してしまうと下のリダイレクト経路に落ちないので、
    //   成功したときだけ return する。
    try {
      if (await _googleSignIn.requestScopes(_scopes)) {
        _scopeGranted = true;
        _scopeCheckedAt = DateTime.now();
        await _cacheToken();
        await _rememberSignedIn();
        return true;
      }
      lastAuthError = 'ポップアップでの許可が取れませんでした';
    } catch (e) {
      lastAuthError = e.toString();
    }
    try {
      if (_googleSignIn.currentUser == null) {
        await _googleSignIn.signInSilently();
      }
      if (await _googleSignIn.canAccessScopes(_scopes)) {
        _scopeGranted = true;
        _scopeCheckedAt = DateTime.now();
        lastAuthError = null;
        await _cacheToken();
        await _rememberSignedIn();
        return true;
      }
    } catch (e) {
      lastAuthError = e.toString();
    }
    _scopeGranted = false;
    _scopeCheckedAt = null;
    // 💡 ここまでで取れなければ、ポップアップ方式が使えない環境（iOSなど）。
    //   ページごと移動する方式に切り替える。成功すれば戻ってきた時点で連携済み。
    if (startRedirectSignIn()) {
      lastAuthError = 'Googleの画面へ移動しています…';
      return false;
    }
    return false;
  }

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
      _scopeGranted = false;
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

  GoogleSignInAccount? get account => _googleSignIn.currentUser;
  String? get displayEmail => _googleSignIn.currentUser?.email ?? savedEmail;
  bool get isSignedIn => _googleSignIn.currentUser != null;

  // 各カードの検索ルール。
  // 💡 キーワード一致だと1通が複数カードに混入するため、送信元(from:)だけで絞る
  static const List<_CardRule> _rules = [
    _CardRule('三井住友', 'from:vpass.ne.jp OR from:smbc-card.com'),
    _CardRule('楽天カード', 'from:rakuten-card.co.jp OR from:mail.rakuten-card.co.jp'),
    _CardRule('PayPayカード', 'from:paypay-card.co.jp OR from:paypay-card.com'),
    _CardRule('メルカード', 'from:mercari.com OR from:mercari.jp'),
  ];

  Future<GoogleSignInAccount?> signIn() async {
    final account = await _googleSignIn.signIn();
    if (account != null) await requestGmailAccess();
    return account;
  }

  // 💡 Drive（アプリ専用フォルダ）のAPI。端末間の同期で使う。
  //   未連携・許可なしなら null。
  Future<drive.DriveApi?> driveApi() async {
    final client = await _authClient();
    if (client == null) return null;
    return drive.DriveApi(client);
  }

  // 💡 Googleカレンダーのアプリ。未連携・期限切れなら null。
  Future<gcal.CalendarApi?> calendarApi() async {
    final client = await _authClient();
    if (client == null) return null;
    return gcal.CalendarApi(client);
  }

  Future<void> signOut() async {
    _scopeGranted = false;
    _scopeCheckedAt = null;
    await _clearToken();
    await _forgetSignedIn();
    await _googleSignIn.signOut();
  }

  // 🔧 デバッグ: 指定クエリの最新メールの「件名＋正規化本文」を返す（パーサーが見るテキスト）
  Future<String> debugRawBody(String query) async {
    final client = await _authClient();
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
    final client = await _authClient();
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

  Future<bool> signInSilently() async {
    if (await _cachedCredentials() != null) return true;
    if (isPopupUnfriendly) return false;
    try {
      final acc = await _googleSignIn.signInSilently();
      // 💡 ここでは許可を「要求」しない（操作外なのでポップアップが塞がれる）。確認だけ。
      if (acc != null) await hasGmailAccess();
      return acc != null;
    } catch (e) {
      lastAuthError = e.toString();
      return false;
    }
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
    final client = await _authClient();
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
      final client = await _authClient();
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
    final client = await _authClient();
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
  final Map<String, GmailCacheEntry> _cache = {};
  bool _cacheLoaded = false;
  bool _cacheDirty = false;

  Future<void> _loadCache() async {
    if (_cacheLoaded) return;
    _cacheLoaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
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
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_cacheKey,
          jsonEncode({for (final e in _cache.entries) e.key: e.value.toJson()}));
    } catch (_) {}
  }

  // キャッシュを捨てて次回に取り直す（設定の「取り込み直す」用）
  Future<void> clearCache() async {
    _cache.clear();
    _cacheLoaded = true;
    _cacheDirty = false;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_cacheKey);
      await _removeRetiredCaches(prefs);
    } catch (_) {}
  }

  // 前の番号の解析キャッシュを消す（使わないので端末の容量だけを取る）。消せなくても動作には影響しない
  Future<void> _removeRetiredCaches(SharedPreferences prefs) async {
    for (final k in _retiredCacheKeys) {
      try {
        if (prefs.containsKey(k)) await prefs.remove(k);
      } catch (_) {}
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

  // 💡 期間内の全メッセージIDをページングで取得（漏れなく拾う）
  Future<List<String>> _listIds(gmail.GmailApi api, String query, {int cap = 3000}) async {
    final ids = <String>[];
    String? token;
    do {
      final resp = await _throttled(() =>
          api.users.messages.list('me', q: query, maxResults: 500, pageToken: token));
      ids.addAll((resp.messages ?? []).where((m) => m.id != null).map((m) => m.id!));
      token = resp.nextPageToken;
    } while (token != null && ids.length < cap);
    // ⚠️ 続きがあるのに上限で止めた＝取り切れていない。
    //   以前は黙って成功扱いにしていたので、続きのメールの明細が作り直しで消えうる。
    if (token != null) {
      _fetchTruncated++;
      _missTotal++;
    }
    return ids;
  }

  // 💡 IDリストの本文を並列取得（同時実行数を制限）。
  //   1通の取得・解析で失敗しても全体を止めない（その1通だけスキップ）。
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

  //   同時実行数はスロットリング(_throttled)が実質の上限になるよう少し多めにとる。
  Future<List<gmail.Message>> _getByIds(gmail.GmailApi api, List<String> ids,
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
    if (ids.isEmpty) return out;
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

    _fetchFailures += failed.length; // 最後まで取れなかった件数
    _missTotal += failed.length;
    return out;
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

  // 件名(Subject)を取得
  String _subject(gmail.Message m) {
    for (final h in m.payload?.headers ?? const <gmail.MessagePartHeader>[]) {
      if ((h.name ?? '').toLowerCase() == 'subject') return h.value ?? '';
    }
    return '';
  }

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

  // ───── 本文の取り出し（base64url）─────
  String _extractBody(gmail.Message msg) {
    final payload = msg.payload;
    if (payload == null) return '';
    final buffer = StringBuffer();
    _walkParts(payload, buffer);
    return buffer.toString();
  }

  void _walkParts(gmail.MessagePart part, StringBuffer buffer) {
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

  String _normalize(String b64) {
    var s = b64.replaceAll('-', '+').replaceAll('_', '/');
    while (s.length % 4 != 0) {
      s += '=';
    }
    return base64.normalize(s);
  }

  DateTime? _internalDate(gmail.Message msg) {
    final ms = msg.internalDate;
    if (ms == null) return null;
    return DateTime.fromMillisecondsSinceEpoch(int.tryParse(ms) ?? 0);
  }
}
