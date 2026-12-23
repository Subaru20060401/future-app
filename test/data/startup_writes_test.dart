// 💡 起動時（読込の途中）の書き込み（Phase 4-4）。
//   ・読込の途中で保存を始めない（読み終える前の中身＝空の項目で端末を上書きしてしまう）
//   ・一度きりの移行（2026-08 までの給料）と初回の既定カードは、保存の列（一時保存 → 全キー）で書く
//   ⚠️ どれも「端末の保存だけが静かに変わり、次に起動したときに金額が変わる」形で出る。
//   すべて再起動（SharedPreferences のキャッシュを捨てる）で確かめる。
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:my_counter_app/app/event_log.dart';

import '../support/stored_values.dart';
import '../support/household_harness.dart';

import '../support/failing_prefs.dart';
import '../support/test_app.dart';

final now = DateTime(2026, 11, 19, 10);

Future<HouseholdHarness> restart() async {
  SharedPreferences.resetStatic();
  final app = HouseholdHarness(clock: () => now);
  await app.ready;
  await settle();
  return app;
}

Map<String, dynamic> paymentJson(String id, int amount) => Payment(
      id: id,
      cardName: 'A',
      amount: amount,
      paymentDate: DateTime(2026, 11, 1, 12),
      source: PaymentSource.usage,
      sourceId: 'mail-$amount',
    ).toJson();

void main() {
  test('ID が重なった旧データを直しても、読み終える前の中身で端末を上書きしない', () async {
    // 旧データ: 明細の ID が重なっている（読込で振り直して保存する）
    SharedPreferences.setMockInitialValues({
      'flutter.saved_payments': jsonEncode([paymentJson('dup', 500), paymentJson('dup', 700)]),
      'flutter.saved_balance': 50000,
      'flutter.saved_subscriptions': jsonEncode([
        Subscription(id: 's1', title: '動画', amount: 990, payDay: 5, method: 'A').toJson(),
      ]),
      'flutter.saved_card_payment_days': jsonEncode({'A': 27}),
      'flutter.migrated_salary_paid_through_202608': true,
    });
    final a = HouseholdHarness(clock: () => now);
    await a.ready;
    await settle();
    expect(a.payments.map((p) => p.id).toSet(), hasLength(2)); // 振り直した
    expect(a.currentBalance, 50000);

    final r = await restart();
    expect(r.currentBalance, 50000);
    expect(r.subscriptions, hasLength(1));
    expect(r.cardPaymentDays, {'A': 27});
    expect(r.payments.map((p) => p.id).toSet(), hasLength(2)); // 振り直した ID も残る
  });

  group('初回の書き込みと一度きりの移行は保存の列で書く', () {
    test('初回起動: 既定のカードと移行は一時保存 → 全キーで書き、済み印は保存の後。変更時刻は付けない', () async {
      final s = await useCountingStore();
      final a = HouseholdHarness(clock: () => now);
      await a.ready; // 💡 初回の書き込みは読み終える前に済ませる（以前の直接の書き込みと同じ）
      expect(a.cardPaymentDays, isNotEmpty);
      final pending = 'flutter.${HouseholdHarness.kPendingWriteKey}';
      expect(s.keys.first, pending); // 一時保存から始める
      final iSeed = s.keys.indexOf('flutter.saved_card_payment_days');
      final iSalary = s.keys.indexOf('flutter.saved_salary_paid_through');
      final iDone = s.keys.indexOf('-$pending');
      final iFlag = s.keys.indexOf('flutter.migrated_salary_paid_through_202608');
      expect([iSeed, iSalary, iDone, iFlag].every((i) => i > 0), isTrue);
      expect(iSeed < iDone && iSalary < iDone && iDone < iFlag, isTrue);
      final all = await s.getAll();
      expect(all.containsKey('flutter.saved_data_updated_at'), isFalse); // この端末での編集に数えない
      expect(a.dataUpdatedAt, isNull);
      expect(a.storageIssue, isNull);

      final r = await restart();
      expect(r.cardPaymentDays, a.cardPaymentDays);
      expect(r.salaryPaidThroughMonth, DateTime(2026, 8));
    });

    test('初回の保存が書けなければ、既存のキーも済み印も書かない。次の起動でもう一度行う', () async {
      final s = await useCountingStore();
      s.failFrom = 0;
      final a = HouseholdHarness(clock: () => now);
      await a.ready;
      expect(a.storageIssue, StorageIssue.saveFailed);
      expect(await storedValues(), isEmpty);
      s.failFrom = null;
      final r = await restart();
      expect(r.storageIssue, isNull);
      expect(r.cardPaymentDays, isNotEmpty);
      expect((await s.getAll())['flutter.migrated_salary_paid_through_202608'], isTrue);
    });

    test('移行の前からいる人: 受け取り済みの月が無ければ 2026-08、あればそのまま。2 回目の起動では何も書かない', () async {
      final s = await useCountingStore({'saved_card_payment_days': jsonEncode({'A': 27})});
      final a = HouseholdHarness(clock: () => now);
      await a.ready;
      expect(a.salaryPaidThroughMonth, DateTime(2026, 8));
      expect(a.cardPaymentDays, {'A': 27});

      final s2 = await useCountingStore({
        'saved_card_payment_days': jsonEncode({'A': 27}),
        'saved_salary_paid_through': DateTime(2026, 10).toIso8601String(),
      });
      final b = HouseholdHarness(clock: () => now);
      await b.ready;
      expect(b.salaryPaidThroughMonth, DateTime(2026, 10)); // 自分で進めた月を戻さない
      expect((await s2.getAll())['flutter.saved_salary_paid_through'], DateTime(2026, 10).toIso8601String());

      // 動作の記録（起動した時刻）は別
      int writes() => s2.keys.where((k) => k != 'flutter.${EventLog.kKey}').length;
      final before = writes();
      final r = await restart();
      expect(r.salaryPaidThroughMonth, DateTime(2026, 10));
      expect(writes(), before); // 済み印があり、既定のカードもある → 起動で書かない
      expect(s.keys, isNotEmpty);
    });
  });
}
