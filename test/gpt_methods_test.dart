import 'package:flutter/foundation.dart' show debugPrintSynchronously;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'support/household_harness.dart';
import 'package:my_counter_app/domain/rules/card_type.dart';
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

  void type(String c, CardType t) =>
      expect(a.cardRepository.setCardType(c, t), isTrue);
  test('T1 未入力で小さい方から処理しATM、改名、年越し', () async {
    a = await clockApp(() => now);
    pair();
    pay(10000);
    cash();
    rename('B', 'C');
    now = DateTime(2027, 1, 2);
    await reboot();
    check('T1', -15000, -45000, [30000]);
  });
  test('T2 部分反映→種別往復→締め日を変更→改名後に取消', () async {
    pair();
    pay(30000);
    type('A', CardType.debit);
    cash();
    rename('A', 'X');
    expect(
      a.cardRepository.saveCard(
        'X',
        closingDay: 10,
        paymentDay: 10,
        type: CardType.credit,
      ),
      isTrue,
    );
    undo(30000);
    await reboot();
    check('T2', 95000, 55000, [10000, 30000], next: 55000);
  });
  test('T3 未処理の確定で数えた利用をデビットに変更し、確定だけが消える', () async {
    now = nov(1);
    a = await clockApp(() => now);
    a.updateBalance(100000);
    now = dec(29);
    card('A');
    buy('A', 3000, nov(10));
    mail([('A', 3000, dec(10), 'bb')], bank: true);
    type('A', CardType.debit);
    debugPrintSynchronously(
      'T3 before=${a.effectiveBalance},${a.thisMonthBalance}',
    );
    mail([]);
    await reboot();
    check('T3', 97000, 97000, []);
  });
  test('T4 デビット→クレジット→デビット、改名を挟んで再取得', () async {
    card(debit);
    buy(debit, 3000, dec(10));
    cash();
    mail([row]);
    type(debit, CardType.credit);
    rename(debit, '生活用');
    check('T4a', 95000, 95000, [], next: 92000);
    type('生活用', CardType.debit);
    mail([row]);
    await reboot();
    check('T4b', 92000, 92000, [], next: 92000);
  });
  test('T5 処理したデビットの定期を改名、カード払いに変え、旧名で再取得', () async {
    card(debit);
    card('B');
    a.addSubscription(
      title: '動画',
      amount: 3000,
      payDay: 10,
      method: debit,
      startMonth: dec(1),
      endMonth: dec(1),
    );
    pay(3000);
    rename(debit, '生活用');
    a.setSubscriptionMethod(a.subscriptions.single.id, 'B');
    mail([row]);
    mail([row]);
    await reboot();
    check('T5', 97000, 97000, [], next: 97000);
  });
  test('T6 デビットの利用通知から開始し、定期をクレジットに切替、改名後に再取得', () async {
    card(debit);
    card('B');
    a.addSubscription(
      title: '動画',
      amount: 3000,
      payDay: 10,
      method: debit,
      startMonth: dec(1),
      endMonth: dec(1),
    );
    mail([row]);
    cash();
    a.setSubscriptionMethod(a.subscriptions.single.id, 'B');
    rename('B', 'C');
    mail([row]);
    await reboot();
    check('T6', 92000, 92000, [], next: 92000);
  });
  test('T7 定期だけのカードの設定を外して再登録、再読み込み', () async {
    card('A');
    a.addSubscription(
      title: '動画',
      amount: 3000,
      payDay: 10,
      method: 'A',
      startMonth: nov(1),
      endMonth: nov(1),
    );
    a.removeCard('A');
    pay(3000);
    card('A');
    rename('A', 'X');
    await reboot();
    check('T7', 97000, 97000, [], next: 97000);
  });
  test('T8 入力前後2通のデビットを逆順に取り込み、改名とATMを挟んで再取得', () async {
    final early = (debit, 3000, dec(1, 8), 'e'),
        late = (debit, 3000, dec(1, 10), 'l');
    card(debit);
    mail([late]);
    cash();
    rename(debit, '生活用');
    mail([early, late]);
    await reboot();
    check('T8', 92000, 92000, [], next: 92000);
  });
  test('T9 手入力のデビットをメールに置換した後で再度ATM、メールが消える', () async {
    buy(debit, 3000, dec(10));
    cash();
    mail([row]);
    cash();
    mail([]);
    await reboot();
    check('T9', 87000, 87000, []);
  });
  test('T10 スキップした側を残し、統合して請求がまとめて届いた後で改名', () async {
    pair();
    skip(10000);
    pay(30000);
    rename('A', 'B');
    mail([('B', 40000, dec(10), 'z')], bank: true);
    undo(30000);
    rename('B', 'C');
    await reboot();
    check('T10', 100000, 70000, [30000]);
  });
}
