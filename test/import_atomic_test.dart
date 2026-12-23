// バックアップの取り込みは「全部読めたときだけ置き換える」テスト（コード点検 2026-10-22 の指摘）。
// ⚠️ 以前は項目ごとに「消してから読む」ので、後半の項目が壊れていると例外になり、
//   シフトだけ消えた（前半だけ置き換わった）状態が残っていた。
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'support/household_harness.dart';
import 'support/test_app.dart' show testClock;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<HouseholdHarness> filled() async {
    final app = HouseholdHarness(clock: testClock);
    await app.ready;
    app.addShift(
      DateTime(2026, 10, 5),
      ShiftData(
        workplace: 'カフェ',
        hourlyWage: 1100,
        start: DateTime(2026, 10, 5, 9),
        end: DateTime(2026, 10, 5, 17),
      ),
    );
    app.payments.add(Payment(
      id: 'p1',
      cardName: '楽天カード',
      amount: 5000,
      paymentDate: DateTime(2026, 10, 3),
    ));
    app.currentBalance = 80000;
    return app;
  }

  test('後半の項目が壊れていたら、取り込む前のデータが全部残る', () async {
    final app = await filled();
    final before = app.exportJson();
    // 別の端末のデータ（シフト無し）。ただし明細の日付が壊れている
    final broken = jsonDecode(before) as Map<String, dynamic>;
    broken['shifts'] = {};
    broken['currentBalance'] = 1;
    broken['payments'] = [
      {'id': 'x', 'cardName': 'A', 'amount': 1, 'paymentDate': '日付ではない'}
    ];
    expect(() => app.importJson(jsonEncode(broken)), throwsA(anything));

    expect(app.shifts['2026-10-05'], hasLength(1), reason: 'シフトが消えていない');
    expect(app.payments.map((p) => p.id), ['p1']);
    expect(app.currentBalance, 80000);
    expect(jsonDecode(app.exportJson())..remove('exportedAt'),
        jsonDecode(before)..remove('exportedAt'));
  });

  test('JSONとして読めないときも、何も変わらない', () async {
    final app = await filled();
    expect(() => app.importJson('{壊れた'), throwsA(anything));
    expect(app.shifts['2026-10-05'], hasLength(1));
    expect(app.payments, hasLength(1));
  });

  test('正しいデータなら置き換わる（マージしない）', () async {
    final app = await filled();
    final other = jsonDecode(app.exportJson()) as Map<String, dynamic>;
    other['shifts'] = {};
    other['payments'] = [];
    app.importJson(jsonEncode(other));
    expect(app.shifts, isEmpty);
    expect(app.payments, isEmpty);
  });

  test('失敗時は保存・通知・同期用の更新時刻を変更しない', () async {
    final app = await filled();
    await app.saveData();
    final prefs = await SharedPreferences.getInstance();
    final before = {for (final k in prefs.getKeys()) k: prefs.get(k)};
    final updatedAt = app.dataUpdatedAt;
    var notifications = 0;
    app.addListener(() => notifications++);
    expect(() => app.importJson('{壊れた'), throwsA(anything));
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(app.dataUpdatedAt, updatedAt);
    expect(notifications, 0);
    expect({for (final k in prefs.getKeys()) k: prefs.get(k)}, before);
  });

  // 💡 期待値を変えた（2026-12-23・GPT 再レビュー R1）: 以前は「更新時刻は変更しない」。利用者の復元で中身が変わったのに変更に
  //   数えないと、「同期済み」に見えて、別の端末がドライブを変えたとき復元した内容が黙って上書きされる。
  //   ドライブからの取り込みは今も変更しない（test/save_retry_stamp_test.dart・manual_restore_sync_test.dart）
  test('成功時は保存・通知し、中身が変わったので同期用の更新時刻も新しくなって端末に残る', () async {
    final app = await filled();
    await app.saveData();
    final updatedAt = app.dataUpdatedAt;
    final other = jsonDecode(app.exportJson()) as Map<String, dynamic>;
    other['payments'] = [];
    var notifications = 0;
    app.addListener(() => notifications++);
    await app.importJson(jsonEncode(other));
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('saved_payments'), '[]');
    expect(app.dataUpdatedAt!.isAfter(updatedAt!), isTrue);
    expect(prefs.getString('saved_data_updated_at'), app.dataUpdatedAt!.toIso8601String());
    // 💡 通知は「取り込み中」の表示を出すときと、取り込んだ内容で表示し直すとき（鍵を外すとき）の 2 回
    expect(notifications, 2);
    expect(app.dataLocked, isFalse);
  });
}
