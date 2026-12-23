// 💡 起動の段階（GPT 第 2 回レビュー S3）。
//   以前は、読込の途中で例外が出ても finally で「読み終えた」にしていた。空の家計簿が正常に見え、次の 1 回の変更で、
//   読めなかった項目を空の値で端末・ドライブに上書きできた。
//   ここで確かめること: 読込中・正常・回復待ち・失敗を分ける／失敗の間は、外に出る操作・書き換える操作を全部断る／
//   端末の値は 1 つも変わらない／待っている側は止まらない／読み直し・復元・診断はできて、終わればふだんどおり使える
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/app/event_log.dart';
import 'package:my_counter_app/app/drive_link.dart';
import 'package:my_counter_app/app/household_session.dart';
import 'package:my_counter_app/app/calendar_export.dart';
import 'package:my_counter_app/app/providers.dart';
import 'package:my_counter_app/data/stores/household_store.dart' show StorageIssue;
import 'package:my_counter_app/domain/models/models.dart';
import 'package:my_counter_app/app/sync/drive_sync.dart';
import 'package:my_counter_app/app/sync/gmail_sync.dart';
import 'package:my_counter_app/ui/features/startup/widgets/startup_failed_screen.dart';
import 'package:my_counter_app/widgets/app_gate.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

import 'support/fake_drive.dart';
import 'gmail_sync_safety_test.dart' show FakeGmail;
import 'save_paths_test.dart' show ProbeStore, install;
import 'support/fake_gmail_link.dart';

final _now = DateTime(2026, 12, 23, 10);

// 💡 動作の記録（種類・結果・時刻だけ）は、読めなかったときも残す。比べるのはそれ以外の全部
Future<Map<String, Object>> _disk() async =>
    {...await SharedPreferencesStorePlatform.instance.getAll()}..remove('flutter.${EventLog.kKey}');

HouseholdSession _session({Directory? backups}) {
  SharedPreferences.resetStatic();
  return HouseholdSession(
    clock: () => _now,
    backupDirectory: backups == null ? null : () async => backups,
    backupSupported: backups != null,
  );
}

/// 正常な家計データを端末に入れる（残高 85,000・予定入金・カレンダー連携・同期が ON）。書き出した JSON を返す
Future<String> _seed() async {
  SharedPreferences.setMockInitialValues({});
  final s = _session();
  await s.load();
  s.balanceRepository.updateBalance(85000);
  s.balanceRepository.addPlannedIncome(title: '返金', amount: 500, date: _now);
  s.shiftRepository.addWorkplace(Workplace(id: 'w1', name: 'カフェ', paydayDay: 25));
  s.calendarItemRepository.setCalendarAutoSync(true);
  await s.store.drain();
  await s.driveSyncRecord.setEnabled(true);
  return s.exportJson();
}

Future<void> _break(String key, Object value) async {
  final p = await SharedPreferences.getInstance();
  if (value is String) await p.setString(key, value);
  if (value is bool) await p.setBool(key, value);
}

/// 読めない保存データで起動する（load は例外で終わる）
Future<HouseholdSession> _bootBroken({Directory? backups}) async {
  final s = _session(backups: backups);
  await expectLater(s.load(), throwsA(anything));
  return s;
}

class _Calendar implements CalendarSyncHook {
  final calls = <String>[];
  @override
  String? get lastError => null;
  @override
  Future<String?> upsertSpecialEvent({
    required String existingCalId,
    required String title,
    required DateTime date,
    required String description,
    bool remind = false,
    List<int>? reminderMinutes,
  }) async {
    calls.add('special');
    return 'ev';
  }

  @override
  Future<bool> deleteEvent(String calendarEventId) async {
    calls.add('delete');
    return true;
  }
  @override
  Future<bool> enableAndSyncAll() async {
    calls.add('all');
    return true;
  }

