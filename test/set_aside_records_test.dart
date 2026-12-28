// 💡 端末に別に残っていた控えは、同じ家計の続きと言えるときだけ使う（record_lineage.dart）。言えなければ、使わずに取っておき、件数と額を
//   見せて本人に選んでもらう（set_aside_records.dart。2026-12-28。GPT 第 5 回レビュー R1）。
//   test/fixtures/gpt5/r5_public.json の replace-…: 公開中の版（58d564a）で、いまの版が保存した端末を開き、別のバックアップに入れ替えた、本物の出力
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/domain/household/kept_records.dart';
import 'package:my_counter_app/domain/household/record_lineage.dart';
import 'package:my_counter_app/domain/rules/card_type.dart';
import 'package:my_counter_app/ui/features/home/widgets/set_aside_card.dart';

import 'support/household_harness.dart';
import 'support/old_app.dart';
import 'support/test_app.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final now = DateTime(2026, 12, 29, 10);

  Map<String, Object> prefsOf(String name) {
    final all = jsonDecode(File('test/fixtures/gpt5/r5_public.json').readAsStringSync()) as Map;
    return {
      for (final MapEntry(:key, :value) in ((all[name] as Map)['prefs'] as Map).entries) key as String: value is List ? List<String>.from(value) : value as Object,
    };
  }

  List<int> view(HouseholdHarness a) => [a.effectiveBalance, a.forecastMonths(count: 1).single.end];

  group('同じ家計の続きか', () {
    // 手入力 2 件・メールの明細 1 件・定期 1 件・残高の履歴のある家計と、それを変えたもの
    Future<HouseholdHarness> household() async {
      final a = await fixedApp(DateTime(2026, 12, 1, 9));
      a.updateBalance(100000);
      a.setCardPaymentDay('A', 10);
      a.addPayment(cardName: 'A', amount: 3000, date: DateTime(2026, 11, 5));
      a.addPayment(cardName: 'A', amount: 4000, date: DateTime(2026, 11, 6));
      a.addSubscription(title: '動画', amount: 1500, payDay: 5, method: 'A', startMonth: DateTime(2026, 11));
      final d = DateTime(2026, 11, 7);
      a.reconcilePayments([(cardName: 'A', amount: 5000, date: d, source: PaymentSource.usage, sourceId: 'u1', note: '')],
          since: DateTime(2026, 11), mailReceivedAt: {'u1': d});
      return a;
    }

    Map<String, dynamic> exportOf(HouseholdHarness a) => jsonDecode(a.exportJson()) as Map<String, dynamic>;
    KeptRecords keptOf(Map<String, dynamic> m) => KeptRecords.parse((m['paymentNotes'] as Map)[kKeptRecordsNote] as String)!;

    final cases = <String, (bool, void Function(Map<String, dynamic> m))>{
      'そのまま': (true, (m) {}),
      // 💡 2026-12-28 まで「続き」としていた。メールのある明細がなくなるのは、届く前の中身に戻したときも同じで、見分けられない（GPT 第 6 回 F5）
      'メールのある明細が、跡も無く消えた（届く前のバックアップに戻したのと同じ形）': (false, (m) => (m['payments'] as List).removeWhere((p) => p['sourceId'] == 'u1')),
      'メールの明細を消した（ゴミ箱も空にした）': (
        true,
        (m) {
          (m['payments'] as List).removeWhere((p) => p['sourceId'] == 'u1');
          (m['deletedSourceIds'] as List).add('u1');
        }
      ),
      '明細を足した': (true, (m) => (m['payments'] as List).add({...(m['payments'] as List).first as Map<String, dynamic>, 'id': 'new'})),
      '手入力をゴミ箱に入れた': (
        true,
        (m) {
          final rows = m['payments'] as List, row = rows.firstWhere((p) => p['amount'] == 3000);
          rows.remove(row);
          (m['trashedPayments'] as List).add(row);
        }
      ),
      '手入力が無い（前のバックアップ）': (false, (m) => (m['payments'] as List).removeWhere((p) => p['amount'] == 4000)),
      '定期が無い': (false, (m) => m['subscriptions'] = []),
      '残高の時刻が前（前のバックアップ）': (false, (m) => m['balanceUpdatedAt'] = '2026-11-30T09:00:00.000'),
      '記録が 1 つも無い': (
        false,
        (m) {
          for (final key in ['payments', 'subscriptions', 'balanceHistory']) {
            m[key] = [];
          }
        }
      ),
    };
    for (final MapEntry(key: name, value: (isSame, change)) in cases.entries) {
      test('$name: ${isSame ? '続き' : '続きとは言えない'}', () async {
        final m = exportOf(await household()), kept = keptOf(m);
        change(m);
        expect(kept.ids.isContinuedBy(RecordIds.of(m)), isSame);
      });
    }

    test('ID の無い記録だけの家計: 残高の時刻・カードが同じなら続き、違えば続きとは言えない', () async {
      final a = await fixedApp(DateTime(2026, 12, 1, 9));
      a.setCardPaymentDay('A', 10);
      final m = exportOf(a), kept = keptOf(m);
      expect(kept.ids.isContinuedBy(RecordIds.of(m)), isTrue);
      m['cardPaymentDays'] = {'B': 27};
      expect(kept.ids.isContinuedBy(RecordIds.of(m)), isFalse);
    });

    test('更新する前から開いていたタブ（控えを知らない）が保存した: 続きなので、支払い方を戻す', () async {
      final a = await household();
      a.cardRepository.setCardType('A', CardType.debit);
      await settle();
      final before = view(a), m = asOnlyVersion(1, toVersion1(exportOf(a)));
      // ドライブに書いた形（この端末のいまの中身と照らす）
      await a.session.runWithDataLock('ドライブ', (lock) => a.session.importFromDrive(jsonEncode(m), lock: lock));
      expect(a.session.store.state.cardTypes['A'], CardType.debit);
      expect(view(a), before);
      expect(a.session.setAside.records, isNull);
    });
  });

  group('公開中の版で別のバックアップに入れ替えた', () {
    for (final (name, restored) in [('replace-kept', [97000, 91000]), ('replace-folded', [97000, 91000]), ('replace-paid', [100000, 91000])]) {
      test('$name: 入れ替えた中身だけで読み、前の記録は取っておく。再起動しても同じ', () async {
        var a = await fixedApp(now, prefs: prefsOf(name));
        expect(view(a), [100000, 94000]);
        expect(a.payments, hasLength(1));
        final records = a.session.setAside.records!;
        expect(records.rows + records.others, greaterThan(0));
        await settle();
        a = await reloadApp(now);
        expect(view(a), [100000, 94000], reason: '開き直したあと');
        expect(a.session.setAside.records!.rows, records.rows);

        // 本人が戻す: 控えの入ったバックアップを開いたのと同じ
        expect(a.session.calcOf(records.text).forecast.effectiveBalance, restored.first);
        expect(view(a), [100000, 94000], reason: '見るだけでは変わらない');
        await a.importJson(records.text);
        expect(view(a), restored);
        expect(a.session.setAside.records, isNull);
        await settle();
        a = await reloadApp(now);
        expect(view(a), restored);
        expect(a.session.setAside.records, isNull);
      });
    }

    test('使わない: 家計は変わらず、開き直しても出ない', () async {
      var a = await fixedApp(now, prefs: prefsOf('replace-kept'));
      a.session.setAside.put(null);
      await settle();
      a = await reloadApp(now);
      expect(a.session.setAside.records, isNull);
      expect(view(a), [100000, 94000]);
    });
  });

  testWidgets('ホームのカード: 件数と額・戻す前と後の残高を見せる。やめれば何も変わらない', (tester) async {
    late HouseholdHarness a;
    await tester.runAsync(() async => a = await fixedApp(now, prefs: prefsOf('replace-kept')));
    await tester.pumpWidget(hostApp(a, const MaterialApp(home: Scaffold(body: SingleChildScrollView(child: SetAsideCard())))));
    final records = a.session.setAside.records!;
    if (records.rows > 0) expect(find.textContaining('明細 ${records.rows} 件'), findsOneWidget);
    await tester.tap(find.text('戻したときの金額を見る'));
    await tester.pumpAndSettle();
    expect(find.textContaining('いまの残高: ¥100,000 → ¥97,000'), findsOneWidget);
    expect(find.textContaining('今月末の見込み: ¥94,000 → ¥91,000'), findsOneWidget);
    await tester.tap(find.text('キャンセル'));
    await tester.pumpAndSettle();
    expect(view(a), [100000, 94000]);
    await tester.tap(find.text('使わない'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('使わない').last);
    await tester.pumpAndSettle();
    expect(find.text('使わずに取ってある記録があります'), findsNothing);
    expect(view(a), [100000, 94000]);
  });
}
