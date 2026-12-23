// 起動時の読み込み状態（isLoaded / ready）のテスト。段階（読込中・正常・回復待ち・失敗）と保護は startup_phase_test.dart。
// 💡 読み終える前の初期値（0円）を出さない・同期を読み込み前に始めないための目印。
// ⚠️ 読み込みで例外が出ても ready が終わらないと、待っている側が読み込み中のまま止まる。
import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/app/household_session.dart' show StartupPhase;
import 'package:shared_preferences/shared_preferences.dart';
import 'support/household_harness.dart';
import 'support/test_app.dart' show testClock;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('読み終えると ready が完了し、保存した残高が入っている', () async {
    SharedPreferences.setMockInitialValues({'flutter.saved_balance': 85000});
    final app = HouseholdHarness(clock: testClock, startsLoading: true);
    expect(app.isLoaded, isFalse, reason: '作った直後はまだ読んでいない');
    await app.ready.timeout(const Duration(seconds: 5));
    expect(app.isLoaded, isTrue);
    expect(app.currentBalance, 85000);
  });

  // 💡 期待値を変えた（GPT 第 2 回レビュー S3）: 以前は読めなくても isLoaded が true になり、空の家計簿として起動した
  //   （次の変更で、読めなかった項目を空の値で上書きできた）。今は「止まらない」ことと「正常にしない」ことを分けて見る
  test('保存データが壊れていて読み込みが失敗しても、読み込み中のまま止まらない（正常な起動にもしない）', () async {
    // 💡 わざと壊れたJSONを入れる
    SharedPreferences.setMockInitialValues({'flutter.saved_shifts': '{broken'});
    final app = HouseholdHarness(clock: testClock, startsLoading: true);
    await app.ready.timeout(const Duration(seconds: 5));
    expect(app.isLoaded, isFalse);
    expect(app.session.phase, StartupPhase.failed);
    // 例外そのものは握りつぶさず残っている（原因を追えるように）
    expect(app.session.loadError, isA<FormatException>());
  });
}
