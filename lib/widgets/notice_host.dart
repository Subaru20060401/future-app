// 💡 画面の下に出す帯。短い知らせ（showNotice＝lib/ui/notice.dart）と「元に戻す」（undoProvider。Phase 7d）を、ここ 1 か所で出す。
//   ⚠️ SnackBar にしない: 下から出るシート・ダイアログの後ろに隠れて、読めない・押せない。Navigator の上（MaterialApp.builder の中）に置く
//   ⚠️ 下の画面は child のまま通す（作り直さない）。Overlay の外なので、Tooltip は使えない
//   💡 知らせと「元に戻す」は両方出す（知らせが出たせいで「元に戻す」が消えることが無いように）。知らせは新しいもの 1 つだけ
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/undo.dart';
import '../ui/notice.dart';
import '../ui/tokens.dart';

/// 「元に戻す」を出しておく時間
const Duration kUndoVisibleFor = Duration(seconds: 8);

typedef _Notice = ({String message, String? actionLabel, VoidCallback? onAction});

class NoticeHost extends ConsumerStatefulWidget {
  const NoticeHost({super.key, required this.child});
  final Widget child;

  @override
  ConsumerState<NoticeHost> createState() => _NoticeHostState();
}

class _NoticeHostState extends ConsumerState<NoticeHost> {
  Timer? _undoTimer, _noticeTimer;
  _Notice? _notice;
  bool _undoResult = false; // いまの知らせが「元に戻す」の結果か（次の操作をしたら、前の結果は消す）

  @override
  void dispose() {
    _undoTimer?.cancel();
    _noticeTimer?.cancel();
    super.dispose();
  }

  // 💡 読み上げなどを使っているときは、時間で消さない（読む・押す前に消えないように。閉じるボタンで消す）
  Timer? _after(Duration time, VoidCallback hide) =>
      MediaQuery.of(context).accessibleNavigation ? null : Timer(time, hide);

  void _show(String message, {String? actionLabel, VoidCallback? onAction}) {
    if (!mounted) return;
    _noticeTimer?.cancel();
    _undoResult = false;
    setState(() => _notice = (message: message, actionLabel: actionLabel, onAction: onAction));
    _noticeTimer = _after(noticeDuration(message), _closeNotice);
  }

  void _closeNotice() {
    _noticeTimer?.cancel();
    if (mounted) setState(() => _notice = null);
  }

  void _undo(UndoOffer offer) {
    _show(ref.read(undoProvider.notifier).undo(offer) ?? '元に戻しました');
    _undoResult = true;
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(undoProvider, (_, next) {
      if (next == null) return;
      if (_undoResult && _notice != null) _closeNotice();
      _undoTimer?.cancel();
      _undoTimer = _after(kUndoVisibleFor, () => ref.read(undoProvider.notifier).close(next));
    });
    final offer = ref.watch(undoProvider);
    final notice = _notice;
    final media = MediaQuery.of(context);
    // 💡 下のタブ・キーボードを隠さない高さ
    final bottom = media.viewInsets.bottom > 0 ? media.viewInsets.bottom + AppSpace.s : media.viewPadding.bottom + 80;
    return NoticeScope(
      show: _show,
      child: Stack(
        children: [
          widget.child,
          if (notice != null || offer != null)
            Positioned(
              left: AppSpace.m,
              right: AppSpace.m,
              bottom: bottom,
              child: Center(
                heightFactor: 1,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 560),
                  child: Column(mainAxisSize: MainAxisSize.min, spacing: AppSpace.s, children: [
                    if (notice != null)
                      _Bar(
                        key: const Key('notice-bar'),
                        message: notice.message,
                        actionLabel: notice.actionLabel,
                        onAction: () {
                          _closeNotice();
                          notice.onAction?.call();
                        },
                        onClose: _closeNotice,
                      ),
                    if (offer != null)
                      _Bar(
                        key: const Key('undo-bar'),
                        message: offer.message,
                        actionLabel: '元に戻す',
                        onAction: () => _undo(offer),
                        onClose: () => ref.read(undoProvider.notifier).close(offer),
                      ),
                  ]),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _Bar extends StatelessWidget {
  const _Bar({super.key, required this.message, this.actionLabel, required this.onAction, required this.onClose});

  final String message;
  final String? actionLabel;
  final VoidCallback onAction, onClose;

  @override
  Widget build(BuildContext context) => Semantics(
        container: true,
        liveRegion: true,
        child: Material(
          color: AppColors.info,
          elevation: 6,
          borderRadius: BorderRadius.circular(AppRadius.m),
          child: Padding(
            padding: const EdgeInsets.only(left: AppSpace.l, right: AppSpace.xs),
            child: Row(
              children: [
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: AppSpace.m),
                    child: Text(message, style: AppText.body.copyWith(color: Colors.white)),
                  ),
                ),
                if (actionLabel != null)
                  TextButton(
                    style: TextButton.styleFrom(foregroundColor: AppColors.brandSelected),
                    onPressed: onAction,
                    child: Text(actionLabel!),
                  ),
                IconButton(
                  constraints: const BoxConstraints(minWidth: AppSpace.minTap, minHeight: AppSpace.minTap),
                  icon: const Icon(Icons.close, size: 20, color: Colors.white, semanticLabel: '閉じる'),
                  onPressed: onClose,
                ),
              ],
            ),
          ),
        ),
      );
}
