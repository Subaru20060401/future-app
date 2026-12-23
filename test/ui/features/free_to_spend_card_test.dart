// ホームの「自由に使える金額」（Phase 7b）: 参考にする理由・根拠の画面・確保額の設定。
// 計算の手計算は test/free_to_spend_test.dart。ここの期待値も下のデータから手で計算した。データは架空
//   今日は 2026-11-10（火）。口座 100,000円（11/5 に入力）、予定支出「旅行」30,000円・12/5
//   → いちばん少なくなるのは 12/5 の 70,000円
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/app/household_status.dart';
import 'package:my_counter_app/app/sync/drive_sync.dart';
import 'package:my_counter_app/app/sync/sync_providers.dart';
import 'package:my_counter_app/data/stores/household_store.dart' show StorageIssue;
import 'package:my_counter_app/ui/features/home/view_models/free_to_spend_view_model.dart';
import 'package:my_counter_app/ui/features/home/widgets/free_to_spend_card.dart';

import '../../support/fake_sync_status.dart';
import '../../support/household_harness.dart';
import '../../support/test_app.dart';

class _Storage extends StorageStatusNotifier {
  @override
  StorageStatus build() => const StorageStatus(issue: StorageIssue.saveFailed);
}

void main() {
  Future<HouseholdHarness> data({DateTime? entered}) async {
    final a = await fixedApp(DateTime(2026, 11, 10, 10));
    a.currentBalance = 100000;
    a.balanceUpdatedAt = entered ?? DateTime(2026, 11, 5, 9);
    a.plannedExpenses.add(PlannedExpense(id: 'trip', title: '旅行', amount: 30000, date: DateTime(2026, 12, 5)));
    return a;
  }

  FreeToSpendState of(HouseholdHarness a, {FakeSyncStatus? sync, bool storageFails = false}) {
    final c = containerFor(a, overrides: [
      if (sync != null) syncStatusProvider.overrideWith(() => sync),
      if (storageFails) storageStatusProvider.overrideWith(_Storage.new),
    ]);
    addTearDown(c.dispose);
    c.listen(freeToSpendProvider, (_, _) {});
    return c.read(freeToSpendProvider);
  }

  group('数字をそのまま信じてもらえないときは「参考」にする', () {
    test('何も無ければ理由なし。入力から 14 日で古いとみなす（13 日はまだ）', () async {
      expect(of(await data()).cautions, isEmpty);
      expect(of(await data(entered: DateTime(2026, 10, 28))).cautions, isEmpty);
      expect(of(await data(entered: DateTime(2026, 10, 27, 23))).cautions, ['口座の残高を入力してから 14 日たっています']);
    });

    test('残高を入力していない', () async {
      final a = await data();
      a.balanceUpdatedAt = null;
      expect(of(a).cautions, ['口座の残高がまだ入力されていません']);
    });

    test('端末に保存できていない・別の端末と食い違っている', () async {
      expect(of(await data(), storageFails: true).cautions, ['端末への保存が終わっていません']);
      final conflict = FakeSyncStatus(SyncStatus(choice: DriveSyncResult(DriveSyncState.conflict)));
      expect(of(await data(), sync: conflict).cautions.single, contains('別の端末と内容が食い違っています'));
    });

    test('何月の請求か決まっていない銀行の確定がある', () async {
      final a = await data();
      a.cardPaymentDays['カードA'] = 27;
      // 27日払いなのに 12/12 の引き落とし＝11月分とも12月分とも決められない
      a.payments.add(Payment(
          id: 'b', cardName: 'カードA', amount: 5000, paymentDate: DateTime(2026, 12, 12), source: PaymentSource.bank));
      expect(a.forecastLinesAhead().any((l) => l.needsReview), true, reason: '前提: 予想に「要確認」の行がある');
      expect(of(a).cautions, ['金額が決まっていない引き落とし（要確認）があります']);
    });
  });

  Future<HouseholdHarness> pump(WidgetTester t, HouseholdHarness a, {VoidCallback? onLow}) async {
    await t.pumpWidget(hostApp(
        a, MaterialApp(home: Scaffold(body: SingleChildScrollView(child: FreeToSpendCard(onShowLowPoint: onLow ?? () {}))))));
    await t.pumpAndSettle();
    return a;
  }

  testWidgets('カード → 根拠 → 確保額を決める。読めない金額は理由を出して保存しない', (t) async {
    var lows = 0;
    final a = await pump(t, await data(), onLow: () => lows++);
    expect(find.text('¥70,000'), findsOneWidget);
    expect(find.text('参考'), findsNothing);
    await t.tap(find.text('¥70,000'));
    await t.pumpAndSettle();
    expect(find.text('いちばん少ない残高（12月5日）'), findsOneWidget);
    expect(find.textContaining('予想に基づく目安です'), findsOneWidget); // 予定支出は確定ではない
    await t.tap(find.text('少なくなる日までの内訳'));
    expect(lows, 1);

    await t.tap(find.text('確保する金額を変える'));
    await t.pumpAndSettle();
    Future<void> save(String text) async {
      await t.enterText(find.byType(TextField), text);
      await t.pump();
      await t.tap(find.text('保存'));
      await t.pumpAndSettle();
    }

    await save('たくさん');
    expect(find.text('確保しておきたい金額は0以上の数字で入力してください'), findsOneWidget);
    await save('');
    expect(a.store.state.reserveAmount, 0);
    expect(find.byType(TextField), findsOneWidget);
    await save('50,000');
    expect((a.store.state.reserveAmount, find.byType(TextField).evaluate().length), (50000, 0));
    // 70,000 − 50,000 = 20,000（カードと、開いたままの根拠）
    expect(find.text('¥20,000'), findsNWidgets(2));
  });

  testWidgets('足りないときは 0 円と、いつ・いくら足りないか。口座が足りない見込みなら、そちらを出す', (t) async {
    final a = await data();
    a.budgetRepository.setReserve(80000);
    await pump(t, a);
    expect(find.text('¥0'), findsOneWidget);
    expect(find.text('12月5日に、確保しておきたい金額まで ¥10,000 足りない見込みです'), findsOneWidget);
    a.balanceRepository.updateBalance(20000); // 20,000 − 30,000 = −10,000
    await t.pumpAndSettle();
    expect(find.text('12月5日に、残高が ¥10,000 足りなくなる見込みです'), findsOneWidget);
  });

  testWidgets('参考のときは、印と理由を出す', (t) async {
    await pump(t, await data(entered: DateTime(2026, 10, 1)));
    expect(find.text('参考'), findsOneWidget);
    expect(find.text('口座の残高を入力してから 40 日たっています'), findsOneWidget);
  });
}
