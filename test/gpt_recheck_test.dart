import 'package:flutter/foundation.dart' show debugPrintSynchronously;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'support/household_harness.dart';
import 'support/test_app.dart';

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

  final row = (debit, 3000, dec(10, 14), 'd10');
  test('D1 手入力を置換した後に利用メールが消える', () async {
    buy(debit, 3000, dec(10));
    cash();
    mail([row]);
    mail([row]);
    debugPrintSynchronously('D1 before=${a.effectiveBalance}');
    mail([]);
    await reboot();
    check('D1', 92000, 92000, []);
  });
  test('D2 同額の手入力2件のうち1件だけメールになり再取得', () async {
    buy(debit, 3000, dec(10));
    buy(debit, 3000, dec(10));
    cash();
    mail([row]);
    mail([row]);
    await reboot();
    check('D2', 89000, 89000, []);
    expect(a.payments, hasLength(2));
  });
  test('D3 同一メールが消えて戻っても他の手入力を残す', () async {
    mail([row]);
    cash();
    buy(debit, 3000, dec(10));
    mail([row]);
    mail([]);
    mail([row]);
    await reboot();
    debugPrintSynchronously('D3 count=${a.payments.length}');
    check('D3', 89000, 89000, []);
    expect(a.payments, hasLength(2));
  });
  test('B1 2枚反映後に統合し合計の確定が届く→片方を取り消し残りを反映→もう片方を取り消す', () async {
    pair();
    pay(10000);
    pay(30000);
    rename('A', 'B');
    mail([('B', 40000, dec(10), 'bank')], bank: true);
    undo(30000);
    debugPrintSynchronously(
      'B1 partial=${a.pendingDraws.map((d) => d.amount)}',
    );
    // 💡 旧版が残りを40000と表示する場合も、実際の額30000を入力し、同じ履歴操作で比べる。
    expect(a.applyDraw(a.pendingDraws.single.id, 30000), isTrue);
    undo(10000);
    await reboot();
    check('B1', 70000, 60000, [10000]);
  });
  test('B2 反映した銀行確定だけがメール再取得で消える', () async {
    card('A');
    buy('A', 30000, nov(12));
    mail([('A', 30000, dec(10), 'bank')], bank: true);
    pay(30000);
    mail([]);
    await reboot();
    check('B2', 70000, 70000, []);
  });
  for (final rev in [false, true]) {
    test('B3 統合と逆順の取消 翌月請求あり $rev', () async {
      pair();
      buy('B', 7000, dec(4));
      final first = rev ? 30000 : 10000, second = 40000 - first;
      pay(first);
      pay(second);
      rename(rev ? 'B' : 'A', rev ? 'A' : 'B');
      undo(second);
      await reboot();
      check('B3 $rev', 100000 - first, 60000, [second], next: 53000);
    });
    test('B4 スキップと反映を統合して反映だけ取り消す $rev', () async {
      pair();
      final n = rev ? 10000 : 30000;
      if (rev) skip(40000 - n);
      pay(n);
      if (!rev) skip(40000 - n);
      rename('A', 'B');
      undo(n);
      await reboot();
      check('B4 $rev', 100000, 100000 - n, [n]);
    });
  }
  test('B5 部分反映→改名→締め日変更→再取得、翌月の別利用', () async {
    pair();
    buy('A', 7000, dec(4));
    pay(30000);
    rename('A', 'C');
    a.setCardClosingDay('C', 10);
    final u = ('A', 30000, nov(12), 'a');
    mail([u]);
    mail([u]);
    await reboot();
    check('B5', 70000, 60000, [10000], next: 53000);
  });
  test('B6 請求月が同じ2通を逆順に処理、改名、取り直し、日別カレンダー', () async {
    card('A');
    final x = ('A', 3000, dec(10), 'x'), y = ('A', 5000, dec(15), 'y');
    mail([x, y], bank: true);
    a.setBankBillMonth(a.payments.firstWhere((p) => p.amount == 5000), dec(1));
    pay(5000);
    rename('A', 'C');
    mail([y, x], bank: true);
    await reboot();
    check('B6', 95000, 92000, [3000]);
    expect(
      [
        for (final d in [10, 15])
          a.cardPaymentSummaryOnDay(dec(d)).single.amount,
      ],
      [3000, 5000],
    );
  });
  test('B7 反映して統合し片方を取り消した後さらに改名', () async {
    pair();
    pay(30000);
    pay(10000);
    rename('A', 'B');
    undo(30000);
    rename('B', 'C');
    await reboot();
    check('B7', 90000, 60000, [30000]);
  });
  test('B8 反映して統合し片方を取り消した後締め日変更', () async {
    pair();
    pay(30000);
    pay(10000);
    rename('A', 'B');
    undo(30000);
    a.setCardClosingDay('B', 11);
    await reboot();
    check('B8', 90000, 90000, [], next: 60000);
  });
  test('D4 通知が先、反映後に消えて復活、再取得', () async {
    mail([row]);
    cash();
    mail([]);
    mail([row]);
    mail([row]);
    await reboot();
    check('D4', 92000, 92000, []);
  });

  const olive = '三井OLIVE', amazon = 'Amazonマスター';
  test('C1 Amazon分を先に反映し、合算確定を反映して先の分だけ取り消す', () async {
    card(olive);
    card(amazon);
    buy(olive, 30000, nov(4));
    buy(amazon, 10000, nov(7));
    pay(10000);
    mail([(olive, 40000, dec(10), 'bank')], bank: true);
    debugPrintSynchronously(
      'C1 partial=${a.pendingDraws.map((d) => d.amount)}',
    );
    final bank = a.pendingDraws.single;
    expect(a.applyDraw(bank.id, 30000), isTrue);
    undo(10000);
    await reboot();
    check('C1', 70000, 60000, [10000]);
  });
  test('C2 Amazonを先に反映、合算確定が来てから定期の支払先を変更', () async {
    card(olive);
    card(amazon);
    card('X');
    a.addSubscription(
      title: '動画',
      amount: 30000,
      payDay: 5,
      method: olive,
      startMonth: nov(1),
    );
    buy(amazon, 10000, nov(7));
    pay(10000);
    mail([(olive, 40000, dec(10), 'bank')], bank: true);
    debugPrintSynchronously(
      'C2 partial=${a.pendingDraws.map((d) => d.amount)}',
    );
    a.setSubscriptionMethod(a.subscriptions.single.id, 'X');
    await reboot();
    check('C2', 90000, 60000, [30000]);
  });
  test('C3 合計確定のあと改名してメール再取得、翌月分は別に残す', () async {
    card('A');
    card('B');
    buy('A', 7000, dec(5));
    a.addSubscription(
      title: '動画',
      amount: 3000,
      payDay: 5,
      method: 'A',
      startMonth: nov(1),
    );
    buy('A', 2000, nov(5));
    final m = ('A', 5000, dec(10), 'bank');
    mail([m], bank: true);
    a.setSubscriptionMethod(a.subscriptions.single.id, 'B');
    rename('A', 'C');
    mail([m], bank: true);
    await reboot();
    check('C3', 100000, 95000, [5000], next: 85000);
  });
  test('C4 確定が消えたら元の中身を戻し、再取得したら1回だけ数える', () async {
    card('A');
    card('B');
    a.addSubscription(
      title: '動画',
      amount: 3000,
      payDay: 5,
      method: 'A',
      startMonth: nov(1),
    );
    buy('A', 2000, nov(5));
    final m = ('A', 5000, dec(10), 'bank');
    mail([m], bank: true);
    a.setSubscriptionMethod(a.subscriptions.single.id, 'B');
    mail([]);
    await reboot();
    debugPrintSynchronously(
      'C4 before=${a.thisMonthBalance} ${a.pendingDraws.map((d) => d.amount)}',
    );
    mail([m], bank: true);
    await reboot();
    check('C4', 100000, 95000, [5000]);
  });
  test('C5 処理済みの請求を一部移してから、銀行確定が来て、元の反映を取り消す', () async {
    card('A');
    card('B');
    a.addSubscription(
      title: '動画',
      amount: 3000,
      payDay: 5,
      method: 'A',
      startMonth: nov(1),
    );
    buy('A', 2000, nov(5));
    pay(5000);
    a.setSubscriptionMethod(a.subscriptions.single.id, 'B');
    mail([('A', 5000, dec(10), 'bank')], bank: true);
    undo(5000);
    await reboot();
    check('C5', 100000, 95000, [5000]);
  });
  test('C6 2通の確定を別々に反映後に統合し片方だけ取り消して再取得', () async {
    pair();
    final x = ('A', 30000, dec(10), 'x'), y = ('B', 10000, dec(10), 'y');
    mail([x, y], bank: true);
    pay(30000);
    pay(10000);
    rename('A', 'B');
    undo(10000);
    mail([y, x], bank: true);
    await reboot();
    check('C6', 70000, 60000, [10000]);
  });
  test('C7 同日同額の別請求を別々のメールIDで反映し統合後に再取得', () async {
    card('A');
    card('B');
    final x = ('A', 3000, dec(10), 'x'), y = ('B', 3000, dec(10), 'y');
    mail([x, y], bank: true);
    final d = a.pendingDraws.firstWhere((d) => d.label.startsWith('A'));
    a.applyDraw(d.id, 3000);
    rename('A', 'B');
    debugPrintSynchronously(
      'C7 before=${a.payments.length} ${a.pendingDraws.map((d) => d.amount)}',
    );
    mail([x, y], bank: true);
    await reboot();
    debugPrintSynchronously(
      'C7 count=${a.payments.length} calendar=${a.cardPaymentSummaryOnDay(dec(10))}',
    );
    check('C7', 97000, 94000, [3000]);
    expect(
      a.cardPaymentSummaryOnDay(dec(10)).fold<int>(0, (s, e) => s + e.amount),
      6000,
    );
  });

  test('C8 C7のメールだけ逆順で再取得', () async {
    card('A');
    card('B');
    final x = ('A', 3000, dec(10), 'x'), y = ('B', 3000, dec(10), 'y');
    mail([x, y], bank: true);
    final d = a.pendingDraws.firstWhere((d) => d.label.startsWith('A'));
    a.applyDraw(d.id, 3000);
    rename('A', 'B');
    mail([y, x], bank: true);
    await reboot();
    debugPrintSynchronously(
      'C8 count=${a.payments.length} calendar=${a.cardPaymentSummaryOnDay(dec(10))}',
    );
    check('C8', 97000, 94000, [3000]);
    expect(
      a.cardPaymentSummaryOnDay(dec(10)).fold<int>(0, (s, e) => s + e.amount),
      6000,
    );
    expect(a.payments.length, 2);
  });
  test('C9 確定を再取得。定期の支払先を移動しなければ二重にならない', () async {
    card('A');
    card('B');
    a.addSubscription(
      title: '動画',
      amount: 3000,
      payDay: 5,
      method: 'A',
      startMonth: nov(1),
    );
    buy('A', 2000, nov(5));
    final m = ('A', 5000, dec(10), 'bank');
    mail([m], bank: true);
    mail([]);
    mail([m], bank: true);
    await reboot();
    check('C9', 100000, 95000, [5000]);
  });
  test('D5 手入力を置き換えて再取得したあとメールが消えて戻る', () async {
    buy(debit, 3000, dec(10));
    cash();
    mail([row]);
    mail([]);
    mail([row]);
    await reboot();
    check('D5', 92000, 92000, []);
  });
}
