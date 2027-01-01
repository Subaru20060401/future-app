// GPT 第 4 回レビュー（2026-12-26。対象 e826ef9）の独自テスト。入力は元のまま（読むファイルの場所だけ直した）。期待値を変えた所には理由を書いてある
import 'package:flutter/foundation.dart' show debugPrintSynchronously;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../support/household_harness.dart';
import '../support/test_app.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late DateTime now;
  late HouseholdHarness a;
  const debit = '三菱UFJデビット';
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

  void skip(int n) {
    a.skipDraw(a.pendingDraws.singleWhere((d) => d.amount == n).id);
  }

  void undo(int n) =>
      a.undoBalanceEntry(a.balanceHistory.firstWhere((e) => e.amount == n).id);
  void rename(String x, String y) {
    a.renameOrMergeCard(x, y);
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

  void pair() {
    card('A');
    card('B');
    buy('A', 30000, nov(12));
    buy('B', 10000, nov(13));
  }

  const olive = '三井OLIVE', amazon = 'Amazonマスター';
  int calendar(DateTime d) =>
      a.cardPaymentSummaryOnDay(d).fold<int>(0, (s, e) => s + e.amount);
  final m = ('A', 3000, dec(10), 'bank');
  for (final first in [true, false]) {
    test('N1 同日に別の買い物と前月分の確定、銀行が先=$first', () async {
      card('A');
      buy('A', 3000, nov(3));
      if (first) mail([m], bank: true);
      buy('A', 3000, dec(10));
      mail([m], bank: true);
      await reboot();
      debugPrintSynchronously(
        'N1 $first 行数=${a.payments.length} 翌月カレンダー=${calendar(DateTime(2027, 1, 12))}',
      );
      check('N1 $first', 100000, 97000, [3000], next: 94000);
    });
    test('N2 同額の別請求、1通だけ明細を削除・復元 $first', () async {
      card('A');
      card('B');
      final y = ('B', 3000, dec(10), 'y');
      mail([m, y], bank: true);
      rename('A', 'B');
      final id = a.payments.firstWhere((p) => p.sourceId == 'y').id;
      a.removePayment(id);
      mail(first ? [m, y] : [y, m], bank: true);
      await reboot();
      check('N2 片方', 100000, 97000, [3000]);
      a.restorePayment(id);
      mail(first ? [y, m] : [m, y], bank: true);
      await reboot();
      check('N2 両方', 100000, 94000, [3000, 3000]);
      expect(calendar(dec(10)), 6000);
    });
    test('N3 先に処理した方から取消を入れ替え $first', () async {
      pair();
      buy('B', 7000, dec(5));
      final n = first ? 10000 : 30000, o = 40000 - n;
      pay(n);
      pay(o);
      rename('A', 'B');
      final t = ('B', 40000, dec(10), 'bill');
      mail([t], bank: true);
      undo(n);
      await reboot();
      check('N3 a', 100000 - o, 60000, [n], next: 53000);
      pay(n);
      mail([]);
      await reboot();
      undo(o);
      mail([t], bank: true);
      check('N3 b', 100000 - n, 60000, [o], next: 53000);
      undo(n);
      await reboot();
      check('N3 c', 100000, 60000, [40000], next: 53000);
      pay(40000);
      mail([]);
      mail([t], bank: true);
      await reboot();
      check('N3 d', 60000, 60000, [], next: 53000);
    });
    test('N4 合算確定でスキップと取消 $first', () async {
      pair();
      final n = first ? 10000 : 30000, o = 40000 - n;
      if (first) skip(o);
      pay(n);
      if (!first) skip(o);
      rename('A', 'B');
      final t = ('B', 40000, dec(10), 'bill');
      mail([t], bank: true);
      undo(n);
      await reboot();
      check('N4 a', 100000, 100000 - n, [n]);
      pay(n);
      mail([]);
      await reboot();
      mail([t], bank: true);
      check('N4 b', 100000 - n, 100000 - n, []);
    });
    test('N5 合算確定、残りを処理、逆順に取消 $first', () async {
      card(olive);
      card(amazon);
      buy(olive, 30000, nov(4));
      buy(amazon, 10000, nov(7));
      final t = (olive, 40000, dec(10), 'bank');
      final n = first ? 10000 : 30000, o = 40000 - n;
      pay(n);
      mail([t], bank: true);
      pay(o);
      await reboot();
      undo(o);
      mail([]);
      mail([t], bank: true);
      await reboot();
      check('N5 a', 100000 - n, 60000, [o]);
      undo(n);
      await reboot();
      check('N5 b', 100000, 60000, [40000]);
    });
    // ⚠️ 元の期待値（末 60,000・待ち 10,000 と 30,000）は、review-handoff.md の説明の誤りから取ったもの。三井住友の 1 通の確定には
    //   Amazonマスターの分も入る（公開中の版から同じ。確定が正本）ので、期待値を実装に、文書の方を実際の条件に合わせた（指摘 S。仕様確認）
    test('N6 三井住友の確定に、Amazonマスターの分も入っているとみなす $first', () async {
      card(olive);
      card(amazon);
      buy(olive, 30000, nov(4));
      final t = (olive, 30000, dec(10), 'bank');
      if (first) mail([t], bank: true);
      buy(amazon, 10000, nov(7));
      mail([t], bank: true);
      await reboot();
      check('N6 a', 100000, 70000, [30000]);
      pay(30000);
      mail([t], bank: true);
      await reboot();
      check('N6 b', 70000, 70000, []);
    });
    test('N7 確定消失中に定期変更、3回消失復帰と再起動 $first', () async {
      card('A');
      card('B');
      a.addSubscription(
        title: '動画',
        amount: 1000,
        payDay: 5,
        method: 'A',
        startMonth: nov(1),
      );
      buy('A', 2000, nov(7));
      mail([m], bank: true);
      if (first) mail([]);
      a.setSubscriptionMethod(a.subscriptions.single.id, 'B');
      for (int j = 0; j < 3; j++) {
        mail([]);
        await reboot();
        check('N7 消失', 100000, 97000, [1000, 2000], next: 96000);
        mail([m], bank: true);
        await reboot();
        check('N7 復帰', 100000, 97000, [3000], next: 96000);
      }
    });
    test('N8 デビットの消失・復帰3周期、本人が消して復元 $first', () async {
      final d = (debit, 3000, dec(9, 13), 'du');
      if (first) buy(debit, 3000, dec(9));
      mail([d]);
      if (!first) buy(debit, 3000, dec(9));
      cash();
      final end = first ? 92000 : 89000;
      for (int j = 0; j < 3; j++) {
        mail([]);
        await reboot();
        check('N8 消失', end, end, []);
        mail([d]);
        await reboot();
        check('N8 復帰', end, end, []);
      }
      final id = a.payments.firstWhere((p) => p.sourceId == 'du').id;
      a.removePayment(id);
      mail([d]);
      await reboot();
      check('N8 削除', end + 3000, end + 3000, []);
      a.restorePayment(id);
      mail([]);
      await reboot();
      check('N8 復元', end, end, []);
    });
  }
  for (final kind in ['利用', '定期', '分割']) {
    test('N9 確定後に$kindを追加、既存定期を別カードへ', () async {
      card('A');
      card('B');
      a.addSubscription(
        title: '先',
        amount: 3000,
        payDay: 5,
        method: 'A',
        startMonth: nov(1),
      );
      final id = a.subscriptions.single.id;
      mail([m], bank: true);
      if (kind == '利用') buy('A', 1000, nov(3));
      if (kind == '定期') {
        a.addSubscription(
          title: '後',
          amount: 1000,
          payDay: 6,
          method: 'A',
          startMonth: nov(1),
        );
      }
      if (kind == '分割') {
        a.addInstallment(
          name: '後',
          totalAmount: 3000,
          count: 3,
          cardName: 'A',
          startDate: nov(4),
        );
      }
      a.setSubscriptionMethod(id, 'B');
      await reboot();
      check('N9 $kind', 100000, 97000, [
        3000,
      ], next: kind == '利用' ? 94000 : 93000);
      expect(calendar(dec(10)), 3000);
    });
  }
}
