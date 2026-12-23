// 💡 自動の更新・同期を動かす、ただ 1 つの場所（Phase 6d。設計 docs/architecture-plan.md §6）。
//   きっかけ（起動・画面に戻った・定期・データの変更・通信の復旧・入力が終わった・日付が変わった）を受け取り、
//   メール（GmailSync）・ドライブ（DriveSync）・カレンダー（CalendarExport）を動かす。中身の判定・反映はそれぞれの部品が持つ。
//
//   守ること:
//   ・同じ種類は 1 本だけ。動いている間に頼まれたら、終わってからもう一度だけ
//   ・見えていない間は、定期の確認をしない。オフラインの間・別のタブが引き受けている間も何もしない
//   ・失敗したら間隔を倍にしながら再試行する（最大 30 分）。連携の更新が要るときは、自動では繰り返さない
//   ・入力・確認の画面を開いている間は、ドライブの内容をこの端末へ取り込まない（送るのは続ける）
//   ・⚠️ 裏の処理では、ページを移動しない（Google の連携の更新はページごと移動する。使っている最中に画面が切り替わる）。
//     移動してよいのは、起動・画面に戻ったとき・本人が押したときで、入力の途中でないときだけ
//   ・同期の結果で家計データを変えたとき（取り込み）は、また送らない（送るものがあるかを中身で見る）
import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart' show ValueListenable, ValueNotifier;

import '../../data/services/google/google_auth_recovery.dart' show SyncAuth;
import '../../data/services/network_status.dart';
import '../event_log.dart';
import '../household_session.dart';
import 'drive_sync.dart';
import 'editing_session.dart';
import 'gmail_sync.dart';
import 'sync_status.dart';

class SyncCoordinator {
  SyncCoordinator({
    required this._session,
    required this._gmail,
    required this._drive,
    required this._auth,
    required this._network,
    required this._editing,
    Random? random,
  }) : _random = random ?? Random() {
    _gmailChannel = _Channel(gmailEvery, () => _gmail.run());
    _driveChannel = _Channel(driveEvery, _syncDrive);
  }

  /// メールの確認の間隔。1 回で 15〜40 単位（上限は 1 分 15,000 単位）
  static const Duration gmailEvery = Duration(minutes: 5);

  /// ドライブの確認の間隔。変わっていなければ一覧を 1 回取るだけ
  static const Duration driveEvery = Duration(minutes: 2);

  /// 最後の変更から、ドライブへ送る・カレンダーを書き直すまで待つ時間（1 操作ごとに通信しない）
  static const Duration sendDelay = Duration(seconds: 15);
  static const Duration calendarDelay = Duration(seconds: 20);

  static const Duration firstRetry = Duration(minutes: 1);
  static const Duration firstRetryWhenBusy = Duration(minutes: 5);
  static const Duration longestRetry = Duration(minutes: 30);

  final HouseholdSession _session;
  final GmailSync _gmail;
  final DriveSync _drive;
  final SyncAuth _auth;
  final NetworkStatus _network;
  final EditingSession _editing;
  final Random _random;

  late final _Channel _gmailChannel, _driveChannel;
  late final List<_Channel> _channels = [_driveChannel, _gmailChannel];

  final ValueNotifier<SyncStatus> _status = ValueNotifier(const SyncStatus());
  ValueListenable<SyncStatus> get status => _status;

  bool _started = false;
  bool _visible = true;
  bool _online = true;
  bool _waitingForEditing = false;
  DriveSyncResult? _choice;
  // 本人が画面を開いた・押した直後の処理の数と、裏で動いている処理の数（ページを移動してよいかの判断）
  int _attended = 0, _unattended = 0;
  bool _calendarWaiting = false; // つながっていなくて、カレンダーの見直しができていない
  final Set<_Channel> _queued = {}; // 順番を待っているもの（時刻が来ても、別に始めない）
  bool _watching = false; // 次の確認のタイマーを掛けられる状態だったか
  Timer? _next, _send, _calendar;
  void Function()? _unwatchNetwork;

  DateTime get _now => _session.clock();

  bool get _driveEnabled => _session.driveSyncRecord.enabled;

