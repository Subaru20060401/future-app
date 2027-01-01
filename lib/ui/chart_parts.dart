// 💡 グラフの共通の決まり。どのグラフも同じ目盛り・同じ薄さの線にそろえる。
//   ・文字は文字の色で書く（線や棒の色を文字に使わない）。色の意味は、隣に置く印と凡例で示す
//   ・目盛りはきりのよい値（1・2・5 の倍）。1 万円以上は「万」で短く書く
//   ・正確な額は、グラフの下の一覧で読める（グラフだけに頼らない）
import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

import '../money_format.dart';
import 'tokens.dart';

/// 目盛りの間隔と上端（[max] を含む、5 本以内のきりのよい目盛り）
({double step, double top}) chartScale(num max) {
  final m = math.max(max.toDouble(), 1000.0);
  var step = math.pow(10, (math.log(m) / math.ln10).floor() - 1).toDouble();
  // 1・2・5・10・20・50 … と広げて、5 本以内に収める
  for (final k in const [1, 2, 5, 10, 20, 50, 100]) {
    if (m / (step * k) <= 5) {
      step *= k;
      break;
    }
  }
  return (step: step, top: (m / step).ceil() * step);
}

/// 目盛りの文字（0 ／ 5,000 ／ 2.5万）
String chartAxisLabel(double value, double top) {
  if (value == 0) return '0';
  if (top < 10000) return yenNum(value.round());
  final man = value / 10000;
  return '${man == man.roundToDouble() ? yenNum(man.round()) : man.toStringAsFixed(1)}万';
}

const AxisTitles _hidden = AxisTitles(sideTitles: SideTitles(showTitles: false));

/// 左に金額・下に [bottom] を出す目盛り（[left] が false なら金額を出さない＝別に固定して置くとき）
FlTitlesData chartTitles({
  required ({double step, double top}) scale,
  required Widget Function(int index) bottom,
  double bottomHeight = 32,
  bool left = true,
}) =>
    FlTitlesData(
      topTitles: _hidden,
      rightTitles: _hidden,
      leftTitles: !left
          ? _hidden
          : AxisTitles(
              sideTitles: SideTitles(
                showTitles: true,
                interval: scale.step,
                reservedSize: 44,
                getTitlesWidget: (v, meta) => SideTitleWidget(
                  meta: meta,
                  child: Text(chartAxisLabel(v, scale.top), style: AppText.caption),
                ),
              ),
            ),
      bottomTitles: AxisTitles(
        sideTitles: SideTitles(
          showTitles: true,
          interval: 1,
          reservedSize: bottomHeight,
          getTitlesWidget: (v, meta) =>
              v != v.roundToDouble() ? const SizedBox.shrink() : SideTitleWidget(meta: meta, child: bottom(v.round())),
        ),
      ),
    );

FlGridData chartGrid(double step) => FlGridData(
      drawVerticalLine: false,
      horizontalInterval: step,
      getDrawingHorizontalLine: (_) => const FlLine(color: AppColors.line, strokeWidth: 1),
    );

/// グラフに重ねて出す説明の地の色と文字
const Color chartTooltipColor = AppColors.info;
const TextStyle chartTooltipText = TextStyle(color: Colors.white, fontSize: 12);
