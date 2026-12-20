// 💡 データの書き出し・取り込み・自動バックアップからの復元の窓口（Phase 5-6b）。
//   バックアップの画面の ViewModel はこの抽象だけを見る（テストでは偽物に差し替えられる）。
//   ⚠️ 移行中の橋渡し: 実装は AppState を通す（全置換の取り込みは鍵・復旧点・保存の完了まで待つ＝AppState.importJson のまま）。
//     Phase 5-7 で読込と取り込みを AppState の外へ出すときに、実装だけを差し替える（画面と ViewModel は変えない）
import 'dart:io' show File;

import 'package:flutter/foundation.dart' show immutable;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app_state.dart';
import 'providers.dart';

/// 自動バックアップのファイル（端末アプリだけ。Web には無い）
@immutable
class BackupFile {
  const BackupFile({required this.path, required this.name});

  final String path;

  /// ファイル名（pocket_maid_yyyyMMdd_HHmmss.json）
  final String name;

  @override
  bool operator ==(Object other) => other is BackupFile && other.path == path && other.name == name;

  @override
  int get hashCode => Object.hash(path, name);
}

abstract interface class DataTransfer {
  /// 全データの JSON（機種変・バックアップ用）
  String exportJson();

  /// シフトの CSV（表計算で見たい人向け。支払い・残高・設定は入らない）
  String exportShiftsCsv();

  /// JSON で全データを置き換える（マージしない）。保存まで終わったら完了。読めない・保存できないときは例外で、今のデータのまま
  Future<void> importJson(String text);

  /// シフトの CSV を取り込む（[replace]: シフトを全部置き換える。false なら同じシフトはスキップして足す）
  CsvImportResult importShiftsCsv(String text, {required bool replace});

  /// 自動バックアップのファイル（新しい順）。Web・読めないときは空
  Future<List<BackupFile>> listBackups();

  /// 自動バックアップから全データを置き換える
  Future<void> restoreBackup(BackupFile file);
}

class AppStateDataTransfer implements DataTransfer {
  AppStateDataTransfer(this._app);

  final AppState _app;

  @override
  String exportJson() => _app.exportJson();

  @override
  String exportShiftsCsv() => _app.exportShiftsCsv();

  @override
  Future<void> importJson(String text) => _app.importJson(text);

  @override
  CsvImportResult importShiftsCsv(String text, {required bool replace}) => _app.importShiftsCsv(text, replace: replace);

  @override
  Future<List<BackupFile>> listBackups() async => [
        for (final f in await _app.listBackupFiles()) BackupFile(path: f.path, name: f.path.split('/').last),
      ];

  @override
  Future<void> restoreBackup(BackupFile file) => _app.restoreFromBackup(File(file.path));
}

final dataTransferProvider = Provider<DataTransfer>((ref) => AppStateDataTransfer(ref.watch(appStateProvider)));