  /// 自動で通信してよいか
  bool get _canRun =>
      _started && _visible && _online && _session.isLoaded && !_session.stoppedForOtherTab && !_auth.isRedirecting;

  /// 連携の更新のために、ページごと移動してよいか。
  /// ⚠️ 移動すると、入力の途中の内容と、端末に保存できていない変更は消える。つながっていなければ、アプリの代わりに
  ///   ブラウザの「接続できません」が出る
  bool get _canLeavePage => _online && !_editing.active && !_session.store.hasUnsaved;

  bool _isEnabled(_Channel c) => identical(c, _driveChannel) ? _driveEnabled : _auth.signedInOnce;

  // ════════════════ きっかけ ════════════════

  /// ふだんの画面が出たとき（起動・画面ロックの解除）。最初の同期が終わるまで待つ
  Future<void> start() async {
    await _session.ready;
    await _session.store.drain(); // 起動時の保存（移行など）の途中は、ページを移動できない
    if (_started || !_session.isLoaded) return; // 読めなかったら、同期を始めない
    _started = true;
    _online = _network.online;
    // 設定の画面などから本人が動かしたもの（ここを通らない）は、今までどおり移動してよい
    _auth.mayLeavePage = () => _canLeavePage && (_attended > 0 || _unattended == 0);
    _unwatchNetwork = _network.watch(_onNetwork);
    _session.addListener(_onSession);
    _session.store.addRevisionListener(_onChanged);
    _session.driveSyncRecord.addListener(_publish);
    _auth.linkChanges.addListener(_onLink);
    _editing.addListener(_onEditing);
    _gmail.results.addListener(_onGmailResult);
    _drive.results.addListener(_onDriveResult);
    _publish();
    if (!_online) {
      _calendarWaiting = true;
      return;
    }
    // 💡 ドライブが先（別の端末の変更を取り込んでから、メールを反映する）
    await _whileAttended(_syncAll);
    if (_started && !_auth.isRedirecting) await _syncCalendar();
  }

  /// ふだんの画面が消えたとき（画面ロック・終了）
  void stop() {
    if (!_started) return;
    _started = false;
    _auth.mayLeavePage = () => true;
    _unwatchNetwork?.call();
    _session.removeListener(_onSession);
    _session.store.removeRevisionListener(_onChanged);
    _session.driveSyncRecord.removeListener(_publish);
    _auth.linkChanges.removeListener(_onLink);
    _editing.removeListener(_onEditing);
    _gmail.results.removeListener(_onGmailResult);
    _drive.results.removeListener(_onDriveResult);
    for (final t in [_next, _send, _calendar]) {
      t?.cancel();
    }
  }

  void dispose() {
    stop();
    _status.dispose();
  }

  /// 画面が見えるようになった・隠れた
  Future<void> setVisible(bool visible) async {
    if (visible) {
      _visible = true;
      await _resumed();
      return;
    }
    if (!_visible) return;
    _visible = false;
    _next?.cancel();
    // 💡 隠れたまま閉じられることが多い。待っている変更は、止められる前に送る
    if (_send?.isActive ?? false) {
      _send!.cancel();
      _sendIfChanged();
    }
  }

  // 💡 ウィンドウを切り替えるたびに呼ばれることがある。間隔より空いていなければ、通信しない
  Future<void> _resumed() async {
    if (!_started) return;
    _auth.stayedOnPage(); // 移動した先から「戻る」で戻ったときは、開いたままの画面が続きから動く
    // 止まっていたタブには、別のタブの保存の知らせが届かないことがある
    await _session.checkOtherTabs();
    await _session.store.drain();
    await Future<void>.value(); // 止める印は、確かめた次の処理で付く
    if (_session.stoppedForOtherTab) {
      // ⚠️ 読み直すと、入力の途中の内容と、保存できていない変更は消える。覆いの「このタブで続ける」を本人に押してもらう
      if (_editing.active || _session.store.hasUnsaved) return;
      try {
        await _session.continueInThisTab();
      } catch (_) {
        return; // 読めなければ、読込の失敗の画面が出る
      }
    }
    await _whileAttended(() async {
      if (_canLeavePage && _auth.signedInOnce && await _auth.tryRestoreSilently()) return;
      for (final c in _channels) {
        if (c.failure == SyncFailure.auth) c.retryAt = _now; // 別のタブで連携を更新したかもしれない
      }
      await _runDue();
    });
  }

