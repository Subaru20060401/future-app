// 💡 データのバックアップのシート（書き出し・取り込み）と、自動バックアップからの復元（Phase 5-6b で設定の画面から分けた）。
//   ファイルを選ぶ・保存する・共有するのはここ（画面）。中身の書き出し・取り込みは ViewModel（backup_view_model.dart）を通す。
//   ⚠️ JSON の取り込み・復元は全置換。必ず確認を出す。失敗したら今のデータのまま（取り込みは保存まで終わって完了）
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../../../download_file.dart';
import '../../../../widgets/app_sheet.dart';
import '../view_models/backup_view_model.dart';
import '../../../notice.dart';
import '../../../tokens.dart';
import '../../../form_parts.dart';
import '../../../components.dart';

BackupActions _actions(BuildContext context) =>
    ProviderScope.containerOf(context, listen: false).read(backupActionsProvider);

void _snack(BuildContext context, String text) =>
    showNotice(context, text);

/// バックアップ（書き出し・取り込み）のメニュー
Future<void> showBackupSheet(BuildContext context) => showAppSheet(
      context,
      (sheet) {
        ListTile row(IconData icon, String title, String subtitle, void Function() run) => ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(icon),
              title: Text(title),
              subtitle: Text(subtitle),
              onTap: () {
                Navigator.pop(sheet);
                run();
              },
            );
        return SheetBody(
          title: 'データのバックアップ',
          // 💡 Web版はブラウザの中にしか保存されない（端末をまたがない）ので、
          //   「別の端末で開いたらデータが無い」を先に説明しておく。
          caption: kIsWeb
              ? 'Web版のデータは、この端末のこのブラウザにだけ保存されます。'
                  '別の端末（iPhoneなど）で使うには、ここで書き出して、その端末の「ファイルから読み込み」で取り込んでください'
              : null,
          children: [
            const FieldLabel('すべてのデータ'),
            row(Icons.ios_share, 'ファイルに書き出し（JSON）', 'ファイルとして保存・共有', () => exportBackupFile(context)),
            row(Icons.file_open_outlined, 'ファイルから読み込み（JSON）', '保存したJSONファイルを選んで復元', () => importBackupFromFile(context)),
            row(Icons.content_paste, 'コピー/貼り付けで入出力', 'ファイルを使えないときに', () => _showTextBackup(context)),
            const Divider(height: AppSpace.xl),
            const FieldLabel('シフトだけ'),
            row(Icons.grid_on, 'シフトをCSVファイルに書き出し', '表計算ソフトで開けます',
                () => exportTextToFile(context, 'pocket_maid_shifts', 'csv', _actions(context).exportShiftsCsv())),
            row(Icons.upload_file_outlined, 'シフトをCSVから読み込み', '別の端末で書き出したシフトCSVを取り込む',
                () => _importShiftsCsvFromFile(context)),
          ],
        );
      },
    );

/// 全データをファイルに書き出す
Future<void> exportBackupFile(BuildContext context) async {
  final actions = _actions(context);
  if (await exportTextToFile(context, 'pocket_maid_backup', 'json', actions.exportJson())) actions.backedUp();
}

/// 自動バックアップから復元（端末アプリだけ。自動保存したファイルの一覧）
Future<void> showRestoreBackupSheet(BuildContext context) async {
  final files = await _actions(context).backups();
  if (!context.mounted) return;
  if (files.isEmpty) {
    _snack(context, 'バックアップファイルがありません');
    return;
  }
  await showAppSheet(
    context,
    (sheet) => SheetBody(
      title: 'バックアップから復元',
      caption: 'この端末に自動で保存したものです。新しい順に並んでいます',
      children: [
        for (final (i, f) in files.indexed) ...[
          if (i > 0) const Divider(),
          ItemRow(
            leading: const Icon(Icons.insert_drive_file_outlined, color: AppColors.brandDeep),
            title: backupLabelOf(f.name),
            action: TextButton(
              onPressed: () {
                Navigator.pop(sheet);
                _restore(context, f);
              },
              child: const Text('復元'),
            ),
          ),
        ],
      ],
    ),
  );
}

Future<void> _restore(BuildContext context, BackupFile f) async {
  final ok = await _confirmReplace(context, '復元の確認', '復元する');
  if (!ok || !context.mounted) return;
  try {
    await _actions(context).restore(f);
    if (context.mounted) _snack(context, '復元しました');
  } catch (e) {
    if (context.mounted) _snack(context, '復元失敗: $e');
  }
}

// 全置換の確認（赤いボタン）。⚠️ ドライブ・ほかの端末への影響も必ず書く（BackupActions.replaceImpact）
Future<bool> _confirmReplace(BuildContext context, String title, String action) =>
    confirmAction(context, title: title, message: _actions(context).replaceImpact, action: action, danger: true);

/// #1 ファイルに書き出して共有（保存）シートを開く
///
/// 戻り値: ファイルとして渡せたか（共有の画面で取り消した・書けなかったなら false）
Future<bool> exportTextToFile(BuildContext context, String baseName, String ext, String content) async {
  try {
    final name = _actions(context).fileNameOf(baseName, ext);
    if (kIsWeb) {
      // 💡 Webは端末にファイルを書けないので、ブラウザのダウンロードで保存させる。
      //   （別の端末へ持っていくのにコピペは現実的でない）
      final mime = ext == 'csv' ? 'text/csv' : 'application/json';
      if (downloadTextFile(name, content, mime)) {
        if (context.mounted) _snack(context, '$name を保存しました');
        return true;
      }
      // ダウンロードできない環境ではコピーできるテキストで出す
      if (context.mounted) _showText(context, 'エクスポート', content);
      return false;
    }
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/$name');
    await file.writeAsString(content);
    if (!context.mounted) return false;
    // iOS/iPad の共有シートは元の位置(sharePositionOrigin)が必須。画面の矩形を渡す。
    final box = context.findRenderObject() as RenderBox?;
    final origin =
        (box != null && box.hasSize) ? (box.localToGlobal(Offset.zero) & box.size) : const Rect.fromLTWH(0, 0, 1, 1);
    final r = await Share.shareXFiles([XFile(file.path)], subject: 'ポケットメイド バックアップ', sharePositionOrigin: origin);
    return r.status != ShareResultStatus.dismissed;
  } catch (e) {
    if (context.mounted) _snack(context, '書き出し失敗: $e');
    return false;
  }
}

