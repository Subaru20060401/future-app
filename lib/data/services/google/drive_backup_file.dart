// 💡 ドライブ（アプリ専用フォルダ appDataFolder）のバックアップファイルの読み書きだけ。Phase 4-5 で drive_sync.dart から分けた。
//   どちらが新しいかの判定・競合の扱い（新しい方で黙って上書きしない）は drive_sync.dart と lib/domain/sync 側。
//   ⚠️ appDataFolder はユーザーのドライブでは見えない領域で、このアプリが作ったファイルしか読み書きできない。
//   💡 Phase 6b: 中身を落とさずに版の ID だけを見る（heads）・版の一覧（revisions）・過去の版を読む・残す、を足した。
//     使っているのは files.list / files.get(alt=media) / files.create / files.update / revisions.list / revisions.get / revisions.update。
//     どれも drive.appdata の許可で使える（2026-12-23 に公式の API リファレンスで確認）
import 'dart:convert';

import 'package:googleapis/drive/v3.dart' as drive;

import 'google_auth_recovery.dart';
import 'google_auth_service.dart';

/// ドライブ上の中身（1 つの版）
class DriveSnapshot {
  final DateTime updatedAt; // 書き込んだ端末での更新時刻（⚠️ 表示用。判定には使わない）
  final String device; // 書き込んだ端末の名前（表示用）
  final String json; // HouseholdSession.exportJson() の中身
  final Object? lineage; // どの保存までを見たうえで書いたか（lib/domain/sync/drive_lineage.dart の形。以前の版のアプリは書かない）
  final DriveHead? head; // どのファイルのどの版か（読んだものだけ。書くときは null）

  const DriveSnapshot({
    required this.updatedAt,
    required this.device,
    required this.json,
    this.lineage,
    this.head,
  });
}

/// ファイルの最新の版（中身を落とさずに分かること）
class DriveHead {
  const DriveHead({required this.fileId, required this.revision});
  final String fileId;

  /// 版の ID（中身が変わるたびに変わる）
  final String revision;
}

/// ドライブの版の ID か（取れずに、中身のチェックサムなどで代わりにしたものではないか）。代わりのものは版の一覧と照らせない
bool isDriveRevisionId(String revision) => !revision.contains(':');

// 💡 ドライブ上のファイルの読み書きと、認証の窓口。
//   テストで偽物に差し替えて「送信中・認証待ち・再試行中の変更が未同期として残るか」を確かめる。
abstract interface class DriveStore {
  Future<GoogleAccessState> ensureAccess();
  Future<T> withFreshToken<T>(Future<T> Function() run);
  Future<void> invalidateRejectedToken();

  /// バックアップのファイルの最新の版（作られた順）。ふつうは 1 つ。2 台が同時に作ると 2 つになることがある。
  /// ⚠️ 正本は先頭（どの端末でも同じ答えになるように、いちばん先に作られたもの）
  Future<List<DriveHead>> heads();

  /// [fileId] の最新の中身。ファイルが無ければ null
  Future<DriveSnapshot?> read(String fileId);

  /// 過去の版の中身。もう残っていなければ null
  Future<DriveSnapshot?> readRevision(String fileId, String revision);

  /// [snapshot] を書き、できた版を返す。[fileId] が null なら新しく作る
  Future<DriveHead> write(String? fileId, DriveSnapshot snapshot);

  /// 版の ID の一覧（古い順）。確かめられなければ null
  Future<List<String>?> revisions(String fileId);

  /// 版を消えないようにする・戻す（できなくても続けられるので、例外にしない）
  Future<void> keepRevision(String fileId, String revision, {required bool keep});
}

class GoogleDriveStore implements DriveStore {
  static const String fileName = 'pocket_maid_backup.json';
  static const String _appFolder = 'appDataFolder';
  static const String _headFields = 'id,headRevisionId,md5Checksum,version';

  @override
  Future<GoogleAccessState> ensureAccess() => GoogleAuthService.instance.ensureAccess();

  @override
  Future<T> withFreshToken<T>(Future<T> Function() run) =>
      GoogleAuthService.instance.withFreshToken(run);

  @override
  Future<void> invalidateRejectedToken() => GoogleAuthService.instance.invalidateRejectedToken();

  // ⚠️ 連携が無いことを「ファイルが無い」と取り違えない（取り違えると、もう 1 つ作ってしまう）
  Future<drive.DriveApi> _api() async =>
      await GoogleAuthService.instance.driveApi() ?? (throw const GoogleAuthRejected(GoogleAccessState.needsInteraction));

