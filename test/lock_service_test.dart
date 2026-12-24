// パスコードの保存・照合のテスト。平文で持たないこと、誤りを弾くことを見る。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:my_counter_app/lock_service.dart';
import 'package:my_counter_app/widgets/passcode_settings.dart';

import 'support/failing_prefs.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await LockService.instance.clearPasscode();
  });

  group('パスコード', () {
    test('未設定ならロックしない', () {
      expect(LockService.instance.isEnabled, isFalse);
      expect(LockService.instance.isLocked, isFalse);
    });

    test('設定すると正しいコードだけ通る', () async {
      await LockService.instance.setPasscode('1234');
      expect(LockService.instance.isEnabled, isTrue);
      expect(LockService.instance.verify('1234'), isTrue);
      expect(LockService.instance.verify('1235'), isFalse);
      expect(LockService.instance.verify(''), isFalse);
    });

    test('平文では保存しない（ソルト付きハッシュ）', () async {
      await LockService.instance.setPasscode('9876');
      final prefs = await SharedPreferences.getInstance();
      final stored = prefs.getString('saved_lock_hash');
      expect(stored, isNotNull);
      expect(stored, isNot(contains('9876')));
      expect(stored!.length, 64); // sha256のhex
      expect(prefs.getString('saved_lock_salt'), isNotNull);
    });

    test('同じコードでも端末ごとにハッシュが変わる（ソルトが効いている）', () async {
      await LockService.instance.setPasscode('0000');
      final prefs = await SharedPreferences.getInstance();
      final first = prefs.getString('saved_lock_hash');
      await LockService.instance.setPasscode('0000');
      expect(prefs.getString('saved_lock_hash'), isNot(first));
    });

    test('解除するとロックも生体認証もOFFになる', () async {
      await LockService.instance.setPasscode('1111');
      await LockService.instance.setBiometricEnabled(true);
      await LockService.instance.clearPasscode();
      expect(LockService.instance.isEnabled, isFalse);
      expect(LockService.instance.biometricEnabled, isFalse);
      expect(LockService.instance.isLocked, isFalse);
    });

    test('復帰直後は猶予内なので聞かれない', () async {
      await LockService.instance.setPasscode('1234'); // 設定＝解除済み
      LockService.instance.onResume();
      expect(LockService.instance.isLocked, isFalse);
    });

    test('Chromeが生成する長い英数記号のパスワードも扱える', () async {
      const generated = 'Xq7#mZ2\$pR9!vLb4&TkW'; // 20文字
      expect(generated.length, LockService.maxLength);
      await LockService.instance.setPasscode(generated);
      expect(LockService.instance.verify(generated), isTrue);
      expect(LockService.instance.verify('Xq7#mZ2\$pR9!vLb4&TkX'), isFalse);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('saved_lock_hash'), isNot(contains('Xq7')));
    });

    test('長さの上限・下限は 4〜20', () {
      expect(LockService.minLength, 4);
      expect(LockService.maxLength, 20);
    });
  });

  // 💡 端末の保存は false を返す・例外を投げることがある（容量不足など）。前の設定のまま、失敗を知らせる
  group('端末に保存できないとき', () {
    final lock = LockService.instance;
    /// 端末に残っている組（ソルト・ハッシュ）。読み直して、次に開いたときに見える値を返す
    Future<(String?, String?)> pair() async {
      SharedPreferences.resetStatic();
      final prefs = await SharedPreferences.getInstance();
      return (prefs.getString('saved_lock_salt'), prefs.getString('saved_lock_hash'));
    }

    test('変更の途中で失敗したら、前のパスワードのまま（ソルトとハッシュの組が崩れない）', () async {
      final store = await useCountingStore();
      await lock.setPasscode('old-pass');
      final before = await pair();
      expect(before.$1, isNotNull);
      store.falseOnSet = {'flutter.saved_lock_hash'}; // ソルトは書けて、ハッシュが書けない
      await expectLater(lock.setPasscode('new-pass'), throwsStateError);
      expect(lock.verify('old-pass'), isTrue);
      expect(lock.verify('new-pass'), isFalse);
      expect(await pair(), before, reason: '次に開いたときも前のパスワードで開ける');
    });

    test('初めて決めるときに失敗したら、ロックは掛からず何も残らない', () async {
      final store = await useCountingStore();
      store.falseOnSet = {'flutter.saved_lock_hash'};
      await expectLater(lock.setPasscode('1234'), throwsStateError);
      expect(lock.isEnabled, isFalse);
      expect(await pair(), (null, null));
    });

    test('解除を保存できなければ、ロックは掛かったまま', () async {
      final store = await useCountingStore();
      await lock.setPasscode('1234');
      final before = await pair();
      store.failFrom = store.keys.length + 1; // 生体認証のオフは書けて、ハッシュを消せない
      await expectLater(lock.clearPasscode(), throwsStateError);
      expect(lock.isEnabled, isTrue);
      expect(lock.verify('1234'), isTrue);
      expect(await pair(), before);
      store.failFrom = null;
    });

    test('生体認証の設定を保存できなければ、前の設定のまま', () async {
      final store = await useCountingStore();
      await lock.setPasscode('1234');
      store.falseOnSet = {'flutter.saved_lock_biometric'};
      await expectLater(lock.setBiometricEnabled(true), throwsStateError);
      expect(lock.biometricEnabled, isFalse);
    });

    testWidgets('画面: 決められなければ知らせて、スイッチはオフのまま。解除できなければオンのまま', (t) async {
      final store = (await t.runAsync(useCountingStore))!;
      await t.pumpWidget(const MaterialApp(home: Scaffold(body: SingleChildScrollView(child: PasscodeSettings()))));
      bool on() => t.widget<SwitchListTile>(find.byType(SwitchListTile).first).value;

      Future<void> decide() async {
        await t.tap(find.text('パスワードロック'));
        await t.pumpAndSettle();
        await t.enterText(find.byType(TextField).at(0), '1234');
        await t.enterText(find.byType(TextField).at(1), '1234');
        await t.tap(find.text('保存'));
        await t.pumpAndSettle();
      }

      store.falseOnSet = {'flutter.saved_lock_hash'};
      await decide();
      expect(find.textContaining('ロックは掛かっていません'), findsOneWidget);
      expect(on(), isFalse);

      store.falseOnSet = {};
      await t.pump(const Duration(seconds: 8)); // お知らせが消えるのを待つ（長い文は 7 秒出す）
      await t.pumpAndSettle();
      await decide();
      expect(on(), isTrue);
      expect(find.byType(SnackBar), findsNothing);

      store.failFrom = store.keys.length + 1;
      await t.tap(find.text('パスワードロック'));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField), '1234');
      await t.tap(find.text('OK'));
      await t.pumpAndSettle();
      expect(find.textContaining('ロックは掛かったままです'), findsOneWidget);
      expect(on(), isTrue);
      store.failFrom = null;
    });
  });
}
