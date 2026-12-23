// 💡 端末をまたいでデータを持ち回るための、Googleドライブ同期。
//   保存先は Drive の「アプリ専用フォルダ(appDataFolder)」。ユーザーのDrive上では
//   見えない領域で、このアプリが作ったファイルしか読み書きできない。
//
//   ⚠️ 家計データなので「新しい方で黙って上書き」はしない。
//     どちらも変わっている（＝競合）ときは呼び出し側に判断させる。
import 'dart:async';

import 'package:flutter/foundation.dart' show ValueNotifier, visibleForTesting;

import 'app/household_session.dart';
import 'domain/household/backup_format.dart';
import 'data/services/google/drive_backup_file.dart';
import 'gmail_service.dart';
// 💡 ドライブのファイルの読み書きは lib/data/services/google/drive_backup_file.dart（Phase 4-5）。今までどおり使えるよう再 export する
export 'data/services/google/drive_backup_file.dart';

// 同期の状況
enum DriveSyncState {
  restoringAuth, // 認証を取り直すためページ移動中
  notSignedIn, // 未連携
  noRemote, // ドライブにまだ無い
  upToDate, // 同じ
  localNewer, // こちらが新しい → アップロードすべき
  remoteNewer, // 向こうが新しい → 取り込むべき
  conflict, // 両方変わっている → ユーザーに選ばせる
  localChangedSinceCheck, // 判定のあとにこの端末で変更があった → 取り込まずに止めた
  error,
}

class DriveSyncResult {
  final DriveSyncState state;
  final DriveSnapshot? remote;
  final String? error;
  // 💡 判定したときの「この端末の最終変更時刻」。取り込む直前に変わっていたら、
  //   判定のあとにこの端末で変更があった＝黙って置き換えると消えるので取り込まない。
  final DateTime? localAtCheck;

  const DriveSyncResult(this.state, {this.remote, this.error, this.localAtCheck});

  String get message {
    switch (state) {
      case DriveSyncState.restoringAuth:
        return 'Google連携を復帰しています…';
      case DriveSyncState.notSignedIn:
        return 'Googleとの連携を更新してください（設定→Google連携で「連携し直す」）';
      case DriveSyncState.noRemote:
        return 'ドライブにまだバックアップがありません';
      case DriveSyncState.upToDate:
        return '最新の状態です';
      case DriveSyncState.localNewer:
        return 'この端末の方が新しいです';
      case DriveSyncState.remoteNewer:
        return '別の端末の変更があります';
      case DriveSyncState.conflict:
        return 'この端末と別の端末の両方が変更されています';
      case DriveSyncState.localChangedSinceCheck:
        return 'この端末で変更があったため、取り込みを見送りました（もう一度同期すると選べます）';
      case DriveSyncState.error:
        return describeDriveError(error ?? '');
    }
  }
}

// 💡 どちらが新しいかの判定。データ消失に直結するので純粋関数にして
//   test/drive_sync_test.dart で固めている。
//   - knownRemoteAt: 前回そろえた時点の「ドライブ側の更新時刻」
//   - dataUpdatedAt: この端末でデータが最後に変わった時刻
//   - syncedAt: 最後にドライブとそろえた時刻
DriveSyncState decideSyncState({
  required DateTime remoteUpdatedAt,
  required DateTime? knownRemoteAt,
  required DateTime? dataUpdatedAt,
  required DateTime? syncedAt,
}) {
  // ドライブ側が、前回そろえたときから変わっているか
  final remoteChanged =
      knownRemoteAt == null || remoteUpdatedAt.isAfter(knownRemoteAt);
  // この端末が、前回そろえたときから変わっているか
  final localChanged =
      dataUpdatedAt != null &&
      (syncedAt == null || dataUpdatedAt.isAfter(syncedAt));

  if (remoteChanged && localChanged) return DriveSyncState.conflict;
  if (remoteChanged) return DriveSyncState.remoteNewer;
  if (localChanged) return DriveSyncState.localNewer;
  return DriveSyncState.upToDate;
}

// 💡 同期の失敗は原因が分かれば自分で直せるものが多いので、
//   生のAPIエラーではなく「次に何をすればいいか」を返す。
String describeDriveError(String raw) {
  if (raw.startsWith(_unreadableRemote)) return raw; // ドライブの中身が取り込めない理由（そのまま読める言葉）
  final lower = raw.toLowerCase();
  if (lower.contains('has not been used') || lower.contains('is disabled')) {
    return 'ドライブの利用が有効になっていません。'
        'Google Cloudのプロジェクトで「Google Drive API」を有効にしてください。';
  }
  if (lower.contains('insufficient') ||
      lower.contains('scope') ||
      lower.contains('403')) {
    return 'ドライブへのアクセスが許可されていません。'
        '設定→Google連携で一度「解除」してから連携し直してください。';
  }
  if (lower.contains('401') || lower.contains('unauthorized')) {
    return 'ログインの有効期限が切れています。設定→Google連携で連携し直してください。';
  }
  if (lower.contains('network') || lower.contains('failed to fetch')) {
    return '通信に失敗しました。電波の良い場所でもう一度お試しください。';
  }
  return '同期に失敗: $raw';
}

