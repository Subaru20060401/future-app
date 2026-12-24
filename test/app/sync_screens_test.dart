// 自動の同期の画面側（Phase 6d）: 状態の言葉・表示と操作・きっかけの受け渡し・入力の途中の見分け・画面ロック。
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/app/drive_link.dart';
import 'package:my_counter_app/app/household_session.dart';
import 'package:my_counter_app/app/providers.dart';
import 'package:my_counter_app/app/sync/drive_sync.dart';
import 'package:my_counter_app/app/sync/editing_session.dart';
import 'package:my_counter_app/app/sync/gmail_sync.dart';
import 'package:my_counter_app/app/sync/sync_coordinator.dart';
import 'package:my_counter_app/app/sync/sync_providers.dart';
import 'package:my_counter_app/data/stores/household_store.dart' show StorageIssue;
import 'package:my_counter_app/lock_service.dart';
import 'package:my_counter_app/ui/core/routes.dart';
import 'package:my_counter_app/ui/features/sync/view_models/sync_view_model.dart';
import 'package:my_counter_app/ui/features/sync/widgets/sync_widgets.dart';
import 'package:my_counter_app/widgets/editing_route_observer.dart';
import 'package:my_counter_app/widgets/lock_gate.dart';
import 'package:my_counter_app/widgets/sync_host.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../gmail_sync_safety_test.dart' show FakeGmail;
import '../support/fake_drive.dart';
import '../support/fake_gmail_link.dart';
import '../support/fake_sync.dart';
import '../support/fake_sync_status.dart';
import '../support/household_harness.dart';
import '../support/test_app.dart';

final _at = kTestNow.subtract(const Duration(minutes: 3)); // 9:57

/// 呼ばれたことだけを残す段取り
class _Coordinator extends SyncCoordinator {
  _Coordinator(HouseholdSession session)
      : super(
          session: session,
          gmail: GmailSync(session, FakeGmail()),
          drive: DriveSync.withStore(FakeDriveStore()),
          auth: FakeAuth(),
          network: FakeNetwork(),
          editing: EditingSession(),
        );
  final calls = <String>[];
  SyncStatus? afterStart;

  final _shown = ValueNotifier(const SyncStatus());
  @override
  ValueNotifier<SyncStatus> get status => _shown;

  @override
  Future<void> start() async {
    calls.add('start');
    if (afterStart != null) _shown.value = afterStart!;
  }

  @override
  void stop() => calls.add('stop');
  @override
  Future<void> setVisible(bool visible) async => calls.add(visible ? 'visible' : 'hidden');
  @override
  Future<void> returnedLocked() async => calls.add('returnedLocked');
  @override
  Future<void> dayChanged() async => calls.add('dayChanged');
  @override
  Future<void> syncNow() async => calls.add('syncNow');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  const on = ChannelStatus(enabled: true);
  final ok = ChannelStatus(enabled: true, succeededAt: _at);
  ChannelStatus failed(SyncFailure f, {DateTime? retryAt}) =>
      ChannelStatus(enabled: true, succeededAt: _at, failure: f, message: '理由', retryAt: retryAt);
  final conflict = DriveSyncResult(DriveSyncState.conflict);