// 選んだファイルを文字として読む（Webは path が取れないのでバイト列から読む）。選ばなかったら null
Future<String?> _pickText(String ext) async {
  final result = await FilePicker.platform.pickFiles(type: FileType.custom, allowedExtensions: [ext]);
  if (result == null) return null;
  final picked = result.files.single;
  if (picked.bytes != null) return utf8.decode(picked.bytes!);
  if (picked.path != null) return File(picked.path!).readAsString();
  return null;
}

/// #1 ファイルを選んで読み込み（JSON）
Future<void> importBackupFromFile(BuildContext context) async {
  try {
    final text = await _pickText('json');
    if (text == null || !context.mounted) return;
    final ok = await _confirmReplace(context, 'インポートの確認', '取り込む（全置換）');
    if (!ok || !context.mounted) return;
    await _actions(context).importJson(text);
    if (context.mounted) _snack(context, 'インポートしました');
  } catch (e) {
    if (context.mounted) _snack(context, '読み込み失敗（今のデータはそのままです）: $e');
  }
}

// シフトCSVを選んで読み込み（勤務先/給与の設定はCSVの給与列から逆算して復元）
Future<void> _importShiftsCsvFromFile(BuildContext context) async {
  try {
    final text = await _pickText('csv');
    if (text == null || !context.mounted) return;
    final mode = await showDialog<String>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('シフトCSVの取り込み'),
        content: const Text(
          'CSVにはシフトだけが入っています（支払い・残高・設定は含まれません）。\n'
          '取り込み方を選んでください。',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog, null), child: const Text('キャンセル')),
          TextButton(onPressed: () => Navigator.pop(dialog, 'merge'), child: const Text('追加（重複はスキップ）')),
          FilledButton(
            style: dangerButton(),
            onPressed: () => Navigator.pop(dialog, 'replace'),
            child: const Text('シフトを全置換'),
          ),
        ],
      ),
    );
    if (mode == null || !context.mounted) return;
    final message = _actions(context).importShiftsCsv(text, replace: mode == 'replace');
    if (context.mounted) _snack(context, message);
  } catch (e) {
    if (context.mounted) _snack(context, '読み込み失敗: $e');
  }
}

// コピー/貼り付け方式（従来）のメニュー
void _showTextBackup(BuildContext context) {
  showAppSheet(
    context,
    (sheet) => SheetBody(
      title: 'コピー/貼り付けで入出力',
      children: [
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.copy),
          title: const Text('エクスポート（JSON・コピー）'),
          onTap: () {
            Navigator.pop(sheet);
            _showText(context, 'エクスポート（JSON）', _actions(context).exportJson());
          },
        ),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.content_paste_go),
          title: const Text('インポート（JSON・貼り付け）'),
          onTap: () {
            Navigator.pop(sheet);
            showPasteImportDialog(context);
          },
        ),
      ],
    ),
  );
}

// テキストをコピー可能に表示
void _showText(BuildContext context, String title, String text) {
  showDialog<void>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: Text(title),
      content: SizedBox(width: double.maxFinite, child: SingleChildScrollView(child: SelectableText(text))),
      actions: [
        TextButton(
          onPressed: () {
            Clipboard.setData(ClipboardData(text: text));
            _snack(dialog, 'コピーしました');
          },
          child: const Text('コピー'),
        ),
        TextButton(onPressed: () => Navigator.pop(dialog), child: const Text('閉じる')),
      ],
    ),
  );
}

/// JSON を貼り付けて取り込むダイアログ（全置換）
Future<void> showPasteImportDialog(BuildContext context) =>
    showDialog<void>(context: context, builder: (_) => const _PasteImportDialog());

class _PasteImportDialog extends StatefulWidget {
  const _PasteImportDialog();

  @override
  State<_PasteImportDialog> createState() => _PasteImportDialogState();
}

class _PasteImportDialogState extends State<_PasteImportDialog> {
  final _ctrl = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _import() async {
    try {
      await _actions(context).importJson(_ctrl.text);
      if (!mounted) return;
      Navigator.pop(context);
      _snack(context, 'インポートしました');
    } catch (e) {
      if (mounted) setState(() => _error = '読み込み失敗（今のデータはそのままです）: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('インポート（JSON）'),
      content: SizedBox(
        width: double.maxFinite,
        child: SingleChildScrollView(
          child: FormColumn(
            children: [
              TextField(
                controller: _ctrl,
                maxLines: 8,
                decoration: const InputDecoration(hintText: 'エクスポートしたJSONを貼り付け'),
              ),
              // 💡 このダイアログが確認の画面を兼ねる（ボタンは「取り込む（全置換）」）
              Text(_actions(context).replaceImpact, style: AppText.body),
              if (_error != null) FormErrorLine(_error!),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('キャンセル')),
        FilledButton(style: dangerButton(), onPressed: _import, child: const Text('取り込む（全置換）')),
      ],
    );
  }
}
