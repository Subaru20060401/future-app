// GPT 第 4 回レビュー（2026-12-26。対象 e826ef9）の独自テスト。入力は元のまま（読むファイルの場所だけ直した）。期待値を変えた所には理由を書いてある
import 'package:my_counter_app/domain/rules/card_type.dart';
import 'package:flutter/foundation.dart' show debugPrintSynchronously;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../support/household_harness.dart';
import '../support/test_app.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late DateTime now;
  late HouseholdHarness a;
  DateTime nov(int d) => DateTime(2026, 11, d);
  DateTime dec(int d, [int h = 0]) => DateTime(2026, 12, d, h);
  setUp(() async {
    now = dec(1, 9);
    a = await clockApp(() => now);
    a.updateBalance(100000);
    now = dec(29, 10);
  });
  Future<void> reboot() async {
    await a.store.drain();
    SharedPreferences.resetStatic();
    a = await reloadApp(now);
  }

  void buy(String card, int amount, DateTime day) =>
      a.addPayment(cardName: card, amount: amount, date: day);
  void cash() => a.addWithdrawal(date: now, amount: 5000);
  void card(String name, [int day = 10]) => a.setCardPaymentDay(name, day);
  void pay(int n) {
    final d = a.pendingDraws.singleWhere((d) => d.amount == n);
    expect(a.applyDraw(d.id, n), isTrue);
  }

  void mail(List<(String, int, DateTime, String)> rows, {bool bank = false}) {
    a.reconcilePayments(
      [
        for (final (card, n, date, id) in rows)
          (
            cardName: card,
            amount: n,
            date: date,
            source: bank ? PaymentSource.bank : PaymentSource.usage,
            sourceId: id,
            note: '',
          ),
      ],
      since: nov(1),
      mailReceivedAt: {for (final x in rows) x.$4: x.$3},
    );
  }

  void check(String whereAt, int balance, int end, List<int> due, {int? next}) {
    final p = a.pendingDraws.map((x) => x.amount).toList()..sort();
    final result = [
      a.effectiveBalance,
      a.thisMonthBalance,
      if (next != null) a.nextMonthBalance,
      ...p,
    ];
    debugPrintSynchronously('$whereAt result=$result');
    expect(result, [balance, end, ?next, ...(due..sort())], reason: whereAt);
  }

  void type(String c, CardType t) =>
      expect(a.cardRepository.setCardType(c, t), isTrue);
  for (final atm in [false, true]) {
    for (final remove in [false, true]) {
      test('Q1 確定とデビットの往復 ATM=$atm 本人削除=$remove', () async {
        now = nov(1);
        a = await clockApp(() => now);
        a.updateBalance(100000);
        now = dec(29);
        card('A');
        buy('A', 3000, nov(4));
        final m = ('A', 3000, dec(10), 'bank');
        mail([m], bank: true);
        type('A', CardType.debit);
        final id = a.payments.firstWhere((p) => p.sourceId == 'bank').id;
        final start = atm ? 95000 : 100000;
        if (atm) cash();
        for (int i = 0; i < 3; i++) {
          if (remove) {
            a.removePayment(id);
          } else {
            mail([]);
          }
          await reboot();
          check('Q1 消失 $i', start - 3000, start - 3000, []);
          if (remove) {
            a.restorePayment(id);
          } else {
            mail([m], bank: true);
          }
          await reboot();
          check('Q1 復帰 $i', start, start - 3000, [3000]);
        }
        pay(3000);
        mail([]);
        await reboot();
        check('Q1 反映', start - 3000, start - 3000, []);
      });
      test('Q2 確定が消失中にカード種別を変更 ATM=$atm 本人削除=$remove', () async {
        now = nov(1);
        a = await clockApp(() => now);
        a.updateBalance(100000);
        now = dec(29);
        card('A');
        buy('A', 3000, nov(4));
        final m = ('A', 3000, dec(10), 'bank');
        mail([m], bank: true);
        final id = a.payments.firstWhere((p) => p.sourceId == 'bank').id;
        if (remove) {
          a.removePayment(id);
        } else {
          mail([]);
        }
        type('A', CardType.debit);
        if (atm) cash();
        await reboot();
        final start = atm ? 95000 : 100000;
        check('Q2 消失', start - 3000, start - 3000, []);
        if (remove) {
          a.restorePayment(id);
        } else {
          mail([m], bank: true);
        }
        await reboot();
        check('Q2 復帰', start, start - 3000, [3000]);
        type('A', CardType.credit);
        await reboot();
        check('Q2 credit', start, start - 3000, [3000]);
      });
      test('Q3 口座引落日設定と締め日を改めてから確定が復帰 ATM=$atm 本人削除=$remove', () async {
        card('A');
        buy('A', 3000, nov(25));
        final m = ('A', 3000, dec(10), 'bank');
        mail([m], bank: true);
        final id = a.payments.firstWhere((p) => p.sourceId == 'bank').id;
        if (remove) {
          a.removePayment(id);
        } else {
          mail([]);
        }
        a.setCardPaymentDay('A', 20);
        a.setCardClosingDay('A', 15);
        if (atm) cash();
        await reboot();
        final start = atm ? 95000 : 100000;
        if (remove) {
          a.restorePayment(id);
        } else {
          mail([m], bank: true);
        }
        await reboot();
        check('Q3 復帰', start, start - 3000, [3000], next: start - 3000);
        expect(a.cardPaymentSummaryOnDay(dec(10)).single.amount, 3000);
      });
    }
  }
}
