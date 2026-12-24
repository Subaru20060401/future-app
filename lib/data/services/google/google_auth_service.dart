// 💡 Google の認証（Gmail・ドライブ・カレンダーで同じトークンを使う）。Phase 4-5 で gmail_service.dart から分けた。
//   ⚠️ 中身は移しただけ。CLAUDE.md の「Google 認証の落とし穴」（iOS はリダイレクト方式・requestScopes の false・
//     リフレッシュトークンが無い・判定は isUsable）をそのまま守る。
//   画面・同期は今は GmailService.instance（窓口）から使う。
import 'dart:convert';

import 'package:extension_google_sign_in_as_googleapis_auth/extension_google_sign_in_as_googleapis_auth.dart';
import 'package:flutter/foundation.dart' show ValueNotifier, kIsWeb;
import 'package:google_sign_in/google_sign_in.dart';
import 'package:googleapis/calendar/v3.dart' as gcal;
import 'package:googleapis/drive/v3.dart' as drive;
import 'package:googleapis/gmail/v1.dart' as gmail;
import 'package:googleapis_auth/googleapis_auth.dart' as gauth;
import 'package:http/http.dart' as http;

import 'google_auth_recovery.dart';
import '../key_value_store.dart';
import 'google_redirect_auth.dart';
import 'timeout_client.dart';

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

