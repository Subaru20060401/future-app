// 起動の門・ログイン・保存と同期のお知らせ・Gemini の設定のシート・根の画面の見張り（Phase 5-7c-2）。
// ネットワークには出ない（ドライブ・Gemini は偽物）。データは架空。
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:my_counter_app/app/drive_link.dart';
import 'package:my_counter_app/app/gemini_settings.dart';
import 'package:my_counter_app/app/household_session.dart';
import 'package:my_counter_app/app/household_status.dart';
import 'package:my_counter_app/app/providers.dart';
import 'package:my_counter_app/data/stores/persistence_engine.dart';
import 'package:my_counter_app/drive_sync.dart';
import 'package:my_counter_app/gemini_client.dart';
import 'package:my_counter_app/main.dart';
import 'package:my_counter_app/screens/login_screen.dart';
import 'package:my_counter_app/widgets/app_gate.dart';
import 'package:my_counter_app/widgets/gemini_settings_sheet.dart';
import 'package:my_counter_app/widgets/status_banners.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../drive_push_pull_test.dart' show FakeDriveStore;
import '../support/failing_prefs.dart';
import '../support/test_app.dart';

class _FakeDriveLink implements DriveLink {
  int replaces = 0;
  DriveActionOutcome outcome = (ok: true, message: 'ドライブの内容にしました');

  @override
  Future<String> diagnose() async => '';
  @override
  Future<DriveActionOutcome> replaceWithDrive() async {
    replaces++;
    return outcome;
  }

  @override
  Future<DriveActionOutcome> overwriteDrive() async => outcome;
}

/// 設定を読み終える時機と、見張りの数をテストで決められるセッション
class _Session extends HouseholdSession {
  _Session({this.gate}) : super(clock: testClock);

  final Completer<void>? gate;
  int listeners = 0;

  @override
  Future<void> load() async {
    await gate?.future;
    await super.load();
  }

  @override
  void addListener(void Function() listener) {
    listeners++;
    super.addListener(listener);
  }

  @override
  void removeListener(void Function() listener) {
    listeners--;
    super.removeListener(listener);
  }
}

Widget _host(HouseholdSession s, Widget home, {List<Override> overrides = const []}) => ProviderScope(
      retry: noAutomaticRetry,
      overrides: [householdSessionProvider.overrideWithValue(s), ...overrides],
      child: MaterialApp(home: home),
    );

Future<_Session> _loaded(WidgetTester t, [Map<String, Object> prefs = const {}]) async {
  SharedPreferences.setMockInitialValues(prefs);
  final s = _Session();
  await t.runAsync(s.load);
  return s;
}

/// 端末の保存・連携の確認（実際の非同期）を進めてから描く
Future<void> _settle(WidgetTester t) async {
  for (var i = 0; i < 5; i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
    await t.pump(const Duration(seconds: 1));
  }
}

