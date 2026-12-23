// 💡 分割の見込み（金利と月額）。「分割に変換」と「分割払いを編集」で共通（Phase 5-5a で支払いの画面から分けた）。
//   見込みの計算は ViewModel（domain の installmentPlanOf）。ここは出すだけ。
import 'package:flutter/material.dart';

import '../../../../domain/rules/value_limits.dart' show rateText;
import '../../../../money_format.dart';

class InstallmentPlanPreview extends StatelessWidget {
  const InstallmentPlanPreview(
      {super.key, required this.plan, required this.cardName, required this.count, this.interestFree = false});
  final ({double rate, bool free, int monthly}) plan;
  final String cardName;
  final int count;

  /// 本人が「手数料なし」を選んだ
  final bool interestFree;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
            interestFree
                ? '金利: なし（0%）'
                : plan.free
                    ? '金利: 無料（$cardNameの2・3回）'
                    : '金利(年率): ${rateText(plan.rate)}%',
            style: TextStyle(fontSize: 12, color: plan.free || interestFree ? Colors.green : Colors.grey)),
        const SizedBox(height: 4),
        Text('月額 ¥${yenNum(plan.monthly)} × $count回',
            style: const TextStyle(fontWeight: FontWeight.bold)),
      ],
    );
  }
}