  @override
  void upsertShift(DateTime date, ShiftData shift) => calls.add('shift');
  @override
  Future<void> syncShiftNow(DateTime date, ShiftData shift) async => calls.add('shiftNow');
  @override
  void upsertEvent(EventData event) => calls.add('event');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('段階', () {
    test('読込中 → 正常。読込中は変更・保存・書き出しを断り、端末に何も書かない', () async {
      await _seed();
      final before = await _disk();
      final s = _session();
      expect((s.phase, s.isLoaded, s.uploadsBlocked), (StartupPhase.loading, false, true));
      expect(() => s.balanceRepository.updateBalance(1), throwsA(isA<HouseholdNotReadyException>()));
      expect(() => s.exportJson(), throwsA(isA<HouseholdNotReadyException>()));
      await expectLater(s.saveData(), throwsA(isA<HouseholdNotReadyException>()));
      await expectLater(s.importJson('{}'), throwsA(isA<HouseholdNotReadyException>()));
      expect(await s.retryStorage(), isFalse);
      expect(await _disk(), before);
      await s.load();
      expect((s.phase, s.isLoaded, s.uploadsBlocked, s.loadError), (StartupPhase.ready, true, false, null));
      expect(s.store.state.currentBalance, 85000);
    });

    test('保存が整っていない（記録が壊れている）なら回復待ち。表示と編集はできるが、外には出さない', () async {
      await _seed();
      await _break('saved_pending_write', '{broken');
      final s = _session();
      await s.load();
      expect((s.phase, s.isLoaded, s.uploadsBlocked), (StartupPhase.recovery, true, true));
      expect(s.store.storageIssue, StorageIssue.unrecoverable);
      s.balanceRepository.updateBalance(1);
      expect(s.store.state.currentBalance, 1);
    });

    test('読めなければ失敗。ready は終わる（待っている側が止まらない）。読みかけの中身は見えない', () async {
      await _seed();
      await _break('saved_payments', '['); // 残高・予定入金は読める。明細だけが読めない
      final s = _session();
      final waiting = s.ready.timeout(const Duration(seconds: 5));
      await expectLater(s.load(), throwsA(isA<FormatException>()));
      await waiting;
      expect((s.phase, s.isLoaded, s.uploadsBlocked), (StartupPhase.failed, false, true));
      expect(s.loadError, isA<FormatException>());
      expect(s.store.state.currentBalance, 0, reason: '半分だけ読めた中身を正本にしない');
      expect(s.store.state.plannedIncomes, isEmpty);
    });

    test('端末の保存を開けない（例外）ときも失敗になり、ready は終わる', () async {
      await _seed();
      final values = await _disk();
      SharedPreferencesStorePlatform.instance = _UnopenableStore(values);
      final s = _session();
      await expectLater(s.load(), throwsA(anything));
      await s.ready.timeout(const Duration(seconds: 5));
      expect(s.phase, StartupPhase.failed);
      // 開けるようになったら、読み直しで戻る
      SharedPreferencesStorePlatform.instance = ProbeStore(values);
      SharedPreferences.resetStatic();
      await s.load();
      expect((s.phase, s.store.state.currentBalance), (StartupPhase.ready, 85000));
    });

    test('端末ごとの設定が読めなくても、家計データは開ける（既定の設定で起動する）', () async {
      await _seed();
      await _break('drive_sync_enabled', 'on'); // 本来は真偽値
      final s = _session();
      await s.load();
      expect((s.phase, s.store.state.currentBalance), (StartupPhase.ready, 85000));
    });
  });