  /// 戻ってきたら画面ロックが掛かった。連携の期限が切れていれば、解除を待たずに更新する
  /// 💡 更新はページごと移動して、戻るとまたロックから始まる。解除した後に移動すると、パスワードを 2 回入れることになる
  Future<void> returnedLocked() async {
    if (_started && _canLeavePage && _auth.signedInOnce) await _auth.tryRestoreSilently();
  }

  /// 日付が変わった（表示中の 0 時・日をまたいで戻ったとき）。給料日・残高不足のカレンダーの予定を見直す
  Future<void> dayChanged() async {
    if (_started && !_session.stoppedForOtherTab) await _syncCalendar();
  }

  /// 本人が「今すぐ更新」「再試行」を押した。⚠️ 連携の更新（ポップアップ）は、押した操作の中で済ませてから呼ぶ
  Future<void> syncNow() async {
    for (final c in _channels) {
      c.reset();
    }
    await _whileAttended(_syncAll);
  }

  void _onNetwork() {
    _online = _network.online;
    if (_online) {
      // つながったら、通信の失敗で待っていたものをすぐ試す
      for (final c in _channels) {
        if (c.failure == SyncFailure.network) c.retryAt = _now;
      }
      if (_calendarWaiting) unawaited(_syncCalendar());
    }
    _publish();
    _schedule();
  }

  // 連携した・更新した・解除した（設定・メールの画面・この端末で初めて連携したとき）
  void _onLink() {
    for (final c in _channels) {
      if (c.failure == SyncFailure.auth) c.retryAt = _now;
    }
    _publish();
    _schedule();
  }

  void _onEditing() {
    if (!_editing.active && _waitingForEditing && _canRun) unawaited(_unattendedly(() => _run(_driveChannel)));
  }

  // 💡 家計データが変わった（リビジョンが上がった）ときだけ。保存の状態・鍵だけの知らせでは動かない
  void _onChanged() {
    if (_driveEnabled) {
      _send?.cancel();
      _send = Timer(sendDelay, _sendIfChanged);
    }
    if (_session.store.state.calendarAutoSync) {
      _calendar?.cancel();
      _calendar = Timer(calendarDelay, () => unawaited(_syncShortfalls()));
    }
    _publish();
  }

  // 自動で動けない状態から戻った（「このタブで続ける」など）。止まっている間に外したタイマーを掛け直す
  void _onSession() {
    if (_canRun && !_watching) _schedule();
  }

  // 💡 取り込みでもリビジョンは上がるが、送るものは無い（同期の繰り返しにしない）
  void _sendIfChanged() {
    _send = null;
    if (!_started || !_online || _session.stoppedForOtherTab || !_driveEnabled || !_drive.hasUnsent(_session)) return _publish();
    // 失敗して待っている間・連携の更新が要る間は、その再試行に任せる（変更のたびに繰り返さない）
    if (_driveChannel.failure != null) return;
    unawaited(_unattendedly(() => _run(_driveChannel, again: true)));
  }

  // ════════════════ 実行 ════════════════

  Future<void> _whileAttended(Future<void> Function() body) async {
    _attended++;
    try {
      await body();
    } finally {
      _attended--;
    }
  }

  Future<void> _unattendedly(Future<void> Function() body) async {
    _unattended++;
    try {
      await body();
    } finally {
      _unattended--;
    }
  }

  Future<void> _syncAll() => _inOrder(_channels, force: true);

  /// 期限の来たものを動かす
  Future<void> _runDue() =>
      _inOrder([for (final c in _channels) if (_dueAt(c) case final due? when !due.isAfter(_now)) c]);

  // 💡 一緒に始めるときは、ドライブが先（取り込んだ後の中身にメールを反映する）。
  //   先に始まっているものは待たない（メールの取得が長引いても、ドライブの確認は止めない）
  Future<void> _inOrder(List<_Channel> channels, {bool force = false}) async {
    _queued.addAll(channels);
    for (final c in channels) {
      _queued.remove(c);
      if (_auth.isRedirecting || !_isEnabled(c)) continue; // 移動の途中なら、このあとページが切り替わる
      if (force || _canRun) await _run(c);
    }
    _schedule();
  }

