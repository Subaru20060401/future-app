// GPT 第 6 回レビュー（2026-12-28。対象 1441509）の独自テスト。入力・期待値は元のまま（読むファイルの場所だけ直した）
import 'package:flutter/foundation.dart' show debugPrintSynchronously;
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/ui/features/home/widgets/set_aside_card.dart';
import '../support/household_harness.dart';
import '../support/test_app.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final now = DateTime(2026, 12, 29, 10);
  final data = jsonDecode(
    File('test/fixtures/gpt5/r5_public.json').readAsStringSync(),
  );
  Map<String, Object> prefsOf(String key) => {
    for (final e in (data[key]['prefs'] as Map).entries)
      e.key as String: e.value is List
          ? List<String>.from(e.value)
          : e.value as Object,
  };
  for (final which in ['control', 'newer', 'swap', 'discard']) {
    testWidgets('確認中に変更 $which', (tester) async {
      late HouseholdHarness a;
      late String next;
      await tester.runAsync(() async {
        final b = await fixedApp(now);
        b.updateBalance(162000);
        await b.store.drain();
        next = b.exportJson();
        a = await fixedApp(now, prefs: prefsOf('replace-kept'));
        await a.store.drain();
      });
      await tester.pumpWidget(
        hostApp(
          a,
          const MaterialApp(
            home: Scaffold(body: SingleChildScrollView(child: SetAsideCard())),
          ),
        ),
      );
      final discard = which == 'discard';
      await tester.tap(find.text(discard ? '使わない' : '戻したときの金額を見る'));
      await tester.pumpAndSettle();
      if (!discard) {
        expect(
          find.textContaining('いまの残高: ¥100,000 → ¥97,000'),
          findsOneWidget,
        );
      }
      if (which != 'control') {
        await tester.runAsync(() async {
          final text = which == 'newer'
              ? next
              : data['sub-A']['json'] as String;
          await a.session.runWithDataLock(
            'ドライブ',
            (key) => a.session.importFromDrive(text, lock: key),
          );
          await a.store.drain();
        });
        await tester.pumpAndSettle();
      }
      final before = a.effectiveBalance,
          records = a.session.setAside.records?.text;
      if (discard || which == 'swap') {
        expect(records, isNotNull);
      }
      debugPrintSynchronously(
        '$which before=$before preview=${records == null ? null : a.session.calcOf(records).forecast.effectiveBalance}',
      );
      if (find.text(discard ? '使わない' : '戻す').evaluate().isNotEmpty) {
        await tester.tap(find.text(discard ? '使わない' : '戻す').last);
        await tester.pumpAndSettle();
      }
      await tester.runAsync(() async {
        await a.store.drain();
      });
      debugPrintSynchronously(
        '$which after=${a.effectiveBalance} offer=${a.session.setAside.records != null}',
      );
      expect(a.effectiveBalance, which == 'control' ? 97000 : before);
      if (discard || which == 'swap') {
        expect(
          a.session.setAside.records?.text == records,
          isTrue,
          reason: '別の控えは消さない',
        );
      }
    });
  }
}
