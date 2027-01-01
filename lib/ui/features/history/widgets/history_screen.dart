import 'package:flutter/material.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../card_styles.dart' show expenseColorValueOf;
import '../../../../widgets/legend_dot.dart';
import '../../../../money_format.dart';
import '../../../chart_parts.dart';
import '../../../components.dart';
import '../../../tokens.dart';
import '../view_models/history_view_model.dart';

// 💡 月々の収入(給与)と支出を棒グラフで振り返る。横スクロールで過去に遡れる。ViewModel: history_view_model.dart
//   支出は「利用月の支出」（expenseBreakdownOf。予想と同じ規則・残高のゲートは無し）。
//   ⚠️ 以前は別の規則（カード名で決め打ちした引落日・今月時点の分割の合計）で計算していて、
//     同じ月でも推移の画面や予想と違う金額が出ていた。
//   棒を押した月の額と内訳を、下に文字で出す（指で隠れる吹き出しに頼らない）
class HistoryScreen extends ConsumerStatefulWidget {
  const HistoryScreen({super.key});

  @override
  ConsumerState<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends ConsumerState<HistoryScreen> {
  int? _selected; // 選んでいる月（null は今月）

  static const double _barWidth = 56; // 1か月あたりの幅
  static const double _height = 240;
  static const double _bottom = 40; // 月の文字の高さ

  static Color _colorOf(HistoryExpenseItem e) => Color(expenseColorValueOf(e.kind, e.label));

  @override
  Widget build(BuildContext context) {
    final vm = ref.watch(historyViewModelProvider);
    final months = vm.months; // 表示する月（過去24か月〜今月）
    final selected = _selected ?? months.length - 1;
    final scale = chartScale([for (final m in months) ...[m.income, m.expense]].fold<int>(0, (a, b) => b > a ? b : a));

    return Scaffold(
      appBar: AppBar(title: const Text('収支の履歴')),
      body: PageList(
        children: [
          SectionCard(
            title: '月ごとの収入と支出',
            subtitle: '左の棒が収入（給料の見込み）、右の棒が支出。棒を押すと、その月の内訳を下に出します',
            child: Padding(
              padding: const EdgeInsets.only(top: AppSpace.m),
              child: SizedBox(
                height: _height,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _axis(scale),
                    Expanded(
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        reverse: true, // 初期表示を直近月に
                        child: SizedBox(width: months.length * _barWidth, child: _chart(months, selected, scale)),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (months.isNotEmpty) _MonthDetail(months[selected]),
          // 年間合計（年収/支出）
          if (vm.years.isNotEmpty)
            SectionCard(
              title: '年ごとの合計',
              child: Column(
                children: [
                  for (final (i, y) in vm.years.indexed) ...[
                    if (i > 0) const Divider(),
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: AppSpace.s),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(child: Text('${y.year}年', style: AppText.bodyBold)),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              Text('年収 ${yen(y.salary)}', style: AppText.bodyBold.copyWith(color: AppColors.income)),
                              Text('年間支出 ${yen(y.expenseTotal)}',
                                  style: AppText.bodyBold.copyWith(color: AppColors.expense)),
                              // 💡 定期・分割・ローンは今の設定から計算したもの（明細の記録ではない）
                              if (y.expenseFromSettings > 0)
                                Text('うち設定から計算 ${yen(y.expenseFromSettings)}', style: AppText.caption),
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

  // 金額の目盛り。💡 グラフを横に送っても残るように、別に置く
  Widget _axis(({double step, double top}) scale) => SizedBox(
        width: 44,
        height: _height,
        child: Stack(
          clipBehavior: Clip.none, // 一番上の目盛りの文字が切れないように
          children: [
            for (var v = 0.0; v <= scale.top; v += scale.step)
              Positioned(
                right: AppSpace.s,
                top: (_height - _bottom) * (1 - v / scale.top) - 9,
                child: Text(chartAxisLabel(v, scale.top), style: AppText.caption),
              ),
          ],
        ),
      );

  Widget _chart(List<HistoryMonth> months, int selected, ({double step, double top}) scale) => BarChart(
        BarChartData(
          maxY: scale.top,
          alignment: BarChartAlignment.spaceAround,
          gridData: chartGrid(scale.step),
          borderData: FlBorderData(show: false),
          titlesData: chartTitles(
            scale: scale,
            left: false,
            bottomHeight: _bottom,
            bottom: (i) {
              if (i < 0 || i >= months.length) return const SizedBox.shrink();
              final m = months[i].month;
              final style = i == selected
                  ? AppText.caption.copyWith(color: AppColors.brandDeep, fontWeight: FontWeight.bold)
                  : AppText.caption;
              // 年は、変わり目（1月）と左端だけに書く
              return Text(i == 0 || m.month == 1 ? '${m.month}月\n${m.year}' : '${m.month}月\n',
                  textAlign: TextAlign.center, style: style);
            },
          ),
          barTouchData: BarTouchData(
            handleBuiltInTouches: false,
            allowTouchBarBackDraw: true, // 棒の無いところを押しても、その月を選べる
            touchExtraThreshold: const EdgeInsets.symmetric(horizontal: 16),
            touchCallback: (event, response) {
              final i = response?.spot?.touchedBarGroupIndex;
              if (event is FlTapUpEvent && i != null) setState(() => _selected = i);
            },
          ),
          barGroups: [
            for (final (i, m) in months.indexed)
              BarChartGroupData(x: i, barsSpace: 2, barRods: [
                _rod(m.income.toDouble(), AppColors.income, scale.top, i == selected),
                _rod(m.expense.toDouble(), AppColors.expense, scale.top, i == selected, stack: _stackOf(m)),
              ]),
          ],
        ),
      );

  BarChartRodData _rod(double value, Color color, double top, bool selected, {List<BarChartRodStackItem>? stack}) =>
      BarChartRodData(
        toY: value,
        width: 16,
        color: color,
        rodStackItems: stack ?? const [],
        borderRadius: const BorderRadius.vertical(top: Radius.circular(4)),
        // 選んでいる月は、後ろに帯を敷く
        backDrawRodData: BackgroundBarChartRodData(
            show: true, toY: top, color: selected ? AppColors.brandSoft : Colors.transparent),
      );

  // 支出を、内訳（カード・定期・ローン・分割・ATM）ごとの色で積み上げる（間に白い線を入れて見分ける）
  static List<BarChartRodStackItem> _stackOf(HistoryMonth m) {
    var from = 0.0;
    return [
      for (final e in m.items)
        BarChartRodStackItem(from, from += e.amount, _colorOf(e),
            borderSide: const BorderSide(color: Colors.white, width: 0.5)),
    ];
  }
}

/// 選んだ月の額と、支出の内訳
class _MonthDetail extends StatelessWidget {
  const _MonthDetail(this.month);

  final HistoryMonth month;

  @override
  Widget build(BuildContext context) => SectionCard(
        title: '${month.month.year}年${month.month.month}月',
        child: Column(
          children: [
            AmountRow(label: '収入（給料の見込み）', amount: month.income),
            const Divider(),
            AmountRow(label: '支出', amount: month.expense),
            for (final e in month.items)
              Padding(
                padding: const EdgeInsets.only(left: AppSpace.m, bottom: AppSpace.xs),
                child: Row(
                  children: [
                    Expanded(
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: LegendDot(color: _HistoryScreenState._colorOf(e), label: e.label),
                      ),
                    ),
                    Text(yen(e.amount), style: AppText.body),
                  ],
                ),
              ),
          ],
        ),
      );
}
