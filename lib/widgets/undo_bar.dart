// 💡 「元に戻す」の帯（Phase 7d）。最後にした操作（undoProvider）を画面の下に出し、少しすると消える。
//   ⚠️ SnackBar にしない: 下から出るシート・ダイアログの後ろに隠れて押せない。Navigator の上（MaterialApp.builder の中）に置く
//   ⚠️ 下の画面は child のまま通す（作り直さない）。Overlay の外なので、Tooltip は使えない
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/undo.dart';
import '../ui/tokens.dart';

/// 出しておく時間
const Duration kUndoVisibleFor = Duration(seconds: 8);
const Duration _kResultVisibleFor = Duration(seconds: 4);

class UndoBar extends ConsumerStatefulWidget {
  const UndoBar({super.key, required this.child});
  final Widget child;

  @override
  ConsumerState<UndoBar> createState() => _UndoBarState();
}

class _UndoBarState extends ConsumerState<UndoBar> {
  Timer? _timer;
  String? _result; // 押した結果（戻した・戻せなかった理由）

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _hideAfter(Duration time, VoidCallback hide) {
    _timer?.cancel();
    // 💡 読み上げなどを使っているときは、時間で消さない（押す前に消えないように。閉じるボタンで消す）
    if (MediaQuery.of(context).accessibleNavigation) return;
    _timer = Timer(time, hide);
  }

  void _undo(UndoOffer offer) {
    final problem = ref.read(undoProvider.notifier).undo(offer);
    setState(() => _result = problem ?? '元に戻しました');
    _hideAfter(problem == null ? _kResultVisibleFor : kUndoVisibleFor, _closeResult);
  }

  void _closeResult() {
    _timer?.cancel();
    if (mounted) setState(() => _result = null);
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(undoProvider, (_, next) {
      if (next == null) return;
      if (_result != null) setState(() => _result = null);
      _hideAfter(kUndoVisibleFor, () => ref.read(undoProvider.notifier).close(next));
    });
    final offer = ref.watch(undoProvider);
    final result = _result;
    return Stack(
      children: [
        widget.child,
        if (offer != null)
          _Bar(
            message: offer.message,
            onUndo: () => _undo(offer),
            onClose: () => ref.read(undoProvider.notifier).close(offer),
          )
        else if (result != null)
          _Bar(message: result, onClose: _closeResult),
      ],
    );
  }
}

class _Bar extends StatelessWidget {
  const _Bar({required this.message, this.onUndo, required this.onClose});

  final String message;
  final VoidCallback? onUndo;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    // 💡 下のタブ・キーボードを隠さない高さ
    final bottom = media.viewInsets.bottom > 0 ? media.viewInsets.bottom + AppSpace.s : media.viewPadding.bottom + 88;
    return Positioned(
      left: AppSpace.m,
      right: AppSpace.m,
      bottom: bottom,
      child: Center(
        heightFactor: 1,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: Semantics(
            container: true,
            liveRegion: true,
            child: Material(
              key: const Key('undo-bar'),
              color: AppColors.info,
              elevation: 6,
              borderRadius: BorderRadius.circular(14),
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
                    if (onUndo != null)
                      TextButton(
                        style: TextButton.styleFrom(
                          foregroundColor: const Color(0xFFFFD6E5),
                          minimumSize: const Size(AppSpace.minTap, AppSpace.minTap),
                          textStyle: AppText.body.copyWith(fontWeight: FontWeight.bold),
                        ),
                        onPressed: onUndo,
                        child: const Text('元に戻す'),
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
          ),
        ),
      ),
    );
  }
}
