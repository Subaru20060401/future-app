// 💡 ダイアログの入力の誤りを 1 行で出す（色だけに頼らず、印と文字で伝える）
import 'package:flutter/material.dart';

class FormErrorLine extends StatelessWidget {
  const FormErrorLine(this.message, {super.key});

  final String message;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Icons.error_outline, size: 16, color: Theme.of(context).colorScheme.error),
            const SizedBox(width: 4),
            Expanded(
              child: Text(message, style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.error)),
            ),
          ],
        ),
      );
}
