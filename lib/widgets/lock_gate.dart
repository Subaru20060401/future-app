// 💡 画面ロック。⚠️ アプリの画面（Navigator）より上に置く（MaterialApp.builder）。
//   以前は一番下の画面だけをロックの画面に替えていたので、履歴などの画面やダイアログを開いたまま離れると、
//   戻ってきてロックが掛かっても、開いていた画面がそのまま見えて操作もできた。
//   ・起動時は、解除するまで中身を組み立てない
//   ・戻ってきてロックしたときは、中身を隠すだけ（入力の途中の内容は、解除すると続きから使える）
import 'package:flutter/material.dart';

import '../lock_service.dart';
import '../screens/lock_screen.dart';

class LockGate extends StatefulWidget {
  const LockGate({super.key, required this.child});
  final Widget child;

  @override
  State<LockGate> createState() => _LockGateState();
}

class _LockGateState extends State<LockGate> with WidgetsBindingObserver {
  final _lock = LockService.instance;
  late bool _opened = !_lock.isLocked;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _lock.addListener(_onLock);
  }

  @override
  void dispose() {
    _lock.removeListener(_onLock);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void _onLock() => setState(() => _opened |= !_lock.isLocked);

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) =>
      state == AppLifecycleState.resumed ? _lock.onResume() : _lock.onLeave();

  @override
  Widget build(BuildContext context) {
    final locked = _lock.isLocked;
    return Stack(
      fit: StackFit.expand,
      children: [
        if (_opened)
          // 隠している間は、描かない・読み上げない・キー操作も届かない・動きも止める
          Offstage(
            offstage: locked,
            child: TickerMode(enabled: !locked, child: ExcludeFocus(excluding: locked, child: widget.child)),
          ),
        // 💡 この上には Navigator が無いので、入力欄に要る Overlay を置く。お知らせ（SnackBar）も分ける（中身の知らせを出さない）
        if (locked)
          Positioned.fill(child: ScaffoldMessenger(child: Overlay.wrap(child: const LockScreen()))),
      ],
    );
  }
}