  group('読めない値を黙って捨てない（捨てると次の保存で上書きする）', () {
    // 💡 JSON としては読めるが型が違う値・読めない日付。以前は捨てて（null にして）起動していた
    final broken = <String, String>{
      'saved_shifts': '{broken',
      'saved_actual_salaries': '{"2026-11":"85000"}',
      'saved_actual_salaries_by_wp': '{"w1_2026-11":1.5}',
      'saved_balance_updated_at': 'きのう', // 消えると二重計上ゲートが外れる
      'saved_balance_entered_at': 'きのう',
      'saved_goal_date': 'きのう',
      'saved_budgets': '{"食費":"30000"}',
      'saved_workplaces': '{}',
      'saved_events': '[]',
      'saved_todos': '{"2026-12-01":{}}',
      'saved_payments': '[{"id":"p"}]',
      'saved_installments': '[1]',
      'saved_subscriptions': 'null',
      'saved_loans': '[{}]',
      'saved_planned_expenses': '[{}]',
      'saved_withdrawals': '[{}]',
      'saved_pending_deposits': '[{}]',
      'saved_paypay_transfers': '[{"id":"t","amount":"100"}]',
      'saved_received_transfers': '{"t":1}',
      'saved_balance_history': '[{}]',
      'saved_planned_incomes': '[{}]',
      'saved_salary_paid_through': '先月',
      'saved_card_rates': '{"A":"15"}',
      'saved_trashed_payments': '[{}]',
      'saved_card_payment_days': '{"A":"26"}',
      'saved_card_closing_days': '{"A":"15"}',
      'saved_bank_bill_months': '{"b":1}',
      'saved_card_aliases': '{"a":1}',
      'saved_special_calendar_ids': '{"a":1}',
      'saved_special_calendar_sigs': '{"a":1}',
      'saved_amazon_overrides': '{"a":1}',
      'saved_payment_notes': '{"a":1}',
      'saved_card_icons': '{"A":1}',
      'saved_data_updated_at': 'きのう',
    };

    test('どの項目が読めなくても失敗になり、端末の全部の値がそのまま残る。診断はその項目だけを挙げ、値は出さない', () async {
      for (final b in broken.entries) {
        await _seed();
        await _break(b.key, b.value);
        final before = await _disk();
        final s = await _bootBroken();
        expect(s.phase, StartupPhase.failed, reason: b.key);
        expect(() => s.balanceRepository.updateBalance(1), throwsA(isA<HouseholdNotReadyException>()), reason: b.key);
        await s.store.drain();
        expect(await _disk(), before, reason: b.key);
        final text = await s.startupDiagnosis();
        expect(text, contains('読めない項目:\n  ${b.key}（'), reason: b.key);
        expect('（'.allMatches(text).length, 1, reason: '${b.key} だけを挙げる');
        expect(text, isNot(contains('85000')));
        expect(text, isNot(contains('返金')));
      }
    });

    // 💡 以前は「無い」として読んでいた: 開始月なし＝始まる前の月にも載る。頭金の日なし＝頭金の支払いが予想から消える（GPT 再レビュー R3）
    test('定期の開始月・頭金の日が読めなければ失敗（「無い」にしない）。無い・null はそのまま開ける', () async {
      String sub(String month) => '[{"id":"s","title":"動画","amount":990,"payDay":5,"method":""$month}]';
      String loan(String date) => '[{"id":"l","name":"車","totalCount":3,"startMonth":"2026-12-01T00:00:00.000","downPayment":1000$date}]';
      for (final (key, value) in [
        ('saved_subscriptions', sub(',"startMonth":"2027-13"')),
        ('saved_subscriptions', sub(',"startMonth":""')),
        ('saved_loans', loan(',"downPaymentDate":"きのう"')),
      ]) {
        await _seed();
        await _break(key, value);
        final before = await _disk();
        final s = await _bootBroken();
        expect(s.phase, StartupPhase.failed, reason: value);
        await s.store.drain();
        expect(await _disk(), before, reason: value);
      }
      for (final (key, value) in [
        ('saved_subscriptions', sub('')),
        ('saved_subscriptions', sub(',"startMonth":null')),
        ('saved_loans', loan('')),
        ('saved_loans', loan(',"downPaymentDate":null')),
      ]) {
        await _seed();
        await _break(key, value);
        final s = _session();
        await s.load();
        expect(s.phase, StartupPhase.ready, reason: value);
      }
    });

    test('文字の項目が別の型（真偽値）になっていても失敗にする', () async {
      await _seed();
      await _break('saved_balance', true);
      expect((await _bootBroken()).phase, StartupPhase.failed);
    });
  });

