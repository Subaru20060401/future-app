// 💡 数字を 1 つ入れるダイアログ（予算・実給料・交通費・割増・カードの金利）。
//   ⚠️ 読めない数字を 0 円や既定の値として黙って保存しない。[submit] が理由を返したら、閉じずに欄の下へ出す
//   読み方と範囲は lib/domain/rules/value_limits.dart（ここでは判定しない）
import 'package:flutter/material.dart';

import '../widgets/edit_check.dart';

Future<void> showNumberDialog(
  BuildContext context, {
  required String title,
  required String initial,
  required InputDecoration decoration,
  required String? Function(String text) submit, // 保存する。入力に問題があれば理由（保存しない）
  EditCheck? check, // 保存する値を直接書き直すとき（開いている間に、別のタブなどで変わっていないか）
  bool decimal = false,
  String action = '決定',
}) =>
    showDialog<void>(
      context: context,
      builder: (_) => _NumberDialog(
          title: title,
          initial: initial,
          decoration: decoration,
          submit: submit,
          check: check,
          decimal: decimal,
          action: action),
    );

class _NumberDialog extends StatefulWidget {
  const _NumberDialog({
    required this.title,
    required this.initial,
    required this.decoration,
    required this.submit,
    required this.check,
    required this.decimal,
    required this.action,
  });

  final String title;
  final String initial;
  final InputDecoration decoration;
  final String? Function(String text) submit;
  final EditCheck? check;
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

  Future<void> _submit() async {
    if (widget.check case final check?) {
      if (!await check.confirm(context) || !mounted) return;
    }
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
