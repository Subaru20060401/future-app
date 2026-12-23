// 💡 アプリを開く前の関所。
//   ① Googleログイン（ログインしたらドライブから自分のデータが降りてくる）。設定でONにしたときだけ働く。
//   ② 端末の保存データを読み終えたか。⚠️ 読めなかったら、ふだんの画面は出さない（空の家計簿を正しいものとして見せず、
//     起動時の同期・自動保存も始めない）。読み直し・復元の画面だけを出す
//   画面ロックは lock_gate.dart（開いている画面ごと隠すので、ここより上）
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/drive_link.dart';
import '../app/household_status.dart';
import '../app/providers.dart';
import '../gmail_service.dart';
import '../screens/login_screen.dart';
import '../ui/features/startup/widgets/startup_failed_screen.dart';

class AppGate extends ConsumerStatefulWidget {
  const AppGate({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<AppGate> createState() => _AppGateState();
}

class _AppGateState extends ConsumerState<AppGate> {
  bool _loginDone = false;
  bool _checkingLogin = true;

  @override
  void initState() {
    super.initState();
    _checkLogin();
  }

  Future<void> _checkLogin() async {
    final session = ref.read(householdSessionProvider);
    // 💡 ログインを求めない設定でも、連携の記憶は読んでおく。
    //   再開時の「黙って取り直す」が signedInOnce を見るため。
    await GmailService.instance.loadAuthState();
    // ⚠️ 設定を読み終えてから判定する。読み終える前は「求めない」の初期値なので、確認を飛ばして
    //   あとから設定が届き、連携済みの人にもログインの画面を出してしまう
    await session.ready;
    if (!session.driveSyncRecord.requireGoogleLogin) {
      if (mounted) setState(() => _checkingLogin = false);
      return;
    }
    // 💡 一度でも連携できていればログイン画面は出さない。
    //   ブラウザ版はアクセストークンが1時間で切れるため、毎回ここで止めると
    //   開くたびにログインを求められてしまう。
    //   実際の権限は同期やメール取得のときに、その場で求める。
    await GmailService.instance.loadAuthState();
    if (GmailService.instance.signedInOnce) {
      GmailService.instance.signInSilently(); // 裏で復帰を試みる
      if (!mounted) return;
      setState(() {
        _loginDone = true;
        _checkingLogin = false;
      });
      return;
    }
    await GmailService.instance.signInSilently();
    final ok = await GmailService.instance.hasGmailAccess();
    if (!mounted) return;
    setState(() {
      _loginDone = ok;
      _checkingLogin = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    // 💡 読めなかったときは、ログインを求めるより先に復旧の画面を出す（ドライブからの復元もここからできる）
    switch (ref.watch(startupPhaseProvider)) {
      case StartupPhase.loading:
        return const Scaffold(body: Center(child: CircularProgressIndicator()));
      case StartupPhase.failed:
        return const StartupFailedScreen();
      case StartupPhase.ready || StartupPhase.recovery:
        break;
    }

    final required = ref.watch(driveSyncSettingsProvider.select((s) => s.requireGoogleLogin));
    if (required && !_loginDone) {
      if (_checkingLogin) {
        return const Scaffold(body: Center(child: CircularProgressIndicator()));
      }
      return LoginScreen(
        onDone: () => setState(() => _loginDone = true),
      );
    }
    return widget.child;
  }
}
