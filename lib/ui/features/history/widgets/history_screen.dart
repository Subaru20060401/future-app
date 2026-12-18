import 'package:flutter/material.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../card_styles.dart' show expenseColorValueOf;
import '../../../../widgets/legend_dot.dart';
import '../../../../money_format.dart';
import '../../../tokens.dart';
import '../view_models/history_view_model.dart';

// 💡 月々の収入(給与)と支出を棒グラフで振り返る。横スクロールで過去に遡れる。ViewModel: history_view_model.dart
//   支出は「利用月の支出」（expenseBreakdownOf。予想と同じ規則・残高のゲートは無し）。
//   ⚠️ 以前は別の規則（カード名で決め打ちした引落日・今月時点の分割の合計）で計算していて、
//     同じ月でも推移の画面や予想と違う金額が出ていた。
class HistoryScreen extends ConsumerWidget {
  const HistoryScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final vm = ref.watch(historyViewModelProvider);

    // 表示する月（過去24か月〜今月）
    final months = [for (final m in vm.months) m.month];
    final incomes = [for (final m in vm.months) m.income];
    final expenses = [for (final m in vm.months) m.expense];
    final maxV = [
      ...incomes,
      ...expenses,
      10000,
    ].reduce((a, b) => a > b ? a : b).toDouble() * 1.2;

    // 各月の支出を、内訳（カード・定期・ローン・分割・ATM）ごとの色で積み上げる
    List<({Color color, int value})> segmentsOf(int i) => [
          for (final e in vm.months[i].items) (color: Color(expenseColorValueOf(e.kind, e.label)), value: e.amount),
        ];

    List<BarChartRodStackItem> stackOf(int i) {
      final items = <BarChartRodStackItem>[];
      double from = 0;
      for (final s in segmentsOf(i)) {
        items.add(BarChartRodStackItem(from, from + s.value, s.color));
        from += s.value;
      }
      return items;
    }

    // 凡例用: 期間内に登場する内訳（名前 → 色）
    final legend = <String, Color>{
      for (final e in vm.legend) e.label: Color(expenseColorValueOf(e.kind, e.label)),
    };

    const barW = 56.0; // 1か月あたりの幅

    return Scaffold(
      appBar: AppBar(title: const Text('収支の履歴')),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Wrap(
              spacing: 12,
              runSpacing: 4,
              children: [
                const LegendDot(color: AppColors.income, label: '収入（給与の見込み・左の棒）'),
                for (final e in legend.entries) LegendDot(color: e.value, label: e.key),
              ],
            ),
          ),
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              reverse: true, // 初期表示を直近月に
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
              child: SizedBox(
                width: months.length * barW,
                child: BarChart(
                  BarChartData(
                    maxY: maxV,
                    barTouchData: BarTouchData(
                      touchTooltipData: BarTouchTooltipData(
                        getTooltipItem: (group, a, rod, b) {
                          return BarTooltipItem(
                            yen(rod.toY.toInt()),
                            const TextStyle(color: Colors.white, fontSize: 11),
                          );
                        },
                      ),
                    ),
                    titlesData: FlTitlesData(
                      leftTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                      topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                      rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                      bottomTitles: AxisTitles(
                        sideTitles: SideTitles(
                          showTitles: true,
                          reservedSize: 28,
                          getTitlesWidget: (value, meta) {
                            final i = value.toInt();
                            if (i < 0 || i >= months.length) return const Text('');
                            final m = months[i];
                            return Padding(
                              padding: const EdgeInsets.only(top: 4),
                              child: Text('${m.month}月\n${m.year % 100}',
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(fontSize: 10)),
                            );
                          },
                        ),
                      ),
                    ),
                    borderData: FlBorderData(show: false),
                    barGroups: [
                      for (int i = 0; i < months.length; i++)
                        BarChartGroupData(x: i, barsSpace: 2, barRods: [
                          BarChartRodData(toY: incomes[i].toDouble(), color: AppColors.income, width: 10),
                          BarChartRodData(
                            toY: expenses[i].toDouble(),
                            width: 10,
                            color: AppColors.expense,
                            rodStackItems: stackOf(i), // 内訳の色で積み上げ
                          ),
                        ]),
                    ],
                  ),
                ),
              ),
            ),
          ),
          // 年間合計（年収/支出）
          if (vm.years.isNotEmpty)
            Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                children: vm.years.map((e) {
                  final y = e.year;
                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('$y年', style: const TextStyle(fontWeight: FontWeight.bold)),
                        const Spacer(),
                        Text('年収 ${yen(e.salary)}',
                            style: const TextStyle(color: AppColors.income)),
                        const SizedBox(width: 12),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Text('年間支出 ${yen(e.expenseTotal)}',
                                style: const TextStyle(color: AppColors.expense)),
                            // 💡 定期・分割・ローンは今の設定から計算したもの（明細の記録ではない）
                            if (e.expenseFromSettings > 0)
                              Text('うち設定から計算 ${yen(e.expenseFromSettings)}',
                                  style: const TextStyle(fontSize: 12, color: Colors.black54)),
                          ],
                        ),
                      ],
                    ),
                  );
                }).toList(),
              ),
            ),
        ],
      ),
    );
  }
}