  group('状態の言葉', () {
    late HouseholdHarness app;
    setUp(() async => app = await fixedApp(kTestNow));

    SyncViewState of(SyncStatus s) {
      final c = containerFor(app, overrides: [syncStatusProvider.overrideWith(() => FakeSyncStatus(s))]);
      addTearDown(c.dispose);
      return c.read(syncViewProvider);
    }

    test('「最新」は、使っているものが全部うまくいったときだけ。時刻は古い方', () {
      final later = ChannelStatus(enabled: true, succeededAt: kTestNow);
      expect(of(SyncStatus(gmail: ok, drive: later)).label, '最新（9:57）');
      expect(of(SyncStatus(gmail: ok)).label, '最新（9:57）', reason: 'ドライブを使っていない');
      expect(of(SyncStatus(gmail: ok, drive: on)).label, 'まだ確認していません');
      for (final s in [
        SyncStatus(gmail: ok, drive: failed(SyncFailure.other)),
        SyncStatus(gmail: failed(SyncFailure.incomplete), drive: ok),
        SyncStatus(gmail: ok, drive: ok, online: false),
        SyncStatus(gmail: ok, drive: ok, choice: conflict),
        SyncStatus(gmail: ok, drive: ok, waitingForEditing: true),
        SyncStatus(gmail: ok, drive: ok, unsent: true),
      ]) {
        expect(of(s).label, isNot(contains('最新')), reason: of(s).label);
        expect(of(s).tone, isNot(SyncTone.ok));
      }
      app.storageIssue = StorageIssue.saveFailed;
      expect(of(SyncStatus(gmail: ok, drive: ok)).label, '保存できていない変更があります');
      expect(of(SyncStatus(gmail: ok, online: false)).label, 'オフライン', reason: '「保存済み」と言わない');
    });

    test('別の日の時刻は、日付も出す', () {
      final old = ChannelStatus(enabled: true, succeededAt: kTestNow.subtract(const Duration(days: 1)));
      expect(of(SyncStatus(gmail: old)).label, '最新（12/17 10:00）');
    });

    test('失敗: どれが失敗したか・いつ試すか。連携の更新が要るときは、それを先に', () {
      final retry = kTestNow.add(const Duration(minutes: 4));
      final one = of(SyncStatus(gmail: ok, drive: failed(SyncFailure.network, retryAt: retry)));
      expect((one.label, one.detail, one.action), ('ドライブを確認できませんでした', '10:04 ごろ、自動でもう一度試します', SyncAction.retry));
      final both = of(SyncStatus(gmail: failed(SyncFailure.busy, retryAt: retry.add(const Duration(hours: 1))), drive: failed(SyncFailure.network, retryAt: retry)));
      expect((both.label, both.detail), ('メールとドライブを確認できませんでした', '10:04 ごろ、自動でもう一度試します'));
      final auth = of(SyncStatus(gmail: failed(SyncFailure.auth), drive: failed(SyncFailure.network, retryAt: retry)));
      expect((auth.label, auth.action), ('Google の連携を更新してください', SyncAction.reconnect));
      expect(auth.detail, contains('メールの取り込みを止めています'));
      expect(of(SyncStatus(gmail: failed(SyncFailure.auth), drive: ok, choice: conflict)).action, SyncAction.choose);
    });

    test('使っていなければ出さない（連携したことがない人に「期限切れ」と言わない）', () {
      expect(of(const SyncStatus()).used, false);
      expect(of(SyncStatus(gmail: ChannelStatus(failure: SyncFailure.auth, message: 'x'))).action, SyncAction.none);
    });

    test('詳細: 最後に確認できた時刻と、失敗の理由・次に試す時刻', () {
      final s = of(SyncStatus(gmail: failed(SyncFailure.network, retryAt: kTestNow), drive: ok));
      expect(s.gmail.details, ['理由', '最後に確認できたのは 9:57', '10:00 ごろ、自動でもう一度試します']);
      expect(s.drive.title, 'ドライブ: 9:57 に確認しました');
      expect(s.storage.title, 'この端末: 保存済み');
      expect(of(SyncStatus(gmail: const ChannelStatus(enabled: true, running: true))).label, '確認しています…');
    });
  });

