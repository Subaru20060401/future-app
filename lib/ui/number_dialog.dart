// 💡 数字を 1 つ入れるダイアログ（予算・実給料・交通費・割増・カードの金利）。
//   ⚠️ 読めない数字を 0 円や既定の値として黙って保存しない。[submit] が理由を返したら、閉じずに欄の下へ出す
//   読み方と範囲は lib/domain/rules/value_limits.dart（ここでは判定しない）
import 'package:flutter/material.dart';

Future<void> showNumberDialog(
  BuildContext context, {
  required String title,
  required String initial,
  required InputDecoration decoration,
  required String? Function(String text) submit, // 保存する。入力に問題があれば理由（保存しない）
  bool decimal = false,
  String action = '決定',
}) =>
    showDialog<void>(
      context: context,
      builder: (_) => _NumberDialog(
          title: title, initial: initial, decoration: decoration, submit: submit, decimal: decimal, action: action),
    );

class _NumberDialog extends StatefulWidget {
  const _NumberDialog({
    required this.title,
    required this.initial,
    required this.decoration,
    required this.submit,
    required this.decimal,
    required this.action,
  });

  final String title;
  final String initial;
  final InputDecoration decoration;
  final String? Function(String text) submit;
  final bool decimal;
  final String action;

  @override
  State<_NumberDialog> createState() => _NumberDialogState();
}

class _NumberDialogState extends State<_NumberDialog> {
  late final TextEditingController _text = TextEditingController(text: widget.initial);
  String? _problem;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _submit() {
    final problem = widget.submit(_text.text);
    if (problem == null) {
      Navigator.pop(context);
    } else {
      setState(() => _problem = problem);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(widget.title),
        content: TextField(
          controller: _text,
          keyboardType: TextInputType.numberWithOptions(decimal: widget.decimal),
          decoration: widget.decoration.copyWith(errorText: _problem, errorMaxLines: 3),
          onChanged: (_) {
            if (_problem != null) setState(() => _problem = null);
          },
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('キャンセル')),
          ElevatedButton(onPressed: _submit, child: Text(widget.action)),
        ],
      );
}
