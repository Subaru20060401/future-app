import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import '../../../../domain/gmail/mail_models.dart' show MailKind, MailKindLabel;
import '../../../../money_format.dart';
import '../view_models/gmail_link_view_model.dart';

// 💡 Gmail 連携（設定 → Gmail連携）: ログイン・解除と、過去 2 年分のカード利用メールの取り込み。
//   ViewModel: gmail_link_view_model.dart（通信の操作は Command で、実行中・失敗・完了を持つ）
class GmailScreen extends ConsumerWidget {
  const GmailScreen({super.key});

  // 種別ごとのラベル色（文字の種別名も出すので、色だけで区別しない）
  (Color, Color) _kindColors(MailKind kind) {
    switch (kind) {
      case MailKind.bank:
        return (Colors.green.shade100, Colors.green.shade900);
      case MailKind.billing:
        return (Colors.red.shade100, Colors.red.shade900);
      case MailKind.usage:
        return (Colors.blue.shade100, Colors.blue.shade900);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(gmailLinkViewModelProvider);
    final vm = ref.read(gmailLinkViewModelProvider.notifier);
    // 💡 取り込みがうまくいったら一言だけ知らせる（完了の一言は一度だけ）
    ref.listen(gmailLinkViewModelProvider.select((s) => s.command), (prev, next) {
      final message = next.message;
      if (next.isDone && message != null && prev != next) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
      }
    });
    final loading = state.command.isRunning;
    final error = state.command.error;
    final hasAccess = state.hasAccess;

    return Scaffold(
      appBar: AppBar(title: const Text('Gmail連携')),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // 接続状態
            Card(
              child: ListTile(
                leading: Icon(hasAccess ? Icons.check_circle : Icons.mail_outline,
                    color: hasAccess ? Colors.green : Colors.grey),
                title: Text(hasAccess ? '連携中' : '未連携'),
                subtitle: Text(state.email ?? 'Googleアカウントでログインしてください'),
                trailing: hasAccess
                    ? TextButton(
                        onPressed: loading ? null : vm.disconnect,
                        child: const Text('解除'),
                      )
                    : null,
              ),
            ),
            const SizedBox(height: 12),

            if (!hasAccess)
              ElevatedButton.icon(
                onPressed: loading ? null : vm.connect,
                icon: const Icon(Icons.login),
                label: const Text('Googleでログイン'),
              )
            else
              ElevatedButton.icon(
                onPressed: loading ? null : vm.fetchAll,
                icon: const Icon(Icons.refresh),
                label: const Text('カード利用メールを取得'),
              ),

            if (loading) const Padding(padding: EdgeInsets.all(16), child: Center(child: CircularProgressIndicator())),
            if (error != null)
              Padding(
                padding: const EdgeInsets.all(8),
                child: Text(error, style: const TextStyle(color: Colors.red)),
              ),

            const SizedBox(height: 8),
            Expanded(
              child: state.results.isEmpty
                  ? const Center(child: Text('取得した支払いはここに表示されます'))
                  : ListView.builder(
                      itemCount: state.results.length,
                      itemBuilder: (context, i) {
                        final p = state.results[i];
                        final (bgColor, fgColor) = _kindColors(p.kind);
                        return Card(
                          child: ListTile(
                            leading: const Icon(Icons.credit_card, color: Colors.red),
                            title: Row(
                              children: [
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                  margin: const EdgeInsets.only(right: 6),
                                  decoration: BoxDecoration(
                                    color: bgColor,
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Text(p.kind.label,
                                      style: TextStyle(fontSize: 12, color: fgColor)),
                                ),
                                Expanded(child: Text('${p.cardName}  ¥${yenNum(p.amount)}')),
                              ],
                            ),
                            subtitle: Text('${DateFormat('M/d').format(p.date)}\n${p.snippet}',
                                maxLines: 2, overflow: TextOverflow.ellipsis),
                            isThreeLine: true,
                            trailing: const Icon(Icons.check_circle, color: Colors.green),
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