  /// 次に動かす時刻。動かさないなら null
  DateTime? _dueAt(_Channel c) {
    if (!_isEnabled(c) || c.current != null || _queued.contains(c)) return null;
    // 💡 どちらも、時計が巻き戻っていたら、待たずに確認する
    if (c.retryAt case final at?) return at.isAfter(_now.add(longestRetry * 1.2)) ? _now : at;
    if (c.failure == SyncFailure.auth) return null;
    final last = c.attemptedAt;
    return last == null || last.isAfter(_now) ? _now : last.add(c.every);
  }

  void _schedule() {
    _next?.cancel();
    _watching = _canRun;
    if (!_watching) return;
    final dues = [for (final c in _channels) ?_dueAt(c)];
    if (dues.isEmpty) return;
    final wait = dues.reduce((a, b) => a.isBefore(b) ? a : b).difference(_now);
    _next = Timer(wait.isNegative ? Duration.zero : wait, () => unawaited(_unattendedly(_runDue)));
  }

  /// [c] を動かす。動いていれば、それが終わるのを待つ（[again]: 終わってからもう一度）
  Future<void> _run(_Channel c, {bool again = false}) {
    if (c.current case final running?) {
      c.again |= again;
      return running;
    }
    final run = c.current = _loop(c).whenComplete(() {
      c.current = null;
      _publish();
      _schedule();
    });
    _publish();
    _schedule(); // 長引いている間も、もう片方の定期の確認を続ける
    return run;
  }

  Future<void> _loop(_Channel c) async {
    do {
      c
        ..again = false
        ..attemptedAt = _now
        ..retryAt = null;
      try {
        await c.job();
      } catch (e) {
        _failed(c, classifySyncError('$e'), '$e');
      }
    } while (c.again && _started && _online && c.failure == null);
  }

  Future<void> _syncDrive() async {
    // 判定してから動く間に変わることがあるので、判定からやり直す（続けて起きても 3 回まで。あとは次の確認で）
    for (var i = 0; i < 3; i++) {
      final r = await _drive.check(_session);
      switch (r.state) {
        case DriveSyncState.noRemote || DriveSyncState.localNewer:
          final sent = await _drive.pushNow(_session);
          if (sent.state case DriveSyncState.remoteNewer || DriveSyncState.localNewer) continue;
          return;
        case DriveSyncState.remoteNewer:
          if (_editing.active) {
            _waitingForEditing = true;
            _driveChannel.reset(); // 確認はできた（前の失敗を出したままにしない）
            return;
          }
          final taken = await _drive.pullNow(_session, basedOn: r);
          if (taken.state == DriveSyncState.localChangedSinceCheck) continue;
          return;
        default:
          return;
      }
    }
  }

  Future<void> _syncCalendar() async {
    _calendarWaiting = !_online;
    if (!_online) return;
    await _session.calendarExport.syncPaydays();
    await _session.calendarExport.syncShortfalls();
  }

  // ⚠️ つながっていないときに動かすと、置けなかった・消せなかった予定が、次にデータが変わるまでそのままになる
  Future<void> _syncShortfalls() async {
    if (_online) return _session.calendarExport.syncShortfalls();
    _calendarWaiting = true;
  }

  // ════════════════ 結果 ════════════════
  // 💡 設定の画面などから本人が動かした結果も、同じところに届く

  void _onGmailResult() {
    final r = _gmail.results.last!;
    final c = _gmailChannel;
    if (r.restoringAuth) return; // ページを移動する途中（結果ではない）
    if (r.needsPermission) return _failed(c, SyncFailure.auth, r.message);
    if (r.error case final error?) return _failed(c, classifySyncError(error), r.message);
    if (r.skipped) return _failed(c, SyncFailure.incomplete, r.message, count: r.missed);
    // 明細は反映できたが、入金のお知らせなどが取れなかった → 「最新」とは言わない。次の定期の確認でまた取る
    if (r.partial) return _failed(c, SyncFailure.incomplete, r.partialWarnings.join('\n'), retry: false);
    _succeeded(c, count: r.added + r.removed);
  }