  group('表示と操作', () {
    late HouseholdHarness app;
    late _Coordinator coordinator;
    late FakeSyncStatus status;
    late FakeGmailLink link;

    Future<void> pump(WidgetTester t, SyncStatus s, {Size size = const Size(390, 844), double scale = 1}) async {
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      app = (await t.runAsync(() => fixedApp(kTestNow)))!;
      coordinator = _Coordinator(app.session);
      status = FakeSyncStatus(s);
      link = FakeGmailLink();
      await t.pumpWidget(hostApp(app, MaterialApp(
          builder: (_, child) => MediaQuery(data: MediaQueryData(textScaler: TextScaler.linear(scale), size: size), child: child!),
          home: Scaffold(appBar: AppBar(actions: const [SyncIndicator()]), body: const SyncStatusLine()),
      ), overrides: [
        syncStatusProvider.overrideWith(() => status),
        syncCoordinatorProvider.overrideWithValue(coordinator),
        gmailLinkProvider.overrideWithValue(link),
      ]));
    }

    testWidgets('使っていなければ、印も行も出さない', (t) async {
      await pump(t, const SyncStatus());
      expect(find.byType(IconButton), findsNothing);
      expect(find.byType(TextButton), findsNothing);
    });

    testWidgets('うまくいっていれば小さく出すだけ。押すと詳細が開き、今すぐ確認できる', (t) async {
      await pump(t, SyncStatus(gmail: ok, drive: ok));
      expect(find.text('再試行'), findsNothing);
      await t.tap(find.text('最新（9:57）'));
      await t.pumpAndSettle();
      expect(find.text('この端末: 保存済み'), findsOneWidget);
      expect(find.text('ドライブ: 9:57 に確認しました'), findsOneWidget);
      await t.tap(find.text('今すぐ確認'));
      await t.pump();
      expect(coordinator.calls, ['syncNow']);
      status.show(SyncStatus(gmail: ChannelStatus(enabled: true, running: true, succeededAt: _at), drive: ok));
      await t.pump();
      expect(t.widget<FilledButton>(find.byType(FilledButton)).onPressed, isNull, reason: '動いている間は押せない');
    });

    testWidgets('失敗なら再試行。連携の更新が要るなら、先に連携を更新してから', (t) async {
      await pump(t, SyncStatus(gmail: ok, drive: failed(SyncFailure.network)));
      await t.tap(find.text('再試行'));
      await t.pump();
      expect(coordinator.calls, ['syncNow']);
      expect(link.calls, isEmpty);
      status.show(SyncStatus(gmail: failed(SyncFailure.auth), drive: ok));
      await t.pump();
      link.connectRequestResult = (ok: false, redirecting: false);
      await t.tap(find.text('更新する'));
      await t.pump();
      expect(coordinator.calls, ['syncNow'], reason: '更新できなければ、確認しない');
      expect(find.text('Google の連携を更新できませんでした'), findsOneWidget);
      link.connectRequestResult = (ok: true, redirecting: false);
      await t.tap(find.text('更新する'));
      await t.pump();
      expect(coordinator.calls, ['syncNow', 'syncNow']);
    });

    for (final (w, scale) in [(320.0, 1.0), (320.0, 1.3), (1280.0, 1.0)]) {
      testWidgets('はみ出さない（幅 ${w.toInt()}・文字 $scale 倍）', (t) async {
        final retry = kTestNow.add(const Duration(minutes: 4));
        for (final s in [
          SyncStatus(gmail: ok, drive: ok, choice: conflict),
          SyncStatus(gmail: failed(SyncFailure.auth), drive: failed(SyncFailure.auth)),
          SyncStatus(gmail: failed(SyncFailure.busy, retryAt: retry), drive: failed(SyncFailure.network, retryAt: retry)),
          SyncStatus(gmail: ok, drive: ok, online: false),
        ]) {
          await pump(t, s, size: Size(w, 700), scale: scale);
          await t.tap(find.byType(IconButton).first);
          await t.pumpAndSettle();
          expect(t.takeException(), isNull);
          await t.pumpWidget(const SizedBox());
        }
      });
    }
  });

  group('きっかけの受け渡し', () {
    testWidgets('画面が出たら始め、隠れた・戻った・日付が変わったを渡し、消えたら止める', (t) async {
      var now = kTestNow;
      final app = (await t.runAsync(() => clockApp(() => now)))!;
      final c = _Coordinator(app.session);
      await t.pumpWidget(hostApp(app, const MaterialApp(home: SyncHost(child: Text('中身'))),
          overrides: [syncCoordinatorProvider.overrideWithValue(c)]));
      await t.pump();
      expect(c.calls, ['start']);
      c.calls.clear();
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      expect(c.calls, isEmpty, reason: '別のウィンドウを使っていても、見えている');
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      expect(c.calls, ['hidden']);
      c.calls.clear();
      now = now.add(const Duration(days: 1));
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await t.pump();
      expect(c.calls, containsAll(['visible', 'dayChanged']));
      c.calls.clear();
      await t.pumpWidget(const SizedBox());
      expect(c.calls, ['stop']);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      expect(c.calls, ['stop']);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    });

    testWidgets('起動したときに両方で変わっていたら、選ぶ画面を出す', (t) async {
      final app = (await t.runAsync(() => fixedApp(kTestNow)))!;
      final store = FakeDriveStore();
      late DriveSync drive;
      await t.runAsync(() async {
        drive = DriveSync.withStore(store); // 実際の非同期の中で作る（中の列が、テストの時計を待たないように）
        await app.setDriveSyncEnabled(true);
        await drive.pushNow(app.session);
        app.updateBalance(5000);
        await app.session.store.drain();
        final other = app.exportJson();
        store.put(DriveSnapshot(updatedAt: kTestNow, device: '別の端末', json: other.replaceFirst('5000', '7000'), lineage: {
          'writer': 'other',
          'seq': 1,
          'seen': {'other': 1},
        }));
      });
      final result = (await t.runAsync(() => drive.check(app.session)))!;
      expect(result.state, DriveSyncState.conflict);
      final c = _Coordinator(app.session)..afterStart = SyncStatus(drive: on, choice: result);
      await t.pumpWidget(hostApp(app, const MaterialApp(home: Scaffold(body: SyncHost(child: Text('中身')))),
          overrides: [syncCoordinatorProvider.overrideWithValue(c), driveSyncProvider.overrideWithValue(drive)]));
      for (var i = 0; i < 5; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
        await t.pump(const Duration(milliseconds: 500));
      }
      expect(find.byType(AlertDialog), findsOneWidget);
    });
  });

