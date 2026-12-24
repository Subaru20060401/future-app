import 'package:flutter/material.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../money_format.dart';
import '../../../chart_parts.dart';
import '../../../components.dart';
import '../../../tokens.dart';
import '../view_models/trend_view_model.dart';

// 収入・支出の月次推移（折れ線）と前月比。ViewModel: trend_view_model.dart
class TrendScreen extends ConsumerWidget {
  const TrendScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final vm = ref.watch(trendViewModelProvider);
    final data = vm.months;
    final scale = chartScale(data.expand((e) => [e.income, e.expense]).fold<int>(0, (m, v) => v > m ? v : m));

    // 前月比（最新と1つ前。差と割合は ViewModel が出す）
    // 💡 増減は記号と言葉で示す（色だけにしない）。⚠️ 以前はマイナスが「¥-5,000」になっていた
    String diffLabel(MonthChange c) {
      final d = c.diff;
      final word = d > 0 ? '前月より多い' : (d < 0 ? '前月より少ない' : '前月と同じ');
      final pct = c.percent;
      if (pct == null) return '$word ${yen(d, signed: true)}';
      return '$word ${yen(d, signed: true)}（${pct > 0 ? '+' : (pct < 0 ? '−' : '')}${pct.abs()}%）';
    }

    final cur = data.isNotEmpty ? data.last : null;
    final incomeChange = vm.income;
    final expenseChange = vm.expense;

    List<FlSpot> spots(int Function(TrendMonth) sel) =>
        [for (var i = 0; i < data.length; i++) FlSpot(i.toDouble(), sel(data[i]).toDouble())];

    return Scaffold(
      appBar: AppBar(title: const Text('収入・支出の推移')),
      body: PageList(
        children: [
          // 前月比サマリー
          if (cur != null && incomeChange != null && expenseChange != null)
            // 💡 文字を大きくしても、2 枚の高さがそろうように
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(child: _MonthCard('${cur.month.month}月の収入', cur.income, diffLabel(incomeChange))),
                  Expanded(child: _MonthCard('${cur.month.month}月の支出', cur.expense, diffLabel(expenseChange))),
                ],
              ),
            ),
          SectionCard(
            title: '過去6か月',
            subtitle: '収入はシフトからの給料の見込み、支出は利用した月で数えたもの（月ごとの支出と同じ）',
            child: Column(
              children: [
                const SizedBox(height: AppSpace.s),
                const Wrap(
                  spacing: AppSpace.l,
                  children: [
                    _LineLegend('収入', AppColors.income),
                    _LineLegend('支出（点線）', AppColors.expense, dashed: true),
                  ],
                ),
                const SizedBox(height: AppSpace.m),
                SizedBox(
                  height: 240,
                  child: LineChart(
                    LineChartData(
                      minX: -0.2,
                      maxX: data.length - 0.8,
                      minY: 0,
                      maxY: scale.top,
                      gridData: chartGrid(scale.step),
                      borderData: FlBorderData(show: false),
                      titlesData: chartTitles(
                        scale: scale,
                        bottom: (i) => i < 0 || i >= data.length
                            ? const SizedBox.shrink()
                            : Text('${data[i].month.month}月', style: AppText.caption),
                      ),
                      lineTouchData: LineTouchData(
                        touchTooltipData: LineTouchTooltipData(
                          getTooltipColor: (_) => chartTooltipColor,
                          fitInsideHorizontally: true,
                          fitInsideVertically: true,
                          getTooltipItems: (spots) => [
                            for (final s in spots)
                              LineTooltipItem('${s.barIndex == 0 ? '収入' : '支出'} ${yen(s.y.round())}', chartTooltipText),
                          ],
                        ),
                      ),
                      lineBarsData: [
                        _line(spots((e) => e.income), AppColors.income),
                        // 💡 支出は点線（色が見分けにくくても線の種類で分かる）
                        _line(spots((e) => e.expense), AppColors.expense, dashed: true),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          // 月別の数値
          SectionCard(
            title: '月ごとの額',
            child: Column(
              children: [
                for (final (i, e) in data.reversed.indexed) ...[
                  if (i > 0) const Divider(),
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: AppSpace.s),
                    child: Row(
                      children: [
                        Expanded(child: Text('${e.month.year}年${e.month.month}月', style: AppText.body)),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Text('収入 ${yen(e.income)}', style: AppText.bodyBold.copyWith(color: AppColors.income)),
                            Text('支出 ${yen(e.expense)}', style: AppText.bodyBold.copyWith(color: AppColors.expense)),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ⚠️ 曲線では結ばない（0円の月の前後で、実際には無い上下に膨らんで見える）
  LineChartBarData _line(List<FlSpot> spots, Color color, {bool dashed = false}) => LineChartBarData(
        spots: spots,
        color: color,
        dashArray: dashed ? const [6, 4] : null,
        barWidth: 2,
        isStrokeCapRound: !dashed,
        dotData: FlDotData(
          getDotPainter: (_, _, _, _) =>
              FlDotCirclePainter(radius: 4, color: color, strokeWidth: 2, strokeColor: Colors.white),
        ),
      );
}

class _MonthCard extends StatelessWidget {
  const _MonthCard(this.title, this.value, this.diff);

  final String title;
  final int value;
  final String diff;

  @override
  Widget build(BuildContext context) => Card(
        child: Padding(
          padding: const EdgeInsets.all(AppSpace.l),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: AppText.caption),
              FittedBox(fit: BoxFit.scaleDown, child: Text(yen(value), style: AppText.amountLarge)),
              const SizedBox(height: AppSpace.xs),
              Text(diff, style: AppText.caption),
            ],
          ),
        ),
      );
}

/// 線の凡例（線の種類もそのまま見せる）
class _LineLegend extends StatelessWidget {
  const _LineLegend(this.label, this.color, {this.dashed = false});

  final String label;
  final Color color;
  final bool dashed;

  @override
  Widget build(BuildContext context) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < (dashed ? 3 : 1); i++)
            Container(
              width: dashed ? 6 : 24,
              height: 3,
              margin: EdgeInsets.only(right: dashed && i < 2 ? 3 : 0),
              decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(2)),
            ),
          const SizedBox(width: AppSpace.s),
          Text(label, style: AppText.body),
        ],
      );
}