const String _unreadableRemote = 'ドライブの内容を取り込めません';

// 💡 最後に分かった同期の状態（開いている間だけ。保存しない）。
//   競合・失敗のときは自動保存が止まるので、ホームに出して「選ぶ」「やり直す」を押せるようにする。
//   ⚠️ 以前は自動保存が黙って止まるだけで、競合していることに気づけなかった。
final ValueNotifier<DriveSyncState?> lastDriveSyncState = ValueNotifier(null);

class DriveSync {
  DriveSync._(this._store);
  static final DriveSync instance = DriveSync._(GoogleDriveStore());

  /// テスト用: ドライブの窓口を差し替えた同期
  @visibleForTesting
  factory DriveSync.withStore(DriveStore store) => DriveSync._(store);

  static const String fileName = GoogleDriveStore.fileName;

  final DriveStore _store;

  // ドライブの中身を読む。無ければ null。
  Future<DriveSnapshot?> fetch() => _store.read();

  // 💡 いまの状況を判定する（何もしない）。
  //   「向こうが新しい」「両方変わっている」を区別して、勝手に上書きしないための入口。
  Future<DriveSyncResult> check(HouseholdSession session) async {
    final r = await _check(session);
    lastDriveSyncState.value = r.state;
    return r;
  }

  Future<DriveSyncResult> _check(HouseholdSession session) async {
    // ⚠️ 家計データを読めていない間は、どちらが新しいかを決められない（変更時刻も読めていない）
    if (!session.isLoaded) {
      return const DriveSyncResult(DriveSyncState.error, error: 'この端末の保存データを読み込めていません');
    }
    try {
      // 💡 「連携したことがある」ではなく「いま本当に叩けるか」で判定する。
      final localAt = session.store.state.dataUpdatedAt;
      final access = await _store.ensureAccess();
      if (access == GoogleAccessState.redirecting) {
        return const DriveSyncResult(DriveSyncState.restoringAuth);
      }
      if (access == GoogleAccessState.needsInteraction) {
        return const DriveSyncResult(DriveSyncState.notSignedIn);
      }
      final remote = await _store.withFreshToken(fetch);
      if (remote == null) {
        return DriveSyncResult(DriveSyncState.noRemote, localAtCheck: localAt);
      }
      // ⚠️ 新しい版のアプリが書いた内容は、この版では読めない項目があるかもしれない。取り込まないだけでなく、
      //   この端末の内容で自動的に上書きもしない（判定を「失敗」にして、自動保存を止める）
      if (isNewerBackupFormat(remote.json)) throw newerBackupFormat();

      return DriveSyncResult(
        decideSyncState(
          remoteUpdatedAt: remote.updatedAt,
          knownRemoteAt: session.driveSyncRecord.knownRemoteAt,
          dataUpdatedAt: session.store.state.dataUpdatedAt,
          syncedAt: session.driveSyncRecord.syncedAt,
        ),
        remote: remote,
        localAtCheck: localAt,
      );
    } catch (e) {
      return _failure(e);
    }
  }

  // 💡 失敗の振り分け。トークン拒否はエラー文ではなく「連携の更新」を案内する。
  //   ⚠️ 取り直したトークンまで拒否されたら、捨ててここで止める（繰り返さない）。
  Future<DriveSyncResult> _failure(Object e) async {
    if (e is BackupFormatException) {
      return DriveSyncResult(DriveSyncState.error, error: '$_unreadableRemote。${e.message}');
    }
    if (e is GoogleAuthRejected) {
      return DriveSyncResult(e.state == GoogleAccessState.redirecting
          ? DriveSyncState.restoringAuth
          : DriveSyncState.notSignedIn);
    }
    if (isRejectedTokenError(e)) {
      await _store.invalidateRejectedToken();
      return const DriveSyncResult(DriveSyncState.notSignedIn);
    }
    return DriveSyncResult(DriveSyncState.error, error: e.toString());
  }

  // 💡 何が起きているのかを端末の画面で確認するための説明文。
  //   「ログインしたのにデータが出ない」の原因（未連携／Drive未有効／
  //   そもそもドライブに何も無い）を切り分けられるようにする。
  Future<String> diagnose(HouseholdSession session) async {
    final sb = StringBuffer();
    final signedIn = await GmailService.instance.hasGmailAccess();
    sb.writeln('Google連携: ${signedIn ? 'OK' : '未連携'}');
    sb.writeln('────── 連携の内訳 ──────');
    sb.write(await GmailService.instance.authDiagnostics());
    sb.writeln('────────────');
    sb.writeln('この端末: ${session.deviceLabel}');
    sb.writeln('同期の設定: ${session.driveSyncRecord.enabled ? 'ON' : 'OFF'}');
    sb.writeln('この端末の最終変更: ${_fmt(session.store.state.dataUpdatedAt)}');
    sb.writeln('最後にそろえた時刻: ${_fmt(session.driveSyncRecord.syncedAt)}');
    sb.writeln('────────────');

    if (!signedIn) {
      sb.writeln('→ まず「連携する」を押してください。');
      return sb.toString();
    }
    try {
      final remote = await fetch();
      if (remote == null) {
        sb.writeln('ドライブ: まだ何も置かれていません');
        sb.writeln('→ データがある端末で同期をONにして、先にアップロードしてください。');
      } else {
        sb.writeln('ドライブ: あり');
        sb.writeln('  書き込んだ端末: ${remote.device}');
        sb.writeln('  更新時刻: ${_fmt(remote.updatedAt)}');
        sb.writeln('  データ量: ${remote.json.length} 文字');
        final r = await check(session);
        sb.writeln('判定: ${r.message}');
      }
    } catch (e) {
      sb.writeln('ドライブの確認に失敗しました');
      sb.writeln(describeDriveError(e.toString()));
    }
    return sb.toString();
  }

