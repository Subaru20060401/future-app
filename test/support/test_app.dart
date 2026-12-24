// 💡 テスト用の AppState を作る共通の入口。
//   ・「今日」を固定する（実行した日で結果が変わらないように）
//   ・保存データの読み込みが終わってから中身を入れる
//     （⚠️ 読み込みより先に項目を書くと、読み込みの続きで上書きされる）
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:my_counter_app/app/providers.dart';
import 'package:my_counter_app/widgets/notice_host.dart';
import 'household_harness.dart';

/// 💡 「今」を特に決めていないテストの既定の時刻（2026-12-18 10:00）。
///   ⚠️ 時計を渡さずに AppState を作ると実行した日で結果が変わる（2026-12-18 に payday_calendar_test が落ちた）。
///   テストでは必ず時計を渡す（`test/architecture_test.dart` で検出する）。テストのデータもこの時刻から作る。
final DateTime kTestNow = DateTime(2026, 12, 18, 10);
DateTime testClock() => kTestNow;

/// 時刻を固定した空の AppState。[prefs] を渡すとその保存データから読み込む。
Future<HouseholdHarness> fixedApp(DateTime now, {Map<String, Object>? prefs}) async {
  SharedPreferences.setMockInitialValues(prefs ?? {});
  final app = HouseholdHarness(clock: () => now);
  await app.ready;
  // 💡 初回起動の種（既定のカード）を外し、テストに出てくるカードだけにする
  if (prefs == null) app.cardPaymentDays.clear();
  return app;
}

/// 同じ保存データ（モック）から、新しい AppState を作り直す（再起動の再現）。
Future<HouseholdHarness> reloadApp(DateTime now) async {
  final app = HouseholdHarness(clock: () => now);
  await app.ready;
  return app;
}

/// 保存の非同期処理が終わるのを待つ（saveData は呼び出し側で待たれていないため）。
Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 20));

Payment usage(String card, int amount, DateTime date, {String note = '', String? id}) =>
    Payment(
      id: id ?? 'u-$card-${date.toIso8601String()}-$amount',
      cardName: card,
      amount: amount,
      paymentDate: date,
      source: PaymentSource.usage,
      sourceId: id ?? 'mail-$card-${date.toIso8601String()}-$amount',
      note: note,
    );

Payment bank(String card, int amount, DateTime date) => Payment(
      id: 'b-$card-${date.toIso8601String()}',
      cardName: card,
      amount: amount,
      paymentDate: date,
      source: PaymentSource.bank,
      sourceId: 'bank-$card-${date.toIso8601String()}',
    );

/// 時給 [wage] で [start]〜[end] 働いたシフト（休憩なし・交通費なし）
ShiftData shiftAt(Workplace w, DateTime start, DateTime end, {int wage = 1000}) =>
    ShiftData(
      workplace: w.name,
      workplaceId: w.id,
      hourlyWage: wage,
      start: start,
      end: end,
    );

void addShift(HouseholdHarness app, ShiftData s) {
  final key = dateKey(s.start);
  (app.shifts[key] ??= []).add(s);
}

/// 時計を関数で渡す版（テストの途中で時刻を進めたいとき）
Future<HouseholdHarness> clockApp(DateTime Function() clock, {Map<String, Object>? prefs}) async {
  SharedPreferences.setMockInitialValues(prefs ?? {});
  final app = HouseholdHarness(clock: clock);
  await app.ready;
  if (prefs == null) app.cardPaymentDays.clear();
  return app;
}

/// 書き出しの比較用（書き出した時刻の行だけ除く）
String exportWithoutStamp(HouseholdHarness app) =>
    app.exportJson().replaceAll(RegExp(r'"exportedAt": "[^"]*",?\n'), '');

/// 💡 画面のテストの入口（Phase 5）。main.dart と同じ形で包む: Riverpod の根（AppState を渡す・自動の再試行なし）と、
///   まだ移していない画面のための provider パッケージ。⚠️ 画面のテストは必ずこれで包む（どちらの形の画面も動く）
Widget hostApp(HouseholdHarness app, Widget child, {List<Override> overrides = const []}) => ProviderScope(
      retry: noAutomaticRetry,
      overrides: [householdSessionProvider.overrideWithValue(app.session), ...overrides],
      child: child,
    );

/// 「元に戻す」の帯を出す（main.dart と同じ置き場所）。`MaterialApp(builder: withNoticeHost, …)` と書く
Widget withNoticeHost(BuildContext context, Widget? child) => NoticeHost(child: child!);

/// 💡 ViewModel・Provider のテストの入口（画面を作らずに Riverpod だけで読む）。main.dart と同じく自動の再試行なし。
///   ⚠️ 使い終わったら dispose する（`addTearDown(c.dispose)`）。Store の通知が残る。`testWidgets` では終わりに自分で dispose するか、
///   `hostApp` の中で作る（残りのタイマーの検査が addTearDown より先に走る版の Flutter がある）
ProviderContainer containerFor(HouseholdHarness app, {List<Override> overrides = const []}) => ProviderContainer(
      retry: noAutomaticRetry,
      overrides: [householdSessionProvider.overrideWithValue(app.session), ...overrides],
    );
