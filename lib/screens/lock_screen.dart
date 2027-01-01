// 💡 パスワード入力画面。ロック中はこれだけを表示する（データは一切見せない）。
//   Chromeなどのパスワード管理から自動入力できるよう autofillHints を付けている。
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../lock_service.dart';
import '../ui/tokens.dart';
import '../widgets/entry_frame.dart';

class LockScreen extends StatefulWidget {
  const LockScreen({super.key});

  @override
  State<LockScreen> createState() => _LockScreenState();
}

class _LockScreenState extends State<LockScreen> {
  final _ctrl = TextEditingController();
  String? _error;
  int _failures = 0;
  bool _show = false; // 自動入力された中身を確認できるように

  @override
  void initState() {
    super.initState();
    // 生体認証が使えるなら先に試す（成功すれば入力不要）
    WidgetsBinding.instance.addPostFrameCallback((_) => _tryBiometric());
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _tryBiometric() async {
    if (!LockService.instance.biometricEnabled) return;
    await LockService.instance.authenticateBiometric(); // できたら LockService が解除を知らせる
  }

  void _submit() {
    if (LockService.instance.verify(_ctrl.text)) {
      // 💡 ブラウザのパスワード管理に「保存しますか？」を出させる合図。
      //   これを呼ばないとChromeは記憶してくれない。
      TextInput.finishAutofillContext();
      LockService.instance.unlock(); // この画面は消える
      return;
    }
    setState(() {
      _failures++;
      _error = 'パスワードが違います';
      _ctrl.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    return EntryFrame(
      icon: Icons.lock,
      message: 'パスワードを入力してください',
      children: [
        // 💡 AutofillGroup + autofillHints で、Chromeなどの
        //   パスワード管理から自動入力できるようにする。
        AutofillGroup(
          child: TextField(
            controller: _ctrl,
            autofocus: true,
            obscureText: !_show,
            autofillHints: const [AutofillHints.password],
            keyboardType: TextInputType.visiblePassword,
            maxLength: LockService.maxLength,
            decoration: InputDecoration(
              labelText: 'パスワード',
              counterText: '',
              errorText: _error,
              suffixIcon: IconButton(
                tooltip: _show ? 'パスワードを隠す' : 'パスワードを表示',
                icon: Icon(_show ? Icons.visibility_off : Icons.visibility),
                onPressed: () => setState(() => _show = !_show),
              ),
            ),
            onSubmitted: (_) => _submit(),
          ),
        ),
        const SizedBox(height: AppSpace.l),
        FilledButton(onPressed: _submit, child: const Text('開く')),
        if (LockService.instance.biometricEnabled)
          TextButton.icon(
            onPressed: _tryBiometric,
            icon: const Icon(Icons.face),
            label: const Text('Face ID / Touch ID で開く'),
          ),
        if (_failures >= 3) ...[
          const SizedBox(height: AppSpace.m),
          const Text(
            'パスワードを忘れた場合は、ブラウザのサイトデータを消すとロックは外れますが、'
            'この端末のデータも消えます。ドライブ同期がONなら別の端末から復元できます。',
            style: AppText.caption,
          ),
        ],
      ],
    );
  }
}