  // 💡 版の ID が無いとき（中身のあるファイルなら付くはず）は、中身のチェックサムか変更番号で代わりにする
  static DriveHead _headOf(drive.File f) => DriveHead(
        fileId: f.id!,
        revision: f.headRevisionId ?? (f.md5Checksum == null ? 'v:${f.version}' : 'md5:${f.md5Checksum}'),
      );

  // 💡 ファイル ID は覚えない（毎回一覧する）。一覧 1 回で版の ID まで分かり、もう 1 つ作られたことにも気づける
  @override
  Future<List<DriveHead>> heads() async {
    final res = await (await _api()).files.list(
          spaces: _appFolder,
          q: "name = '$fileName' and trashed = false",
          orderBy: 'createdTime',
          $fields: 'files($_headFields)',
          pageSize: 10,
        );
    return [for (final f in res.files ?? const <drive.File>[]) _headOf(f)];
  }

  // ⚠️ 中身と版の ID は別の通信で取るので、間に別の端末が書くと食い違う。前後で版が同じになるまでやり直す
  @override
  Future<DriveSnapshot?> read(String fileId) async {
    for (var i = 0; i < 3; i++) {
      final before = await _head(fileId);
      if (before == null) return null;
      final media = await (await _api()).files.get(fileId, downloadOptions: drive.DownloadOptions.fullMedia) as drive.Media;
      final map = await _decode(media);
      final after = await _head(fileId);
      if (after?.revision == before.revision) return _snapshotOf(map, before);
    }
    throw StateError('読んでいる間に、別の端末が何度も書き込みました');
  }

  Future<DriveHead?> _head(String fileId) async => (await heads()).where((h) => h.fileId == fileId).firstOrNull;

  @override
  Future<DriveSnapshot?> readRevision(String fileId, String revision) async {
    try {
      final media = await (await _api())
          .revisions
          .get(fileId, revision, downloadOptions: drive.DownloadOptions.fullMedia) as drive.Media;
      return _snapshotOf(await _decode(media), DriveHead(fileId: fileId, revision: revision));
    } on drive.DetailedApiRequestError catch (e) {
      if (e.status == 404) return null;
      rethrow;
    }
  }

  static Future<Map<String, dynamic>> _decode(drive.Media media) async {
    final bytes = <int>[];
    await for (final chunk in media.stream) {
      bytes.addAll(chunk);
    }
    return jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
  }

  static DriveSnapshot _snapshotOf(Map<String, dynamic> map, DriveHead head) => DriveSnapshot(
        // 💡 時刻は表示用。読めなくても中身は使える（以前は「ファイルが無い」とみなし、確認なしに上書きしていた）
        updatedAt: DateTime.tryParse(map['updatedAt'] as String? ?? '') ?? DateTime.fromMillisecondsSinceEpoch(0),
        device: map['device'] as String? ?? '不明な端末',
        json: jsonEncode(map['data']),
        lineage: map['lineage'],
        head: head,
      );

  @override
  Future<DriveHead> write(String? fileId, DriveSnapshot snapshot) async {
    final api = await _api();
    final bytes = utf8.encode(jsonEncode({
      'updatedAt': snapshot.updatedAt.toIso8601String(),
      'device': snapshot.device,
      'lineage': ?snapshot.lineage,
      'data': jsonDecode(snapshot.json),
    }));
    final media = drive.Media(Stream.value(bytes), bytes.length);
    return _headOf(fileId == null
        ? await api.files.create(
            drive.File()
              ..name = fileName
              ..parents = [_appFolder],
            uploadMedia: media,
            $fields: _headFields,
          )
        : await api.files.update(drive.File(), fileId, uploadMedia: media, $fields: _headFields));
  }

  @override
  Future<List<String>?> revisions(String fileId) async {
    try {
      final ids = <String>[];
      String? page;
      do {
        final res = await (await _api()).revisions.list(fileId, pageSize: 1000, pageToken: page, $fields: 'nextPageToken,revisions(id)');
        ids.addAll([for (final r in res.revisions ?? const <drive.Revision>[]) r.id!]);
        page = res.nextPageToken;
      } while (page != null);
      return ids;
    } catch (e) {
      if (isRejectedTokenError(e)) rethrow; // 連携の取り直しは上の層で行う
      return null;
    }
  }

  @override
  Future<void> keepRevision(String fileId, String revision, {required bool keep}) async {
    try {
      await (await _api()).revisions.update(drive.Revision()..keepForever = keep, fileId, revision);
    } catch (_) {}
  }
}
