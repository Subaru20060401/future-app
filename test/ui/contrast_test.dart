// 💡 全画面の文字・アイコンと、その下にある色のコントラスト（WCAG）を計算して確かめる。
//   背景の設定がいちばん明るい「レモン」といちばん暗い「ナイト」の両方で見る（目で探すと見落とす）。
//   ・文字は 4.5 以上、アイコンは 3 以上
//   ・押せないボタンは対象外（WCAG でも対象外）
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:my_counter_app/background_themes.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../screenshots/capture_test.dart' show allScreens, host;

double _ratio(Color fg, Color bg) {
  final a = fg.computeLuminance(), b = bg.computeLuminance();
  return (math.max(a, b) + 0.05) / (math.min(a, b) + 0.05);
}

/// この要素の下にある色。カードなどの塗りを下から重ねる（何も無ければ背景のグラデーションの各色）
List<Color> _under(Element e, List<Color> backdrop) {
  final layers = <Color>[];
  e.visitAncestorElements((a) {
    final color = switch (a.widget) {
      Material(:final type, :final color) when type != MaterialType.transparency => color ?? Colors.transparent,
      DecoratedBox(decoration: BoxDecoration(:final color?)) => color,
      DecoratedBox(decoration: ShapeDecoration(:final color?)) => color,
      ColoredBox(:final color) => color,
      Ink(decoration: BoxDecoration(:final color?)) => color, // チップなど
      Ink(decoration: ShapeDecoration(:final color?)) => color,
      _ => null,
    };
    if (color != null && color.a > 0) layers.add(color);
    return color == null || color.a < 1;
  });
  return [for (final b in backdrop) layers.reversed.fold(b, (under, c) => Color.alphaBlend(c, under))];
}

bool _disabled(Element e) {
  var off = false;
  e.visitAncestorElements((a) {
    final w = a.widget;
    if (w is ButtonStyleButton) off = !w.enabled;
    if (w is IconButton) off = off || w.onPressed == null;
    return !off;
  });
  return off;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => initializeDateFormatting('ja_JP', null));

  for (final theme in [backgroundThemeByKey('lemon'), backgroundThemeByKey('night')]) {
    for (final s in allScreens) {
      testWidgets('${s.name}（${theme.label}）', (t) async {
        t.view.physicalSize = const Size(390, 2400);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.reset);
        final app = (await t.runAsync(() async {
          SharedPreferences.setMockInitialValues({});
          final a = await s.data();
          await a.setBackgroundTheme(theme.key);
          return a;
        }))!;
        await t.pumpWidget(host(app, s.screen()));
        await t.pump(const Duration(milliseconds: 500));
        await t.pump(const Duration(milliseconds: 500));

        final bad = <String>{};
        var seen = 0;
        for (final e in find.byType(RichText).evaluate()) {
          final span = (e.widget as RichText).text;
          final text = span.toPlainText().trim();
          final color = span.style?.color;
          if (text.isEmpty || color == null || _disabled(e)) continue;
          final icon = e.findAncestorWidgetOfExactType<Icon>() != null;
          seen++;
          final ratio = _under(e, theme.colors).map((bg) => _ratio(Color.alphaBlend(color, bg), bg)).reduce(math.min);
          if (ratio < (icon ? 3 : 4.5)) {
            bad.add('${icon ? 'アイコン ${e.findAncestorWidgetOfExactType<Icon>()!.icon}' : '「$text」'} ${ratio.toStringAsFixed(2)}');
          }
        }
        expect(seen, greaterThan(3), reason: '画面が出ている');
        expect(bad, isEmpty);
        await t.pumpWidget(const SizedBox());
        await t.pump(const Duration(seconds: 2));
      });
    }
  }
}
