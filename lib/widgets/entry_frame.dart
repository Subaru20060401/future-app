// 💡 アプリに入る前の画面（ログイン・画面ロック）の共通の形。
//   白いカードの上に置くので、背景を「ナイト」にしていても読める。文字を大きくしても送って読める
import 'package:flutter/material.dart';

import '../ui/tokens.dart';

class EntryFrame extends StatelessWidget {
  const EntryFrame({super.key, required this.icon, required this.message, required this.children});

  final IconData icon;
  final String message;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Scaffold(
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(AppSpace.l),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 380),
                child: Card(
                  child: Padding(
                    padding: const EdgeInsets.all(AppSpace.xl),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Center(
                          child: Container(
                            width: 72,
                            height: 72,
                            decoration: const BoxDecoration(color: AppColors.brandSoft, shape: BoxShape.circle),
                            child: Icon(icon, size: 36, color: AppColors.brand),
                          ),
                        ),
                        const SizedBox(height: AppSpace.m),
                        const Text('ポケットメイド', style: AppText.amountLarge, textAlign: TextAlign.center),
                        const SizedBox(height: AppSpace.xs),
                        Text(message, style: AppText.caption, textAlign: TextAlign.center),
                        const SizedBox(height: AppSpace.xl),
                        ...children,
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
}
