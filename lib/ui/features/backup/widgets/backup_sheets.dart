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

BackupActions _actions(BuildContext context) =>
    ProviderScope.containerOf(context, listen: false).read(backupActionsProvider);

void _snack(BuildContext context, String text) =>
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

/// バックアップ（書き出し・取り込み）のメニュー
Future<void> showBackupSheet(BuildContext context) => showAppSheet(
      context,
      (sheet) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Padding(
            padding: EdgeInsets.all(16),
            child: Text('データのバックアップ', style: TextStyle(fontWeight: FontWeight.bold)),
          ),
          // 💡 Web版はブラウザの中にしか保存されない（端末をまたがない）ので、
          //   「別の端末で開いたらデータが無い」を先に説明しておく。
          if (kIsWeb)
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: Text(
                'Web版のデータは、この端末のこのブラウザにだけ保存されます。'
                '別の端末（iPhoneなど）で使うには、ここでJSONを書き出して、'
                'その端末の「ファイルから読み込み」で取り込んでください。',
                style: TextStyle(fontSize: 12, color: Colors.black54),
              ),
            ),
          ListTile(
            leading: const Icon(Icons.ios_share, color: Colors.green),
            title: const Text('ファイルに書き出し（JSON）'),
            subtitle: const Text('ファイルとして保存・共有'),
            onTap: () {
              Navigator.pop(sheet);
              exportBackupFile(context);
            },
          ),
          ListTile(
            leading: const Icon(Icons.grid_on, color: Colors.teal),
            title: const Text('シフトをCSVファイルに書き出し'),
            onTap: () {
              Navigator.pop(sheet);
              exportTextToFile(context, 'pocket_maid_shifts', 'csv', _actions(context).exportShiftsCsv());
            },
          ),
          ListTile(
            leading: const Icon(Icons.file_open, color: Colors.blue),
            title: const Text('ファイルから読み込み（JSON）'),
            subtitle: const Text('保存したJSONファイルを選んで復元'),
            onTap: () {
              Navigator.pop(sheet);
              importBackupFromFile(context);
            },
          ),
          ListTile(
            leading: const Icon(Icons.upload_file, color: Colors.indigo),
            title: const Text('シフトをCSVから読み込み'),
            subtitle: const Text('別の端末で書き出したシフトCSVを取り込む'),
            onTap: () {
              Navigator.pop(sheet);
              _importShiftsCsvFromFile(context);
            },
          ),
          const Divider(),
          ListTile(
            dense: true,
            leading: const Icon(Icons.content_paste, color: Colors.grey),
            title: const Text('コピー/貼り付けで入出力'),
            subtitle: const Text('テキストでエクスポート・インポート'),
            onTap: () {
              Navigator.pop(sheet);
              _showTextBackup(context);
            },
          ),
          const SizedBox(height: 12),
        ],
      ),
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
    (sheet) => Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Padding(
          padding: EdgeInsets.all(16),
          child: Text('バックアップから復元', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
        ),
        const Divider(height: 1),
        ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 300),
          child: ListView(
            shrinkWrap: true,
            children: [
              for (final f in files)
                ListTile(
                  leading: const Icon(Icons.insert_drive_file, color: Colors.teal),
                  title: Text(backupLabelOf(f.name)),
                  trailing: TextButton(
                    child: const Text('復元', style: TextStyle(color: Colors.red)),
                    onPressed: () {
                      Navigator.pop(sheet);
                      _restore(context, f);
                    },
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 12),
      ],
    ),
  );
}

Future<void> _restore(BuildContext context, BackupFile f) async {
  final ok = await _confirmReplace(context, '復元の確認', '復元する');
  if (ok != true || !context.mounted) return;
  try {
    await _actions(context).restore(f);
    if (context.mounted) _snack(context, '復元しました');
  } catch (e) {
    if (context.mounted) _snack(context, '復元失敗: $e');
  }
}

// 全置換の確認（赤いボタン）。⚠️ ドライブ・ほかの端末への影響も必ず書く（BackupActions.replaceImpact）
Future<bool?> _confirmReplace(BuildContext context, String title, String action) => showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(title),
        content: SingleChildScrollView(child: Text(_actions(context).replaceImpact)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog, false), child: const Text('キャンセル')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red, foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(action),
          ),
        ],
      ),
    );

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
    if (ok != true || !context.mounted) return;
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
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red, foregroundColor: Colors.white),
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
    (sheet) => Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Padding(
          padding: EdgeInsets.all(16),
          child: Text('コピー/貼り付けで入出力', style: TextStyle(fontWeight: FontWeight.bold)),
        ),
        ListTile(
          leading: const Icon(Icons.upload_file, color: Colors.green),
          title: const Text('エクスポート（JSON・コピー）'),
          onTap: () {
            Navigator.pop(sheet);
            _showText(context, 'エクスポート（JSON）', _actions(context).exportJson());
          },
        ),
        ListTile(
          leading: const Icon(Icons.download, color: Colors.blue),
          title: const Text('インポート（JSON・貼り付け）'),
          onTap: () {
            Navigator.pop(sheet);
            showPasteImportDialog(context);
          },
        ),
        const SizedBox(height: 12),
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
      if (!mounted) return;
      _snack(context, '読み込み失敗（今のデータはそのままです）: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('インポート（JSON）'),
      content: SizedBox(
        width: double.maxFinite,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: _ctrl,
                maxLines: 8,
                decoration: const InputDecoration(border: OutlineInputBorder(), hintText: 'エクスポートしたJSONを貼り付け'),
              ),
              const SizedBox(height: 12),
              // 💡 このダイアログが確認の画面を兼ねる（ボタンは「取り込む（全置換）」）
              Text(_actions(context).replaceImpact, style: const TextStyle(fontSize: 13)),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('キャンセル')),
        ElevatedButton(onPressed: _import, child: const Text('取り込む（全置換）')),
      ],
    );
  }
}
