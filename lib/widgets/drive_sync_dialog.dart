// 💡 Googleドライブ同期の実行と、競合したときの選択ダイアログ。
//   家計データなので、どちらも変わっているときは必ずユーザーに選ばせる。
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../app/drive_link.dart';
import '../app/household_session.dart';
import '../app/providers.dart';
import '../domain/household/household_diff.dart';
import '../drive_sync.dart';
import '../money_format.dart';

String _fmt(DateTime? d) =>
    d == null ? '—' : DateFormat('M/d HH:mm').format(d.toLocal());

// 同期を1回まわす。競合したらダイアログで選ばせる。
// 戻り値: 実際に何かした（アップロード/取り込み）なら true。
//
// 💡 pullOnly: 同期をONにしていない状態（ログインしただけ）で使う。
//   勝手にアップロードはせず、ドライブに置いてあるものを降ろす方向だけ行う。
// 💡 sync: テストでドライブの窓口を差し替えるとき（ふだんは DriveSync.instance）
//
// ⚠️ できたのは「最新（upToDate）」になったときだけ。以前は「失敗（error）以外」をできたとしていたので、
//   保存の途中で連携が切れた（notSignedIn）・連携の復帰中（restoringAuth）でも「ドライブへ保存しました」と出て
//   true を返していた（何も上がっていないのに済んだように見えた）
Future<bool> runDriveSync(
  BuildContext context,
  HouseholdSession session, {
  bool silent = false,
  bool pullOnly = false,
  DriveSync? sync,
}) async {
  final drive = sync ?? DriveSync.instance;
  // 💡 silent は「順調なときに黙る」ためのもの。
  //   失敗まで黙ると「ログインしても何も起きない」になるので、エラーは必ず出す。
  void toast(String text, {Color? color, bool always = false}) {
    if (!context.mounted || (silent && !always)) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text), backgroundColor: color));
  }

  final r = await drive.check(session);
  if (!context.mounted) return false;

  switch (r.state) {
    case DriveSyncState.upToDate:
      toast('ドライブと同じ内容です');
      return false;

    case DriveSyncState.restoringAuth:
      return false; // 💡 ページ移動中に未連携の警告を重ねない

    case DriveSyncState.notSignedIn:
    case DriveSyncState.error:
    case DriveSyncState.localChangedSinceCheck: // check は返さないが、網羅のため
      toast(r.message, color: Colors.orange[800], always: true);
      return false;

    case DriveSyncState.noRemote:
    case DriveSyncState.localNewer:
      // 同期OFFのまま勝手に上げない（ユーザーが許可していない）
      if (pullOnly) return false;
      final up = await drive.pushNow(session);
      final pushed = up.state == DriveSyncState.upToDate;
      toast(
        pushed ? 'ドライブへ保存しました' : up.message,
        color: pushed ? null : Colors.orange[800],
        always: !pushed,
      );
      return pushed;

    case DriveSyncState.remoteNewer:
      // こちらに未同期の変更が無いので、そのまま取り込んで安全
      // ⚠️ ただし判定のあとにこの端末で変更していたら取り込まない（basedOn で確かめる）
      final down = await drive.pullNow(session, basedOn: r);
      final failed = down.state != DriveSyncState.upToDate;
      toast(
        failed ? down.message : '別の端末の変更を取り込みました（${r.remote?.device ?? ''}）',
        color: failed ? Colors.orange[800] : null,
        always: failed,
      );
      return !failed;

    case DriveSyncState.conflict:
      // 💡 ここを取りこぼすと「ログインしたのに何も起きない」になる。
      //   両方にデータがあるのは普通の状況なので、必ず選ばせる。
      final keep = await _askConflict(
        context,
        session,
        r.remote!,
        pullOnly: pullOnly,
      );
      if (keep == null || !context.mounted) return false;
      if (keep == _Keep.local) {
        if (pullOnly) return false; // 同期OFFなら「この端末のまま」＝何もしない
        final up = await drive.pushNow(session, over: r);
        final pushed = up.state == DriveSyncState.upToDate;
        toast(
          pushed ? 'この端末の内容で上書きしました' : up.message,
          color: pushed ? null : Colors.orange[800],
          always: !pushed,
        );
        return pushed;
      }
      final down = await drive.pullNow(session, chosen: r);
      final pulled = down.state == DriveSyncState.upToDate;
      toast(
        pulled ? 'ドライブの内容で置き換えました' : down.message,
        color: pulled ? null : Colors.orange[800],
        always: !pulled,
      );
      return pulled;
  }
}

