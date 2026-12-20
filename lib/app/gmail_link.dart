// 💡 Gmail 連携の画面（設定 → Gmail連携）と設定の画面が使う操作の窓口（Phase 5-3b。5-6c で設定の画面の操作を足した）。
//   ・ログイン・解除・連携の確認は GmailService（Google 認証）、過去 2 年分の取得は普段の更新と同じ経路（syncGmail）
//   ・ViewModel はこの抽象だけを見る（テストでは偽物に差し替える）。取得の反映は家計の部品をまとめる側（HouseholdSession）を通す
//   ⚠️ Phase 6（自動同期）で Gmail の同期を同期の仕組みへ移すときに、実装をそちらへ差し替える（画面と ViewModel は変えない）
import '../gmail_service.dart';
import '../gmail_sync.dart';
import 'household_session.dart';

/// ログインの結果: 取り消した／Gmail を読む許可があるか
typedef GmailConnectOutcome = ({bool cancelled, bool hasAccess});

/// 取得の結果（画面に要るものだけ）
typedef GmailFetchOutcome = ({
  bool ok,
  bool needsPermission,
  String message, // うまくいかなかったときの説明
  String shortMessage, // うまくいったときの一言
  List<ParsedPayment> items,
});

abstract interface class GmailLink {
  /// 連携しているアカウントの表示（無ければ null）
  String? get displayEmail;

  /// 保存したトークンなどで静かに戻し、実際に API を叩けるか（isUsable）を返す
  Future<bool> restore();

  /// 実際に API を叩けるか（isUsable。⚠️ isSignedIn は iOS で常に false なので使わない）
  Future<bool> isUsable();

  /// ログインを求める（ポップアップ／リダイレクト。押した操作の中で呼ぶ）
  Future<GmailConnectOutcome> connect();

  /// 連携を解除する（保存したトークンも消える）
  Future<void> disconnect();

  /// 過去 2 年分を取り込む（普段の更新と同じ経路）。許可が無ければ、この操作の中で求めてからもう一度
  Future<GmailFetchOutcome> fetchAll();

  /// 先月 1 日からの差分を取り込む（普段の更新と同じ経路）。許可が無ければ、この操作の中で求めてからもう一度
  Future<GmailFetchOutcome> fetchRecent();

  /// 今 API を叩けなければ、この操作の中で連携を求める（Gmail・ドライブ・カレンダーで同じトークン）。
  /// redirecting: ページを移動して連携する途中（このあとページが切り替わるので、失敗を知らせない）
  Future<({bool ok, bool redirecting})> ensureConnected();

  /// メールの解析結果のキャッシュを消す（次の更新は全部を解析し直すので遅くなる）
  Future<void> clearCache();

  /// 🔧 診断: 検索に当たった最新のメール本文（パーサーの調整用）
  Future<String> rawBodyOf(String query);

  /// 🔧 診断: Amazon のメールの件数と抽出結果
  Future<String> amazonSummary();
}

class SessionGmailLink implements GmailLink {
  SessionGmailLink(this._session, [GmailService? gmail]) : _gmail = gmail ?? GmailService.instance;

  final HouseholdSession _session;
  final GmailService _gmail;

  @override
  String? get displayEmail => _gmail.displayEmail;

  @override
  Future<bool> restore() async {
    await _gmail.signInSilently();
    return _gmail.isUsable;
  }

  @override
  Future<bool> isUsable() => _gmail.isUsable;

  @override
  Future<GmailConnectOutcome> connect() async {
    final acc = await _gmail.signIn();
    if (acc == null) return (cancelled: true, hasAccess: false);
    return (cancelled: false, hasAccess: await _gmail.hasGmailAccess());
  }

  @override
  Future<void> disconnect() => _gmail.signOut();

  // 💡 以前はこの画面だけが自前で取得・反映していて、取りこぼし（取得失敗・件数の上限）を見ずに明細を作り直していた。
  //   取れなかったメールの明細や、2 年より前の明細が消えうる。普段の更新と同じ経路（syncGmail）を通す
  @override
  Future<GmailFetchOutcome> fetchAll() => _fetch(full: true);

  @override
  Future<GmailFetchOutcome> fetchRecent() => _fetch(full: false);

  Future<GmailFetchOutcome> _fetch({required bool full}) async {
    var r = await syncGmail(_session, full: full);
    // 許可が無ければ、このボタン操作の中で求めてからもう一度（ポップアップは操作中のみ開ける）
    if (r.needsPermission && await _gmail.requestGmailAccess()) {
      r = await syncGmail(_session, full: full);
    }
    return (
      ok: r.ok,
      needsPermission: r.needsPermission,
      message: r.message,
      shortMessage: r.shortMessage,
      items: r.items,
    );
  }

  // 💡 「連携したことがある」ではなく「いま叩けるか」（isUsable）で判定する
  @override
  Future<({bool ok, bool redirecting})> ensureConnected() async {
    if (await _gmail.isUsable) return (ok: true, redirecting: false);
    final ok = await _gmail.requestGmailAccess();
    return (ok: ok, redirecting: !ok && _gmail.isRedirecting);
  }

  @override
  Future<void> clearCache() => _gmail.clearCache();

  @override
  Future<String> rawBodyOf(String query) => _gmail.debugRawBody(query);

  @override
  Future<String> amazonSummary() => _gmail.debugAmazonSummary();
}
