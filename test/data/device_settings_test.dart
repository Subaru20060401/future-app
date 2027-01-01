// 💡 端末ごとの設定・記録は KeyValueStore を通る（Phase 4-5）。失敗したときの扱いを使う側が書き分ける:
//   ・表示や通知の設定 → 保存できなくても画面の値は変えたまま、続き（画面の更新）を止めない
//   ・ドライブ同期の記録 → false も失敗。記録を残せなかったのに「最新」と見せない
//   ・キャッシュやトークンの写し → tryPut / tryRemove（例外を投げず、できたかを返す）
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:my_counter_app/data/services/key_value_store.dart';
import 'package:my_counter_app/app/sync/drive_sync.dart';

import '../support/fake_drive.dart';
import '../support/failing_prefs.dart';
import '../support/test_app.dart';

final now = DateTime(2026, 11, 19, 10);

void main() {
  group('KeyValueSession', () {
    test('put は false を失敗（例外）にする。tryPut は例外を投げず false を返す', () async {
      final store = await useCountingStore();
      store.falseOnSet = {'flutter.k'};
      final kv = await const KeyValueStore().open();
      await expectLater(kv.put('k', 'v'), throwsStateError);
      expect(await kv.tryPut('k', 'v'), isFalse);
      expect(await kv.tryPut('ok', true), isTrue);
      expect(kv.getBool('ok'), isTrue);
      expect(kv.contains('ok'), isTrue);
      // ⚠️ SharedPreferences は書く前に手元の写しを変えるので、失敗したかは端末側（保存先）で確かめる
      expect((await store.getAll()).containsKey('flutter.k'), isFalse);
    });

    test('tryPut・tryRemove は保存先の例外も false にする', () async {
      final store = await useCountingStore({'a': 'x'});
      store.failFrom = 0;
      final kv = await const KeyValueStore().open();
      expect(await kv.tryPut('b', 'y'), isFalse);
      expect(await kv.tryRemove('a'), isFalse);
      expect((await store.getAll())['flutter.a'], 'x'); // 端末側には残っている
    });
  });

  group('表示・通知の設定', () {
    test('保存できれば端末に残る', () async {
      final a = await fixedApp(now);
      await a.setShowWalletCash(true);
      await a.setShowMonthAfterNext(true);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool('saved_show_wallet_cash'), isTrue);
      expect(prefs.getBool('saved_show_month_after_next'), isTrue);
    });

    test('保存先が false を返しても、画面の値は変わり、画面の更新も止まらない', () async {
      final a = await fixedApp(now);
      final store = await useCountingStore();
      store.falseOnSet = {'flutter.saved_show_wallet_cash'};
      var notified = 0;
      a.addListener(() => notified++);
      await a.setShowWalletCash(true); // 例外にならない
      expect(a.showWalletCash, isTrue);
      expect(notified, greaterThan(0));
    });

    test('保存先が例外を投げても、画面の値は変わり、画面の更新も止まらない', () async {
      final a = await fixedApp(now);
      final store = await useCountingStore();
      store.failFrom = 0;
      var notified = 0;
      a.addListener(() => notified++);
      await a.setBackgroundTheme('sakura');
      expect(a.backgroundTheme, 'sakura');
      expect(notified, greaterThan(0));
    });
  });

  group('ドライブ同期の記録', () {
    test('同期済みの記録を保存できないとき（false）は、ドライブへの保存を「最新」にしない', () async {
      final a = await fixedApp(now);
      final store = await useCountingStore();
      store.falseOnSet = {'flutter.saved_drive_synced_at'};
      final sync = DriveSync.withStore(FakeDriveStore());
      final r = await sync.pushNow(a.session);
      expect(r.state, DriveSyncState.error);
      expect(sync.results.last, same(r), reason: '同期の状態にも失敗として届く');
    });

    test('保存できれば最新になり、記録が端末に残る', () async {
      final a = await fixedApp(now);
      final r = await DriveSync.withStore(FakeDriveStore()).pushNow(a.session);
      expect(r.state, DriveSyncState.upToDate);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('saved_drive_synced_at'), isNotEmpty);
      expect(prefs.getString('saved_drive_remote_at'), isNotEmpty);
    });
  });
}
