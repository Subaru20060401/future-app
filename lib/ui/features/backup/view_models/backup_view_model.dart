// 💡 データのバックアップ（書き出し・取り込み・自動バックアップからの復元）の ViewModel（Phase 5-6b。以前は設定の画面の中）。
//   書き出し・取り込みそのものは窓口 dataTransferProvider（lib/app/data_transfer.dart）を通す。
//   ここはファイル名・一覧の表示名・取り込み結果の言葉を作るだけ（ファイルを選ぶ・保存する・共有するのは画面）。
// ⚠️ JSON の取り込みは全置換（マージすると別の端末で消したものが復活する）。確認は画面で必ず出す
import 'dart:async' show unawaited;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../../app/data_transfer.dart';
import '../../../../app/device_settings.dart';
import '../../../../app/drive_link.dart';
import '../../../../app/providers.dart';
import '../../../../domain/shifts/shift_csv.dart' show CsvImportResult;

export '../../../../app/data_transfer.dart' show BackupFile;

/// 自動バックアップのファイル名（pocket_maid_20261220_093015.json）から、一覧に出す日時（2026/12/20 09:30）を作る。
/// 形が違うファイル名はそのまま出す
String backupLabelOf(String fileName) {
  final ts = fileName.replaceAll('pocket_maid_', '').replaceAll('.json', '');
  if (ts.length < 15) return fileName;
  return '${ts.substring(0, 4)}/${ts.substring(4, 6)}/${ts.substring(6, 8)} ${ts.substring(9, 11)}:${ts.substring(11, 13)}';
}

/// シフトの CSV を取り込んだ結果の言葉（取り込んだ件数・スキップ・読めなかった行・給与を再現できなかったもの）
String csvImportMessageOf(CsvImportResult r) {
  final parts = <String>['${r.imported}件を取り込みました'];
  if (r.skipped > 0) parts.add('重複${r.skipped}件をスキップ');
  if (r.failed > 0) parts.add('${r.failed}行は読めませんでした');
  if (r.mismatched > 0) parts.add('${r.mismatched}件は給与を再現できず再計算');
  if (r.retired > 0) parts.add('${r.retired}件は退職済みの勤務先のシフト');
  return parts.join(' / ');
}

String replaceImpactOf({required bool driveSyncOn}) => driveSyncOn
    ? 'この端末のいまのデータは、すべて復元する内容に置き換わります。\n\n'
        'Googleドライブの同期がオンなので、ドライブの内容（ほかの端末が読み込む内容）も、このあと自動で復元した内容に置き換わります。'
        'ほかの端末が先にドライブを更新していたときは、次の同期で、どちらを残すか選びます。'
    : 'この端末のいまのデータは、すべて復元する内容に置き換わります。\n\n'
        'Googleドライブの同期はオフなので、ドライブの内容は変わりません。';

final backupActionsProvider = Provider<BackupActions>(BackupActions.new);

class BackupActions {
  BackupActions(this._ref);

  final Ref _ref;

  DataTransfer get _transfer => _ref.read(dataTransferProvider);

  /// 書き出すファイルの名前（[base]_yyyyMMdd_HHmmss.[ext]。時刻はアプリの時計＝テストで固定できる）
  String fileNameOf(String base, String ext) =>
      '${base}_${DateFormat('yyyyMMdd_HHmmss').format(_ref.read(clockProvider)())}.$ext';

  String exportJson() => _transfer.exportJson();

  /// 全データをファイルに書き出せた（ホームの案内は、しばらく出さない）
  void backedUp() => unawaited(_ref.read(deviceSettingsProvider.notifier).snoozeBackupHint());

  String exportShiftsCsv() => _transfer.exportShiftsCsv();

  /// 復元・取り込みの前に必ず見せる、影響の説明。
  /// ⚠️ 復元した内容は「この端末での変更」になる（HouseholdSession.importJson）。同期がオンなら、このあと自動でドライブへ上がり、
  ///   ほかの端末にも届く。黙って置き換えない（GPT 再レビュー R1）
  String get replaceImpact => replaceImpactOf(driveSyncOn: _ref.read(driveSyncRecordProvider).enabled);

  /// JSON で全データを置き換える。読めない・保存できないときは例外（今のデータのまま）
  Future<void> importJson(String text) => _transfer.importJson(text);

  /// シフトの CSV を取り込み、結果の言葉を返す
  String importShiftsCsv(String text, {required bool replace}) =>
      csvImportMessageOf(_transfer.importShiftsCsv(text, replace: replace));

  /// 自動バックアップのファイル（新しい順）
  Future<List<BackupFile>> backups() => _transfer.listBackups();

  /// 自動バックアップから全データを置き換える
  Future<void> restore(BackupFile file) => _transfer.restoreBackup(file);
}
