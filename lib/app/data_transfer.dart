// 💡 データの書き出し・取り込み・自動バックアップからの復元の窓口（Phase 5-6b）。
//   バックアップの画面の ViewModel はこの抽象だけを見る（テストでは偽物に差し替えられる）。
//   実装は家計の部品をまとめる側（HouseholdSession。5-7b で AppState から差し替えた。全置換の取り込みは鍵・復旧点・
//   保存の完了まで待つ＝HouseholdSession.importJson。中身は以前の AppState.importJson と同じ）
import 'dart:io' show File;

import 'package:flutter/foundation.dart' show immutable;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../domain/shifts/shift_csv.dart';
import 'household_session.dart';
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

class SessionDataTransfer implements DataTransfer {
  SessionDataTransfer(this._session);

  final HouseholdSession _session;

  @override
  String exportJson() => _session.exportJson();

  // 表計算で見たい人向けの簡易版（lib/domain/shifts/shift_csv.dart）
  @override
  String exportShiftsCsv() => shiftsToCsv(_session.store.state.shifts, _session.store.state.workplaces);

  @override
  Future<void> importJson(String text) => _session.importJson(text);

  // 💡 CSV には交通費・割増が載らないので、「給与」列から逆算して復元する（シフトの Repository）
  @override
  CsvImportResult importShiftsCsv(String text, {required bool replace}) =>
      _session.calendarExport.importShiftsCsv(text, replace: replace);

  @override
  Future<List<BackupFile>> listBackups() async => [
        // 💡 名前は uri から取る（Windows のパスの区切りは「/」ではない）
        for (final f in await _session.autoBackup.list()) BackupFile(path: f.path, name: f.uri.pathSegments.last),
      ];

  @override
  Future<void> restoreBackup(BackupFile file) => _session.restoreFromBackup(File(file.path));
}

final dataTransferProvider = Provider<DataTransfer>((ref) => SessionDataTransfer(ref.watch(householdSessionProvider)));