  static String _fmt(DateTime? d) =>
      d == null ? '—' : d.toLocal().toString().substring(0, 16);

  // こちらの内容でドライブを更新する
  // ⚠️ 「送ったデータ」に対応するこの端末の状態だけを同期済みにする。
  //   書き出すのと同じ瞬間に「この端末の最終変更時刻」と送信時刻を控え、成功したらその値で記録する。
  //   以前は送信の途中（認証の取り直し・通信待ち）で時刻を取っていたため、その間の変更が
  //   送られていないのに同期済み扱いになり、次の自動保存で上がらなかった（B7）。
  Future<DriveSyncResult> pushNow(HouseholdSession session) async {
    // ⚠️ 端末の保存が整っていない可能性がある間は、ドライブの正常なコピーを上書きしない
    //   （自動の保存・「この端末の内容で上書き」・競合で「この端末を残す」のすべてがここを通る）。
    //   取り込み（pullNow）と診断は使える。
    // ⚠️ 取り込み中は上げない（保存が終わる前の中身を送らない）。終わったあとの変更通知で自動保存がまた予約される
    if (session.dataLocked) {
      return DriveSyncResult(DriveSyncState.error,
          error: '${session.dataLockLabel}。終わってから、もう一度ドライブへ保存してください');
    }
    if (session.uploadsBlocked) {
      return const DriveSyncResult(DriveSyncState.error,
          error: 'この端末の保存データが整っていないため、ドライブへの保存を止めています。'
              'ドライブから取り込み直すか、保存をやり直してください');
    }
    try {
      final sentAt = session.store.issueStamp();
      final localAt = session.store.state.dataUpdatedAt ?? sentAt;
      final json = session.exportJson();
      await _store.withFreshToken(
        () => _store.write(updatedAt: sentAt, device: session.deviceLabel, dataJson: json),
      );
      await session.driveSyncRecord.markSynced(localAt: localAt, remoteAt: sentAt);
      lastDriveSyncState.value = DriveSyncState.upToDate;
      return const DriveSyncResult(DriveSyncState.upToDate);
    } catch (e) {
      return _failure(e);
    }
  }

  // ドライブの内容をこの端末へ取り込む
  // 💡 basedOn: 判定（check）の結果を元に取り込むとき。判定のあとにこの端末で変更があれば
  //   取り込まずに止める（置き換えでその変更が消えるため）。利用者が「置き換える」を
  //   明示的に選んだときは渡さない。
  // ⚠️ 取り込みの保存まで成功したときだけ同期済みにする（保存に失敗したらエラーを返す）。
  Future<DriveSyncResult> pullNow(
    HouseholdSession session, {
    DriveSnapshot? snapshot,
    DriveSyncResult? basedOn,
  }) async {
    // 💡 取得 → 判定 → 取り込み → 同期済みの記録 を、1 つの鍵の中で行う（その間は家計データの変更を断る）。
    //   ⚠️ 取得を待っている間の編集も、取り込みで置き換わって消える。だから取得の前から止める。
    //   もう取り込み中なら（二重の取り込み）、DataLockedException で断る。
    try {
      return await session.runWithDataLock('ドライブから取り込んでいます', (lock) async {
        final remote = snapshot ?? await _store.withFreshToken(fetch);
        if (remote == null) return const DriveSyncResult(DriveSyncState.noRemote);
        if (basedOn != null && session.store.state.dataUpdatedAt != basedOn.localAtCheck) {
          return DriveSyncResult(DriveSyncState.localChangedSinceCheck, remote: remote);
        }
        // 💡 同期済みにするのは「取り込みを始めた時点」まで（鍵を持っているので、その後の編集は無い。
        //   念のため、鍵を外したあとの編集の時刻は必ずこれより後になる＝未同期として残る）
        final importStartedAt = session.store.issueStamp();
        await session.importFromDrive(remote.json, lock: lock);
        await session.driveSyncRecord.markSynced(localAt: importStartedAt, remoteAt: remote.updatedAt);
        lastDriveSyncState.value = DriveSyncState.upToDate;
        return DriveSyncResult(DriveSyncState.upToDate, remote: remote);
      });
    } catch (e) {
      return _failure(e);
    }
  }
}
