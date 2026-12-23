// 💡 ドライブ（アプリ専用フォルダ appDataFolder）のバックアップファイルの読み書きだけ。Phase 4-5 で drive_sync.dart から分けた。
//   中身は移しただけ。どちらが新しいかの判定・競合の扱い（新しい方で黙って上書きしない）は drive_sync.dart 側。
//   ⚠️ appDataFolder はユーザーのドライブでは見えない領域で、このアプリが作ったファイルしか読み書きできない。
import 'dart:convert';

import 'package:googleapis/drive/v3.dart' as drive;

import 'google_auth_recovery.dart';
import 'google_auth_service.dart';

// ドライブ上の中身
class DriveSnapshot {
  final DateTime updatedAt; // 書き込んだ端末での更新時刻
  final String device; // 書き込んだ端末の名前（表示用）
  final String json; // HouseholdSession.exportJson() の中身

  const DriveSnapshot({
    required this.updatedAt,
    required this.device,
    required this.json,
  });
}

// 💡 ドライブ上のファイルの読み書きと、認証の窓口。
//   テストで偽物に差し替えて「送信中・認証待ち・再試行中の変更が未同期として残るか」を確かめる。
abstract interface class DriveStore {
  Future<GoogleAccessState> ensureAccess();
  Future<T> withFreshToken<T>(Future<T> Function() run);
  Future<void> invalidateRejectedToken();
  Future<DriveSnapshot?> read();
  Future<void> write({required DateTime updatedAt, required String device, required String dataJson});
}

class GoogleDriveStore implements DriveStore {
  static const String fileName = 'pocket_maid_backup.json';
  static const String _appFolder = 'appDataFolder';

  String? _fileId; // 見つけたファイルID（毎回探さないように覚える）

  @override
  Future<GoogleAccessState> ensureAccess() => GoogleAuthService.instance.ensureAccess();

  @override
  Future<T> withFreshToken<T>(Future<T> Function() run) =>
      GoogleAuthService.instance.withFreshToken(run);

  @override
  Future<void> invalidateRejectedToken() => GoogleAuthService.instance.invalidateRejectedToken();

  Future<String?> _findFileId(drive.DriveApi api) async {
    if (_fileId != null) return _fileId;
    final res = await api.files.list(
      spaces: _appFolder,
      q: "name = '$fileName' and trashed = false",
      $fields: 'files(id,modifiedTime)',
      pageSize: 10,
    );
    final files = res.files;
    if (files == null || files.isEmpty) return null;
    return _fileId = files.first.id;
  }

  // ドライブの中身を読む。無ければ null。
  @override
  Future<DriveSnapshot?> read() async {
    final api = await GoogleAuthService.instance.driveApi();
    if (api == null) return null;
    final id = await _findFileId(api);
    if (id == null) return null;

    final media =
        await api.files.get(
              id,
              downloadOptions: drive.DownloadOptions.fullMedia,
            )
            as drive.Media;

    final bytes = <int>[];
    await for (final chunk in media.stream) {
      bytes.addAll(chunk);
    }
    final map = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
    final at = DateTime.tryParse(map['updatedAt'] as String? ?? '');
    if (at == null) return null;
    return DriveSnapshot(
      updatedAt: at,
      device: map['device'] as String? ?? '不明な端末',
      json: jsonEncode(map['data']),
    );
  }

  // ドライブへ書き込む（無ければ作る）。
  @override
  Future<void> write({
    required DateTime updatedAt,
    required String device,
    required String dataJson,
  }) async {
    final api = await GoogleAuthService.instance.driveApi();
    if (api == null) throw StateError('Googleに未連携です');

    final payload = jsonEncode({
      'updatedAt': updatedAt.toIso8601String(),
      'device': device,
      'data': jsonDecode(dataJson),
    });
    final bytes = utf8.encode(payload);
    final media = drive.Media(Stream.value(bytes), bytes.length);

    final id = await _findFileId(api);
    if (id == null) {
      final created = await api.files.create(
        drive.File()
          ..name = fileName
          ..parents = [_appFolder],
        uploadMedia: media,
        $fields: 'id',
      );
      _fileId = created.id;
    } else {
      await api.files.update(drive.File(), id, uploadMedia: media);
    }
  }
}
