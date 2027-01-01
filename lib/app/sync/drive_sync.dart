// 💡 端末をまたいでデータを持ち回るための、Googleドライブ同期。
//   保存先は Drive の「アプリ専用フォルダ(appDataFolder)」。ユーザーのDrive上では
//   見えない領域で、このアプリが作ったファイルしか読み書きできない。
//
//   ⚠️ 家計データなので「新しい方で黙って上書き」はしない。
//     どちらも変わっている（＝競合）ときは呼び出し側に判断させる。
//
//   💡 Phase 6b（設計 docs/architecture-plan.md §15 S3）: どちらが変わったかを、時刻ではなく次の 3 つで決める。
//     ・ドライブの版の ID（前にそろえた版と同じなら、中身を落とさない）
//     ・系譜（この端末の保存を見ていない版が最新なら、途中の変更を上書きしている＝黙って取り込まない）
//     ・中身のハッシュ（そろえたときから変わったか）
//     さらに、書く直前に版を確かめ、書いた直後に「間に別の端末の保存が挟まっていないか」を確かめる
import 'dart:async';
import 'dart:convert';
import 'dart:math' show max;

import 'package:flutter/foundation.dart' show visibleForTesting;

import '../event_log.dart';
import '../household_session.dart';
import '../../data/services/content_hash.dart';
import '../../data/services/google/drive_backup_file.dart';
import '../../data/stores/household_store.dart' show DataLock, TabTakenOverException;
import '../../domain/household/backup_format.dart';
import '../../domain/household/kept_records.dart' show withoutKeptRecords;
import '../../domain/sync/drive_lineage.dart';
import '../../gmail_service.dart';
import 'sync_results.dart';
// 💡 ドライブのファイルの読み書きは lib/data/services/google/drive_backup_file.dart（Phase 4-5）。今までどおり使えるよう再 export する
export '../../data/services/google/drive_backup_file.dart';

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

  /// ドライブ側の中身（読んだときだけ）。競合なら、この端末の内容と比べて選ぶ相手
  final DriveSnapshot? remote;
  final String? error;
  // 💡 判定したときの「この端末の最終変更時刻」。取り込む直前に変わっていたら、
  //   判定のあとにこの端末で変更があった＝黙って置き換えると消えるので取り込まない。
  final DateTime? localAtCheck;

  /// 判定したときの、ドライブの最新の版（[remote] は、気づかずに上書きした過去の版・もう 1 つのファイルのこともある）
  final DriveHead? head;

  /// 保存はできたが、別の端末の保存と重ならなかったかをまだ確かめられていない（次の確認でやり直す）
  final bool unverified;

  const DriveSyncResult(this.state, {this.remote, this.error, this.localAtCheck, this.head, this.unverified = false});

  String get message {
    switch (state) {
      case DriveSyncState.restoringAuth:
        return 'Google連携を復帰しています…';
      case DriveSyncState.notSignedIn:
        return 'Googleとの連携を更新してください（設定→Google連携で「連携し直す」）';
      case DriveSyncState.noRemote:
        return 'ドライブにまだバックアップがありません';
      case DriveSyncState.upToDate:
        return unverified ? 'ドライブへ保存しました（ほかの端末の保存と重ならなかったかは、次の確認で確かめます）' : '最新の状態です';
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

// 💡 両側が変わったかどうかからの判定。データ消失に直結するので純粋関数にして test/drive_sync_test.dart で固めている。
//   - remoteSawUs: 向こうの版が、この端末の知っている保存を全部見たうえで書かれたか（見ていなければ、途中の変更を上書きしている）
DriveSyncState decideByChange({required bool remoteChanged, required bool remoteSawUs, required bool localChanged}) {
  if (remoteChanged) return localChanged || !remoteSawUs ? DriveSyncState.conflict : DriveSyncState.remoteNewer;
  return localChanged ? DriveSyncState.localNewer : DriveSyncState.upToDate;
}

// 💡 この端末が変わったかを時刻で決める。中身のハッシュが無い（以前の版のアプリの記録しか無い端末の、最初の 1 回）ときだけに使う。
//   - dataUpdatedAt: この端末でデータが最後に変わった時刻
//   - syncedAt: 最後にドライブとそろえた時刻
@visibleForTesting
bool changedByTime({required DateTime? dataUpdatedAt, required DateTime? syncedAt}) =>
    dataUpdatedAt != null && (syncedAt == null || dataUpdatedAt.isAfter(syncedAt));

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

class DriveSync {
  DriveSync._(this._store);

  /// ⚠️ アプリでは 1 つだけ作る（driveSyncProvider）。2 つ作ると、確認・保存・取り込みの列が分かれる
  factory DriveSync() => DriveSync._(GoogleDriveStore());

  /// テスト用: ドライブの窓口を差し替えた同期
  @visibleForTesting
  factory DriveSync.withStore(DriveStore store) => DriveSync._(store);

  static const String fileName = GoogleDriveStore.fileName;

  final DriveStore _store;

  /// 確認・保存・取り込みの結果（失敗も。自動・手動のどちらでも）。
  /// ⚠️ 競合・失敗のときは自動の保存が止まる。以前は黙って止まるだけで、競合していることに気づけなかったので、
  ///   ここから画面の状態を作る（SyncCoordinator）
  final SyncResults<DriveSyncResult> results = SyncResults();

  /// まだドライブへ送っていない、この端末の変更があるか（中身で見る。取り込んだだけなら無い）
  bool hasUnsent(HouseholdSession session) => _localChanged(session);

  // 💡 読んだ中身（版ごと）。競合のまま選ばれるのを待っている間、確認のたびに全部を落とさないため。直近の 1 つだけ
  DriveSnapshot? _lastRead;

  // 💡 確認・保存・取り込みは 1 つずつ行う（同期の記録を書く順番が入れ替わらないように）。
  //   断る理由の確認（取り込み中など）は、並ぶ前に行う
  Future<void> _queue = Future.value();
  Future<T> _oneAtATime<T>(Future<T> Function() run) {
    final result = _queue.then((_) => run());
    _queue = result.then((_) {}, onError: (_) {});
    return result;
  }

  // 💡 いまの状況を判定する（家計データには触らない）。
  //   「向こうが新しい」「両方変わっている」を区別して、勝手に上書きしないための入口。
  Future<DriveSyncResult> check(HouseholdSession session) => _oneAtATime(() async {
        final r = await _check(session);
        results.add(r);
        return r;
      });

  Future<DriveSyncResult> _check(HouseholdSession session) async {
    // ⚠️ 家計データを読めていない間は、どちらが新しいかを決められない（変更時刻も読めていない）
    if (!session.isLoaded) {
      return const DriveSyncResult(DriveSyncState.error, error: 'この端末の保存データを読み込めていません');
    }
    if (_stoppedReason(session) case final reason?) return DriveSyncResult(DriveSyncState.error, error: reason);
    try {
      // 💡 「連携したことがある」ではなく「いま本当に叩けるか」で判定する。
      final access = await _store.ensureAccess();
      if (access == GoogleAccessState.redirecting) {
        return const DriveSyncResult(DriveSyncState.restoringAuth);
      }
      if (access == GoogleAccessState.needsInteraction) {
        return const DriveSyncResult(DriveSyncState.notSignedIn);
      }
      return await _store.withFreshToken(() => _judge(session));
    } catch (e) {
      return _failure(e);
    }
  }

  // ⚠️ 別のタブが引き受けている間は、同期の記録も書かない（端末の保存は全部のタブで共有）
  static String? _stoppedReason(HouseholdSession session) =>
      session.stoppedForOtherTab ? HouseholdSession.kOtherTabMessage : null;

  // ════════════════ 判定 ════════════════

  Future<DriveSyncResult> _judge(HouseholdSession session) async {
    final record = session.driveSyncRecord;
    final localAt = session.store.state.dataUpdatedAt;
    final heads = await _store.heads();
    final head = heads.firstOrNull;
    if (head == null) return DriveSyncResult(DriveSyncState.noRemote, localAtCheck: localAt);

    DriveSnapshot? remote;
    var sawUs = true;
    String? sentHash; // 結果を受け取れなかった保存が、向こうの版に入っていたとき、その中身
    var remoteChanged = !_isBase(record.base, head);
    if (remoteChanged) {
      remote = await _readHead(head);
      if (remote == null) return DriveSyncResult(DriveSyncState.noRemote, localAtCheck: localAt); // 読む間に消えた
      // ⚠️ 新しい版のアプリが書いた内容は、この版では読めない項目があるかもしれない。取り込まないだけでなく、
      //   この端末の内容で自動的に上書きもしない（判定を「失敗」にして、自動保存を止める）
      if (isNewerBackupFormat(remote.json)) throw newerBackupFormat();
      final lineage = DriveLineage.tryParse(remote.lineage);
      if (_sameAsKnown(session, remote, lineage) case final adopted?) {
        await record.markSynced(localAt: adopted.localAt, remoteAt: remote.updatedAt, base: adopted.base);
        remoteChanged = false;
      } else {
        // 以前の版のアプリは系譜を書かない（見ていたかは分からない）。この端末に変更があるかだけで決める
        sawUs = lineage == null || lineage.covers(record.base.mark);
        if (record.base.sending case final s? when (lineage?.seen[record.base.writer] ?? 0) >= s.seq) sentHash = s.hash;
      }
    }
    final at = remote?.head ?? head;

    await _verify(session);
    if (!remoteChanged) {
      // 気づかずに上書きした別の端末の版・同じ名前の別のファイルがあれば、どちらを残すか選んでもらう
      final other = await _overwritten(session) ?? await _otherFile(session, heads.skip(1));
      if (other != null) {
        return DriveSyncResult(DriveSyncState.conflict, remote: other, localAtCheck: localAt, head: at);
      }
    }
    return DriveSyncResult(
      decideByChange(remoteChanged: remoteChanged, remoteSawUs: sawUs, localChanged: _localChanged(session, since: sentHash)),
      remote: remote,
      localAtCheck: localAt,
      head: at,
      unverified: !remoteChanged && record.base.unverifiedAfter != null,
    );
  }

  static bool _isBase(DriveBase base, DriveHead head) => base.fileId == head.fileId && base.revision == head.revision;

  Future<DriveSnapshot?> _readHead(DriveHead head) async {
    if (_lastRead case final r? when r.head?.fileId == head.fileId && r.head?.revision == head.revision) return r;
    return _lastRead = await _store.read(head.fileId);
  }

  /// 最後にそろえたとき（[since] があれば、そのハッシュの中身）から、この端末の中身が変わったか
  static bool _localChanged(HouseholdSession session, {String? since}) {
    final record = session.driveSyncRecord;
    final hash = since ?? record.base.hash;
    // 💡 ハッシュが無い（以前の版のアプリの記録）・形式の番号が違う（アプリを更新した）ときは、時刻で決める
    if (hash == null || hash.isNotEmpty && !hash.startsWith(HouseholdSession.kContentHashPrefix)) {
      return changedByTime(dataUpdatedAt: session.store.state.dataUpdatedAt, syncedAt: record.syncedAt);
    }
    return hash != session.contentHash();
  }

  /// 知らない版だが、取り込むまでもなくこの端末とそろっている場合の、新しい記録。そうでなければ null
  static ({DriveBase base, DateTime localAt})? _sameAsKnown(
      HouseholdSession session, DriveSnapshot remote, DriveLineage? lineage) {
    final record = session.driveSyncRecord;
    final base = record.base;
    DriveBase adopt(String? hash, {String? writtenAfter}) => base.copyWith(
          fileId: remote.head!.fileId,
          revision: remote.head!.revision,
          seen: seenAfter(base.seen, lineage, remote.head!.revision),
          mark: markOf(lineage, remote.head!.revision),
          hash: () => hash,
          sending: () => null,
          unverifiedAfter: () => writtenAfter,
        );
    // ① 送ったが結果を受け取れなかった、この端末の保存
    if (base.sending case final sending? when lineage?.writer == base.writer && lineage?.seq == sending.seq) {
      return (base: adopt(sending.hash, writtenAfter: sending.after), localAt: sending.localAt);
    }
    // ② 中身が同じ（同期の記録を書く前に終わった・両方の端末で同じ変更をした）
    if (_hashOf(remote) == session.contentHash()) {
      return (base: adopt(session.contentHash()), localAt: session.store.state.dataUpdatedAt ?? session.store.issueStamp());
    }
    // ③ 以前の版のアプリの記録で、前にそろえたときの内容のまま（版の ID を覚えるだけ。この端末の変更は時刻で決めて、印にする）
    if (base.revision == null && (record.knownRemoteAt?.isAtSameMomentAs(remote.updatedAt) ?? false)) {
      return (
        base: adopt(_localChanged(session) ? '' : session.contentHash()),
        localAt: record.syncedAt ?? session.store.issueStamp(),
      );
    }
    return null;
  }

  /// ドライブの中身のハッシュ。読めなければ null
  static String? _hashOf(DriveSnapshot remote) {
    try {
      return '${HouseholdSession.kContentHashPrefix}${contentHashOf(withoutKeptRecords(jsonDecode(remote.json) as Map<String, dynamic>))}';
    } catch (_) {
      return null;
    }
  }

  // ════════════════ 書いた後の確認 ════════════════

  // 💡 ドライブの API には「この版のままなら書く」という条件が無い。書く直前に版を確かめても、書くまでの数百ミリ秒の間に
  //   別の端末が書くことは防げないので、書いた後に「自分の版の 1 つ前が、元にした版か」を見る。違えば、間の版を上書きしている。
  static const int _maxBetween = 20;

  Future<void> _verify(HouseholdSession session) async {
    final record = session.driveSyncRecord;
    final base = record.base;
    final expected = base.unverifiedAfter;
    if (expected == null) return;
    // 💡 版の ID を取れない環境では、一覧と照らせないので確かめようがない（確認を終える）
    if (!isDriveRevisionId(base.revision!) || !isDriveRevisionId(expected)) {
      return record.saveBase(base.copyWith(unverifiedAfter: () => null));
    }
    final ids = await _store.revisions(base.fileId!);
    if (ids == null) return; // 確かめられなかった（次の確認でやり直す）
    final mine = ids.indexOf(base.revision!);
    if (mine < 0) return; // 書いたばかりの版がまだ一覧に出ていない（次の確認で見る）
    // 元にした版と自分の版の間に挟まった版（新しい順）。1 つ前が元にした版なら空
    // 💡 元にした版がもう無い（保存期間が過ぎて消えた）ときに、過去の版を全部は読まない
    final between = ids.sublist(max(ids.indexOf(expected) + 1, mine - _maxBetween), mine).reversed;
    DriveRevisionRef? overwritten;
    for (final before in between) {
      // ⚠️ 過去の版の中身は、「残す」（Keep Forever）にした版しか取れない（Google の決まり）。先に残してから読む。選ぶまで消えない役目も兼ねる
      final DriveSnapshot? other;
      try {
        await _store.keepRevision(base.fileId!, before, keep: true);
        other = await _store.readRevision(base.fileId!, before);
      } catch (e) {
        if (isRejectedTokenError(e) || e is GoogleAuthRejected) rethrow;
        return; // 確かめられなかった（同期そのものは止めない。次の確認でやり直す）
      }
      if (other != null && !_alreadySeen(base, other)) {
        overwritten = DriveRevisionRef(fileId: base.fileId!, revision: before);
        break;
      }
      await _store.keepRevision(base.fileId!, before, keep: false);
    }
    await record.saveBase(base.copyWith(
        unverifiedAfter: () => null, overwritten: overwritten == null ? null : () => overwritten));
  }

  /// その版の中身を、もう見ている・いまの中身と同じか（選んでもらう必要がない）
  static bool _alreadySeen(DriveBase base, DriveSnapshot other) {
    final lineage = DriveLineage.tryParse(other.lineage);
    final mark = markOf(lineage, other.head!.revision);
    if (lineage?.writer == base.writer || mark.entries.every((e) => (base.seen[e.key] ?? 0) >= e.value)) return true;
    return base.hash != null && _hashOf(other) == base.hash;
  }

  Future<DriveSnapshot?> _overwritten(HouseholdSession session) async {
    final record = session.driveSyncRecord;
    final ref = record.base.overwritten;
    if (ref == null) return null;
    final last = _lastRead?.head;
    final snapshot = last?.fileId == ref.fileId && last?.revision == ref.revision
        ? _lastRead
        : await _store.readRevision(ref.fileId, ref.revision);
    // ⚠️ もう残っていない（通常は 30 日で消える）なら、選びようがない。
    // 💡 その後に取り込んだ版が、上書きされた版も見たうえで書かれていれば、もう選ばなくてよい
    if (snapshot == null || _alreadySeen(record.base, snapshot)) {
      await record.saveBase(record.base.copyWith(overwritten: () => null));
      await _store.keepRevision(ref.fileId, ref.revision, keep: false);
      return null;
    }
    return _lastRead = snapshot;
  }

  // 💡 2 台が同時に作ると、同じ名前のファイルが 2 つできる。正本はいちばん先に作られたもの。もう 1 つに知らない中身があれば選んでもらう。
  //   ⚠️ 自動では消さない
  Future<DriveSnapshot?> _otherFile(HouseholdSession session, Iterable<DriveHead> others) async {
    final record = session.driveSyncRecord;
    for (final o in others) {
      if (record.base.settledFiles[o.fileId] == o.revision) continue;
      final snapshot = await _readHead(o);
      if (snapshot == null) continue;
      if (!_alreadySeen(record.base, snapshot)) return snapshot;
      await record.saveBase(record.base.copyWith(settledFiles: {...record.base.settledFiles, o.fileId: o.revision}));
    }
    return null;
  }

  // 💡 失敗の振り分け。トークン拒否はエラー文ではなく「連携の更新」を案内する。
  //   ⚠️ 取り直したトークンまで拒否されたら、捨ててここで止める（繰り返さない）。
  Future<DriveSyncResult> _failure(Object e) async {
    if (e is BackupFormatException) {
      return DriveSyncResult(DriveSyncState.error, error: '$_unreadableRemote。${e.message}');
    }
    if (e is FormatException) {
      return const DriveSyncResult(DriveSyncState.error, error: '$_unreadableRemote。ファイルの中身が壊れています');
    }
    if (e is TabTakenOverException) return const DriveSyncResult(DriveSyncState.error, error: HouseholdSession.kOtherTabMessage);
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
      final heads = await _store.heads();
      final remote = heads.isEmpty ? null : await _readHead(heads.first);
      if (remote == null) {
        sb.writeln('ドライブ: まだ何も置かれていません');
        sb.writeln('→ データがある端末で同期をONにして、先にアップロードしてください。');
      } else {
        sb.writeln('ドライブ: あり${heads.length > 1 ? '（同じ名前のファイルが ${heads.length} 個）' : ''}');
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

  // ════════════════ 保存（この端末 → ドライブ） ════════════════

  // こちらの内容でドライブを更新する。
  // 💡 ふだん（自動の保存）は、もう一度判定して「この端末だけが変わった」ときだけ書く。そうでなければ判定をそのまま返す。
  //   [over]: 競合を見て「この端末を残す」を選んだとき、その判定。見た後にドライブが変わっていたら書かずに判定を返す。
  //   [force]: 設定の「この端末の内容で上書きする」（ドライブに何があっても書く。読めない中身でも直せるように）
  // ⚠️ 「送ったデータ」に対応するこの端末の状態だけを同期済みにする。
  //   書き出すのと同じ瞬間に「この端末の最終変更時刻」と送信時刻を控え、成功したらその値で記録する。
  //   以前は送信の途中（認証の取り直し・通信待ち）で時刻を取っていたため、その間の変更が
  //   送られていないのに同期済み扱いになり、次の自動保存で上がらなかった（B7）。
  Future<DriveSyncResult> pushNow(HouseholdSession session, {DriveSyncResult? over, bool force = false}) async {
    Future<DriveSyncResult> run() async {
      if (_notSendable(session) case final reason?) return DriveSyncResult(DriveSyncState.error, error: reason);
      try {
        return await _store.withFreshToken(() => _push(session, over: over, force: force));
      } catch (e) {
        return _failure(e);
      }
    }

    // 断る理由があれば、並ばずに返す
    final r = _notSendable(session) == null ? await _oneAtATime(run) : await run();
    results.add(r);
    return r;
  }

  // ⚠️ 端末の保存が整っていない可能性がある間は、ドライブの正常なコピーを上書きしない
  //   （自動の保存・「この端末の内容で上書き」・競合で「この端末を残す」のすべてがここを通る）。
  //   取り込み（pullNow）と診断は使える。
  // ⚠️ 取り込み中は上げない（保存が終わる前の中身を送らない）。終わったあとの変更通知で自動保存がまた予約される
  static String? _notSendable(HouseholdSession session) {
    if (_stoppedReason(session) case final reason?) return reason;
    if (session.dataLocked) return '${session.dataLockLabel}。終わってから、もう一度ドライブへ保存してください';
    if (session.uploadsBlocked) {
      return 'この端末の保存データが整っていないため、ドライブへの保存を止めています。'
          'ドライブから取り込み直すか、保存をやり直してください';
    }
    // ⚠️ この端末に保存できていない変更は送らない。送ると、開き直したときに（変更は消えていて）中身がそろえたときと違うので
    //   「この端末が変わった」と判定し、古い中身でドライブを上書きする
    if (session.store.storageIssue != null) {
      return 'この端末に保存できていない変更があるため、ドライブへの保存を止めています。空き容量を確認して、もう一度保存してください';
    }
    return null;
  }

  Future<DriveSyncResult> _push(HouseholdSession session, {DriveSyncResult? over, required bool force}) async {
    final record = session.driveSyncRecord;
    DriveHead? head;
    var seen = const <String, int>{};
    DriveSnapshot? discarded; // 選ばなかった版（見たうえで上書きする）
    if (force) {
      final heads = await _store.heads();
      head = heads.firstOrNull;
      // 💡 読めなくても続ける（壊れたファイルを、この端末の内容で直せるように）
      try {
        if (head != null && !_isBase(record.base, head)) discarded = await _readHead(head);
      } on FormatException {
        discarded = null;
      } on TypeError {
        discarded = null;
      }
    } else if (over != null) {
      final heads = await _store.heads();
      head = heads.firstOrNull;
      if (head?.fileId != over.head?.fileId || head?.revision != over.head?.revision) return _judge(session);
      discarded = over.remote;
    } else {
      final now = await _judge(session);
      if (now.state != DriveSyncState.localNewer && now.state != DriveSyncState.noRemote) return now;
      head = now.head;
    }
    seen = mergeSeen(record.base.seen, switch (discarded) {
      null => const {},
      final d => seenAfter(const {}, DriveLineage.tryParse(d.lineage), d.head!.revision),
    });

    // ⚠️ 判定の通信を待っている間に、別のタブが引き受けた・取り込みが始まった・この端末に保存できなかった、がありうる。
    //   送る直前に確かめ直す（取り込みの途中の中身・端末に残らない中身を送らない）。
    //   💡 知らせの届いていないタブの引き受けは、下の saveBase が断る（記録を書けなければ送らない）
    await session.store.drain();
    if (_notSendable(session) case final reason?) return DriveSyncResult(DriveSyncState.error, error: reason);

    // 💡 以前の版のアプリは、更新時刻が前より後かだけで「変わった」と判断する。この端末の時計が遅れていても、必ず後の時刻を付ける
    session.store
      ..seedStamp(record.knownRemoteAt)
      ..seedStamp(discarded?.updatedAt);
    // ── ここから書き出しまで、待たない（送る中身と、その時刻・ハッシュ・番号をそろえる） ──
    final base = record.base;
    final sentAt = session.store.issueStamp();
    final localAt = session.store.state.dataUpdatedAt ?? sentAt;
    final hash = session.contentHash();
    final json = session.exportJson();
    final seq = max(base.seq, seen[base.writer] ?? 0) + 1;
    // 💡 前の保存の確認がまだなら、そのときの版から見直す（間に自分の保存を重ねても、上書きした版を見落とさない）
    final after = base.fileId == head?.fileId ? base.unverifiedAfter ?? head?.revision ?? '' : head?.revision ?? '';
    final sentSeen = mergeSeen(seen, {base.writer: seq});
    // 💡 送る前に番号と中身を残す。結果を受け取れなくても（電波が切れた・閉じた）、次の確認で自分の保存だと分かる
    await record.saveBase(base.copyWith(
        seq: seq,
        sending: () => DriveSending(seq: seq, hash: hash, localAt: localAt, after: after)));
    final written = await _store.write(
      head?.fileId,
      DriveSnapshot(
        updatedAt: sentAt,
        device: session.deviceLabel,
        json: json,
        lineage: DriveLineage(writer: base.writer, seq: seq, seen: sentSeen).toJson(),
      ),
    );
    final settled = _settle(base, discarded?.head, written);
    await record.markSynced(
      localAt: localAt,
      remoteAt: sentAt,
      base: settled.copyWith(
        seq: seq,
        fileId: written.fileId,
        revision: written.revision,
        seen: sentSeen,
        mark: {base.writer: seq},
        hash: () => hash,
        sending: () => null,
        unverifiedAfter: () => after,
      ),
    );
    session.eventLog.add(LogKind.driveSend, LogResult.ok);
    await _releaseKept(base, settled);

    // 書いた直後の確認。⚠️ できなくても保存は済んでいる（失敗にしない）。次の判定でやり直す
    try {
      await _verify(session);
    } catch (_) {}
    if (record.base.overwritten != null) return _judge(session);
    return DriveSyncResult(DriveSyncState.upToDate, head: written, unverified: record.base.unverifiedAfter != null);
  }

  /// 選び終わったもの（気づかずに上書きした版・もう 1 つのファイル）を記録から外す
  static DriveBase _settle(DriveBase base, DriveHead? chosen, DriveHead head) {
    if (chosen == null) return base;
    final ref = DriveRevisionRef(fileId: chosen.fileId, revision: chosen.revision);
    return base.copyWith(
      overwritten: base.overwritten == ref ? () => null : null,
      settledFiles: chosen.fileId == head.fileId ? null : {...base.settledFiles, chosen.fileId: chosen.revision},
    );
  }

  Future<void> _releaseKept(DriveBase before, DriveBase after) async {
    if (before.overwritten case final ref? when after.overwritten == null) {
      await _store.keepRevision(ref.fileId, ref.revision, keep: false);
    }
  }

  // ════════════════ 取り込み（ドライブ → この端末） ════════════════

  // ドライブの内容をこの端末へ取り込む
  // 💡 basedOn: 判定（check）の結果を元に取り込むとき。判定のあとにこの端末で変更があれば
  //   取り込まずに止める（置き換えでその変更が消えるため）。
  // 💡 chosen: 競合を見て「ドライブを残す」を選んだとき、その判定（この端末の変更は捨てる）。
  //   どちらも無ければ、いまのドライブの最新を取り込む（設定の「ドライブの内容で置き換える」）
  // ⚠️ 取り込みの保存まで成功したときだけ同期済みにする（保存に失敗したらエラーを返す）。
  Future<DriveSyncResult> pullNow(
    HouseholdSession session, {
    DriveSyncResult? basedOn,
    DriveSyncResult? chosen,
  }) async {
    // 💡 取得 → 判定 → 取り込み → 同期済みの記録 を、1 つの鍵の中で行う（その間は家計データの変更を断る）。
    //   ⚠️ 取得を待っている間の編集も、取り込みで置き換わって消える。だから取得の前から止める。
    //   もう取り込み中なら（二重の取り込み）、DataLockedException で断る。
    try {
      final judged = basedOn ?? chosen;
      final pulled = await session.runWithDataLock('ドライブから取り込んでいます', (lock) => _oneAtATime(() async {
            final remote = judged?.remote ?? await _store.withFreshToken(_fetch);
            if (remote == null) return const DriveSyncResult(DriveSyncState.noRemote);
            // 💡 「ドライブを残す」を選んだときも確かめる（見せた「違うところ」より後の変更は、捨ててよいと言われていない）
            if (judged != null && session.store.state.dataUpdatedAt != judged.localAtCheck) {
              return DriveSyncResult(DriveSyncState.localChangedSinceCheck, remote: remote);
            }
            return _pull(session, remote, head: judged?.head ?? remote.head!, lock: lock);
          }));
      // 💡 取り込んだ中身がドライブの最新と違うなら、すぐ書いてそろえる（同期が OFF なら勝手に上げない）。
      //   ⚠️ 書けなくても、取り込みはできている（次の判定が「この端末の方が新しい」になり、また書く）
      results.add(pulled);
      if (pulled.state == DriveSyncState.upToDate && session.driveSyncRecord.enabled && _localChanged(session)) {
        await pushNow(session);
      }
      return pulled;
    } catch (e) {
      final failed = await _failure(e);
      results.add(failed);
      return failed;
    }
  }

  Future<DriveSnapshot?> _fetch() async {
    final heads = await _store.heads();
    return heads.isEmpty ? null : _readHead(heads.first);
  }

  Future<DriveSyncResult> _pull(HouseholdSession session, DriveSnapshot remote,
      {required DriveHead head, required DataLock lock}) async {
    final record = session.driveSyncRecord;
    // 💡 同期済みにするのは「取り込みを始めた時点」まで（鍵を持っているので、その後の編集は無い。
    //   念のため、鍵を外したあとの編集の時刻は必ずこれより後になる＝未同期として残る）
    final importStartedAt = session.store.issueStamp();
    final keptFields = await session.importFromDrive(remote.json, lock: lock);
    final base = record.base;
    final isHead = remote.head?.fileId == head.fileId && remote.head?.revision == head.revision;
    final settled = _settle(base, isHead ? null : remote.head, head);
    // 💡 取り込んだ中身が、ドライブの最新と違うとき（過去の版・もう 1 つのファイルを選んだ／以前の版のアプリが捨てた項目を戻した）は、
    //   「この端末に変更がある」ことにして、次の保存でドライブへ書く
    final sameAsHead = isHead && !keptFields;
    await record.markSynced(
      localAt: importStartedAt,
      remoteAt: remote.updatedAt,
      base: settled.copyWith(
        fileId: head.fileId,
        revision: head.revision,
        seen: seenAfter(base.seen, DriveLineage.tryParse(remote.lineage), remote.head!.revision),
        // 💡 最新でない方（過去の版・もう 1 つのファイル）を選んだときは、すぐに書いて自分の印に替わる
        mark: markOf(DriveLineage.tryParse(remote.lineage), remote.head!.revision),
        hash: () => sameAsHead ? session.contentHash() : '',
        sending: () => null,
        unverifiedAfter: isHead ? () => null : null,
      ),
    );
    await _releaseKept(base, settled);
    return DriveSyncResult(DriveSyncState.upToDate, remote: remote, head: head);
  }
}