  group('失敗の間は、書き換え・外への書き出しを全部断る', () {
    test('家計の編集（全部の Repository）', () async {
      await _seed();
      await _break('saved_payments', '[');
      final before = await _disk();
      final s = await _bootBroken();
      final edits = <void Function()>[
        () => s.balanceRepository.updateBalance(1),
        () => s.balanceRepository.receivePlannedIncome('x', 1, _now),
        () => s.shiftRepository.addWorkplace(Workplace(id: 'a', name: 'A')),
        () => s.calendarItemRepository.setCalendarAutoSync(false),
        () => s.cardRepository.addPayment(cardName: 'A', amount: 1, date: _now),
        () => s.commitmentRepository.addSubscription(title: 'A', amount: 1, payDay: 1),
        () => s.budgetRepository.setBudget('A', 1),
        () => s.calendarExport.addWorkplace(Workplace(id: 'b', name: 'B')),
        s.ensureEditable,
      ];
      for (final (i, e) in edits.indexed) {
        expect(e, throwsA(isA<HouseholdNotReadyException>()), reason: '$i');
      }
      await expectLater(s.runWhenEditable(() => s.balanceRepository.updateBalance(1)),
          throwsA(isA<HouseholdNotReadyException>()));
      await expectLater(s.saveData(), throwsA(isA<HouseholdNotReadyException>()));
      expect(await s.retryStorage(), isFalse, reason: '「保存をやり直す」で空の中身を書かない');
      await s.store.drain();
      expect(s.store.state.currentBalance, 0);
      expect(await _disk(), before);
    });

    test('ドライブ: 確認・自動の保存・手動の「この端末の内容で上書き」のどれも送らない', () async {
      final json = await _seed();
      await _break('saved_payments', '[');
      final s = await _bootBroken();
      final drive = FakeDriveStore()
        ..remote = DriveSnapshot(updatedAt: DateTime(2026, 12, 1), json: json, device: 'テスト端末');
      final sync = DriveSync.withStore(drive);
      expect((await sync.check(s)).state, DriveSyncState.error);
      expect((await sync.pushNow(s)).state, DriveSyncState.error);
      expect(drive.writes, 0);
      expect(drive.remote!.json, json);
    });

    test('自動バックアップ: 書かない（空の中身で、正常なバックアップを押し出さない）', () async {
      await _seed();
      await _break('saved_payments', '[');
      final dir = Directory.systemTemp.createTempSync('pocket_maid_failed');
      addTearDown(() => dir.deleteSync(recursive: true));
      final s = await _bootBroken(backups: dir);
      s.autoBackup.runIfDue();
      await s.autoBackup.run();
      await s.setAutoBackupEnabled(true);
      expect(dir.listSync(), isEmpty);
    });

    test('カレンダー: 給料日・残高不足・シフトの書き直しで、作らない・消さない', () async {
      await _seed();
      await _break('saved_payments', '[');
      final s = await _bootBroken();
      final cal = _Calendar();
      s.calendarExport.hook = cal;
      await s.calendarExport.syncPaydays();
      await s.calendarExport.syncShortfalls();
      await s.calendarExport.rewriteUpcomingShifts();
      expect(cal.calls, isEmpty);
    });

    test('Gmail: メールを取りに行かず、反映もしない', () async {
      await _seed();
      await _break('saved_payments', '[');
      final before = await _disk();
      final s = await _bootBroken();
      final gmail = FakeGmail();
      final r = await GmailSync(s, gmail).run();
      expect(r.error, '保存データを読み込めていません');
      expect(await _disk(), before);
    });
  });