class GoogleAuthService {
  GoogleAuthService._();
  static final GoogleAuthService instance = GoogleAuthService._();
  // 💡 トークン・連携の印は端末の保存（KeyValueStore）へ。どれも失敗しても困らない写しなので tryPut（以前と同じく失敗は無視）
  final KeyValueStore _storage = const KeyValueStore();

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
      final prefs = await _storage.open();
      await prefs.tryPut(_kToken, token.data);
      await prefs.tryPut(_kTokenExpiry, token.expiry.toIso8601String());
    } catch (_) {}
  }

  // 💡 リダイレクト方式で受け取ったトークンを保存する（起動時に呼ぶ）。
  Future<void> saveRedirectToken(String token, DateTime expiry) async {
    try {
      final prefs = await _storage.open();
      await prefs.tryPut(_kToken, token);
      await prefs.tryPut(_kTokenExpiry, expiry.toUtc().toIso8601String());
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
            await prefs.tryPut(_kEmail, email);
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
      final prefs = await _storage.open();
      await prefs.tryRemove(_kToken);
      await prefs.tryRemove(_kTokenExpiry);
    } catch (_) {}
  }

  // 💡 Googleに拒否された（401 / invalid_token）トークン。開いている間だけ覚える。
  //   ⚠️ 期限だけ見ていると、拒否されたトークンを期限まで「使える」と判断し続ける。
  final Set<String> _rejectedTokens = {};

  Future<String?> _savedToken() async {
    try {
      return (await _storage.open()).getString(_kToken);
    } catch (_) {
      return null;
    }
  }

  // 💡 APIが401を返したときに呼ぶ。保存トークンとプラグインの記憶を捨て、
  //   次の ensureAccess() で取り直させる。⚠️ 明細などのデータには一切触れない。
  //   used＝失敗した呼び出しが使っていたトークン。
  //   ⚠️ Gmail と Drive が同時に401を受けると、先に取り直した「新しいトークン」を
  //     後から来た方が捨ててしまう。保存トークンが既に入れ替わっていたら何もしない。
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
  Future<T> withFreshToken<T>(Future<T> Function() run) async {
    // 💡 呼び出し前に使うトークンを覚える（失敗時に「そのトークン」だけを捨てるため）
    await authClient();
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
      final prefs = await _storage.open();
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
  Future<http.Client?> authClient() async {
    // 💡 有効な保存トークンは先に使う。iPhoneで不要なJS認証を走らせない。
    final cached = await _cachedCredentials();
    if (cached != null) return gauth.authenticatedClient(TimeoutClient(http.Client()), cached);
    if (isPopupUnfriendly) return null;
    try {
      final client = await _googleSignIn.authenticatedClient();
      // ⚠️ プラグインが覚えている拒否済みのトークンは「使えない」として扱う
      if (client != null &&
          !_rejectedTokens.contains(client.credentials.accessToken.data)) {
        await _cacheToken();
        return TimeoutClient(client);
      }
    } catch (_) {}
    final creds = await _cachedCredentials();
    if (creds == null) return null;
    return gauth.authenticatedClient(TimeoutClient(http.Client()), creds);
  }

  // 💡 一度でも連携できたか（再読み込み後もログイン画面を出さないための記憶）。
  static const String _kSignedInOnce = 'saved_google_signed_in_once';
  static const String _kEmail = 'saved_google_email';
  bool signedInOnce = false;
  String? savedEmail;

  bool _redirecting = false;
  bool get isRedirecting => _redirecting;
  void stayedOnPage() => _redirecting = false;
  Future<GoogleAccessState>? _restoringAccess;

  // 💡 Gmail・Driveで同じ復帰経路を使い、同時更新は一度の認証にまとめる。
  Future<GoogleAccessState> ensureAccess() {
    return _restoringAccess ??= _restoreAccess().whenComplete(() {
      _restoringAccess = null;
    });
  }

  /// API を呼ぶ前の復帰で、ページを移動してよいか（自動の同期の段取りが決める。SyncAuth.mayLeavePage）
  bool Function() mayLeavePage = () => true;

  Future<GoogleAccessState> _restoreAccess() async {
    if (_redirecting) return GoogleAccessState.redirecting;
    await loadAuthState();
    return recoverGoogleAccess(
      isUsable: () => isUsable,
      // 💡 ブラウザでは、静かなサインインも Google の画面を重ねて出すことがあるので、同じ条件にする
      restorePlugin: () async => (!kIsWeb || mayLeavePage()) && await signInSilently(),
      restoreRedirect: () async => mayLeavePage() && await tryRestoreSilently(),
      preferRedirect: isPopupUnfriendly,
    );
  }

  // 💡 いま本当にAPIを叩けるか。表示と実態を食い違わせないための判定。
  //   「連携したことがある」だけでは叩けない（トークンが切れている）。
  Future<bool> get isUsable async => (await authClient()) != null;

  // 💡 連携まわりで何が起きているかの内訳。原因を推測せずに切り分けるため。
  Future<String> authDiagnostics() async {
    final sb = StringBuffer();
    sb.writeln('連携したことがある: ${signedInOnce ? 'はい' : 'いいえ'}');
    sb.writeln('アカウント: ${displayEmail ?? '—'}');
    sb.writeln(
      'currentUser: ${_googleSignIn.currentUser == null ? 'なし' : 'あり'}',
    );
    try {
      final prefs = await _storage.open();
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
      final prefs = await _storage.open();
      signedInOnce = prefs.getBool(_kSignedInOnce) ?? false;
      savedEmail = prefs.getString(_kEmail);
    } catch (_) {}
  }

  Future<void> _rememberSignedIn() async {
    signedInOnce = true;
    try {
      final prefs = await _storage.open();
      await prefs.tryPut(_kSignedInOnce, true);
      final mail = _googleSignIn.currentUser?.email;
      if (mail != null) {
        savedEmail = mail;
        await prefs.tryPut(_kEmail, mail);
      }
    } catch (_) {}
  }

  Future<void> _forgetSignedIn() async {
    signedInOnce = false;
    savedEmail = null;
    try {
      final prefs = await _storage.open();
      await prefs.tryRemove(_kSignedInOnce);
      await prefs.tryRemove(_kEmail);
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

  /// 本人が連携した・更新した・解除したとき（SyncAuth.linkChanges）
  final ValueNotifier<int> linkChanges = ValueNotifier(0);

  // 💡 スコープ許可を求める。必ずボタンなどユーザー操作から呼ぶこと。
  //   ⚠️ 先に await を挟まない（操作とみなされず、ポップアップがブロックされる）
  Future<bool> requestGmailAccess() async {
    final ok = await _requestGmailAccess();
    if (ok) linkChanges.value++;
    return ok;
  }

  Future<bool> _requestGmailAccess() async {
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

  GoogleSignInAccount? get account => _googleSignIn.currentUser;
  String? get displayEmail => _googleSignIn.currentUser?.email ?? savedEmail;
  bool get isSignedIn => _googleSignIn.currentUser != null;

  Future<GoogleSignInAccount?> signIn() async {
    final account = await _googleSignIn.signIn();
    if (account != null) await requestGmailAccess();
    return account;
  }

  // 💡 Drive（アプリ専用フォルダ）のAPI。端末間の同期で使う。
  //   未連携・許可なしなら null。
  Future<drive.DriveApi?> driveApi() async {
    final client = await authClient();
    if (client == null) return null;
    return drive.DriveApi(client);
  }

  // 💡 Googleカレンダーのアプリ。未連携・期限切れなら null。
  Future<gcal.CalendarApi?> calendarApi() async {
    final client = await authClient();
    if (client == null) return null;
    return gcal.CalendarApi(client);
  }

  Future<void> signOut() async {
    _scopeGranted = false;
    _scopeCheckedAt = null;
    await _clearToken();
    await _forgetSignedIn();
    await _googleSignIn.signOut();
    linkChanges.value++;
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

  // 💡 Gmail が「スコープ不足（403）」を返したとき、許可の確認をやり直させる
  void markScopeMissing() => _scopeGranted = false;
}
