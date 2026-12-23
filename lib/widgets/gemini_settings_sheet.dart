// 💡 Gemini の API キーとモデルの設定のシート（設定画面と、画像からシフトを読み取る画面の両方から開く）。
//   読み書きは geminiSettingsProvider（lib/app/gemini_settings.dart）を通す。
// ⚠️ キーは画面に出さない（入力済みかだけ）。既定でメモリのみ。保存キーは local_ 始まりで、書き出し・ドライブ同期・診断に含めない
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/gemini_settings.dart';
import '../gemini_client.dart' show GeminiException;
import 'app_sheet.dart';

Future<void> showGeminiSettingsSheet(BuildContext context) async {
  final container = ProviderScope.containerOf(context, listen: false);
  final initial = await container.read(geminiSettingsProvider.notifier).load();
  if (!context.mounted) return;
  await showAppSheet<void>(context, (_) => _GeminiSettingsForm(initial: initial));
}

class _GeminiSettingsForm extends ConsumerStatefulWidget {
  const _GeminiSettingsForm({required this.initial});

  final GeminiSettings initial;

  @override
  ConsumerState<_GeminiSettingsForm> createState() => _GeminiSettingsFormState();
}

class _GeminiSettingsFormState extends ConsumerState<_GeminiSettingsForm> {
  final _key = TextEditingController();
  late final _model = TextEditingController(text: widget.initial.model);
  late bool _remember = widget.initial.keySaved;
  bool _hide = true;
  bool _busy = false;
  String? _info;

  GeminiSettingsNotifier get _settings => ref.read(geminiSettingsProvider.notifier);

  @override
  void dispose() {
    _key.dispose();
    _model.dispose();
    super.dispose();
  }

  Future<void> _pickModel() async {
    setState(() {
      _busy = true;
      _info = null;
    });
    try {
      final models = await _settings.listModels(key: _key.text, remember: _remember);
      if (!mounted) return;
      final picked = await showAppSheet<String>(
        context,
        (c) => Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.all(12),
              child: Text('使えるモデル', style: TextStyle(fontWeight: FontWeight.bold)),
            ),
            for (final m in models)
              ListTile(
                dense: true,
                title: Text(m),
                onTap: () => Navigator.pop(c, m),
              ),
          ],
        ),
      );
      if (!mounted) return;
      if (picked != null) _model.text = picked;
      if (models.isEmpty) _info = '使えるモデルが見つかりませんでした';
    } catch (e) {
      _info = '$e';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _clearKey() => _applyAndClose(_settings.clearKey);

  Future<void> _save() =>
      _applyAndClose(() => _settings.save(key: _key.text, remember: _remember, model: _model.text));

  /// できたら閉じる。端末に保存できなければ、閉じずに理由を出す
  Future<void> _applyAndClose(Future<void> Function() change) async {
    try {
      await change();
      if (mounted) Navigator.pop(context);
    } on GeminiException catch (e) {
      if (mounted) setState(() => _info = e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final hasKey = ref.watch(geminiSettingsProvider.select((s) => s.hasKey));
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 16, 16, 16 + MediaQuery.of(context).viewInsets.bottom),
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
          controller: _key,
          obscureText: _hide,
          autocorrect: false,
          enableSuggestions: false,
          decoration: InputDecoration(
            labelText: hasKey ? 'APIキー（入力済み・変えるときだけ入力）' : 'APIキー',
            border: const OutlineInputBorder(),
            suffixIcon: IconButton(
              icon: Icon(_hide ? Icons.visibility : Icons.visibility_off),
              onPressed: () => setState(() => _hide = !_hide),
            ),
          ),
        ),
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          value: _remember,
          onChanged: (v) => setState(() => _remember = v ?? false),
          title: const Text('この端末に保存する', style: TextStyle(fontSize: 14)),
          subtitle: const Text('オフにすると、アプリを開き直すたびに入力が必要です',
              style: TextStyle(fontSize: 12)),
        ),
        const SizedBox(height: 4),
        TextField(
          controller: _model,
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
            onPressed: _busy ? null : _pickModel,
          ),
        ),
        if (_info != null) Text(_info!, style: const TextStyle(color: Colors.red, fontSize: 12)),
        const SizedBox(height: 8),
        Row(
          children: [
            if (hasKey)
              TextButton(
                onPressed: _clearKey,
                child: const Text('キーを消す', style: TextStyle(color: Colors.red)),
              ),
            const Spacer(),
            FilledButton(
              onPressed: _save,
              child: const Text('保存'),
            ),
          ],
        ),
      ],
      ),
    );
  }
}