/// 💡 Riverpod の画面（ViewModel へ移した画面）から同期を 1 回まわす。
///   ⚠️ 移行中の橋渡し（中身は runDriveSync のまま）。Phase 6 で同期の仕組み（SyncCoordinator）へ差し替える
Future<bool> runDriveSyncFrom(BuildContext context, {bool silent = false, bool pullOnly = false}) {
  final c = ProviderScope.containerOf(context, listen: false);
  return runDriveSync(context, c.read(householdSessionProvider),
      silent: silent, pullOnly: pullOnly, sync: c.read(driveSyncProvider));
}

enum _Keep { local, remote }

Future<_Keep?> _askConflict(
  BuildContext context,
  HouseholdSession session,
  DriveSnapshot remote, {
  bool pullOnly = false,
}) {
  final diff = diffWithBackup(session.store.state, remote.json);
  return showDialog<_Keep>(
    context: context,
    barrierDismissible: false,
    builder: (_) => AlertDialog(
      title: Text(pullOnly ? 'ドライブのデータを取り込みますか？' : 'どちらの内容を残しますか？'),
      scrollable: true, // 文字を大きくしている・違いが多いとき
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            pullOnly
                ? 'ドライブに別の端末のデータがあります。'
                      '取り込むと、この端末のデータは置き換わります。'
                : 'この端末と別の端末で、違う変更が保存されています。'
                      '選ばなかった方の変更は消えます。',
            style: const TextStyle(fontSize: 13),
          ),
          const SizedBox(height: 12),
          Text(
            'この端末（${session.deviceLabel}）\n'
            '最終変更 ${_fmt(session.store.state.dataUpdatedAt)}',
          ),
          const SizedBox(height: 8),
          Text(
            'ドライブ（${remote.device}）\n'
            '最終変更 ${_fmt(remote.updatedAt)}',
          ),
          if (diff != null) ...[
            const SizedBox(height: 16),
            const Text('違うところ', style: TextStyle(fontWeight: FontWeight.bold)),
            for (final l in diff.lines) _DiffRow(l),
            if (diff.otherDiffers)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  diff.lines.isEmpty ? '細かい設定や、済ませた印だけが違います' : 'ほかに、細かい設定や済ませた印も違います',
                  style: const TextStyle(fontSize: 12),
                ),
              ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('あとで'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context, _Keep.local),
          child: Text(pullOnly ? 'このまま使う' : 'この端末を残す'),
        ),
        ElevatedButton(
          onPressed: () => Navigator.pop(context, _Keep.remote),
          child: Text(pullOnly ? '取り込む' : 'ドライブを残す'),
        ),
      ],
    ),
  );
}

class _DiffRow extends StatelessWidget {
  const _DiffRow(this.line);
  final HouseholdDiffLine line;

  @override
  Widget build(BuildContext context) {
    String text(int v) => line.isMoney ? yen(v) : '$v件';
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(line.label, style: const TextStyle(fontSize: 12)),
          // 💡 左右の位置だけで区別しない（どちらの値かを言葉で書く）
          Text(line.a == line.b ? 'どちらも${text(line.a)}（中身が違います）' : 'この端末 ${text(line.a)} ／ ドライブ ${text(line.b)}'),
        ],
      ),
    );
  }
}
