import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import '../../../../domain/gmail/mail_models.dart' show MailKind, MailKindLabel;
import '../../../../money_format.dart';
import '../view_models/gmail_link_view_model.dart';
import '../../../notice.dart';
import '../../../tokens.dart';
import '../../../components.dart';
import '../../../form_parts.dart';

// 💡 Gmail 連携（設定 → Gmail連携）: ログイン・解除と、過去 2 年分のカード利用メールの取り込み。
//   ViewModel: gmail_link_view_model.dart（通信の操作は Command で、実行中・失敗・完了を持つ）
class GmailScreen extends ConsumerWidget {
  const GmailScreen({super.key});

  // 種別の札（種別の名前も出すので、色だけで区別しない）
  static Tag _kindTag(MailKind kind) {
    final (color, background) = switch (kind) {
      MailKind.bank => (AppColors.income, AppColors.incomeBg),
      MailKind.billing => (AppColors.warning, AppColors.warningBg),
      MailKind.usage => (AppColors.confirmed, AppColors.confirmedBg),
    };
    return Tag(kind.label, color: color, background: background);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(gmailLinkViewModelProvider);
    final vm = ref.read(gmailLinkViewModelProvider.notifier);
    // 💡 取り込みがうまくいったら一言だけ知らせる（完了の一言は一度だけ）
    ref.listen(gmailLinkViewModelProvider.select((s) => s.command), (prev, next) {
      final message = next.message;
      if (next.isDone && message != null && prev != next) {
        showNotice(context, message);
      }
    });
    final loading = state.command.isRunning;
    final error = state.command.error;
    final hasAccess = state.hasAccess;

    return Scaffold(
      appBar: AppBar(title: const Text('Gmail連携')),
      body: PageList(
        children: [
          // 接続状態
          Card(
            child: ListTile(
              leading: Icon(hasAccess ? Icons.check_circle : Icons.mail_outline,
                  color: hasAccess ? AppColors.income : AppColors.subtle),
              title: Text(hasAccess ? '連携中' : '未連携'),
              subtitle: Text(state.email ?? 'Googleアカウントでログインしてください'),
              trailing: hasAccess
                  ? TextButton(onPressed: loading ? null : vm.disconnect, child: const Text('解除'))
                  : null,
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(AppSpace.m),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                hasAccess
                    ? WideButton('カード利用メールを取得', icon: Icons.refresh, onPressed: loading ? null : vm.fetchAll)
                    : WideButton('Googleでログイン', icon: Icons.login, onPressed: loading ? null : vm.connect),
                if (error != null) FormErrorLine(error),
              ],
            ),
          ),
          if (loading)
            const Padding(padding: EdgeInsets.all(AppSpace.l), child: LoadingState('メールを確認しています'))
          else if (state.results.isEmpty)
            const EmptyState(
              icon: Icons.mark_email_unread_outlined,
              message: '取得した支払いはここに表示されます',
              detail: 'カード会社と銀行からの、利用・請求・引き落としのメールだけを読みます',
            ),
          for (final p in state.results)
            ItemCard(
              title: p.cardName,
              tags: [_kindTag(p.kind)],
              caption: '${DateFormat('M/d').format(p.date)}${p.snippet.isEmpty ? '' : '\n${_short(p.snippet)}'}',
              trailing: Text(yen(p.amount), style: AppText.amount),
            ),
        ],
      ),
    );
  }

  static String _short(String s) => s.length > 60 ? '${s.substring(0, 60)}…' : s;
}
