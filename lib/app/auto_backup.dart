// 💡 自動バックアップ（端末アプリだけ。Web はファイルを書けないので、設定 → 書き出しで手動で保存する）。Phase 5-7b で AppState から移した。
//   1 日 1 回、アプリの書類のフォルダ（backups）に全データの JSON を書き、新しい 7 件を残す。中身は以前の AppState と同じ。
//   ⚠️ 取り込み中・保存が整っていない間は書かない（保存が終わる前の中身・壊れているかもしれない中身で、正常なバックアップを押し出さない）
import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';

import 'device_settings.dart';

class AutoBackup {
  /// [_canWrite]: 今書いてよいか（取り込み中でなく、保存が整っている）。
  /// [directory]: 書く場所（既定はアプリの書類のフォルダの backups。テストで差し替える）。
  /// [supported]: ファイルを書ける端末か（既定は Web 以外）
  AutoBackup({
    required this._settings,
    required this._exportJson,
    required this._clock,
    required this._canWrite,
    Future<Directory> Function()? directory,
    bool? supported,
  })  : _directory = directory ?? _defaultDirectory,
        _supported = supported ?? !kIsWeb;

  final DeviceSettingsStore _settings;
  final String Function() _exportJson;
  final DateTime Function() _clock;
  final bool Function() _canWrite;
  final Future<Directory> Function() _directory;
  final bool _supported;

  /// 残す件数
  static const keep = 7;

  static Future<Directory> _defaultDirectory() async =>
      Directory('${(await getApplicationDocumentsDirectory()).path}/backups');

  /// 今日まだ書いていなければ書く（保存が成功した後・取り込みが終わった後に呼ぶ）
  void runIfDue() {
    // ⚠️ 取り込み中は書き出さない（保存が終わる前の中身をバックアップにしない）。終わったら鍵を外すときに呼ぶ
    // ⚠️ 整っていない状態で、正常なバックアップを押し出さない
    if (!_canWrite()) return;
    final now = _clock();
    final last = _settings.value.lastAutoBackupAt;
    if (_settings.value.autoBackupEnabled &&
        (last == null || last.year != now.year || last.month != now.month || last.day != now.day)) {
      run();
    }
  }

  /// 書く（自動バックアップが OFF・書けない端末・書けない状態なら何もしない）。失敗しても例外にしない
  Future<void> run() async {
    if (!_supported) return; // Web はファイル保存できない（設定 → 書き出しで手動保存）
    if (!_settings.value.autoBackupEnabled) return;
    if (!_canWrite()) return; // ⚠️ 取り込み中・保存が整っていない間は書き出さない
    try {
      final backupDir = await _directory();
      if (!await backupDir.exists()) await backupDir.create(recursive: true);
      final ts = DateFormat('yyyyMMdd_HHmmss').format(_clock());
      final file = File('${backupDir.path}/pocket_maid_$ts.json');
      await file.writeAsString(_exportJson());
      // 💡 書けたら時刻を残す（以前は古いファイルを消し終えてから保存していた。消すのに失敗しても、書けた日は書けた日）
      await _settings.recordAutoBackup(_clock());
      // 古い 7 件超えのバックアップを削除
      final files = await _jsonFiles(backupDir);
      for (var i = keep; i < files.length; i++) {
        await files[i].delete();
      }
    } catch (_) {}
  }

  /// バックアップのファイル（新しい順）。書けない端末・読めないときは空
  Future<List<File>> list() async {
    if (!_supported) return [];
    try {
      final backupDir = await _directory();
      if (!await backupDir.exists()) return [];
      return await _jsonFiles(backupDir);
    } catch (_) {
      return [];
    }
  }

  // ファイル名に時刻が入っているので、名前の逆順＝新しい順
  static Future<List<File>> _jsonFiles(Directory dir) async => (await dir.list().toList())
      .whereType<File>()
      .where((f) => f.path.endsWith('.json'))
      .toList()
    ..sort((a, b) => b.path.compareTo(a.path));
}