  group('復旧', () {
    test('読み直し: 読めるようになっていれば、そのまま正常に戻る。変更時刻も増えない', () async {
      await _seed();
      final good = (await SharedPreferences.getInstance()).getString('saved_payments')!;
      final at = (await SharedPreferences.getInstance()).getString('saved_data_updated_at');
      await _break('saved_payments', '[');
      final s = await _bootBroken();
      await expectLater(s.load(), throwsA(anything), reason: 'まだ読めない');
      expect(s.phase, StartupPhase.failed);
      await _break('saved_payments', good);
      await s.load();
      expect((s.phase, s.isLoaded, s.loadError), (StartupPhase.ready, true, null));
      expect(s.store.state.currentBalance, 85000);
      expect((await SharedPreferences.getInstance()).getString('saved_data_updated_at'), at);
      s.balanceRepository.updateBalance(90000);
      await s.store.drain();
    });

    test('読み直しを続けて押しても、読込は 1 回（同じ Future）', () async {
      await _seed();
      final s = _session();
      final a = s.load(), b = s.load();
      expect(identical(a, b), isTrue);
      await a;
    });

    test('バックアップから復元: 整った状態になり、再起動しても同じ。端末の変更時刻・カレンダー連携は引き継ぐ', () async {
      final json = await _seed();
      await _break('saved_payments', '[');
      final at = DateTime.parse((await SharedPreferences.getInstance()).getString('saved_data_updated_at')!);
      final s = await _bootBroken();
      await expectLater(s.importJson('{}'), throwsA(isA<BackupFormatException>()));
      expect(s.phase, StartupPhase.failed, reason: '取り込めないものでは、失敗のまま');
      await s.importJson(json);
      expect((s.phase, s.isLoaded, s.uploadsBlocked, s.loadError), (StartupPhase.ready, true, false, null));
      s.balanceRepository.updateWalletCash(10);
      await s.store.drain();
      final again = _session();
      await again.load();
      expect((again.store.state.currentBalance, again.store.state.walletCash), (85000, 10));
      expect(again.store.state.calendarAutoSync, isTrue);
      expect(again.store.state.dataUpdatedAt!.isAfter(at), isTrue);
    });

    test('復元の途中で保存に失敗したら、読めなかった値を元のまま端末に戻し、失敗のまま（もう一度復元できる）', () async {
      final json = await _seed();
      await _break('saved_payments', '[');
      final before = await _disk();
      final s = await _bootBroken();
      final disk = await install();
      disk.falseOnSet = {'flutter.saved_payments'};
      await expectLater(s.importJson(json), throwsA(anything));
      expect(s.phase, StartupPhase.failed);
      expect(() => s.balanceRepository.updateBalance(1), throwsA(isA<HouseholdNotReadyException>()));
      disk.heal();
      // 書き戻しも同じキーで失敗するので、復旧点が残る。次の起動で、読めなかった値のまま戻る
      final again = await _bootBroken();
      final after = await _disk()
        ..remove('flutter.saved_restore_point')
        ..remove('flutter.saved_pending_write');
      expect(after, before);
      await again.importJson(json);
      expect((again.phase, again.store.state.currentBalance), (StartupPhase.ready, 85000));
    });

    test('復元の途中で終了したら、次の起動で読めなかった値に戻る（混ざった中身で起動しない）', () async {
      final json = await _seed();
      await _break('saved_payments', '[');
      final before = await _disk();
      final s = await _bootBroken();
      final disk = await install();
      disk.crashOnSet = 'flutter.saved_events';
      await expectLater(s.importJson(json), throwsA(anything));
      disk.heal();
      final again = await _bootBroken();
      expect(again.phase, StartupPhase.failed);
      expect(await _disk(), before);
    });

    test('ドライブから復元: 取り込めて、同期済みになる。その後の変更は「この端末の方が新しい」', () async {
      final json = await _seed();
      await _break('saved_payments', '[');
      final s = await _bootBroken();
      final drive = FakeDriveStore()
        ..remote = DriveSnapshot(updatedAt: DateTime(2026, 12, 23, 9), json: json, device: 'テスト端末');
      final sync = DriveSync.withStore(drive);
      expect((await sync.pullNow(s)).state, DriveSyncState.upToDate);
      expect((s.phase, s.store.state.currentBalance), (StartupPhase.ready, 85000));
      expect((await sync.check(s)).state, DriveSyncState.upToDate);
      s.balanceRepository.updateBalance(1);
      expect((await sync.check(s)).state, DriveSyncState.localNewer);
    });

    test('読めないデータの退避: 端末の値を読み解かずにそのまま出す。バックアップとしては取り込めない', () async {
      await _seed();
      await _break('saved_payments', '[壊れた中身');
      final s = await _bootBroken();
      final raw = await s.exportRawStorage();
      final values = (jsonDecode(raw) as Map)['values'] as Map;
      expect(values['saved_payments'], '[壊れた中身');
      expect(values['saved_balance'], 85000);
      expect(values.keys.any((k) => '$k'.startsWith('local_') || '$k'.contains('token')), isFalse,
          reason: '鍵・トークンは含めない');
      await expectLater(s.importJson(raw), throwsA(isA<BackupFormatException>()));
    });
  });

