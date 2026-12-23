// 💡 動作の記録の画面（Phase 7g）。保存・メールの確認・ドライブの同期が、いつうまくいって、いつ失敗したか
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../tokens.dart';
import '../view_models/event_log_view_model.dart';

class EventLogScreen extends ConsumerWidget {
  const EventLogScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final days = ref.watch(eventLogDaysProvider);
    final actions = ref.read(eventLogActionsProvider);
    return Scaffold(
      appBar: AppBar(
        title: const Text('動作の記録'),
        actions: [
          IconButton(
            tooltip: '記録をコピー',
            onPressed: days.isEmpty
                ? null
                : () {
                    Clipboard.setData(ClipboardData(text: actions.asText()));
                    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('コピーしました')));
                  },
            icon: const Icon(Icons.copy),
          ),
          IconButton(
            tooltip: '記録を消す',
            onPressed: days.isEmpty ? null : () => _clear(context, actions),
            icon: const Icon(Icons.delete_outline),
          ),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: ListView(
            padding: const EdgeInsets.all(AppSpace.l),
            children: [
              const Text(
                'うまくいったか・いつだったか・件数だけを、この端末に 30 日ぶん残しています。金額・名前・メールの中身は残しません。',
                style: AppText.caption,
              ),
              if (days.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: AppSpace.xl),
                  child: Text('まだ記録がありません', textAlign: TextAlign.center, style: AppText.body),
                ),
              for (final d in days) ...[
                Padding(
                  padding: const EdgeInsets.only(top: AppSpace.l, bottom: AppSpace.xs),
                  child: Semantics(header: true, child: Text(d.label, style: AppText.title)),
                ),
                for (final r in d.rows) _Row(r),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _clear(BuildContext context, EventLogActions actions) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('動作の記録を消しますか？'),
        content: const Text('家計のデータは変わりません。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('キャンセル')),
          TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('消す')),
        ],
      ),
    );
    if (ok ?? false) actions.clear();
  }
}

class _Row extends StatelessWidget {
  const _Row(this.row);
  final EventLogRow row;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpace.s),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          row.good
              ? const Icon(Icons.check_circle_outline, size: 20, color: AppColors.income)
              : const Icon(Icons.error_outline, size: 20, color: AppColors.caution),
          const SizedBox(width: AppSpace.s),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(row.title, style: AppText.body),
                Text(row.detail, style: AppText.caption),
                Text(row.time, style: AppText.caption),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
