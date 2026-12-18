// 💡 Riverpod の土台（Phase 5-1。設計 §4.3・§4.4・§15 A6）。
//   ・リビジョンは家計データが変わったときだけ変わる（画面だけの通知では変わらない）
//   ・計算は全画面で共有し、リビジョンか「今」（分）が変わったときだけ作り直す（予想を何度も計算しない）
//   ・破棄したら Store の通知を外す（解除漏れが無い）
//   ・「今」は分ごとに進み、「今日」は日付が変わったときだけ変わる
//   ・失敗した Provider を Riverpod が自動で再試行しない
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/app/providers.dart';
import 'package:my_counter_app/app_state.dart';

import '../support/test_app.dart';

ProviderContainer containerFor(AppState app) => ProviderContainer(
      retry: noAutomaticRetry,
      overrides: [appStateProvider.overrideWithValue(app)],
    );

void main() {
  group('リビジョン', () {
    test('Repository の取引で変わる。何も変えない取引・画面だけの通知（端末の設定）では変わらない', () async {
      final app = await fixedApp(kTestNow);
      final c = containerFor(app);
      addTearDown(c.dispose);
      final seen = <int>[];
      c.listen(householdRevisionProvider, (_, next) => seen.add(next), fireImmediately: true);
      final r0 = app.revision;
      expect(seen, [r0]);

      c.read(balanceRepositoryProvider).updateBalance(10000);
      expect(seen, [r0, app.revision]);
      expect(app.revision, greaterThan(r0));

      final r1 = app.revision;
      c.read(cardRepositoryProvider).markGmailSynced(); // 初回 → 済み（変わる）
      c.read(cardRepositoryProvider).markGmailSynced(); // もう済み（変わらない）
      expect(seen, [r0, r1, app.revision]);

      await app.setShowWalletCash(false); // 端末の設定（家計データではない）
      expect(seen.last, app.revision);
      expect(seen, hasLength(3));
      await settle();
    });

    test('取り込み（置き換え）でも変わる', () async {
      final app = await fixedApp(kTestNow);
      final c = containerFor(app);
      addTearDown(c.dispose);
      final text = app.exportJson();
      final before = c.read(householdRevisionProvider);
      await app.importJson(text);
      expect(c.read(householdRevisionProvider), greaterThan(before));
      expect(c.read(householdRevisionProvider), app.revision);
    });

    test('破棄したら Store の通知を外す（解除漏れが無い）', () async {
      final app = await fixedApp(kTestNow);
      final store = app.store;
      final base = store.revisionListenerCount;
      final c = containerFor(app);
      c.read(householdRevisionProvider);
      expect(store.revisionListenerCount, base + 1);
      c.read(householdRevisionProvider); // 読み直しても増えない
      expect(store.revisionListenerCount, base + 1);
      c.dispose();
      expect(store.revisionListenerCount, base);
    });
  });

  group('計算の共有', () {
    test('同じリビジョン・同じ分のあいだは同じ計算を使い回す（予想は 1 回だけ作る）', () async {
      final app = await fixedApp(kTestNow);
      final c = containerFor(app);
      addTearDown(c.dispose);
      final a = c.read(householdCalcProvider);
      final b = c.read(householdCalcProvider);
      expect(identical(a, b), isTrue);
      expect(identical(a.forecast, b.forecast), isTrue);

      c.read(cardRepositoryProvider).markGmailSynced();
      c.read(cardRepositoryProvider).markGmailSynced(); // 2 回目は何も変えない
      final after = c.read(householdCalcProvider);
      expect(identical(after, a), isFalse);
      expect(identical(c.read(householdCalcProvider), after), isTrue);
      await settle();
    });

    test('計算の答えは AppState の答えと同じ（同じ家計データ・同じ時計）', () async {
      final app = await fixedApp(kTestNow);
      app.updateBalance(120000);
      app.addPayment(cardName: '楽天カード', amount: 30000, date: DateTime(2026, 11, 20));
      app.setCardPaymentDay('楽天カード', 27);
      final c = containerFor(app);
      addTearDown(c.dispose);
      final calc = c.read(householdCalcProvider);
      final mine = [for (final m in calc.forecast.forecastMonths(count: 3)) m.end];
      final theirs = [for (final m in app.forecastMonths(count: 3)) m.end];
      expect(mine, theirs);
      // 手計算: 残高 120,000 − 12/28（12/27 は日曜）の楽天カード 30,000 = 90,000
      expect(mine.first, 90000);
      await settle();
    });
  });

  group('時計', () {
    testWidgets('「今」は分が変わると進み、「今日」は日付が変わったときだけ変わる', (tester) async {
      var now = DateTime(2026, 12, 18, 23, 58, 30);
      final app = await tester.runAsync(() => clockApp(() => now));
      final c = containerFor(app!);
      addTearDown(c.dispose);
      final todays = <DateTime>[];
      c.listen(todayProvider, (_, next) => todays.add(next), fireImmediately: true);
      expect(c.read(nowProvider), DateTime(2026, 12, 18, 23, 58, 30));

      now = DateTime(2026, 12, 18, 23, 59);
      await tester.pump(const Duration(seconds: 30)); // 次の分の始まりで読み直す
      expect(c.read(nowProvider), DateTime(2026, 12, 18, 23, 59));
      expect(todays, [DateTime(2026, 12, 18)]);

      now = DateTime(2026, 12, 19, 0, 0);
      await tester.pump(const Duration(minutes: 1));
      expect(c.read(nowProvider), DateTime(2026, 12, 19));
      expect(todays, [DateTime(2026, 12, 18), DateTime(2026, 12, 19)]);

      // 💡 時計が止まっている（同じ値）あいだは「今」も変わらない＝計算を作り直さない
      final calc = c.read(householdCalcProvider);
      await tester.pump(const Duration(minutes: 1));
      expect(identical(c.read(householdCalcProvider), calc), isTrue);
    });

    testWidgets('画面に戻ったときの読み直し（refresh）で、待たずに今の時刻になる', (tester) async {
      var now = DateTime(2026, 12, 18, 10);
      final app = await tester.runAsync(() => clockApp(() => now));
      final c = containerFor(app!);
      addTearDown(c.dispose);
      c.read(nowProvider);
      now = DateTime(2026, 12, 20, 8, 15, 20); // 眠っていた
      c.read(nowProvider.notifier).refresh();
      expect(c.read(nowProvider), DateTime(2026, 12, 20, 8, 15, 20));
      expect(c.read(todayProvider), DateTime(2026, 12, 20));
    });
  });

  group('自動の再試行をしない', () {
    testWidgets('失敗した Provider は時間が経っても作り直されない', (tester) async {
      var builds = 0;
      final failing = FutureProvider<int>((ref) async {
        builds++;
        throw Exception('通信の失敗'); // 💡 Error（不具合）は既定でも再試行されない。通信の失敗などの Exception が対象
      });
      final c = ProviderContainer(retry: noAutomaticRetry);
      addTearDown(c.dispose);
      c.listen(failing, (_, _) {});
      await tester.pump();
      expect(c.read(failing).hasError, isTrue);
      await tester.pump(const Duration(minutes: 5));
      expect(builds, 1);
    });

    testWidgets('（確かめ）既定のままだと Riverpod は自動で再試行する', (tester) async {
      var builds = 0;
      final failing = FutureProvider<int>((ref) async {
        builds++;
        throw Exception('通信の失敗'); // 💡 Error（不具合）は既定でも再試行されない。通信の失敗などの Exception が対象
      });
      final c = ProviderContainer();
      addTearDown(c.dispose);
      c.listen(failing, (_, _) {});
      await tester.pump();
      await tester.pump(const Duration(minutes: 5));
      expect(builds, greaterThan(1));
    });
  });
}
