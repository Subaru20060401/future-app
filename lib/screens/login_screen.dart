// 💡 Googleログイン画面。「ログインしたら自分のデータが出てくる」ための入口。
//   ⚠️ これは他人からデータを守る仕組みではない（データはこの端末の中にある）。
//     ここでログインを求めるのは、ドライブから自分のデータを降ろすため。
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/drive_link.dart';
import '../app/household_status.dart';
import '../gmail_service.dart';
import '../widgets/drive_sync_dialog.dart';
import '../ui/components.dart';
import '../ui/tokens.dart';
import '../widgets/entry_frame.dart';

class LoginScreen extends ConsumerStatefulWidget {
  const LoginScreen({
    super.key,
    required this.onDone,
  });

  final VoidCallback onDone;

  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends ConsumerState<LoginScreen> {
  bool _busy = false;
  String? _error;
  String? _detail; // 失敗の詳細（原因の切り分け用）

  Future<void> _login() async {
    setState(() {
      _busy = true;
      _error = null;
      _detail = null;
    });
    final ok = await GmailService.instance.requestGmailAccess();
    if (!mounted) return;
    if (!ok) {
      setState(() {
        _busy = false;
        _error = 'ログインできませんでした。';
        _detail = GmailService.instance.lastAuthError;
      });
      return;
    }
    // 💡 「ログインしたらどの端末でも同じデータ」がこの画面の目的なので、
    //   ログインできた時点で同期もONにする（スイッチを2つ探させない）。
    // ⚠️ 端末に保存できないと例外になる。ぐるぐるのまま閉じ込めず、理由を出して選び直せるようにする
    try {
      if (!ref.read(driveSyncSettingsProvider).enabled) {
        await ref.read(driveSyncSettingsProvider.notifier).setEnabled(true);
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = 'ログインできましたが、設定をこの端末に保存できませんでした。';
        _detail = '空き容量を確認してから、もう一度お試しください。';
      });
      return;
    }
    if (!mounted) return;
    await runDriveSyncFrom(context, silent: true);
    if (mounted) widget.onDone();
  }

  @override
  Widget build(BuildContext context) {
    // 💡 ログインできない状況で自分のデータに触れなくなるのを防ぐ逃げ道。
    //   （そもそも他人を締め出す仕組みではないので、閉じ込める意味がない）
    final hasLocalData = ref.watch(hasLocalDataProvider);

    return EntryFrame(
      icon: Icons.savings,
      message: 'Googleでログインすると、どの端末でも同じデータが使えます。',
      children: [
        if (_busy)
          const Center(child: CircularProgressIndicator())
        else
          FilledButton.icon(
            onPressed: _login,
            icon: const Icon(Icons.login),
            label: const Text('Googleでログイン'),
          ),
        if (hasLocalData && !_busy) ...[
          const SizedBox(height: AppSpace.s),
          OutlinedButton(onPressed: widget.onDone, child: const Text('この端末のデータで続ける')),
        ],
        if (_error != null) ...[
          const SizedBox(height: AppSpace.l),
          StatusBanner(kind: BannerKind.error, message: _error!, detail: _detail),
          const SizedBox(height: AppSpace.m),
          // 💡 iPhoneはポップアップが既定でブロックされていることが多い。どこを触ればいいかまで書く。
          const Text(
            '【iPhoneのChromeなら】\n'
            '「…」→ 設定 → コンテンツの設定 →「ポップアップをブロック」をオフにしてから、もう一度お試しください。\n\n'
            '【ログインせずに移したいとき】\n'
            'パソコン側で 設定 → データのバックアップ → ファイルに書き出し（JSON）を保存して、'
            'この端末の「ファイルから読み込み」で取り込めます。',
            style: AppText.caption,
          ),
        ],
      ],
    );
  }
}