  void _onDriveResult() {
    final r = _drive.results.last!;
    final c = _driveChannel;
    _choice = r.state == DriveSyncState.conflict ? r : null;
    if (r.state != DriveSyncState.remoteNewer) _waitingForEditing = false;
    switch (r.state) {
      case DriveSyncState.restoringAuth:
        break;
      case DriveSyncState.notSignedIn:
        _failed(c, SyncFailure.auth, r.message);
      case DriveSyncState.error:
        _failed(c, classifySyncError(r.error ?? ''), r.message);
      case DriveSyncState.upToDate when r.unverified: // 送れたが、重ならなかったかは次の確認で分かる。まだ「最新」と言わない
        c
          ..reset()
          ..unverified = true;
        _publish();
      case DriveSyncState.upToDate:
        _succeeded(c);
      case DriveSyncState.conflict: // 通信はできている。選ぶまで「最新」とは言わない
        c.reset();
        _log(c, LogResult.conflict);
        _publish();
      case DriveSyncState.noRemote ||
            DriveSyncState.localNewer ||
            DriveSyncState.remoteNewer ||
            DriveSyncState.localChangedSinceCheck: // このあと、送る・取り込む
        break;
    }
  }

  void _succeeded(_Channel c, {int count = 0}) {
    c
      ..reset()
      ..succeededAt = _now;
    _log(c, LogResult.ok, count: count);
    _publish();
  }

  void _log(_Channel c, LogResult result, {int count = 0}) =>
      _session.eventLog.add(identical(c, _driveChannel) ? LogKind.drive : LogKind.mail, result, count: count);

  void _failed(_Channel c, SyncFailure failure, String message, {bool retry = true, int count = 0}) {
    c
      ..failure = failure
      ..message = message
      ..failures += 1
      ..retryAt = failure == SyncFailure.auth || !retry ? null : _now.add(_retryAfter(failure, c.failures));
    _log(
      c,
      switch (failure) {
        SyncFailure.auth => LogResult.auth,
        SyncFailure.network => LogResult.network,
        SyncFailure.busy => LogResult.busy,
        SyncFailure.incomplete => LogResult.incomplete,
        SyncFailure.other => LogResult.other,
      },
      count: count,
    );
    _publish();
    _schedule();
  }

  // 1 分 → 2 → 4 → … 最大 30 分。複数の端末が同時に再試行しないように、±20% ずらす
  Duration _retryAfter(SyncFailure failure, int failures) {
    final first = failure == SyncFailure.busy ? firstRetryWhenBusy : firstRetry;
    final wait = first * pow(2, min(failures - 1, 10)).toInt();
    return (wait > longestRetry ? longestRetry : wait) * (0.8 + _random.nextDouble() * 0.4);
  }

  void _publish() {
    ChannelStatus of(_Channel c) => ChannelStatus(
          enabled: _isEnabled(c),
          running: c.current != null,
          succeededAt: c.succeededAt,
          failure: c.failure,
          message: c.message,
          retryAt: c.retryAt,
          unverified: c.unverified,
        );
    _status.value = SyncStatus(
      online: _online,
      gmail: of(_gmailChannel),
      drive: of(_driveChannel),
      choice: _driveEnabled ? _choice : null,
      waitingForEditing: _waitingForEditing,
      unsent: _driveEnabled && _session.isLoaded && _drive.hasUnsent(_session),
    );
  }
}

/// メール・ドライブのどちらか
class _Channel {
  _Channel(this.every, this.job);
  final Duration every;
  final Future<void> Function() job;

  Future<void>? current; // 動いている途中
  bool again = false;
  DateTime? attemptedAt, succeededAt, retryAt;
  int failures = 0;
  SyncFailure? failure;
  String? message;
  bool unverified = false; // 送ったあとの確認がまだ

  /// 失敗の記録を消す（成功した・本人がやり直した）
  void reset() {
    failures = 0;
    failure = null;
    message = null;
    retryAt = null;
    unverified = false;
  }
}