  group('画面', () {
    Future<void> pump(WidgetTester t, HouseholdSession s, {DriveLink? drive}) async {
      t.view.physicalSize = const Size(390, 844);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(ProviderScope(
        retry: noAutomaticRetry,
        overrides: [
          householdSessionProvider.overrideWithValue(s),
          if (drive != null) driveLinkProvider.overrideWithValue(drive),
          gmailLinkProvider.overrideWithValue(FakeGmailLink()),
        ],
        child: const MaterialApp(home: AppGate(child: Text('ふだんの画面'))),
      ));
      await t.pump();
    }

    testWidgets('読めなければ、ふだんの画面を出さず復旧の画面を出す。読み直して読めたら、ふだんの画面に戻る', (t) async {
      late HouseholdSession s;
      late String good;
      await t.runAsync(() async {
        await _seed();
        good = (await SharedPreferences.getInstance()).getString('saved_payments')!;
        await _break('saved_payments', '[');
        s = await _bootBroken();
      });
      await pump(t, s);
      expect(find.byType(StartupFailedScreen), findsOneWidget);
      expect(find.text('ふだんの画面'), findsNothing);
      expect(t.takeException(), isNull);

      await t.tap(find.text('もう一度読み込む'));
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await t.pump();
      expect(find.text('まだ読み込めません。端末の保存データはそのままです'), findsOneWidget);

      await t.runAsync(() => _break('saved_payments', good));
      await t.tap(find.text('もう一度読み込む'));
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await t.pump();
      expect(find.text('ふだんの画面'), findsOneWidget);
    });

    testWidgets('読込中は待つ画面。貼り付けの復元と、読めない理由の表示ができる', (t) async {
      late HouseholdSession s;
      late String json;
      await t.runAsync(() async {
        json = await _seed();
        await _break('saved_payments', '[');
        s = _session();
      });
      await pump(t, s);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      await t.runAsync(() => s.load().catchError((Object _) {}));
      await t.pump();

      await t.ensureVisible(find.text('読めない理由を見る'));
      await t.tap(find.text('読めない理由を見る'));
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await t.pumpAndSettle();
      expect(find.textContaining('saved_payments（1 文字）'), findsOneWidget);
      await t.tap(find.text('閉じる'));
      await t.pumpAndSettle();

      await t.ensureVisible(find.text('バックアップを貼り付けて復元'));
      await t.tap(find.text('バックアップを貼り付けて復元'));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField), json);
      await t.pump();
      await t.tap(find.descendant(of: find.byType(AlertDialog), matching: find.byType(ElevatedButton)));
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 80)));
      await t.pumpAndSettle();
      expect(find.text('ふだんの画面'), findsOneWidget);
      expect(s.store.state.currentBalance, 85000);
      expect(t.takeException(), isNull);
    });

    testWidgets('ドライブから復元は、確かめてから。やめれば何もしない。失敗の理由が出る', (t) async {
      late HouseholdSession s;
      await t.runAsync(() async {
        await _seed();
        await _break('saved_payments', '[');
        s = await _bootBroken();
      });
      final drive = _Drive();
      await pump(t, s, drive: drive);
      await t.ensureVisible(find.text('Googleドライブから復元'));
      await t.tap(find.text('Googleドライブから復元'));
      await t.pumpAndSettle();
      await t.tap(find.text('やめる'));
      await t.pumpAndSettle();
      expect(drive.pulls, 0);
      await t.tap(find.text('Googleドライブから復元'));
      await t.pumpAndSettle();
      await t.tap(find.text('復元する'));
      await t.pumpAndSettle();
      expect(drive.pulls, 1);
      expect(find.text('ドライブに保存がありません'), findsOneWidget);
      expect(find.byType(StartupFailedScreen), findsOneWidget);
    });
  });
}

class _Drive implements DriveLink {
  int pulls = 0;
  @override
  Future<String> diagnose() async => '';
  @override
  Future<DriveActionOutcome> replaceWithDrive() async {
    pulls++;
    return (ok: false, message: 'ドライブに保存がありません');
  }

  @override
  Future<DriveActionOutcome> overwriteDrive() async => throw UnimplementedError();
}

/// 開くだけで例外になる端末の保存
class _UnopenableStore extends ProbeStore {
  _UnopenableStore(super.d);
  @override
  Future<Map<String, Object>> getAll() async => throw StateError('開けない（テスト）');
  @override
  Future<Map<String, Object>> getAllWithParameters(dynamic parameters) async => throw StateError('開けない（テスト）');
}
