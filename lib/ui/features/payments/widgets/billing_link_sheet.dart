// 💡 「メールの請求名を確認」のシート（View。Phase 5-5b で ViewModel へ）。
//   初回だけ対応関係を選び、以後の取り込み・他端末への同期でも使う。状態と操作は BillingLinkViewModel
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../widgets/app_sheet.dart';
import '../view_models/billing_link_view_model.dart';

void showBillingLinkSheet(BuildContext context) => showAppSheet(context, (_) => const _BillingLinkSheet());

class _BillingLinkSheet extends ConsumerWidget {
  const _BillingLinkSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(billingLinkViewModelProvider);
    final vm = ref.read(billingLinkViewModelProvider.notifier);
    return Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('メールの請求名を確認', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
          const SizedBox(height: 8),
          const Text(
            '同じ支払いのカード・ローンを選ぶと、次回からも対応を記憶します。'
            'ローンの銀行確定額には、手動の予定額を重ねて足しません。',
          ),
          const SizedBox(height: 12),
          if (s.unregistered.isEmpty) const Text('未確認の請求名はありません'),
          for (final u in s.unregistered)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(u.name),
              subtitle: Text('明細 ${u.count}件'),
              trailing: TextButton(
                onPressed: () => _pickTarget(context, vm, u.name),
                child: const Text('対応を選ぶ'),
              ),
            ),
          for (final l in s.linked)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.link),
              title: Text(l.name),
              subtitle: Text('ローン：${l.loanName}'),
              trailing: TextButton(
                onPressed: () => vm.unlink(l.loanId, l.name),
                child: const Text('解除'),
              ),
            ),
        ],
      ),
    );
  }
}

void _pickTarget(BuildContext context, BillingLinkViewModel vm, String name) {
  final targets = vm.targetsOf(name);
  showAppSheet(
    context,
    (ctx) => Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('「$name」はどの支払い？', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
          const SizedBox(height: 8),
          const Text('同じ会社でも別の契約なら、紐づけずに閉じてください。'),
          for (final t in targets)
            ListTile(
              leading: Icon(t.isLoan ? Icons.account_balance : Icons.credit_card),
              title: Text(t.label),
              subtitle: Text('${t.isLoan ? 'ローン' : 'カード'}${t.similar ? '・名前が似ています' : ''}'),
              onTap: () {
                vm.link(name, t);
                Navigator.pop(ctx);
              },
            ),
        ],
      ),
    ),
  );
}
