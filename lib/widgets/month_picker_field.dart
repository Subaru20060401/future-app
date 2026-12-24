// 💡 「何年何月」を選ぶ欄（定期支払いの開始月など）。◀ ▶ で 1 か月ずつ動かし、
//   タップで年と月を選べる。allowUnset のときは「未設定」にも戻せる（以前の版のデータ用）。
//   ⚠️ 計算はしない。選んだ月（その月の 1 日）を返すだけ。
import 'package:flutter/material.dart';

import '../ui/tokens.dart';

String yearMonthLabel(DateTime? m) => m == null ? '未設定' : '${m.year}年${m.month}月';

class MonthPickerField extends StatelessWidget {
  const MonthPickerField({
    super.key,
    required this.label,
    required this.value,
    required this.onChanged,
    this.allowUnset = false,
    this.unsetHint = '',
    this.fallback,
    this.unsetLabel = '未設定',
    this.unsetAction = '未設定に戻す',
    this.first,
  });

  final String label;
  final DateTime? value;
  final ValueChanged<DateTime?> onChanged;
  final bool allowUnset;
  final String unsetHint;
  // 未設定から ◀ ▶ を押したときの出発点（今月など）
  final DateTime? fallback;
  final String unsetLabel; // 選んでいないときの言葉
  final String unsetAction; // 選んでいない状態に戻すボタン
  final DateTime? first; // 選べる最初の月（終了月は開始月から）

  bool _allowed(DateTime m) => first == null || !m.isBefore(first!);

  DateTime get _base => value ?? fallback ?? DateTime(2026, 1);

  void _shift(int months) {
    final b = _base;
    final m = DateTime(b.year, b.month + months);
    onChanged(_allowed(m) ? m : first);
  }

  Future<void> _pick(BuildContext context) async {
    final b = _base;
    var year = b.year;
    final picked = await showDialog<DateTime>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setLocal) => AlertDialog(
          title: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              IconButton(
                tooltip: '前の年',
                icon: const Icon(Icons.chevron_left),
                onPressed: () => setLocal(() => year--),
              ),
              Text('$year年'),
              IconButton(
                tooltip: '次の年',
                icon: const Icon(Icons.chevron_right),
                onPressed: () => setLocal(() => year++),
              ),
            ],
          ),
          content: SizedBox(
            width: 280,
            child: Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (var m = 1; m <= 12; m++)
                  ChoiceChip(
                    label: Text('$m月'),
                    selected: value != null && value!.year == year && value!.month == m,
                    onSelected: _allowed(DateTime(year, m)) ? (_) => Navigator.pop(context, DateTime(year, m)) : null,
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('キャンセル')),
          ],
        ),
      ),
    );
    if (picked != null) onChanged(picked);
  }

  @override
  Widget build(BuildContext context) => InputDecorator(
        decoration: InputDecoration(
          labelText: label,
          floatingLabelBehavior: FloatingLabelBehavior.always,
          contentPadding: const EdgeInsets.symmetric(horizontal: AppSpace.xs, vertical: 2),
          helperText: value == null && unsetHint.isNotEmpty ? unsetHint : null,
          helperMaxLines: 3,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                IconButton(
                  tooltip: '1か月前',
                  icon: const Icon(Icons.chevron_left),
                  onPressed: () => _shift(-1),
                ),
                Expanded(
                  child: TextButton(
                    onPressed: () => _pick(context),
                    child: Text(value == null ? unsetLabel : yearMonthLabel(value), style: AppText.title),
                  ),
                ),
                IconButton(
                  tooltip: '1か月後',
                  icon: const Icon(Icons.chevron_right),
                  onPressed: () => _shift(1),
                ),
              ],
            ),
            if (allowUnset && value != null)
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(onPressed: () => onChanged(null), child: Text(unsetAction)),
              ),
          ],
        ),
      );
}