void main() {
  group('保存とドライブ同期のお知らせ', () {
    testWidgets('保存に失敗したら知らせ、「もう一度保存」で直れば消える', (t) async {
      final s = await _loaded(t);
      await t.pumpWidget(_host(s, const Scaffold(body: StorageStatusBanner())));
      expect(find.text('もう一度保存'), findsNothing);
      s.store.storageIssue = StorageIssue.saveFailed;
      s.notifyListeners();
      await t.pump();
      expect(find.text('保存できませんでした'), findsOneWidget);
      await t.tap(find.text('もう一度保存'));
      await _settle(t);
      expect(find.text('保存しました'), findsOneWidget);
      expect(find.text('保存できませんでした'), findsNothing);
    });

    testWidgets('混ざった保存は、確かめてからドライブの内容に置き換える。できなければ理由を出す', (t) async {
      final s = await _loaded(t);
      s.store.storageIssue = StorageIssue.unrecoverable;
      final drive = _FakeDriveLink()..outcome = (ok: false, message: 'ドライブにまだありません');
      await t.pumpWidget(_host(s, const Scaffold(body: StorageStatusBanner()),
          overrides: [driveLinkProvider.overrideWithValue(drive)]));
      await t.tap(find.text('ドライブから取り込む'));
      await t.pumpAndSettle();
      await t.tap(find.text('やめる'));
      await t.pumpAndSettle();
      expect(drive.replaces, 0, reason: 'やめたら取り込まない');
      await t.tap(find.text('ドライブから取り込む'));
      await t.pumpAndSettle();
      await t.tap(find.text('取り込む'));
      await t.pumpAndSettle();
      expect(drive.replaces, 1);
      expect(find.text('ドライブにまだありません'), findsOneWidget);
    });

    testWidgets('同期がオフなら出さない。オンで失敗していたら「もう一度」で同期する', (t) async {
      final s = await _loaded(t);
      final store = FakeDriveStore();
      lastDriveSyncState.value = DriveSyncState.error;
      addTearDown(() => lastDriveSyncState.value = null);
      await t.pumpWidget(_host(s, const Scaffold(body: DriveSyncBanner()),
          overrides: [driveSyncProvider.overrideWithValue(DriveSync.withStore(store))]));
      expect(find.text('もう一度'), findsNothing);
      await t.runAsync(() => s.driveSyncRecord.setEnabled(true));
      await t.pump();
      await t.tap(find.text('もう一度'));
      await _settle(t);
      expect(store.remote, isNotNull, reason: 'ドライブにまだ無いので、この端末の内容を保存する');
      expect(find.text('もう一度'), findsNothing);
    });

    test('同じ状態の通知では、見ている側に知らせない', () async {
      SharedPreferences.setMockInitialValues({});
      final s = HouseholdSession(clock: testClock);
      await s.load();
      final c = ProviderContainer(
          retry: noAutomaticRetry, overrides: [householdSessionProvider.overrideWithValue(s)]);
      addTearDown(c.dispose);
      final seen = <StorageStatus>[];
      final labels = <String?>[];
      c.listen(storageStatusProvider, (_, v) => seen.add(v));
      c.listen(dataLockLabelProvider, (_, v) => labels.add(v));
      s.notifyListeners();
      await c.pump();
      expect(seen, isEmpty);
      final lock = s.acquireDataLock('取り込み');
      await c.pump();
      s.releaseDataLock(lock);
      await c.pump();
      expect(labels, ['取り込み', null]);
      expect(seen, isEmpty);
    });
  });

  group('起動の門', () {
    // Google のログインの部品は「ログインしていない」と答える偽物
    setUp(() {
      const channel = MethodChannel('plugins.flutter.io/google_sign_in');
      final m = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
      m.setMockMethodCallHandler(channel, (_) async => null);
      addTearDown(() => m.setMockMethodCallHandler(channel, null));
    });

    // ⚠️ この順で置く。Google のログインの部品は 1 つを使い回し、呼び出しを列に並べる。下のテスト（結果を待たない
    //   サインイン）が先だと、前のテストの時計に残った呼び出しを待ち続ける
    testWidgets('ログインを求める設定で連携したことが無ければ、ログインの画面。端末にデータがあれば続けられる', (t) async {
      final s = await _loaded(t, {'saved_require_google_login': true});
      await t.pumpWidget(_host(s, const AppGate(child: Text('中身'))));
      await _settle(t);
      expect(find.byType(LoginScreen), findsOneWidget);
      expect(find.text('この端末のデータで続ける'), findsNothing);
      await t.runAsync(() => s.importJson(jsonEncode(
          (jsonDecode(s.exportJson()) as Map<String, dynamic>)..['payments'] = [usage('カードA', 1000, kTestNow).toJson()])));
      await t.pump();
      await t.tap(find.text('この端末のデータで続ける'));
      await t.pump();
      expect(find.text('中身'), findsOneWidget);
    });

    // ⚠️ 以前は、設定を読み終える前に「ログインを求めない」と判定していた（端末の読込が遅いと、連携済みでもログインの画面が出た）
    testWidgets('設定の読込が遅くても、連携したことのある人にログインの画面を出さない', (t) async {
      SharedPreferences.setMockInitialValues(
          {'saved_require_google_login': true, 'saved_google_signed_in_once': true});
      final gate = Completer<void>();
      final s = _Session(gate: gate);
      final loading = s.load();
      await t.pumpWidget(_host(s, const AppGate(child: Text('中身'))));
      await _settle(t);
      gate.complete();
      await t.runAsync(() => loading);
      await _settle(t);
      expect(find.byType(LoginScreen), findsNothing);
      expect(find.text('中身'), findsOneWidget);
    });

    testWidgets('求めない設定なら、そのまま中身', (t) async {
      final s = await _loaded(t);
      await t.pumpWidget(_host(s, const AppGate(child: Text('中身'))));
      await _settle(t);
      expect(find.text('中身'), findsOneWidget);
    });
  });

  testWidgets('根の画面が消えたら、ドライブの自動保存と不足の書き直しの見張りも外れる（重ならない）', (t) async {
    final s = await _loaded(t);
    await t.pumpWidget(_host(s, const SizedBox()));
    final base = s.listeners; // Provider も画面もまだ見張っていない
    await t.pumpWidget(_host(s, const MainNavigationScreen()));
    await _settle(t);
    expect(s.listeners, greaterThanOrEqualTo(base + 2));
    await t.pumpWidget(const SizedBox()); // ProviderScope ごと外す（Provider の見張りも外れる）
    await t.pump();
    expect(s.listeners, base);
  });

  group('Gemini の設定のシート', () {
    final g = GeminiClient.instance;
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      await g.clearKey();
      await g.setModel('gemini-old');
    });
    tearDown(() async {
      g.clientFactory = http.Client.new;
      await g.clearKey();
      await g.setModel('');
    });

    Future<void> open(WidgetTester t) async {
      await t.pumpWidget(ProviderScope(
        retry: noAutomaticRetry,
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (c) => TextButton(onPressed: () => showGeminiSettingsSheet(c), child: const Text('開く')),
            ),
          ),
        ),
      ));
      await t.tap(find.text('開く'));
      await t.pumpAndSettle();
    }

    testWidgets('入力したキーは既定ではメモリだけ。モデルは一覧から選べる', (t) async {
      g.clientFactory = () => MockClient((req) async {
            expect(req.headers['x-goog-api-key'], 'dummy-1');
            return http.Response(
                jsonEncode({
                  'models': [
                    {'name': 'models/gemini-new', 'supportedGenerationMethods': ['generateContent']},
                  ],
                }),
                200);
          });
      await open(t);
      await t.enterText(find.byType(TextField).first, 'dummy-1');
      await t.tap(find.text('一覧から選ぶ'));
      await t.pumpAndSettle();
      await t.tap(find.text('gemini-new'));
      await t.pumpAndSettle();
      await t.tap(find.text('保存'));
      await t.pumpAndSettle();
      expect(find.text('保存'), findsNothing, reason: 'シートが閉じる');
      expect((g.hasKey, g.keySaved, g.model), (true, false, 'gemini-new'));
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('local_gemini_api_key'), isNull);
      expect(prefs.getString('local_gemini_model'), 'gemini-new');
    });

    testWidgets('保存のオンだけ変えると今のキーを端末に残す。キーは画面に出さない。消せる', (t) async {
      await g.setKey('dummy-2', remember: false);
      await open(t);
      expect(find.text('APIキー（入力済み・変えるときだけ入力）'), findsOneWidget);
      expect(find.textContaining('dummy-2'), findsNothing);
      await t.tap(find.text('この端末に保存する'));
      await t.pump();
      await t.tap(find.text('保存'));
      await t.pumpAndSettle();
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('local_gemini_api_key'), 'dummy-2');
      await t.tap(find.text('開く'));
      await t.pumpAndSettle();
      await t.tap(find.text('キーを消す'));
      await t.pumpAndSettle();
      expect(prefs.getString('local_gemini_api_key'), isNull);
      expect(g.hasKey, isFalse);
    });

    testWidgets('端末に保存できなければ、閉じずに理由を出す（キーは開いている間は使え、保存済みとは出さない）', (t) async {
      final store = (await t.runAsync(useCountingStore))!;
      store.falseOnSet = {'flutter.local_gemini_api_key'};
      await open(t);
      await t.enterText(find.byType(TextField).first, 'dummy-4');
      await t.tap(find.text('この端末に保存する'));
      await t.pump();
      await t.tap(find.text('保存'));
      await t.pumpAndSettle();
      expect(find.text('APIキーをこの端末に保存できませんでした（開いている間は使えます）'), findsOneWidget);
      expect((g.hasKey, g.keySaved), (true, false));

      store.falseOnSet = {};
      await t.tap(find.text('保存'));
      await t.pumpAndSettle();
      expect(find.text('保存'), findsNothing, reason: 'もう一度押すと保存でき、シートが閉じる');
      expect(g.keySaved, isTrue);

      store.failFrom = store.keys.length; // 消せない
      await t.tap(find.text('開く'));
      await t.pumpAndSettle();
      await t.tap(find.text('キーを消す'));
      await t.pumpAndSettle();
      expect(find.text('端末に保存したAPIキーを消せませんでした。もう一度お試しください'), findsOneWidget);
      expect((g.hasKey, g.keySaved), (false, true), reason: '端末には残っている');
      store.failFrom = null;
    });

    testWidgets('一覧が取れなければ理由を出し、もう一度押せる', (t) async {
      await open(t);
      await t.tap(find.text('一覧から選ぶ'));
      await t.pumpAndSettle();
      expect(find.text('APIキーが入力されていません'), findsOneWidget);
      expect(t.widget<TextButton>(find.ancestor(of: find.text('一覧から選ぶ'), matching: find.byWidgetPredicate((w) => w is TextButton))).onPressed, isNotNull);
    });
  });

  test('Gemini の設定の状態は、キーそのものを持たない', () async {
    SharedPreferences.setMockInitialValues({});
    await GeminiClient.instance.setKey('dummy-3', remember: false);
    addTearDown(GeminiClient.instance.clearKey);
    final c = ProviderContainer(retry: noAutomaticRetry);
    addTearDown(c.dispose);
    expect(c.read(geminiSettingsProvider).hasKey, isTrue);
    await c.read(geminiSettingsProvider.notifier).clearKey();
    expect(c.read(geminiSettingsProvider).hasKey, isFalse);
  });
}
