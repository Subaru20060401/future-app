// 💡 複数のタブで開いても、古い中身で上書きしない（Phase 6a。docs/phase6-risks.md の P4）。
//   ・編集・保存できるのは、最後に読み込んだ 1 つのタブだけ。ほかは止まり、「このタブで続ける」で最新を読み直して入れ替わる
//   ・保存できたと返った変更は、どのタブからのものでも消えない（乱数で操作を混ぜて確かめる）
import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/app/household_session.dart';
import 'package:my_counter_app/app/providers.dart';
import 'package:my_counter_app/data/stores/household_store.dart';
import 'package:my_counter_app/domain/models/money.dart';
import 'package:my_counter_app/app/sync/drive_sync.dart';
import 'package:my_counter_app/widgets/data_lock_overlay.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'support/fake_browser.dart';
import 'support/fake_calendar.dart';
import 'support/fake_drive.dart';
import 'support/test_app.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Object? balanceIn(FakeBrowser b) => b.storage['saved_balance'];

  group('2 つのタブ', () {
    test('後から開くと、先のタブは止まる。変更は始める前に断り、ドライブへの保存も自動バックアップもしない', () async {
      final b = FakeBrowser();
      final first = await b.open(testClock);
      first.balanceRepository.updateBalance(5000);
      await first.store.drain();
      final second = await b.open(testClock);
      await settle();
      expect((first.stoppedForOtherTab, second.stoppedForOtherTab), (true, false));
      expect(second.store.state.currentBalance, 5000);

      expect(() => first.balanceRepository.updateBalance(1),
          throwsA(isA<DataLockedException>().having((e) => '$e', '理由', HouseholdSession.kOtherTabMessage)));
      expect(first.store.state.currentBalance, 5000);
      final drive = FakeDriveStore();
      expect((await DriveSync.withStore(drive).pushNow(first)).state, DriveSyncState.error);
      expect(drive.remote, isNull);
      // 判定も断る（同期の記録も、引き受けたタブだけが書く）
      expect((await DriveSync.withStore(drive).check(first)).message, contains(HouseholdSession.kOtherTabMessage));
      expect(drive.heads_, 0);
      expect(await first.retryStorage(), isFalse);

      second.balanceRepository.updateBalance(6000);
      await second.store.drain();
      expect(balanceIn(b), 6000);
    });

    test('「このタブで続ける」: 最新を読み直してから編集でき、もう片方が止まる。何度でも入れ替われる', () async {
      final b = FakeBrowser();
      final tabs = [await b.open(testClock), await b.open(testClock)];
      await settle();
      for (var i = 0; i < 6; i++) {
        final (active, stopped) = i.isEven ? (tabs[1], tabs[0]) : (tabs[0], tabs[1]);
        active.balanceRepository.updateBalance(1000 + i);
        await active.store.drain();
        final generation = stopped.store.gate.generation;
        await stopped.continueInThisTab();
        expect(stopped.stoppedForOtherTab, isFalse);
        expect(stopped.store.state.currentBalance, 1000 + i);
        // 止まっている間に待っていた自動の処理は、中身が替わったことに気づいてやり直す
        expect(stopped.store.gate.generation, greaterThan(generation));
        await settle();
        expect(active.stoppedForOtherTab, isTrue);
      }
    });

    test('知らせ（storage イベント）が届かなくても、書く直前の確認で断る。先に保存された変更は消えず、保存の失敗とは出さない', () async {
      final b = FakeBrowser(events: false);
      final first = await b.open(testClock);
      final second = await b.open(testClock);
      second.balanceRepository.updateBalance(5000);
      await second.store.drain();
      expect(first.stoppedForOtherTab, isFalse); // まだ気づいていない

      await expectLater(
          first.store.transactAndSave('予定入金', (tx) => tx.data.walletCash = 1), throwsA(isA<TabTakenOverException>()));
      expect((balanceIn(b), b.storage['saved_pending_write']), (5000, null));
      expect((first.stoppedForOtherTab, first.store.storageIssue), (true, null));
      await first.continueInThisTab();
      expect((first.store.state.currentBalance, first.store.state.walletCash), (5000, 0));
    });

    test('画面に戻ってきたときの確認で気づく', () async {
      final b = FakeBrowser(events: false);
      final first = await b.open(testClock);
      await first.checkOtherTabs();
      expect(first.stoppedForOtherTab, isFalse);
      await b.open(testClock);
      await first.checkOtherTabs();
      expect(first.stoppedForOtherTab, isTrue);
    });

    test('印を知らない以前の版のタブが保存したら、このタブを止めて上書きしない', () async {
      final b = FakeBrowser();
      final tab = await b.open(testClock);
      tab.balanceRepository.updateBalance(100);
      await tab.store.drain();
      b.storage.data['flutter.saved_balance'] = 7777; // 以前の版の保存（印は書かない）
      await b.storage.setValue('String', 'flutter.saved_data_updated_at', DateTime(2026, 12, 18, 11).toIso8601String());
      await settle();
      expect(tab.stoppedForOtherTab, isTrue);
      await tab.continueInThisTab();
      expect(tab.store.state.currentBalance, 7777);
    });
  });

  // 読み直す・ページを移動する前の確認に使う（消えると困る変更が残っているか）。間違って false になると、変更が黙って消える
  test('保存できていない変更があるか: 端末に入り終えるまで・失敗した後は「ある」。入った瞬間に「ない」', () async {
    final b = FakeBrowser();
    final s = await b.open(testClock);
    await s.store.drain();
    expect(s.store.hasUnsaved, false);
    // 1 つ目を書いている間に、2 つ目・3 つ目が並ぶ（時間ではなく、書く直前の合図で重ねる）
    (bool, Object?)? betweenSaves;
    b.storage.before['saved_pending_write'] = () async {
      s.balanceRepository.updateBalance(2);
      s.balanceRepository.updateBalance(3);
      b.storage.before['saved_pending_write'] = () async => betweenSaves = (s.store.hasUnsaved, balanceIn(b));
    };
    s.balanceRepository.updateBalance(1);
    while (s.store.hasUnsaved) {
      await Future<void>.delayed(Duration.zero);
    }
    expect((balanceIn(b), b.storage['saved_pending_write']), (3, null));
    expect(betweenSaves, (true, 1)); // 1 つ目が入っても、まだ「ある」

    b.storage.failing.add('saved_pending_write');
    s.balanceRepository.updateBalance(4);
    await s.store.drain();
    expect((s.store.hasUnsaved, balanceIn(b)), (true, 3));
    b.storage.failing.clear();
    s.balanceRepository.updateBalance(5); // 次の保存は全項目なので、失敗した分も入る
    await s.store.drain();
    expect((s.store.hasUnsaved, balanceIn(b)), (false, 5));
  });

  for (final key in ['saved_pending_write', 'saved_restore_point']) {
    test('取り込みを保存できずに元の中身へ戻した後は、「保存できていない変更」は無い（$key）', () async {
      final b = FakeBrowser();
      final s = await b.open(testClock);
      s.balanceRepository.updateBalance(1);
      await s.store.drain();
      final json = s.exportJson();
      s.balanceRepository.updateBalance(2);
      await s.store.drain();
      b.storage.failing.add(key);
      await expectLater(s.importJson(json), throwsA(anything));
      expect((s.store.state.currentBalance, balanceIn(b), s.store.hasUnsaved), (2, 2, false));
    });
  }

  test('止まったタブは、残高不足・給料日の予定をカレンダーに置かない（引き受けたタブと 2 つにならない）', () async {
    final b = FakeBrowser();
    final s = await b.open(testClock);
    final calendar = s.calendarExport.hook = FakeCalendar();
    s.calendarItemRepository.setCalendarAutoSync(true);
    s.balanceRepository.updateBalance(100000);
    Future<List<String>> sync() async {
      calendar.calls.clear();
      await s.calendarExport.syncPaydays();
      await s.calendarExport.syncShortfalls();
      return [for (final c in calendar.calls) if (c.startsWith('予定')) c];
    }

    s.commitmentRepository.addPlannedExpense(title: '家賃', amount: 150000, date: DateTime(2026, 12, 28));
    await s.store.drain();
    final other = await b.open(testClock); // 別のタブが引き受ける
    await pumpEventQueue();
    expect(s.stoppedForOtherTab, true);
    expect(await sync(), isEmpty);
    await other.store.drain();

    await s.continueInThisTab(); // 引き受け直したら、置く
    expect(await sync(), [contains('足りない')]);
    await s.store.drain();
  });

  group('途中で重なるとき', () {
    test('読み込む前に作った写しではなく、引き受けた時点の中身を読む', () async {
      final b = FakeBrowser();
      final first = await b.open(testClock);
      final late_ = b.tab(testClock);
      await late_.store.putDeviceValue('local_x', 1); // ここで写しができる（起動の途中でほかの設定を読むのと同じ）
      first.balanceRepository.updateBalance(5000);
      await first.store.drain();
      await late_.load();
      expect(late_.store.state.currentBalance, 5000);
    });

    for (final locks in [true, false]) {
      test('保存の途中で別のタブを開いても、混ざった中身を読まない（排他${locks ? 'あり' : 'なし'}）', () async {
        final b = FakeBrowser(locks: locks);
        final first = await b.open(testClock);
        first.balanceRepository.addPlannedIncome(title: '前', amount: 1, date: DateTime(2027));
        await first.store.drain();
        late Future<HouseholdSession> opening;
        // 残高（保存の途中のキー）を書く直前に、別のタブを開き始める
        b.storage.before['saved_planned_incomes'] = () async {
          opening = b.open(testClock);
          await settle();
        };
        final saved = first.store.transactAndSave('まとめて', (tx) {
          tx.data.currentBalance = 5000;
          tx.data.plannedIncomes.clear();
        });
        Object? failed;
        await saved.then((_) {}, onError: (Object e) {
          failed = e;
        });
        final second = await opening;
        await settle();
        final s = second.store.state;
        expect((s.currentBalance, s.plannedIncomes.length), (5000, 0)); // 変えた後のそろった中身
        // 編集できるのは 1 つだけ。排他の無い古いブラウザでは、両方が止まることがある（安全な側。「このタブで続ける」で戻る）
        final working = [first, second].where((t) => !t.stoppedForOtherTab).length;
        expect(working, locks ? 1 : lessThanOrEqualTo(1));
        if (locks) expect(failed, isNull);
        await first.continueInThisTab();
        await settle();
        await second.continueInThisTab();
        await settle();
        expect((first.stoppedForOtherTab, second.stoppedForOtherTab), (true, false));
        expect((second.store.state.currentBalance, second.store.state.plannedIncomes.length), (5000, 0));
      });
    }

    test('取り込みの途中で別のタブが引き受けたら、取り込みは失敗して元の中身のまま。別のタブの中身は混ざらない', () async {
      final b = FakeBrowser();
      final first = await b.open(testClock);
      first.balanceRepository.updateBalance(1000);
      await first.store.drain();
      final data = jsonDecode(first.exportJson()) as Map<String, dynamic>..['currentBalance'] = 9000;
      late HouseholdSession second;
      b.storage.before['saved_restore_point'] = () async {
        unawaited(b.open(testClock).then((s) => second = s)); // 復旧点を書き終えたら、次に引き受ける
      };
      await expectLater(first.importJson(jsonEncode(data)), throwsA(isA<TabTakenOverException>()));
      await settle();
      expect((first.stoppedForOtherTab, first.store.state.currentBalance, first.store.storageIssue), (true, 1000, null));
      expect((second.stoppedForOtherTab, second.store.state.currentBalance), (false, 1000));
      expect((balanceIn(b), b.storage['saved_restore_point'], b.storage['saved_pending_write']), (1000, null, null));
    });

    // ⚠️ 復旧点を残すと、次に開いたときに、別のタブの保存より前の中身へ戻してしまう
    test('引き継がれたことに気づいていないタブで取り込んでも、復旧点を残さない', () async {
      final b = FakeBrowser(events: false);
      final first = await b.open(testClock);
      final data = jsonDecode(first.exportJson()) as Map<String, dynamic>..['currentBalance'] = 9000;
      final second = await b.open(testClock);
      second.balanceRepository.updateBalance(5000);
      await second.store.drain();
      await settle(); // 引き受けているタブの端末ごとの記録（見込みの控え）も書き終えてから比べる
      final before = Map.of(b.storage.data);
      await expectLater(first.importJson(jsonEncode(data)), throwsA(isA<TabTakenOverException>()));
      await settle();
      expect(b.storage.data, before);
      expect((await b.open(testClock)).store.state.currentBalance, 5000);
    });

    test('保存の印を書いた瞬間に確かめても、自分の印を別のタブのものと取り違えない', () async {
      final b = FakeBrowser(events: false);
      final tab = await b.open(testClock);
      final kv = await b.kv();
      var checked = false;
      b.storage.after[TabCoordinator.kRevisionKey] = () {
        tab.store.tabs.checkWith(kv); // 書いた側にはまだ「書けた」と返っていない
        checked = true;
      };
      tab.balanceRepository.updateBalance(5000);
      await tab.store.drain();
      expect((checked, tab.stoppedForOtherTab, tab.store.tabs.lost), (true, false, false));
    });

    test('自分の保存が途中で失敗しても、別のタブのものと取り違えない。やり直せる', () async {
      final b = FakeBrowser();
      final tab = await b.open(testClock);
      for (final key in ['saved_todos', TabCoordinator.kRevisionKey]) {
        b.storage.failing.add(key);
        tab.balanceRepository.updateBalance(key.length);
        await tab.store.drain();
        await settle();
        expect((tab.stoppedForOtherTab, tab.store.storageIssue), (false, StorageIssue.saveFailed));
        b.storage.failing.clear();
        expect(await tab.retryStorage(), isTrue);
        expect((tab.store.storageIssue, balanceIn(b)), (null, key.length));
      }
    });

    test('印を書けない端末でも開ける。別のタブが先に保存したら上書きしない', () async {
      final b = FakeBrowser(events: false);
      b.storage.failing.add(TabCoordinator.kRevisionKey);
      final first = await b.open(testClock);
      final second = await b.open(testClock);
      b.storage.failing.clear();
      second.balanceRepository.updateBalance(5000);
      await second.store.drain();
      await expectLater(first.store.transactAndSave('x', (tx) => tx.data.walletCash = 1), throwsA(isA<TabTakenOverException>()));
      expect(balanceIn(b), 5000);
    });

    test('続けるときに読めなければ、読込の失敗になる（古い中身のまま編集させない）', () async {
      final b = FakeBrowser();
      final first = await b.open(testClock);
      await b.open(testClock);
      await settle();
      b.storage.data['flutter.saved_payments'] = '壊れた値';
      await expectLater(first.continueInThisTab(), throwsA(anything));
      expect((first.phase, first.stoppedForOtherTab, first.dataLocked), (StartupPhase.failed, false, false));
      expect(() => first.balanceRepository.updateBalance(1), throwsA(isA<HouseholdNotReadyException>()));
    });

    test('続けるときに自己修復が要っても、直した中身が保存される', () async {
      final b = FakeBrowser();
      final first = await b.open(testClock);
      await b.open(testClock);
      await settle();
      // 勤務先の ID を持たない昔のシフト → 起動時に勤務先を作ってつなぐ
      b.storage.data['flutter.saved_shifts'] = jsonEncode({
        '2026-12-01': [
          {'workplace': 'カフェ', 'hourlyWage': 1000, 'start': '2026-12-01T09:00:00.000', 'end': '2026-12-01T12:00:00.000'},
        ],
      });
      await first.continueInThisTab();
      await first.store.drain();
      expect(first.store.state.workplaces.single.name, 'カフェ');
      expect(first.store.state.shifts['2026-12-01']!.single.workplaceId, first.store.state.workplaces.single.id);
      expect(b.storage['saved_workplaces'], contains('カフェ'));
    });
  });

  test('乱数で 3 つのタブの操作を混ぜても、保存できたと返った変更は 1 つも消えない', () async {
    var saved = 0, refused = 0, switched = 0;
    for (var seed = 0; seed < 25; seed++) {
      final r = Random(seed);
      final b = FakeBrowser(events: r.nextBool());
      final tabs = <HouseholdSession>[await b.open(testClock)];
      final kept = <String>{};
      final running = <Future<void>>[];
      for (var i = 0; i < 40; i++) {
        final t = tabs[r.nextInt(tabs.length)];
        switch (r.nextInt(10)) {
          case 0 when tabs.length < 3:
            final opening = b.tab(testClock);
            running.add(opening.load().then((_) => tabs.add(opening)));
          case 1 || 2 when t.stoppedForOtherTab:
            switched++;
            running.add(t.continueInThisTab());
          case 3:
            running.add(t.checkOtherTabs());
          case 4:
            await settle();
          default:
            final name = '$seed-$i';
            try {
              running.add(t.store.transactAndSave('予定入金', (tx) {
                tx.data.plannedIncomes.add(PlannedIncome(id: name, title: name, amount: i, date: DateTime(2027)));
              }).then((_) => kept.add(name), onError: (Object e) {
                expect(e, isA<TabTakenOverException>());
                refused++;
              }));
            } on DataLockedException {
              refused++;
            }
        }
        await Future<void>.delayed(Duration(microseconds: r.nextInt(400)));
      }
      await Future.wait(running);
      await settle();
      final last = await b.open(testClock);
      expect([for (final p in last.store.state.plannedIncomes) p.id].toSet(), containsAll(kept), reason: 'seed $seed');
      expect((last.store.recoveredOnStartup, b.storage['saved_pending_write']), (false, null), reason: 'seed $seed');
      saved += kept.length;
    }
    // 見落としの確認: 保存・断り・入れ替わりのどれも十分に起きている
    expect((saved > 100, refused > 50, switched > 20), (true, true, true), reason: '$saved $refused $switched');
  });

  testWidgets('止まっている画面: 理由と「このタブで続ける」だけを出す。押すと最新の中身で使える', (t) async {
    late FakeBrowser b;
    late HouseholdSession first, second;
    await t.runAsync(() async {
      b = FakeBrowser(); // ⚠️ 外で作ると、排他の待ち列がテストの偽の時間の中で止まる
      first = await b.open(testClock);
    });
    var taps = 0;
    await t.pumpWidget(ProviderScope(
      retry: noAutomaticRetry,
      overrides: [householdSessionProvider.overrideWithValue(first)],
      child: MaterialApp(
        builder: (_, child) => DataLockOverlay(child: child!),
        home: Scaffold(body: TextButton(onPressed: () => taps++, child: const Text('下のボタン'))),
      ),
    ));
    await t.tap(find.text('下のボタン'));
    expect(taps, 1);
    await t.runAsync(() async {
      second = await b.open(testClock);
      second.balanceRepository.updateBalance(5000);
      await second.store.drain();
      await settle();
    });
    await t.pump();
    expect(find.text('別のタブで開いています'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing); // 待っても終わらないので、待たせる表示にしない
    expect(find.textContaining('保存できていません'), findsNothing);
    await t.tap(find.text('下のボタン'), warnIfMissed: false);
    expect(taps, 1);
    await t.runAsync(() async {
      await t.tap(find.text('このタブで続ける'));
      await settle();
      await settle();
    });
    await t.pump();
    expect(find.text('別のタブで開いています'), findsNothing);
    expect((first.store.state.currentBalance, second.stoppedForOtherTab), (5000, true));
    await t.tap(find.text('下のボタン'));
    expect(taps, 2);
  });

  testWidgets('止まっている画面: 保存できていない変更があれば、続けると消えることを知らせる', (t) async {
    late HouseholdSession first;
    await t.runAsync(() async {
      final b = FakeBrowser(events: false); // 別のタブが開いた知らせが届かない
      first = await b.open(testClock);
      await b.open(testClock);
      first.balanceRepository.updateBalance(4321); // まだ止まっていないので受け付け、保存で断られる
      await first.store.drain();
      await settle();
    });
    await t.pumpWidget(ProviderScope(
      retry: noAutomaticRetry,
      overrides: [householdSessionProvider.overrideWithValue(first)],
      child: MaterialApp(builder: (_, child) => DataLockOverlay(child: child!), home: const Scaffold()),
    ));
    expect(first.store.hasUnsaved, true);
    expect(find.textContaining('このタブで最後に変えた内容は、保存できていません'), findsOneWidget);
  });
}
