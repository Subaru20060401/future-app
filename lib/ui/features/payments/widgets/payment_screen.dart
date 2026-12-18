// 💡 支払い管理の画面の枠（View。Phase 5-5b で ViewModel へ）。上のバー・タブ・＋ ボタン。
//   中身のタブはそれぞれの ViewModel を見る（カード・分割・定期・ローン・ATM）。枠は上のバーの印だけを見る
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../widgets/gmail_refresh_button.dart';
import '../../trash/widgets/trash_screen.dart';
import '../view_models/payment_screen_view_model.dart';
import 'billing_link_sheet.dart';
import 'card_payments_tab.dart';
import 'installments_tab.dart';
import 'loans_tab.dart';
import 'subscriptions_tab.dart';
import 'withdrawals_tab.dart';

// ⚠️ タブはここで1か所だけ定義する。以前は TabController の数(4)とタブ・中身の数(5)が
//   別々に書かれていて食い違い、ATM のタブに正しく届かなかった。
const List<String> _paymentTabs = ['カード', '分割', '定期', 'ローン', 'ATM'];

class PaymentScreen extends ConsumerStatefulWidget {
  const PaymentScreen({super.key});

  @override
  ConsumerState<PaymentScreen> createState() => _PaymentScreenState();
}

class _PaymentScreenState extends ConsumerState<PaymentScreen> with SingleTickerProviderStateMixin {
  late final TabController _tab = TabController(length: _paymentTabs.length, vsync: this);

  @override
  void dispose() {
    _tab.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final badges = ref.watch(paymentScreenBadgesProvider);
    return Scaffold(
      appBar: AppBar(
        title: const Text('支払い管理'),
        actions: [
          IconButton(
            tooltip: 'メールの請求名を確認',
            icon: Badge(
              isLabelVisible: badges.hasUnregisteredNames,
              child: const Icon(Icons.link),
            ),
            onPressed: () => showBillingLinkSheet(context),
          ),
          IconButton(
            tooltip: '削除した金額（ゴミ箱）',
            icon: Badge(
              isLabelVisible: badges.trashCount > 0,
              label: Text('${badges.trashCount}'),
              child: const Icon(Icons.delete_outline),
            ),
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const TrashScreen()),
            ),
          ),
          // ⚠️ 普段の画面の更新ボタンは Phase 6（自動同期）で外す
          const GmailRefreshButton(),
        ],
        bottom: TabBar(
          controller: _tab,
          isScrollable: true,
          tabs: [for (final t in _paymentTabs) Tab(text: t)],
        ),
      ),
      // 💡 単一Scaffold・単一FAB。各タブはリスト表示のみ（入れ子Scaffoldを廃止）
      body: TabBarView(
        controller: _tab,
        children: const [
          CardPaymentsTab(),
          InstallmentsTab(),
          SubscriptionsTab(),
          LoansTab(),
          WithdrawalsTab(),
        ],
      ),
      floatingActionButton: FloatingActionButton(
        backgroundColor: Colors.pink,
        onPressed: _onAdd,
        child: const Icon(Icons.add, color: Colors.white),
      ),
    );
  }

  // 現在のタブに応じて追加ダイアログを出し分け
  void _onAdd() {
    switch (_tab.index) {
      case 0:
        showAddCardUsageDialog(context);
      case 1:
        showAddInstallmentDialog(context);
      case 2:
        showAddSubscriptionDialog(context);
      case 3:
        showAddLoanDialog(context);
      case 4:
        showAddWithdrawalDialog(context);
    }
  }
}
