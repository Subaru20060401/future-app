// 💡 ドライブの偽物（Phase 6b）。本物と同じく、ファイルごとに版が増え、版の ID はドライブが付ける。
//   ・[remote] に入れる＝別の端末が書いた（系譜を付けなければ、以前の版のアプリが書いたのと同じ）
//   ・通信の途中で止める・失敗させる・書く直前に別の端末を割り込ませる、ができる
import 'dart:async';

import 'package:my_counter_app/app/sync/drive_sync.dart';
import 'package:my_counter_app/gmail_service.dart';

class FakeFile {
  FakeFile(this.id);
  final String id;
  final List<DriveSnapshot> revisions = []; // 古い順
}

class RejectedToken implements Exception {}

class FakeDriveStore implements DriveStore {
  FakeDriveStore({this.onRetry});

  /// 作られた順
  final List<FakeFile> files = [];
  int _ids = 0;

  /// 残すことにした版の ID
  final Set<String> kept = {};

  GoogleAccessState access = GoogleAccessState.ready;
  Completer<void>? authGate; // 認証の取り直し中（完了するまで止める）
  Completer<void>? writeGate; // 通信待ち（完了するまで止める）
  int failFirstWrites = 0; // 最初の n 回の送信は 401 で失敗させ、取り直して再試行する
  final void Function()? onRetry;
  Future<void> Function()? beforeWrite; // 版を確かめた後・書く直前（1 回だけ）
  Future<void> Function()? afterHeads; // 一覧を取った直後（1 回だけ。画面が止まっている間に起きること）
  bool loseResponses = false; // 書けるが、結果を返せない（電波が切れた）
  bool rejectReads = false;
  bool rejectWrites = false;
  bool offline = false;
  bool noRevisionList = false; // 版の一覧を取れない
  bool keepFails = false; // 過去の版を「残す」にできない（残せる数の上限など）
  int heads_ = 0, reads = 0, writes = 0; // 通信の回数

  /// 正本（いちばん先に作られたファイル）の最新の中身
  DriveSnapshot? get remote => files.firstOrNull?.revisions.last;
  set remote(DriveSnapshot? s) {
    if (s == null) {
      files.clear();
    } else {
      put(s);
    }
  }

  /// 別の端末が書く。[fileId] が無ければ正本（無ければ作る）
  DriveHead put(DriveSnapshot s, {String? fileId}) {
    final file = files.where((f) => f.id == (fileId ?? files.firstOrNull?.id)).firstOrNull ?? _create();
    final head = DriveHead(fileId: file.id, revision: 'r${++_ids}');
    file.revisions.add(DriveSnapshot(updatedAt: s.updatedAt, device: s.device, json: s.json, lineage: s.lineage, head: head));
    return head;
  }

  FakeFile _create() {
    final f = FakeFile('f${++_ids}');
    files.add(f);
    return f;
  }

  /// 同じ名前のファイルを、もう 1 つ作る（別の端末が同時に作った）
  DriveHead createAnother(DriveSnapshot s) => put(s, fileId: _create().id);

  void _connect() {
    if (offline) throw Exception('Failed to fetch');
  }

  @override
  Future<GoogleAccessState> ensureAccess() async => access;

  @override
  Future<T> withFreshToken<T>(Future<T> Function() run) async {
    if (authGate != null) await authGate!.future;
    try {
      return await run();
    } on RejectedToken {
      onRetry?.call(); // 取り直しの間に変更が入る状況
      return run();
    }
  }

  @override
  Future<void> invalidateRejectedToken() async {}

  @override
  Future<List<DriveHead>> heads() async {
    heads_++;
    _connect();
    if (rejectReads) throw const GoogleAuthRejected(GoogleAccessState.needsInteraction);
    final result = [for (final f in files) f.revisions.last.head!];
    final hook = afterHeads;
    afterHeads = null;
    await hook?.call();
    return result;
  }

  @override
  Future<DriveSnapshot?> read(String fileId) async {
    reads++;
    _connect();
    return files.where((f) => f.id == fileId).firstOrNull?.revisions.last;
  }

  @override
  Future<DriveSnapshot?> readRevision(String fileId, String revision) async {
    _connect();
    // 💡 本物は「残す」（Keep Forever）にした版の中身しか返さない（Google の「Manage downloads」の説明）
    if (!kept.contains(revision)) throw Exception('403: The revision is not marked as Keep Forever');
    return files.where((f) => f.id == fileId).firstOrNull?.revisions.where((r) => r.head!.revision == revision).firstOrNull;
  }

  @override
  Future<DriveHead> write(String? fileId, DriveSnapshot snapshot) async {
    writes++;
    _connect();
    if (rejectWrites) throw const GoogleAuthRejected(GoogleAccessState.needsInteraction);
    if (failFirstWrites > 0) {
      failFirstWrites--;
      throw RejectedToken();
    }
    final hook = beforeWrite;
    beforeWrite = null;
    await hook?.call();
    if (writeGate != null) await writeGate!.future;
    final head = fileId == null ? createAnother(snapshot) : put(snapshot, fileId: fileId);
    if (loseResponses) throw Exception('Failed to fetch');
    return head;
  }

  @override
  Future<List<String>?> revisions(String fileId) async {
    if (noRevisionList) return null;
    _connect();
    return [for (final r in files.firstWhere((f) => f.id == fileId).revisions) r.head!.revision];
  }

  @override
  Future<void> keepRevision(String fileId, String revision, {required bool keep}) async {
    if (keep && keepFails) throw Exception('DetailedApiRequestError(status: 403, message: too many kept revisions)');
    keep ? kept.add(revision) : kept.remove(revision);
  }
}
