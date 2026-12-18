// 💡 Gemini の API キーとモデルの設定のシート（設定画面と、画像からシフトを読み取る画面の両方から開く）。
// ⚠️ 移行の途中: まだ GeminiClient を直接使う（Phase 5-7 で端末の設定と一緒に ViewModel へ移す）。
//   キーは既定でメモリのみ。保存キーは local_ 始まりで、書き出し・ドライブ同期・診断に含めない
import 'package:flutter/material.dart';

import '../gemini_client.dart';
import 'app_sheet.dart';

Future<void> showGeminiSettingsSheet(BuildContext context) async {
  final g = GeminiClient.instance;
  await g.load();
  final keyCtrl = TextEditingController();
  final modelCtrl = TextEditingController(text: g.model);
  var remember = g.keySaved;
  var hide = true;
  String? info;
  var busy = false;
  if (!context.mounted) return;
  await showAppSheet<void>(
    context,
    (ctx) => StatefulBuilder(
      builder: (ctx, setSheet) => Padding(
        padding: EdgeInsets.fromLTRB(16, 16, 16, 16 + MediaQuery.of(ctx).viewInsets.bottom),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('Gemini（シフト画像の読み取り）',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
            const SizedBox(height: 6),
            const Text(
              'Google AI Studio（aistudio.google.com）で発行した自分のAPIキーを使います。'
              'キーはこの端末の中だけで使い、バックアップやドライブ同期には入りません。',
              style: TextStyle(fontSize: 12, color: Colors.black54),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: keyCtrl,
              obscureText: hide,
              autocorrect: false,
              enableSuggestions: false,
              decoration: InputDecoration(
                labelText: g.hasKey ? 'APIキー（入力済み・変えるときだけ入力）' : 'APIキー',
                border: const OutlineInputBorder(),
                suffixIcon: IconButton(
                  icon: Icon(hide ? Icons.visibility : Icons.visibility_off),
                  onPressed: () => setSheet(() => hide = !hide),
                ),
              ),
            ),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              value: remember,
              onChanged: (v) => setSheet(() => remember = v ?? false),
              title: const Text('この端末に保存する', style: TextStyle(fontSize: 14)),
              subtitle: const Text('オフにすると、アプリを開き直すたびに入力が必要です',
                  style: TextStyle(fontSize: 12)),
            ),
            const SizedBox(height: 4),
            TextField(
              controller: modelCtrl,
              decoration: const InputDecoration(
                labelText: 'モデル',
                helperText: '分からなければ「一覧から選ぶ」を押してください',
                border: OutlineInputBorder(),
              ),
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                icon: const Icon(Icons.list),
                label: const Text('一覧から選ぶ'),
                onPressed: busy
                    ? null
                    : () async {
                        if (keyCtrl.text.trim().isNotEmpty) {
                          await g.setKey(keyCtrl.text, remember: remember);
                        }
                        setSheet(() {
                          busy = true;
                          info = null;
                        });
                        try {
                          final models = await g.listModels();
                          if (!ctx.mounted) return;
                          final picked = await showAppSheet<String>(
                            ctx,
                            (c2) => Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Padding(
                                  padding: EdgeInsets.all(12),
                                  child: Text('使えるモデル',
                                      style: TextStyle(fontWeight: FontWeight.bold)),
                                ),
                                for (final m in models)
                                  ListTile(
                                    dense: true,
                                    title: Text(m),
                                    onTap: () => Navigator.pop(c2, m),
                                  ),
                              ],
                            ),
                          );
                          if (picked != null) modelCtrl.text = picked;
                          if (models.isEmpty) info = '使えるモデルが見つかりませんでした';
                        } catch (e) {
                          info = '$e';
                        } finally {
                          if (ctx.mounted) setSheet(() => busy = false);
                        }
                      },
              ),
            ),
            if (info != null) Text(info!, style: const TextStyle(color: Colors.red, fontSize: 12)),
            const SizedBox(height: 8),
            Row(
              children: [
                if (g.hasKey)
                  TextButton(
                    onPressed: () async {
                      await g.clearKey();
                      if (ctx.mounted) Navigator.pop(ctx);
                    },
                    child: const Text('キーを消す', style: TextStyle(color: Colors.red)),
                  ),
                const Spacer(),
                FilledButton(
                  onPressed: () async {
                    if (keyCtrl.text.trim().isNotEmpty) {
                      await g.setKey(keyCtrl.text, remember: remember);
                    } else if (g.hasKey && remember != g.keySaved) {
                      // 保存のオン／オフだけ変えた
                      await g.setKey(g.currentKeyForResave, remember: remember);
                    }
                    await g.setModel(modelCtrl.text);
                    if (ctx.mounted) Navigator.pop(ctx);
                  },
                  child: const Text('保存'),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  );
  keyCtrl.dispose();
  modelCtrl.dispose();
}
