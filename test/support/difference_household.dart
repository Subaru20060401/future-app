// 💡 確定との差額が一通りある家計（画面・操作のテストと画面の撮影で使う。架空のデータ）。2027/1/15 の画面。
//   残高 200,000（12/20 に入力）。カードはどれも 10 日払いで、12 月の利用が 1/12（1/10 日・1/11 祝の翌営業日）に落ちる:
//     カードA … 10,000 を見込みで引いた → 確定 14,000（4,000 足りない）
//     カードB … 12,000 を引いた → 確定 10,000（2,000 多い）
//     カードC … 3,000 → 3,120（120 足りない） / カードD … 5,000 → 5,060（60 足りない）
//     カードE … 8,000 を「残高はそのまま」にした → 確定 9,200（1,200 が残高に入っているか分からない）
//     カードF … 2,000（まだ。確定も来ていない）
//   残高 = 200,000 − 10,000 − 12,000 − 3,000 − 5,000 = 170,000。1 月末の見込み = 170,000 − 4,000 − 120 − 60 − 2,000 = 163,820
import 'package:my_counter_app/domain/rules/difference_records.dart';

import 'household_harness.dart';
import 'test_app.dart';

final DateTime kDifferenceNow = DateTime(2027, 1, 15, 10);

const _cards = {'A': (10000, 14000), 'B': (12000, 10000), 'C': (3000, 3120), 'D': (5000, 5060), 'E': (8000, 9200)};

/// [cards] のカードだけにする（カードF はいつもある）
Future<HouseholdHarness> differenceHousehold({String cards = 'ABCDE'}) async {
  assert(differencesSince.isBefore(DateTime(2027, 1, 12)));
  final a = await fixedApp(kDifferenceNow);
  a.updateBalance(200000);
  a.store.transact('12/20 に入力した', (tx) {
    tx.data.balanceUpdatedAt = tx.data.balanceEnteredAt = DateTime(2026, 12, 20, 9);
  });
  void buy(String name, int amount) {
    a.setCardPaymentDay('カード$name', 10);
    a.addPayment(cardName: 'カード$name', amount: amount, date: DateTime(2026, 12, 5));
  }

  for (final name in cards.split('')) {
    buy(name, _cards[name]!.$1);
    final d = a.pendingDraws.single;
    name == 'E' ? a.balanceRepository.skipDraw(d) : a.applyDraw(d.id, d.amount);
  }
  buy('F', 2000);
  a.reconcilePayments([for (final name in cards.split('')) confirmationOf(name)], since: DateTime(2026, 9));
  await a.store.drain();
  return a;
}

/// カード [name] の確定のメール。[amount]: 訂正された額
MailPayment confirmationOf(String name, {int? amount}) => (
      cardName: 'カード$name',
      amount: amount ?? _cards[name]!.$2,
      date: DateTime(2027, 1, 12),
      source: PaymentSource.bank,
      sourceId: 'k$name',
      note: '',
    );
