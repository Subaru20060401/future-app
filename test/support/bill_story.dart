// 💡 請求・確定・処理の順番を、短い言葉で並べるための部品（手計算のテスト用。計算・判定は書かない）。
//   残高 100,000 を 11/1 に書いた人の、12/29 の画面。カード A・B は 10 日払い
import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/domain/rules/card_type.dart';

import 'household_harness.dart';
import 'test_app.dart';

export 'household_harness.dart';

const olive = '三井OLIVE', amazon = 'Amazonマスター';

DateTime nov(int d) => DateTime(2026, 11, d);
DateTime dec(int d) => DateTime(2026, 12, d);

class BillStory {
  late DateTime now;
  late HouseholdHarness a;
  final mails = <String, MailPayment>{}; // 受信箱にあるメール

  /// [cards]: A・B のほかに登録するカード（10 日払い）
  Future<void> start({List<String> cards = const []}) async {
    now = nov(1);
    a = await clockApp(() => now);
    a.updateBalance(100000);
    now = DateTime(2026, 12, 29, 10);
    mails.clear();
    for (final c in ['A', 'B', ...cards]) {
      a.setCardPaymentDay(c, 10);
    }
  }

  void fetch() => a.reconcilePayments(mails.values,
      since: DateTime(2026, 9), mailReceivedAt: {for (final m in mails.values) m.sourceId: m.date});

  void _mail(String id, String card, int amount, DateTime day, PaymentSource source) =>
      mails[id] = (cardName: card, amount: amount, date: day, source: source, sourceId: id, note: '');

  /// 12/10 の引落確定のメールが届く。[without]: 同じ取得で、なくなっている確定
  void bank(String id, String card, int amount, {String? without}) {
    mails.remove(without);
    _mail(id, card, amount, dec(10), PaymentSource.bank);
    fetch();
  }

  void usage(String id, String card, int amount, DateTime day) {
    _mail(id, card, amount, day, PaymentSource.usage);
    fetch();
  }

  /// メールを捨てる
  void lose(String id) {
    mails.remove(id);
    fetch();
  }

  Payment row(String id) => a.payments.singleWhere((p) => p.sourceId == id);
  void delete(String id) => a.removePayment(row(id).id);
  void buy(String card, int amount, DateTime day) => a.addPayment(cardName: card, amount: amount, date: day);

  /// 11 月に 1 回だけの定期（毎月 5 日）
  void sub(String title, int amount, String method) =>
      a.addSubscription(title: title, amount: amount, payDay: 5, method: method, startMonth: nov(1), endMonth: nov(1));
  void method(String title, String to) => a.setSubscriptionMethod(a.subscriptions.singleWhere((s) => s.title == title).id, to);

  void type(String card, CardType to) => a.cardRepository.setCardType(card, to);

  void pay(int amount) => expect(a.applyDraw(a.pendingDraws.firstWhere((d) => d.amount == amount).id, amount), isTrue);
  void undo(int amount) => a.undoBalanceEntry(a.balanceHistory.firstWhere((e) => e.amount == amount).id);

  /// 1 年先の月末の見込み（払うものを全部引いたあと）
  int get far => a.forecastMonths(count: 14).last.end;

  /// 1 年先の月末と、書き出して読み直したあとも同じこと
  Future<void> expectFar(int want, String at) async {
    expect(far, want, reason: at);
    await a.importJson(a.exportJson());
    expect(far, want, reason: '$at（読み直したあと）');
  }

  List<int> ends(int months) => [for (final m in a.forecastMonths(count: months)) m.end];

  /// いまの残高・今月末の見込み・確認待ちの額（書き出して読み直しても同じこと）
  Future<void> expectView(int balance, int end, List<int> due, String at) async {
    for (final reloaded in [false, true]) {
      if (reloaded) await a.importJson(a.exportJson());
      expect('残高 ${a.effectiveBalance} / 月末 ${a.thisMonthBalance} / 待ち ${a.pendingDraws.map((d) => d.amount).toList()..sort()}',
          '残高 $balance / 月末 $end / 待ち ${due..sort()}',
          reason: '$at${reloaded ? '（読み直したあと）' : ''}');
    }
  }
}