  group('入力の途中の見分け', () {
    testWidgets('ダイアログ・入力の画面が開いている間だけ。見るだけの画面では数えない', (t) async {
      final editing = EditingSession();
      final nav = GlobalKey<NavigatorState>();
      await t.pumpWidget(MaterialApp(
        navigatorKey: nav,
        navigatorObservers: [EditingRouteObserver(editing)],
        home: const Scaffold(body: Text('ホーム')),
      ));
      expect(editing.active, false);
      Widget page(BuildContext _) => const Scaffold(body: Text('画面'));

      nav.currentState!.push(viewRoute<void>(page)).ignore();
      await t.pumpAndSettle();
      expect(editing.active, false);
      showDialog<void>(context: nav.currentContext!, builder: (_) => const AlertDialog()).ignore();
      await t.pumpAndSettle();
      expect(editing.active, true, reason: '見るだけの画面の上でも、ダイアログは途中');
      nav.currentState!.push(MaterialPageRoute<void>(builder: page)).ignore();
      await t.pumpAndSettle();
      nav.currentState!.pop();
      await t.pumpAndSettle();
      expect(editing.active, true, reason: 'ダイアログがまだ開いている');
      nav.currentState!.pop();
      await t.pumpAndSettle();
      expect(editing.active, false);

      nav.currentState!.pushReplacement(MaterialPageRoute<void>(builder: page)).ignore();
      await t.pumpAndSettle();
      expect(editing.active, true);
      nav.currentState!.pushReplacement(viewRoute<void>(page)).ignore();
      await t.pumpAndSettle();
      expect(editing.active, false);
      nav.currentState!.push(MaterialPageRoute<void>(builder: page)).ignore();
      await t.pumpAndSettle();
      nav.currentState!.popUntil((r) => r.isFirst);
      await t.pumpAndSettle();
      expect(editing.active, false);
      nav.currentState!.push(MaterialPageRoute<void>(builder: page)).ignore();
      await t.pumpAndSettle();
      nav.currentState!.pushAndRemoveUntil(viewRoute<void>(page), (r) => r.isFirst).ignore();
      await t.pumpAndSettle();
      expect(editing.active, false, reason: '下にあった入力の画面が外された');
      nav.currentState!.pushAndRemoveUntil(MaterialPageRoute<void>(builder: page), (_) => false).ignore();
      await t.pumpAndSettle();
      nav.currentState!.pushReplacement(MaterialPageRoute<void>(builder: page)).ignore();
      await t.pumpAndSettle();
      expect(editing.active, false, reason: '根の画面を替えただけ');
    });
  });

