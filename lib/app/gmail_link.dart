// 💡 Gmail 連携の画面（設定 → Gmail連携）が使う操作の窓口（Phase 5-3b）。
//   ・ログイン・解除・連携の確認は GmailService（Google 認証）、過去 2 年分の取得は普段の更新と同じ経路（syncGmail）
//   ・ViewModel はこの抽象だけを見る（テストでは偽物に差し替える）。実装は移行中の橋渡しで、AppState を通す
//   ⚠️ Phase 6（自動同期）で Gmail の同期を AppState の外へ出すときに、実装をそちらへ差し替える（画面と ViewModel は変えない）
import '../app_state.dart';
import '../gmail_service.dart';
import '../gmail_sync.dart';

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
}

class AppStateGmailLink implements GmailLink {
  AppStateGmailLink(this._app, [GmailService? gmail]) : _gmail = gmail ?? GmailService.instance;

  final AppState _app;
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
  Future<GmailFetchOutcome> fetchAll() async {
    var r = await syncGmail(_app, full: true);
    // 許可が無ければ、このボタン操作の中で求めてからもう一度（ポップアップは操作中のみ開ける）
    if (r.needsPermission && await _gmail.requestGmailAccess()) {
      r = await syncGmail(_app, full: true);
    }
    return (
      ok: r.ok,
      needsPermission: r.needsPermission,
      message: r.message,
      shortMessage: r.shortMessage,
      items: r.items,
    );
  }
}
