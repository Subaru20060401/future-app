import 'package:flutter/foundation.dart' show Listenable;
import 'package:googleapis/gmail/v1.dart' show DetailedApiRequestError;
import 'package:googleapis_auth/googleapis_auth.dart' show AccessDeniedException;

// 💡 API利用前の復帰を共通化する。ページ移動中は未連携として表示しない。
enum GoogleAccessState { ready, redirecting, needsInteraction }

/// Google の連携のうち、自動の同期の段取り（SyncCoordinator）が使うところ。テストでは偽物に差し替える
abstract interface class SyncAuth {
  /// 一度でも連携したか
  bool get signedInOnce;

  /// 連携の更新のため、ページを移動している途中か
  bool get isRedirecting;

  /// 画面がまた見えたので、移動の途中ではなかった（移動した先から「戻る」と、開いたままの画面が続きから動く）
  void stayedOnPage();

  /// 期限が切れていて、本人の操作なしで更新できそうなら、ページを移動する（移動するなら true）
  Future<bool> tryRestoreSilently();

  /// API を呼ぶ前の復帰で、ページを移動してよいか（そのたびに聞かれる）。
  /// ⚠️ 使っている最中・入力の途中に、裏の処理が画面を切り替えないようにする
  set mayLeavePage(bool Function() value);

  /// 本人が連携した・更新した・解除したとき（どの画面からでも）に知らせる
  /// 💡 これが無いと、連携切れで止まっていた自動の同期が、更新しても次に画面へ戻るまで動かない
  Listenable get linkChanges;
}

/// 静かなサインインを待つ長さ。
/// ⚠️ ブラウザでは、Google が重ねて出した画面に答えないままだと、いつまでも返ってこないことがある。
///   復帰は Gmail・ドライブで 1 本にまとめて待つので、返ってこないと、どちらの同期も手動の更新も止まったままになる
const silentSignInLimit = Duration(minutes: 1);

Future<GoogleAccessState> recoverGoogleAccess({
  required Future<bool> Function() isUsable,
  required Future<bool> Function() restorePlugin,
  required Future<bool> Function() restoreRedirect,
  required bool preferRedirect,
}) async {
  if (await isUsable()) return GoogleAccessState.ready;
  if (preferRedirect) {
    if (await restoreRedirect()) return GoogleAccessState.redirecting;
  } else {
    await restorePlugin().timeout(silentSignInLimit, onTimeout: () => false);
    if (await isUsable()) return GoogleAccessState.ready;
    if (await restoreRedirect()) return GoogleAccessState.redirecting;
  }
  return GoogleAccessState.needsInteraction;
}

// 💡 Googleがアクセストークンそのものを拒否したか（401 / invalid_token）。
//   期限内でも起きる（連携の取り消し・パスワード変更・別の場所での再ログインなど）。
// ⚠️ 403（スコープ不足・API無効・クォータ超過）と通信失敗は含めない。
//   それらはトークンを捨てても直らないので、別の案内をする。
bool isRejectedTokenError(Object e) {
  if (e is AccessDeniedException) return true;
  if (e is DetailedApiRequestError) return e.status == 401;
  final t = e.toString().toLowerCase();
  if (t.contains('invalid_token')) return true;
  if (t.contains('access was denied')) return true;
  if (RegExp(r'\b401\b').hasMatch(t) || t.contains('unauthorized')) return true;
  return false;
}

// 💡 トークンが拒否されたら、捨てて取り直し、1回だけやり直す。
//   ⚠️ 以前は「保存したトークンが期限内か」だけで使えると判断していたので、
//     Googleに拒否されたトークンを期限が切れるまで使い続け、毎回失敗していた。
//   ・拒否以外のエラーはそのまま投げる（ここでは扱わない）
//   ・やり直しは1回だけ（2回目も拒否されたら、そのまま投げる＝ループしない）
//   ・取り直しがページ移動になった／本人の操作が要るときは onUnrecovered に任せる
Future<R> withTokenRecovery<R>({
  required Future<R> Function() run,
  required Future<void> Function() invalidate,
  required Future<GoogleAccessState> Function() recover,
  required R Function(GoogleAccessState state) onUnrecovered,
}) async {
  try {
    return await run();
  } catch (e) {
    if (!isRejectedTokenError(e)) rethrow;
    await invalidate();
    final state = await recover();
    if (state != GoogleAccessState.ready) return onUnrecovered(state);
    return await run();
  }
}

// 💡 トークンを取り直そうとしたが、すぐには使えなかった（ページ移動中／本人の操作待ち）。
//   ⚠️ toString に 401 などを含めない（isRejectedTokenError に再び拾われてループしないため）。
class GoogleAuthRejected implements Exception {
  final GoogleAccessState state;
  const GoogleAuthRejected(this.state);
  @override
  String toString() => state == GoogleAccessState.redirecting
      ? 'Google連携を復帰しています'
      : 'Googleとの連携を更新してください';
}
