// 💡 見た目の決まり（tokens.dart）のうち、計算で確かめられるもの。
//   文字と背景のコントラスト（WCAG の比）は 4.5 以上。色を変えたら、ここが先に落ちる
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/background_themes.dart';
import 'package:my_counter_app/ui/chart_parts.dart';
import 'package:my_counter_app/ui/theme.dart';
import 'package:my_counter_app/ui/tokens.dart';

double _ratio(Color fg, Color bg) {
  final a = fg.computeLuminance(), b = bg.computeLuminance();
  return (math.max(a, b) + 0.05) / (math.min(a, b) + 0.05);
}

void main() {
  test('比の計算そのもの: 白と黒は 21、同じ色は 1', () {
    expect(_ratio(Colors.white, Colors.black), closeTo(21, 0.01));
    expect(_ratio(AppColors.brand, AppColors.brand), 1);
  });

  // カードの白は少し透けるので、いちばん暗い背景の上に重ねた色で見る
  final cards = [for (final t in kBackgroundThemes) for (final c in t.colors) Color.alphaBlend(AppColors.surface, c)];

  test('カードの上の文字は、どの背景の設定でも 4.5 以上', () {
    const inks = {
      '本文': AppColors.text,
      '補足': AppColors.subtle,
      '押せる文字': AppColors.brandDeep,
      '入金': AppColors.income,
      '出金': AppColors.expense,
      '警告': AppColors.warning,
      '注意': AppColors.caution,
      '確定': AppColors.confirmed,
      '見込み': AppColors.estimated,
    };
    for (final e in inks.entries) {
      for (final bg in [...cards, Colors.white, AppColors.surfaceMuted]) {
        expect(_ratio(e.value, bg), greaterThanOrEqualTo(4.5), reason: '${e.key} / $bg');
      }
    }
  });

  test('札・バナー・ボタンの文字も 4.5 以上', () {
    const pairs = {
      '主ボタン': (Colors.white, AppColors.brand),
      '控えめなボタン': (AppColors.brandDeeper, AppColors.brandSoft),
      '選んでいるチップ': (AppColors.brandDeeper, AppColors.brandSelected),
      '入金の札': (AppColors.income, AppColors.incomeBg),
      '出金の札': (AppColors.expense, AppColors.expenseBg),
      '警告': (AppColors.warning, AppColors.warningBg),
      '注意': (AppColors.caution, AppColors.cautionBg),
      '案内': (AppColors.info, AppColors.infoBg),
      '案内の補足': (AppColors.subtle, AppColors.infoBg),
      '確定の札': (AppColors.confirmed, AppColors.confirmedBg),
    };
    for (final e in pairs.entries) {
      expect(_ratio(e.value.$1, e.value.$2), greaterThanOrEqualTo(4.5), reason: e.key);
    }
  });

  test('背景に直接置く見出し・補足も、明るい背景・暗い背景の両方で 4.5 以上', () {
    for (final t in kBackgroundThemes) {
      final c = t.dark ? BackdropColors.dark : BackdropColors.light;
      for (final bg in t.colors) {
        for (final ink in [c.title, c.text, c.subtle]) {
          expect(_ratio(ink, bg), greaterThanOrEqualTo(4.5), reason: '${t.label} $ink / $bg');
        }
      }
    }
  });

  test('文字の大きさは 12 が下限', () {
    for (final s in [
      AppText.sheetTitle, AppText.title, AppText.body, AppText.bodyBold,
      AppText.caption, AppText.amountHero, AppText.amountLarge, AppText.amount,
    ]) {
      expect(s.fontSize, greaterThanOrEqualTo(12));
    }
  });

  group('グラフの目盛り', () {
    test('きりのよい間隔で 5 本以内。いちばん大きい値が上端からはみ出さない', () {
      // 85,000 ÷ 20,000 = 4.25 → 5 本で 100,000 まで
      expect(chartScale(85000), (step: 20000, top: 100000));
      // 250,000 ÷ 50,000 = 5 本ちょうど
      expect(chartScale(250000), (step: 50000, top: 250000));
      expect(chartScale(250001).top, greaterThanOrEqualTo(250001));
      // 0 円だけの月でも目盛りが 0 幅にならない
      expect(chartScale(0).top, greaterThan(0));
      for (var v = 1; v < 1 << 40; v = v * 3 + 1) {
        final s = chartScale(v);
        expect(s.top, greaterThanOrEqualTo(v), reason: '$v');
        expect(s.top / s.step, lessThanOrEqualTo(5), reason: '$v');
      }
    });

    test('1 万円以上は「万」で書く', () {
      expect([for (final v in [0, 1000, 4000]) chartAxisLabel(v.toDouble(), 4000)], ['0', '1,000', '4,000']);
      expect([for (final v in [0, 5000, 25000, 100000]) chartAxisLabel(v.toDouble(), 100000)], ['0', '0.5万', '2.5万', '10万']);
    });
  });
}
