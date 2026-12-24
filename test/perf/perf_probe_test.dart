// 💡 速さの計測（ふだんは動かない）。変更前（docs/perf/baseline-2026-12-18.json）と同じ架空データ・同じ量で測る。
//   flutter test test/perf/perf_probe_test.dart --dart-define=PERF_OUT=/tmp/perf.json
//   ⚠️ Dart VM の値で、実機・ブラウザの値ではない。比べるのは「変更前と後」だけ
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:my_counter_app/app/providers.dart';
import 'package:my_counter_app/data/services/content_hash.dart';
import 'package:my_counter_app/domain/household/household_calc.dart';
import 'package:my_counter_app/domain/household/household_codec.dart';
import 'package:my_counter_app/domain/models/models.dart';
import 'package:my_counter_app/domain/simulation/spending_simulation.dart';
import 'package:my_counter_app/ui/features/home/view_models/home_view_model.dart';
import 'package:my_counter_app/ui/features/home/widgets/home_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/household_harness.dart';
import '../support/rich_fixture.dart';
import '../support/test_app.dart';

const _out = String.fromEnvironment('PERF_OUT');
const _prefs = String.fromEnvironment('PERF_PREFS');

/// 明細 2,000 件・シフト 400 件を足す（変更前の計測と同じ）
void bulk(HouseholdHarness app, DateTime now) {
  const cards = ['三井OLIVE', '楽天カード', '三菱カード', 'Amazonマスター'];
  for (var i = 0; i < 2000; i++) {
    final d = DateTime(now.year, now.month - (i % 24), 1 + (i % 27), 12);
    app.payments.add(usage(cards[i % 4], 300 + (i * 37) % 9000, d, id: 'bulk$i'));
  }
  final w = app.workplaces.first;
  for (var i = 0; i < 400; i++) {
    final d = DateTime(now.year, now.month - (i % 12), 1 + (i % 27), 10);
    addShift(app, shiftAt(w, d, d.add(const Duration(hours: 5))));
  }
}

void main() {
  final now = DateTime(2026, 11, 20, 10);
  final out = <String, Object>{};
  setUpAll(() => initializeDateFormatting('ja_JP', null));
  tearDownAll(() {
    if (_out.isNotEmpty) File(_out).writeAsStringSync(const JsonEncoder.withIndent('  ').convert(out));
  });

  double time(int times, void Function() body) {
    body(); // 1 回目（コードの読み込み）は数えない
    final sw = Stopwatch()..start();
    for (var i = 0; i < times; i++) {
      body();
    }
    return sw.elapsedMicroseconds / times / 1000;
  }

  for (final big in [false, true]) {
    test('計算と保存 big=$big', () async {
      final app = await richApp(now);
      if (big) bulk(app, now);
      HouseholdCalc calc() => HouseholdCalc(app.session.store.state, now);
      void put(String name, double ms) => out['${name}_big=$big'] = double.parse(ms.toStringAsFixed(3));

      put('forecastMonths3_ms', time(20, () => calc().forecast.forecastMonths()));
      // ホームと同じ使い方（1 つの計算を全部で共有する）
      put('home_numbers_ms', time(10, () {
        final f = calc().forecast;
        f.thisMonthBalance;
        f.nextMonthBalance;
        f.monthAfterNextBalance;
        f.lowestBalanceAhead();
        f.shortfallDaysAhead();
      }));
      put('homeNotices_ms', time(10, () => calc().pending.homeNotices));
      put('free_to_spend_ms', time(10, () => calc().forecast.freeToSpendAhead()));
      put('record_ms', time(10, () => calc().forecast.record()));
      put('trend12_ms', time(10, () => calc().monthlyTrend(12)));
      put('simulate_ms', time(10, () {
        simulateSpending(calc(), SpendingPlan(amount: 10000, date: now, way: PayWay.card, card: '楽天カード'));
      }));
      final json = app.exportJson();
      out['exportJson_chars_big=$big'] = json.length;
      put('exportJson_ms', time(5, () => app.exportJson()));
      put('contentHash_ms', time(5, () => contentHashOf(HouseholdCodec.toExport(app.session.store.state))));
      final sw = Stopwatch();
      for (var i = 0; i < 6; i++) {
        if (i == 1) sw.start();
        await app.saveData();
      }
      put('saveData_ms', sw.elapsedMicroseconds / 5 / 1000);
      sw
        ..reset()
        ..start();
      await app.importJson(json);
      put('importJson_ms', sw.elapsedMicroseconds / 1000);
      sw
        ..reset()
        ..start();
      final again = HouseholdHarness(clock: () => now);
      await again.ready;
      put('startup_load_ms', sw.elapsedMicroseconds / 1000);
      final prefs = await SharedPreferences.getInstance();
      // ブラウザの計測（docs/perf/browser_perf.js.txt）に渡す、端末に保存した中身
      if (_prefs.isNotEmpty) {
        app.addTodo(TodoData(id: 'perf', title: '計測', deadline: DateTime(2030))); // ブラウザで印を付ける相手
        await app.saveData();
        File('$_prefs/${big ? 'big' : 'normal'}.json').writeAsStringSync(jsonEncode({for (final k in prefs.getKeys()) k: prefs.get(k)}));
      }
      out['prefs_chars_big=$big'] = prefs.getKeys().fold<int>(0, (n, k) => n + k.length + '${prefs.get(k)}'.length);
    }, skip: _out.isEmpty);

    testWidgets('ホームの描画 big=$big', (t) async {
      final app = (await t.runAsync(() async {
        final a = await richApp(now);
        if (big) bulk(a, now);
        await a.saveData();
        return a;
      }))!;
      t.view.physicalSize = const Size(390, 2400);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(hostApp(app, const MaterialApp(home: HomeScreen())));
      await t.pump(const Duration(seconds: 1));
      final container = ProviderScope.containerOf(t.element(find.byType(HomeScreen)));
      final sw = Stopwatch();
      for (var i = 0; i < 6; i++) {
        if (i == 1) sw.start();
        container.invalidate(householdCalcProvider); // 家計データが変わったのと同じ（計算を作り直す）
        await t.pump();
      }
      out['home_refresh_ms_big=$big'] = sw.elapsedMicroseconds / 5 / 1000;
      // 数字が同じなら、描き直す部品は無いはず
      var built = 0;
      debugOnRebuildDirtyWidget = (e, _) => built++;
      container.invalidate(householdCalcProvider);
      await t.pump();
      debugOnRebuildDirtyWidget = null;
      out['home_rebuilt_widgets_same_numbers_big=$big'] = built;
      container.read(forecastCardProvider);
    }, skip: _out.isEmpty);
  }
}