  // ⚠️ 以前は一番下の画面だけを替えていたので、画面・ダイアログを開いたまま離れると、ロックが掛かっても中身が見えていた
  group('画面ロック', () {
    final lock = LockService.instance;
    late DateTime now;
    setUp(() async {
      now = kTestNow;
      lock.clock = () => now;
      await lock.setPasscode('1234');
    });
    tearDown(() async {
      await lock.clearPasscode();
      lock.clock = DateTime.now;
    });

    final nav = GlobalKey<NavigatorState>();
    final messenger = GlobalKey<ScaffoldMessengerState>();
    var built = 0, pressed = 0;
    Widget app() => MaterialApp(
          navigatorKey: nav,
          scaffoldMessengerKey: messenger,
          builder: (_, child) => LockGate(child: child!),
          home: Builder(builder: (_) {
            built++;
            return const Scaffold(body: Text('残高'));
          }),
        );

    void away(WidgetTester t, Duration d) {
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      now = now.add(d);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    }

    Future<void> enter(WidgetTester t, String code) async {
      await t.enterText(find.byType(TextField), code);
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pump();
    }

    testWidgets('起動時は、解除するまで中身を組み立てない', (t) async {
      await t.runAsync(lock.load); // 開き直した
      expect(lock.isLocked, true);
      built = 0;
      await t.pumpWidget(app());
      expect((built, find.text('残高').evaluate().length), (0, 0));
      await enter(t, '9999');
      expect(find.text('パスワードが違います'), findsOneWidget);
      expect(built, 0);
      await enter(t, '1234');
      expect(find.text('残高'), findsOneWidget);
      expect(find.byType(TextField), findsNothing);
    });

    testWidgets('開いている画面・ダイアログごと隠し、キー操作も届かない。解除すると入力の続きから', (t) async {
      pressed = 0;
      await t.pumpWidget(app());
      nav.currentState!
          .push(MaterialPageRoute<void>(
            builder: (_) => Scaffold(
              body: Column(children: [
                const Text('履歴'),
                const TextField(key: Key('memo')),
                TextButton(autofocus: true, onPressed: () => pressed++, child: const Text('消す')),
              ]),
            ),
          ))
          .ignore();
      await t.pumpAndSettle();
      await t.enterText(find.byKey(const Key('memo')), '書きかけ');
      showDialog<void>(context: nav.currentContext!, builder: (_) => AlertDialog(content: TextButton(autofocus: true, onPressed: () => pressed++, child: const Text('はい')))).ignore();
      messenger.currentState!.showSnackBar(const SnackBar(content: Text('¥5,000 を反映しました')));
      await t.pumpAndSettle();
      away(t, const Duration(minutes: 2));
      await t.pump();
      for (final text in ['履歴', '書きかけ', 'はい', '¥5,000 を反映しました', '残高']) {
        expect(find.text(text), findsNothing, reason: text);
      }
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      await t.sendKeyEvent(LogicalKeyboardKey.space);
      await t.pump();
      expect(pressed, 0);
      await enter(t, '1234');
      await t.pumpAndSettle();
      expect(find.text('はい'), findsOneWidget);
      nav.currentState!.pop();
      await t.pumpAndSettle();
      expect(find.text('書きかけ'), findsOneWidget);
    });

    testWidgets('60 秒までの離席では聞かない。長く使っていても、一瞬離れただけでは聞かない', (t) async {
      await t.pumpWidget(app());
      now = now.add(const Duration(hours: 1)); // 1 時間使っていた
      away(t, const Duration(seconds: 1));
      expect(lock.isLocked, false);
      away(t, const Duration(seconds: 60));
      expect(lock.isLocked, false);
      away(t, const Duration(seconds: 61));
      expect(lock.isLocked, true);
      lock.unlock();
      away(t, const Duration(days: -1)); // 時計を戻された
      expect(lock.isLocked, true);
    });

    testWidgets('ロック中は、同期のうえでは隠れているのと同じ。戻ってきたときの連携の更新は、解除の前に済ませる', (t) async {
      final harness = (await t.runAsync(() => fixedApp(kTestNow)))!;
      final c = _Coordinator(harness.session);
      await t.pumpWidget(hostApp(
        harness,
        MaterialApp(builder: (_, child) => LockGate(child: child!), home: const SyncHost(child: Text('中身'))),
        overrides: [syncCoordinatorProvider.overrideWithValue(c)],
      ));
      await t.pump();
      c.calls.clear();
      away(t, const Duration(minutes: 2));
      await t.pump();
      expect(c.calls, isNot(contains('visible')));
      expect(c.calls.where((x) => x == 'returnedLocked'), hasLength(1));
      c.calls.clear();
      await enter(t, '1234');
      expect(c.calls, ['visible']);
    });
  });
}
