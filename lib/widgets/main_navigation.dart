// 💡 ふだんの画面（スマホは下のタブ、PC・タブレットの広い画面は左の並び）。
//   自動の同期は、この画面が出ている間だけ動く（SyncHost）
import 'package:flutter/material.dart';

import '../ui/features/calendar/widgets/calendar_screen.dart';
import '../ui/features/home/widgets/home_screen.dart';
import '../ui/features/payments/widgets/payment_screen.dart';
import '../ui/features/settings/widgets/settings_screen.dart';
import '../ui/features/todo/widgets/todo_screen.dart';
import '../ui/tokens.dart';
import 'sync_host.dart';

const _tabs = <({String label, IconData icon, IconData selected, Widget screen})>[
  // 💡 最初に開くのはホーム（残高と確認待ち）
  (label: 'ホーム', icon: Icons.home_outlined, selected: Icons.home, screen: HomeScreen()),
  (label: 'カレンダー', icon: Icons.calendar_month_outlined, selected: Icons.calendar_month, screen: CalendarScreen()),
  (label: 'やること', icon: Icons.check_circle_outline, selected: Icons.check_circle, screen: TodoScreen()),
  (label: '支払い', icon: Icons.payments_outlined, selected: Icons.payments, screen: PaymentScreen()),
  (label: '設定', icon: Icons.settings_outlined, selected: Icons.settings, screen: SettingsScreen()),
];

class MainNavigationScreen extends StatefulWidget {
  const MainNavigationScreen({super.key});

  @override
  State<MainNavigationScreen> createState() => _MainNavigationScreenState();
}

class _MainNavigationScreenState extends State<MainNavigationScreen> {
  int _index = 0;

  void _select(int i) => setState(() => _index = i);

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= kWideLayoutWidth;
    // 💡 選択中の画面だけを表示（全画面同時保持をやめ、FAB/AppBarの混線を防止）。
    //   PCの広い画面では中身の幅を抑える（カードや金額が横に伸びすぎて、ラベルと金額が離れていた）
    final body = Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: AppWidth.page),
        child: _tabs[_index].screen,
      ),
    );
    return SyncHost(
      child: Scaffold(
        body: wide
            ? Row(
                children: [
                  NavigationRail(
                    selectedIndex: _index,
                    onDestinationSelected: _select,
                    labelType: NavigationRailLabelType.all,
                    groupAlignment: -0.9,
                    destinations: [
                      for (final t in _tabs)
                        NavigationRailDestination(
                          padding: const EdgeInsets.symmetric(vertical: AppSpace.xs),
                          icon: Icon(t.icon),
                          selectedIcon: Icon(t.selected),
                          label: Text(t.label),
                        ),
                    ],
                  ),
                  Expanded(child: body),
                ],
              )
            : body,
        bottomNavigationBar: wide
            ? null
            : NavigationBar(
                selectedIndex: _index,
                onDestinationSelected: _select,
                destinations: [
                  for (final t in _tabs)
                    NavigationDestination(icon: Icon(t.icon), selectedIcon: Icon(t.selected), label: t.label),
                ],
              ),
      ),
    );
  }
}
