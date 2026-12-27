// 💡 済んだ支払いは「どこで数えたか」を 1 回ずつ記録し（settledAt）、確定・台帳・請求とは混ぜないこと（期待値は手計算）。
//   2026-12-24、GPT 最終レビューの修正のあとの、2 回目の独立レビューで見つかった 8 件＋2 件（番号はそのレビューのもの。
//   docs/migration-progress.md 10-6）と、直している間に見つかった同じ原因の箇所。
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/domain/rules/card_type.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/household_harness.dart';
import 'support/old_app.dart';
import 'support/test_app.dart';

typedef _Mail = (String card, int amount, DateTime date, PaymentSource source);

void main() {
  const debit = '三菱UFJデビット', olive = '三井OLIVE', amazon = 'Amazonマスター';
  const usage = PaymentSource.usage, bank = PaymentSource.bank;
  late DateTime now;
  late HouseholdHarness a;
  void at(DateTime d) {
    now = d;
    a.store.debugBumpRevision();
  }

  // 12/1 に残高 100,000 を入力し、12/20 に操作する（10 日払いの 12 月の請求は、もう引き落とし日を過ぎている）
  setUp(() async {
    now = DateTime(2026, 12, 1, 9);
    a = await clockApp(() => now);
    a.updateBalance(100000);
    at(DateTime(2026, 12, 20, 10));
  });

  void mails(List<_Mail> list) => a.reconcilePayments([
        for (final (card, amount, date, source) in list)
          (cardName: card, amount: amount, date: date, source: source, sourceId: '$card$amount${date.month}${date.day}${source.name}', note: ''),
      ]);
  void draw(String label) {
    final d = a.pendingDraws.singleWhere((d) => d.label.startsWith(label));
    expect(a.applyDraw(d.id, d.amount), isTrue);
  }

  // 定期 1 回だけ（[month] に使ったぶん）
  void once(String title, int amount, String method, DateTime month) =>
      a.addSubscription(title: title, amount: amount, payDay: 15, method: method, startMonth: month, endMonth: month);
  void method(String title, String to) => a.setSubscriptionMethod(a.subscriptions.singleWhere((s) => s.title == title).id, to);
  final nov = DateTime(2026, 11), dec = DateTime(2026, 12);

  List<int> ends() => [for (final m in a.forecastMonths(count: 3)) m.end];
  // いまの残高 [今月末, 来月末, 再来月末] 確認待ち
  String view() => '${a.effectiveBalance} ${ends()} '
      '${[for (final d in a.pendingDraws) '${d.label}${d.amount}@${d.date.month}/${d.date.day}'].join(' ')}';

  // 口座振替で 980 を引く → カード払いに直す → カードの名前を変える → 12/20 に 30,000 使う（1/12 に落ちる）
  test('1 口座で引いた定期をカード払いに直してから改名しても、これからの利用は消えない', () {
    a.setCardPaymentDay('A', 10);
    once('動画', 980, '', dec);
    draw('動画');
    method('動画', 'A');
    expect(a.renameOrMergeCard('A', 'メイン'), isNull);
    a.addPayment(cardName: 'メイン', amount: 30000, date: DateTime(2026, 12, 20));
    expect(view(), '99020 [99020, 69020, 69020] ');
  });

  group('2 まだの回を、もう 12 月分を引いたカードに移しても消えない（A の 12/10 は 3,000 だけ引いてある）', () {
    setUp(() {
      a.setCardPaymentDay('A', 10);
      a.setCardPaymentDay('B', 26);
      a.addPayment(cardName: 'A', amount: 3000, date: DateTime(2026, 11, 5));
      draw('A');
    });
    test('定期', () {
      once('動画', 980, 'B', nov);
      expect(ends(), [96020, 96020, 96020]); // 97,000 − 980（12/28。12/26 は土曜）
      method('動画', 'A');
      expect(ends(), [96020, 96020, 96020]);
    });
    test('ローン', () {
      a.addLoan(name: '自転車', principal: 60000, totalCount: 12, startMonth: nov, monthlyOverride: 5000, payDay: 25);
      expect(ends(), [92000, 87000, 82000]);
      a.updateLoan(a.loans.single.id, (l) => l.copyWith(method: 'A'));
      expect(ends(), [92000, 87000, 82000]);
    });
    test('分割', () {
      a.addInstallment(name: '机', totalAmount: 30000, count: 3, startDate: DateTime(2026, 11, 5), cardName: 'B');
      expect(ends(), [87000, 77000, 67000]);
      a.commitmentRepository.editInstallment(a.installments.single.id, count: 3, cardName: 'A', interestFree: true);
      expect(ends(), [87000, 77000, 67000]);
    });
  });

  // 確定 3,000 は A の利用 3,000 とぴったり合う（B の 980 は入っていない）
  test('2b 移した先が、ぴったり合う確定の来ている月でも消えない', () {
    a.setCardPaymentDay('A', 10);
    a.setCardPaymentDay('B', 26);
    a.addPayment(cardName: 'A', amount: 3000, date: DateTime(2026, 11, 5));
    mails([('A', 3000, DateTime(2026, 12, 10), bank)]);
    once('動画', 980, 'B', nov);
    expect(ends(), [96020, 96020, 96020]);
    method('動画', 'A');
    expect(ends(), [96020, 96020, 96020]);
  });

  group('2c 確定 40,000 ＝ 三井 30,000 ＋ Amazon 10,000（ほかの支払いは入っていない）', () {
    setUp(() {
      a.setCardPaymentDay(olive, 26);
      a.setCardPaymentDay(amazon, 26);
      a.setCardPaymentDay('C', 28);
      a.addPayment(cardName: olive, amount: 30000, date: DateTime(2026, 11, 18));
      a.addPayment(cardName: amazon, amount: 10000, date: DateTime(2026, 11, 18));
      mails([(olive, 40000, DateTime(2026, 12, 28), bank)]);
      expect(ends(), [60000, 60000, 60000]);
    });

    test('Amazon に別のカードをまとめても、まだの利用 7,000 は消えない', () {
      a.addPayment(cardName: 'C', amount: 7000, date: DateTime(2026, 11, 19));
      expect(ends(), [53000, 53000, 53000]);
      expect(a.renameOrMergeCard('C', amazon), isNull);
      expect(ends(), [53000, 53000, 53000]);
    });

    for (final card in [olive, amazon]) {
      test('まだの定期 980 を $card に移しても消えない。そのあとで、入っていた利用を付け替えても・名前を変えても同じ', () {
        once('動画', 980, 'C', nov);
        expect(ends(), [59020, 59020, 59020]);
        method('動画', card);
        expect(ends(), [59020, 59020, 59020]);
        expect(a.renameOrMergeCard(amazon, '買い物用'), isNull);
        expect(ends(), [59020, 59020, 59020]);
        expect(a.renameOrMergeCard(olive, 'メイン'), isNull);
        expect(ends(), [59020, 59020, 59020]);
      });
    }

    test('入っていた定期を 1 本ずつ別のカードに移しても、もう一度引かない', () {
      // 確定 40,000 に、利用 40,000 のほか、三井の動画 980 と Amazon の音楽 1,500 も入っている（合わせて 42,480）
      once('動画', 980, olive, nov);
      once('音楽', 1500, amazon, nov);
      mails([(olive, 42480, DateTime(2026, 12, 28), bank)]);
      expect(ends(), [57520, 57520, 57520]);
      for (final title in ['音楽', '動画']) {
        method(title, 'C');
        expect(ends(), [57520, 57520, 57520], reason: title);
      }
      // まだの保険 5,000 を Amazon に移す（確定には入っていない）
      once('保険', 5000, 'C', nov);
      method('保険', amazon);
      expect(ends(), [52520, 52520, 52520]);
    });
  });

  test('2c 確定が全部 Amazonマスターの分でも、三井住友に移した支払いは消えない', () {
    a.setCardPaymentDay(olive, 26);
    a.setCardPaymentDay(amazon, 26);
    a.setCardPaymentDay('C', 28);
    a.addPayment(cardName: amazon, amount: 10000, date: DateTime(2026, 11, 18));
    once('動画', 980, 'C', nov);
    once('音楽', 1500, 'C', nov);
    mails([(olive, 10000, DateTime(2026, 12, 28), bank)]);
    expect(ends(), [87520, 87520, 87520]); // 100,000 − 10,000 − 980 − 1,500
    method('動画', olive);
    expect(ends(), [87520, 87520, 87520]);
    method('音楽', amazon);
    expect(ends(), [87520, 87520, 87520]);
  });

  // 11/5 の 30,000 の確定が 12/28 に落ちる。どう数えても、月末は 100,000 − 30,000
  // 三井 1 通の確定 11,000 ＝ 三井 1,000 ＋ Amazon 10,000。まだの動画 980・保険 5,000 を、1 本ずつ Amazon に移す
  test('2c まだの定期を続けて Amazonマスターに移しても、2 本目も消えない', () {
    a.setCardPaymentDay(olive, 26);
    a.setCardPaymentDay(amazon, 26);
    a.setCardPaymentDay('C', 28);
    a.addPayment(cardName: olive, amount: 1000, date: DateTime(2026, 11, 5));
    a.addPayment(cardName: amazon, amount: 10000, date: DateTime(2026, 11, 18));
    once('動画', 980, 'C', nov);
    once('保険', 5000, 'C', nov);
    mails([(olive, 11000, DateTime(2026, 12, 28), bank)]);
    for (final title in ['動画', '保険']) {
      method(title, amazon);
      expect(ends(), [83020, 83020, 83020], reason: title); // 100,000 − 11,000 − 980 − 5,000
    }
  });

  // 三井住友のカードが 2 枚。確定は OLIVE が 1,000（自分の分だけ）、VISA が 5,980（自分の 2,000 ＋ Amazon の 3,980）
  test('三井住友の確定が 2 通あるとき、Amazonマスターの分は、入っている方の確定で数える', () {
    const visa = '三井住友VISA';
    for (final c in [olive, visa, amazon]) {
      a.setCardPaymentDay(c, 26);
    }
    a.setCardPaymentDay('C', 28);
    once('動画', 980, amazon, nov);
    final all = [
      (olive, 1000, DateTime(2026, 11, 5), usage), (visa, 2000, DateTime(2026, 11, 6), usage), (amazon, 3000, DateTime(2026, 11, 7), usage), //
      (visa, 5980, DateTime(2026, 12, 28), bank),
    ];
    mails([...all, (olive, 1000, DateTime(2026, 12, 28), bank)]);
    expect(ends(), [93020, 93020, 93020]);
    method('動画', 'C');
    expect(ends(), [93020, 93020, 93020]);
    mails(all); // OLIVE の確定のメールだけ、なくなった
    expect(ends(), [93020, 93020, 93020]);
  });

  test('2c Amazonマスターが 2 枚あるときの、もう 1 枚に移した支払いも消えない', () {
    a.setCardPaymentDay(olive, 26);
    a.setCardPaymentDay(amazon, 26);
    a.setCardPaymentDay('家族カード', 26);
    a.cardRepository.setCardType('家族カード', CardType.amazon);
    a.setCardPaymentDay('C', 28);
    a.addPayment(cardName: amazon, amount: 10000, date: DateTime(2026, 11, 18));
    once('動画', 980, 'C', nov);
    mails([(olive, 10000, DateTime(2026, 12, 28), bank)]);
    expect(ends(), [89020, 89020, 89020]);
    method('動画', '家族カード');
    expect(ends(), [89020, 89020, 89020]);
  });

  test('3 確定が来ていてまだ引いていないカードをデビットに直しても、30,000 を 2 回引かない', () {
    a.setCardPaymentDay('A', 28);
    a.addPayment(cardName: 'A', amount: 30000, date: DateTime(2026, 11, 5));
    mails([('A', 30000, DateTime(2026, 12, 28), bank)]);
    expect(ends(), [70000, 70000, 70000]);
    expect(a.cardRepository.setCardType('A', CardType.debit), isTrue);
    expect(ends(), [70000, 70000, 70000]);
    at(DateTime(2026, 12, 29, 9));
    expect(view(), '100000 [70000, 70000, 70000] A30000@12/28');
    draw('A');
    expect(view(), '70000 [70000, 70000, 70000] ');
    a.addWithdrawal(date: now, amount: 1000); // 残高から引く台帳にも載せない
    expect(view(), '69000 [69000, 69000, 69000] ');
  });

  group('4 口座で引いた回の印は、あとから届く確定と混ざらない', () {
    // 口座で 5,000 を引き（95,000）、A 払いに直した。1/12 の確定 6,000 は別の利用（通知の来なかったもの）
    test('そのカードの確定', () {
      a.setCardPaymentDay('A', 10);
      once('保険', 5000, '', dec);
      draw('保険');
      method('保険', 'A');
      at(DateTime(2027, 1, 13, 9));
      mails([('A', 6000, DateTime(2027, 1, 12), bank)]);
      expect(view(), '95000 [89000, 89000, 89000] A6000@1/12');
    });
    // 三井 30,000 ＋ Amazon 10,000 の合わせた確定 40,000。口座で引いた 980 はどちらにも入っていない
    test('三井住友と Amazon を合わせた確定', () {
      once('動画', 980, '', dec);
      draw('動画');
      method('動画', amazon);
      a.addPayment(cardName: olive, amount: 30000, date: DateTime(2026, 12, 18));
      a.addPayment(cardName: amazon, amount: 10000, date: DateTime(2026, 12, 18));
      at(DateTime(2027, 1, 27, 9));
      mails([(olive, 40000, DateTime(2027, 1, 26), bank)]);
      expect(view(), '99020 [59020, 59020, 59020] 三井OLIVE40000@1/26');
    });
    // Amazon の 10,000 を先に引いてから、合わせた確定 40,000 が届く: 聞くのは残りの 30,000
    for (final moved in [false, true]) {
      test('先に Amazon を引いてから届く、合わせた確定（引いた定期を三井に移す: $moved）', () {
        once('動画', 980, '', dec);
        draw('動画');
        if (moved) method('動画', olive);
        a.addPayment(cardName: olive, amount: 30000, date: DateTime(2026, 12, 18));
        a.addPayment(cardName: amazon, amount: 10000, date: DateTime(2026, 12, 18));
        at(DateTime(2027, 1, 27, 9));
        draw(amazon);
        mails([(olive, 40000, DateTime(2027, 1, 26), bank)]);
        expect(view(), '89020 [59020, 59020, 59020] 三井OLIVE30000@1/26');
      });
    }
  });

  group('5 確定 22,480 ＝ 利用 20,000 ＋ 動画 980 ＋ 音楽 1,500 を引いた（77,520）', () {
    setUp(() {
      a.setCardPaymentDay('A', 10);
      a.setCardPaymentDay('B', 26);
      a.addPayment(cardName: 'A', amount: 20000, date: DateTime(2026, 11, 5));
      once('動画', 980, 'A', nov);
      once('音楽', 1500, 'A', nov);
      mails([('A', 22480, DateTime(2026, 12, 10), bank)]);
      draw('A');
      expect(view(), '77520 [77520, 77520, 77520] ');
    });

    test('定期を 2 本続けて別のカードに移しても、2 本目をもう一度引かない', () {
      for (final title in ['動画', '音楽']) {
        method(title, 'B');
        expect(view(), '77520 [77520, 77520, 77520] ', reason: title);
      }
    });

    test('移したあとで確定のメールがなくなったら、中身の全部に戻って聞く', () {
      method('動画', 'B');
      a.undoBalanceEntry(a.balanceHistory.first.id);
      expect(view(), '100000 [77520, 77520, 77520] A22480@12/10'); // 確定はまだある。動画は、その確定に入っている
      mails([]);
      // A の 21,500（12/10）と、いまは B の動画 980（12/28）
      expect(view(), '100000 [77520, 77520, 77520] A（予定）21500@12/10');
    });
  });

  group('6 公開中の版（58d564a）で引いたデビット 980 は、いまの残高 99,020 に入っている', () {
    final date = DateTime(2026, 12, 15, 12);
    // 公開中の版の形で取り込む（[ledger]: 台帳の行。[balance]: currentBalance。[renamed]: デビットのカードの新しい名前）
    Future<void> old(List<String> ledger, int balance, {String? renamed}) async {
      final m = toVersion1(asOnlyVersion(1, jsonDecode(a.exportJson()) as Map<String, dynamic>));
      m
        ..['currentBalance'] = balance
        ..['foldedDebitKeys'] = ledger;
      if (renamed != null) m['cardAliases'] = {debit: renamed};
      await a.importJson(jsonEncode(m));
    }

    String row(PaymentSource source, {String card = debit, DateTime? day}) => '$card|980|${(day ?? date).toIso8601String()}|${source.index}';

    test('メールがなくなっていても、残高に戻さない。また出てきても、もう一度は引かない', () async {
      await old([row(usage)], 99020);
      expect(a.effectiveBalance, 99020);
      mails([(debit, 980, date, usage)]);
      expect(a.effectiveBalance, 99020);
      a.addWithdrawal(date: now, amount: 1000);
      expect(a.effectiveBalance, 98020);
    });

    test('消してゴミ箱に入れた明細を戻しても、もう一度は引かない', () async {
      a.addPayment(cardName: debit, amount: 980, date: date);
      a.removePayment(a.payments.single.id);
      await old([row(PaymentSource.manual)], 99020);
      expect(a.effectiveBalance, 99020);
      a.restorePayment(a.trashedPayments.single.id);
      expect(a.effectiveBalance, 99020);
    });

    // 公開中の版は、名前を変えても台帳の行を張り替えない（行は前の名前のまま）
    test('カードの名前を変えていても、引くのは 1 回。もう 2 回引いてあった分は、開いただけでは変えない', () async {
      final day = DateTime(2026, 12, 15), was = row(PaymentSource.manual, day: day), now2 = row(PaymentSource.manual, card: '普段使いデビット', day: day);
      a.addPayment(cardName: '普段使いデビット', amount: 980, date: day);
      await old([was], 99020, renamed: '普段使いデビット');
      expect(a.effectiveBalance, 99020);
      await old([was, now2], 98040, renamed: '普段使いデビット');
      expect(a.effectiveBalance, 98040);
      a.addWithdrawal(date: now, amount: 1000);
      expect(a.effectiveBalance, 97040);
    });

    // 名前から「デビット」を外すと、公開中の版は請求のカードとみなす: 残高から引いた 980 を、1/12 の請求でもう一度引いていた
    test('名前から「デビット」を外したカードは、請求で 1 回だけ引く。デビットに直せば、残高から 1 回だけ引く', () async {
      a.setCardPaymentDay('メイン', 10);
      a.addPayment(cardName: 'メイン', amount: 980, date: DateTime(2026, 12, 15));
      await old([row(PaymentSource.manual, day: DateTime(2026, 12, 15))], 99020, renamed: 'メイン');
      expect(view(), '100000 [100000, 99020, 99020] ');
      a.cardRepository.setCardType('メイン', CardType.debit);
      expect(view(), '99020 [99020, 99020, 99020] ');
    });

    // 入力した時刻の記録が無い以前のデータの行は、「入力した残高に入っている」という意味かもしれないので、残高に戻さない
    test('残高を入力した時刻の無い以前のデータでは、支払い方を変えても、いまの残高は変わらない', () async {
      mails([(debit, 980, date, usage)]);
      final m = jsonDecode(a.exportJson()) as Map<String, dynamic>;
      m
        ..['version'] = 1
        ..['balanceEnteredAt'] = null
        ..['currentBalance'] = 99020
        ..['foldedDebitKeys'] = [row(usage)];
      await a.importJson(jsonEncode(m));
      expect(a.effectiveBalance, 99020);
      a.cardRepository.setCardType(debit, CardType.credit);
      expect(a.effectiveBalance, 99020);
      a.cardRepository.setCardType(debit, CardType.debit);
      expect(a.effectiveBalance, 99020);
    });

    test('前の名前に戻し、請求が残高に入っていると確かめてからデビットに直しても、もう一度は引かない', () async {
      a.setCardPaymentDay('メイン', 10);
      a.addPayment(cardName: 'メイン', amount: 980, date: DateTime(2026, 12, 15));
      await old([row(PaymentSource.manual, day: DateTime(2026, 12, 15))], 99020, renamed: 'メイン');
      expect(a.renameOrMergeCard('メイン', debit), isNull);
      at(DateTime(2027, 1, 20, 10));
      expect(view(), '100000 [99020, 99020, 99020] $debit（予定）980@1/12');
      a.skipDraw(a.pendingDraws.single.id);
      a.cardRepository.setCardType(debit, CardType.debit);
      expect(view(), '100000 [100000, 100000, 100000] ');
    });

    test('手入力がメールに置き換わっていても、引くのは 1 回', () async {
      mails([(debit, 980, date, usage)]);
      expect(a.effectiveBalance, 99020);
      await old([row(PaymentSource.manual, day: DateTime(2026, 12, 15))], 99020);
      expect(a.effectiveBalance, 99020);
      a.addWithdrawal(date: now, amount: 1000);
      expect(a.effectiveBalance, 98020);
    });

    test('端末に保存してあるデータも、開いたときに 1 回だけ直す（この端末の変更とは数えない）', () async {
      await settle();
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('saved_settled_at'); // 公開中の版には無い
      await prefs.setInt('saved_balance', 99020);
      await prefs.setStringList('saved_folded_debit_keys', [row(usage)]);
      final changed = prefs.getString('saved_data_updated_at');
      expect(changed, isNotNull);
      for (var i = 0; i < 2; i++) {
        a = await reloadApp(now);
        await settle();
        expect(a.effectiveBalance, 99020);
        expect(prefs.getStringList('saved_folded_debit_keys'), ['${row(usage)}~']);
        expect((prefs.getString('saved_settled_at'), prefs.getString('saved_data_updated_at')), ('{}', changed));
      }
    });

    test('同じメールの時刻が読み直されていても、引くのは 1 回', () async {
      mails([(debit, 980, DateTime(2026, 12, 15, 13, 5), usage)]);
      await old([row(usage)], 99020);
      expect(a.effectiveBalance, 99020);
      a.addWithdrawal(date: now, amount: 1000);
      expect(a.effectiveBalance, 98020);
    });

    test('公開中の版が 2 回引いていた分も、開いただけでは残高を変えない', () async {
      mails([(debit, 980, date, usage)]);
      await old([row(PaymentSource.manual), row(usage)], 98040);
      expect(a.effectiveBalance, 98040);
    });

    test('公開中の版がデビットの利用として引いた銀行の確定は、もう一度聞かない・残高に戻さない', () async {
      mails([(debit, 980, date, bank)]);
      await old([row(bank)], 99020);
      expect(view(), '99020 [99020, 99020, 99020] ');
    });

    // 12/1 に 100,000 を入力 → 12/16 の引き出しなどで残高が動いた（980 はそのとき引いた）→ 12/14 に使った 500 のお知らせが、そのあとで
    // 届いた。公開中の版は、残高が最後に動いた日までの利用を「入っている」とみなして、500 をどこからも引いていなかった
    test('残高が動いたあとで届いた利用のうち、公開中の版が引いていなかった分を引く', () async {
      mails([(debit, 980, date, usage), (debit, 500, DateTime(2026, 12, 14, 12), usage)]);
      final m = jsonDecode(a.exportJson()) as Map<String, dynamic>;
      expect(m['balanceEnteredAt'], DateTime(2026, 12, 1, 9).toIso8601String());
      m
        ..['version'] = 1
        ..['currentBalance'] = 99020
        ..['balanceUpdatedAt'] = DateTime(2026, 12, 16, 9).toIso8601String()
        ..['foldedDebitKeys'] = [row(usage)];
      await a.importJson(jsonEncode(m));
      expect(view(), '98520 [98520, 98520, 98520] ');
      a.addWithdrawal(date: now, amount: 1000); // 動かしても、引くのは 1 回だけ
      expect(view(), '97520 [97520, 97520, 97520] ');
    });

    test('いまある明細の行は、そのまま', () async {
      mails([(debit, 980, date, usage)]);
      await old([row(usage)], 99020);
      expect(a.effectiveBalance, 99020);
      expect((jsonDecode(a.exportJson()) as Map)['foldedDebitKeys'], [row(usage)]);
    });
  });

  // デビットの動画 980（12/15）の明細が届いて、ATM で 1,000 引き出す（そのとき 980 も残高から引く）。そのメールを捨てる
  test('7 残高から引いたデビットの定期は、明細のメールがなくなってももう一度聞かない・残高に戻さない', () {
    final mail = (debit, 980, DateTime(2026, 12, 15, 12), usage), other = (debit, 700, DateTime(2026, 12, 11, 12), usage);
    once('動画', 980, debit, dec);
    mails([mail, other]);
    a.addWithdrawal(date: DateTime(2026, 12, 20), amount: 1000);
    // 100,000 − 980 − 700 − 1,000
    expect(view(), '97320 [97320, 97320, 97320] ');
    mails([other]);
    expect(view(), '97320 [97320, 97320, 97320] ');
    mails([mail, other]);
    expect(view(), '97320 [97320, 97320, 97320] ');
  });

  // ⚠️ 2026-12-26 に期待値を変えた。以前は「残高を動かす前なら、100,000 に戻してもう一度聞く」だった。使ったお金はもう口座から出ていて、
  //   いまの残高にも出していたので、メールを捨てただけで残高が増えるのは誤り（間に ATM などがあれば、上のとおり引いたままだった）。
  //   月末の見込みは、どちらでも同じ
  test('7 残高を動かす前でも、デビットの定期の明細は、メールがなくなっても残る（残高は増えない・もう一度聞かない）', () {
    final mail = (debit, 980, DateTime(2026, 12, 15, 12), usage);
    once('動画', 980, debit, dec);
    mails([mail]);
    expect(view(), '99020 [99020, 99020, 99020] ');
    mails([]);
    expect(view(), '99020 [99020, 99020, 99020] ');
    a.removePayment(a.payments.single.id); // 使っていなかったなら、本人が消す
    expect(view(), '100000 [99020, 99020, 99020] 動画980@12/15');
  });

  group('8 引いた定期を、プリペイドに直してからもう一度直しても、もう一度引かない', () {
    setUp(() {
      a.setCardPaymentDay('A', 10);
      a.setCardPaymentDay('ポイントペイ', 10);
      a.cardRepository.setCardType('ポイントペイ', CardType.prepaid);
    });
    for (final (from, to, month) in [('', 'A', DateTime(2026, 12)), ('A', '', DateTime(2026, 11))]) {
      test('${from.isEmpty ? '口座' : from} → プリペイド → ${to.isEmpty ? '口座' : to}', () {
        once('動画', 980, from, month);
        draw(from.isEmpty ? '動画' : from);
        method('動画', 'ポイントペイ');
        method('動画', to);
        expect(view(), '99020 [99020, 99020, 99020] ');
      });
    }
  });

  // A の 12/10 は 4,500（11/5 の 3,000 ＋ 11/20 の 1,500）を引いた。B で引いた分割の 1 回目 20,000 は、別に引いてある
  test('ほか1 引いた請求のカードに、別に引いた分割を移してから締め日を直しても、引いた利用はもう一度出ない', () {
    a.setCardPaymentDay('A', 10);
    a.setCardPaymentDay('B', 10);
    a.addPayment(cardName: 'A', amount: 3000, date: DateTime(2026, 11, 5));
    a.addPayment(cardName: 'A', amount: 1500, date: DateTime(2026, 11, 20));
    a.addInstallment(name: '机', totalAmount: 60000, count: 3, startDate: DateTime(2026, 11, 22), cardName: 'B');
    draw('A');
    draw('B');
    expect(view(), '75500 [75500, 55500, 35500] ');
    a.commitmentRepository.editInstallment(a.installments.single.id, count: 3, cardName: 'A', interestFree: true);
    expect(view(), '75500 [75500, 55500, 35500] ');
    a.setCardClosingDay('A', 15);
    expect(view(), '75500 [75500, 55500, 35500] ');
  });

  // 同じ額の定期が 2 本（12/15 と 12/17）。明細は 12/15 の 1 通だけ
  test('ほか2 同じ額のデビットの定期の片方を消しても、まだのもう片方は消えない', () {
    once('動画', 980, debit, dec);
    a.addSubscription(title: '音楽', amount: 980, payDay: 17, method: debit, startMonth: dec, endMonth: dec);
    mails([(debit, 980, DateTime(2026, 12, 15, 12), usage)]);
    expect(view(), '99020 [98040, 98040, 98040] 音楽980@12/17');
    a.removeSubscription(a.subscriptions.first.id);
    expect(view(), '99020 [98040, 98040, 98040] 音楽980@12/17');
  });

  // 12/29 が引落日の定期は、12/29（火）に落ちる。12/31 なら、年末年始と土日を飛ばして 1/4（月）
  // 2 回目の独立レビューのあと、乱数を 1 年先まで広げて見つけた分（2026-12-25）。
  // A（12/10 払い）の確定 980 は、中身の動画 980 とぴったり合う。そのあとで動画を B に直し、B を A にまとめる。
  // B の利用 3,000（12/28 払い。12/26 は土曜）は、まだ引かれていない
  group('確定で数えた支払いを動かしたあとで、カードをまとめても', () {
    setUp(() {
      a.setCardPaymentDay('A', 10);
      a.setCardPaymentDay('B', 26);
      once('動画', 980, 'A', nov);
      a.addPayment(cardName: 'B', amount: 3000, date: DateTime(2026, 11, 8));
      mails([('A', 980, DateTime(2026, 12, 10), bank)]);
      expect(ends(), [96020, 96020, 96020]); // 100,000 − 980 − 3,000
      method('動画', 'B');
      expect(ends(), [96020, 96020, 96020]);
    });
    test('数えた支払いは 1 回・まだの利用は消えない', () {
      expect(a.renameOrMergeCard('B', 'A'), isNull);
      expect(ends(), [96020, 96020, 96020]);
      expect([for (final d in a.pendingDraws) d.amount]..sort(), [980, 3000]);
      for (final d in [...a.pendingDraws]) {
        expect(a.applyDraw(d.id, d.amount), isTrue);
      }
      expect(view(), '96020 [96020, 96020, 96020] ');
    });
    test('名前を変えてからまとめても同じ', () {
      expect(a.renameOrMergeCard('A', 'メイン'), isNull);
      expect(a.renameOrMergeCard('B', 'メイン'), isNull);
      expect(ends(), [96020, 96020, 96020]);
    });
  });

  // A の確定 980（動画）と B の確定 5,000（利用 3,000 ＋ 音楽 2,000）が、同じ月に 1 通ずつ来ている。
  // まとめると 1 件に 2 通（5,980）。そのあとで 1 本ずつほかへ直しても、もう引かれることになっている 5,980 のまま
  test('確定の来ている 2 枚をまとめてから、入っていた定期を 1 本ずつ直しても、もう一度引かない', () {
    a.setCardPaymentDay('A', 26);
    a.setCardPaymentDay('B', 26);
    a.setCardPaymentDay('C', 27);
    once('動画', 980, 'A', nov);
    once('音楽', 2000, 'B', nov);
    a.addPayment(cardName: 'B', amount: 3000, date: DateTime(2026, 11, 8));
    mails([('A', 980, DateTime(2026, 12, 28), bank), ('B', 5000, DateTime(2026, 12, 28), bank)]);
    expect(ends(), [94020, 94020, 94020]);
    method('動画', '');
    expect(ends(), [94020, 94020, 94020]);
    expect(a.renameOrMergeCard('B', 'A'), isNull);
    expect(ends(), [94020, 94020, 94020]);
    method('音楽', 'C');
    expect(ends(), [94020, 94020, 94020]);
    method('動画', 'A');
    expect(ends(), [94020, 94020, 94020]);
  });

  // 三井 1 通の確定 6,000 ＝ 三井の利用 1,000 ＋ Amazon の音楽 2,000・動画 3,000。C に、まだの利用 700（12/28 払い）
  group('三井住友と Amazonマスターの組を、まとめて崩しても、確定で数えた支払いをもう一度引かない', () {
    setUp(() {
      for (final c in [olive, amazon]) {
        a.setCardPaymentDay(c, 26);
      }
      a.setCardPaymentDay('C', 27);
      once('音楽', 2000, amazon, nov);
      once('動画', 3000, amazon, nov);
      a.addPayment(cardName: 'C', amount: 700, date: DateTime(2026, 11, 8));
      mails([(olive, 1000, DateTime(2026, 11, 5), usage), (olive, 6000, DateTime(2026, 12, 28), bank)]);
      expect(ends(), [93300, 93300, 93300]);
    });
    void same() => expect(ends(), [93300, 93300, 93300]);
    test('Amazon を C に、C を三井に', () {
      method('音楽', 'C');
      same();
      expect(a.renameOrMergeCard(amazon, 'C'), isNull);
      same();
      expect(a.renameOrMergeCard('C', olive), isNull);
      same();
    });
    test('三井を C に', () {
      expect(a.renameOrMergeCard(olive, 'C'), isNull);
      same();
      method('音楽', '');
      same();
      method('動画', 'C');
      same();
    });
    test('確定が全部 Amazon の分のとき、三井の支払い方を変えても', () {
      mails([(olive, 5000, DateTime(2026, 12, 28), bank)]);
      expect(ends(), [94300, 94300, 94300]); // 三井の 1,000 は無かった
      a.cardRepository.setCardType(olive, CardType.credit);
      expect(ends(), [94300, 94300, 94300]);
    });
    test('Amazon の締め日・支払い方を変えても', () {
      a.setCardClosingDay(amazon, 5);
      same();
      a.setCardClosingDay(olive, 5);
      same();
      a.cardRepository.setCardType(amazon, CardType.credit);
      same();
    });
  });

  test('確認待ちで引いたデビットの定期は、あとから届いた明細のメールを消しても、もう一度聞かない', () {
    a.setCardPaymentDay(debit, 10);
    once('動画', 980, debit, dec);
    draw('動画');
    mails([(debit, 980, DateTime(2026, 12, 16), usage)]);
    expect(view(), '99020 [99020, 99020, 99020] ');
    a.removePayment(a.payments.single.id);
    expect(view(), '99020 [99020, 99020, 99020] ');
  });

  // 見込みで 3,980 を引いたあとで、同じ額の確定が届いた。動画 980 はそのあと B に直した。
  // 引いたのを取り消しても、確定は残っている（動画はその中に入っている）
  group('見込みで引いたあとで、確定も届いた請求で数えた支払いは', () {
    setUp(() {
      a.setCardPaymentDay('A', 10);
      a.setCardPaymentDay('B', 26);
      a.addPayment(cardName: 'A', amount: 3000, date: DateTime(2026, 11, 5));
      once('動画', 980, 'A', nov);
      draw('A');
      mails([('A', 3980, DateTime(2026, 12, 10), bank)]);
      method('動画', 'B');
      expect(view(), '96020 [96020, 96020, 96020] ');
    });
    test('引いたのを取り消しても、確定があれば、まだに戻らない', () {
      a.undoBalanceEntry(a.balanceHistory.first.id);
      expect(view(), '100000 [96020, 96020, 96020] A3980@12/10');
    });
    test('確定のメールがなくなっても、引いてあれば、まだに戻らない', () {
      mails([]);
      expect(view(), '96020 [96020, 96020, 96020] ');
    });
  });

  // A の 12/10 の 3,000 を引いたあとで、まだの 動画 980・音楽 1,500 を 1 本ずつ A に移し、そのたびに引く
  test('引いた請求のカードに、まだの定期を続けて移しても、2 本目も聞く', () {
    a.setCardPaymentDay('A', 10);
    a.setCardPaymentDay('B', 26);
    a.addPayment(cardName: 'A', amount: 3000, date: DateTime(2026, 11, 5));
    draw('A');
    once('動画', 980, 'B', nov);
    once('音楽', 1500, 'B', nov);
    method('動画', 'A');
    expect(view(), '97000 [94520, 94520, 94520] A（予定）980@12/10');
    draw('A');
    method('音楽', 'A');
    expect(view(), '96020 [94520, 94520, 94520] A（予定）1500@12/10');
  });

  // 上と同じで、引く前に 動画 980 だけの確定が届いた（2 件目の請求の確定）
  test('2 件目の請求に確定が来ていれば、次にまだの定期を移したとき、3 件目として聞く', () {
    a.setCardPaymentDay('A', 10);
    a.setCardPaymentDay('B', 26);
    a.addPayment(cardName: 'A', amount: 3000, date: DateTime(2026, 11, 5));
    draw('A');
    once('動画', 980, 'B', nov);
    once('音楽', 1500, 'B', nov);
    method('動画', 'A');
    mails([('A', 980, DateTime(2026, 12, 10), bank)]);
    expect(view(), '97000 [94520, 94520, 94520] A980@12/10');
    method('音楽', 'A');
    expect(ends(), [94520, 94520, 94520]);
    expect([for (final d in a.pendingDraws) d.amount]..sort(), [980, 1500]);
  });

  // Amazon の 10,000 を引いたあとで、まだの動画 980 を Amazon に移した。そのあとで届いた三井の確定 11,400 は、
  // 三井の利用 1,000 ＋ Amazon の 10,000 より 400 多く、動画も入れた 11,980 より 580 少ない。どちらとも言えないので、
  // Amazon の分は三井の確定に入っている、というふだんの決まりのまま（聞くのは 11,400 − 10,000）
  test('Amazon の 2 件目が三井住友の確定に入っているか、額から言い切れなければ、入っていることにする', () {
    at(DateTime(2026, 12, 29, 10));
    a.setCardPaymentDay(olive, 26);
    a.setCardPaymentDay(amazon, 26);
    a.setCardPaymentDay('B', 26);
    a.addPayment(cardName: olive, amount: 1000, date: DateTime(2026, 11, 5));
    a.addPayment(cardName: amazon, amount: 10000, date: DateTime(2026, 11, 6));
    draw(amazon);
    once('動画', 980, 'B', nov);
    method('動画', amazon);
    expect(ends(), [88020, 88020, 88020]); // 90,000 − 1,000 − 980
    mails([(olive, 11400, DateTime(2026, 12, 28), bank)]);
    expect(view(), '90000 [88600, 88600, 88600] ${olive}1400@12/28');
  });

  // A の確定 3,980 ＝ 利用 3,000 ＋ 動画 980。動画を B に直したあとで、A の定期 5,000 を足した（確定の月の分は、確定の額が正しい）
  test('確定の来ている請求にもともと入っている定期は、支払日を直しても、別の 1 件にしない', () {
    a.setCardPaymentDay('A', 10);
    a.setCardPaymentDay('B', 26);
    a.addPayment(cardName: 'A', amount: 3000, date: DateTime(2026, 11, 5));
    once('動画', 980, 'A', nov);
    mails([('A', 3980, DateTime(2026, 12, 10), bank)]);
    method('動画', 'B');
    once('保険', 5000, 'A', nov);
    expect(view(), '100000 [96020, 96020, 96020] A3980@12/10');
    method('保険', 'A');
    expect(view(), '100000 [96020, 96020, 96020] A3980@12/10');
  });

  group('済んだ印のある手入力の明細が、メールに置き換わっても', () {
    void byHand() {
      a.setCardPaymentDay(debit, 10);
      a.addPayment(cardName: debit, amount: 980, date: DateTime(2026, 12, 15));
    }

    void mail() {
      mails([(debit, 980, DateTime(2026, 12, 15, 8), usage)]);
      expect(a.payments.single.source, usage);
    }

    // デビットの動画 980 を確認待ちで引いた。その明細を手で入れてから、カードをクレジットに直した（明細は請求に入れない）
    test('もう一度は引かない', () {
      once('動画', 980, debit, dec);
      draw('動画');
      byHand();
      a.cardRepository.setCardType(debit, CardType.credit);
      expect(view(), '99020 [99020, 99020, 99020] ');
      mail();
      expect(view(), '99020 [99020, 99020, 99020] ');
    });

    // 同じ額の定期が 2 本。明細 1 件で払った方を口座振替に直しても、もう 1 本はまだ
    test('まだのもう 1 本は消えない', () {
      once('動画', 980, debit, dec);
      once('保険', 980, debit, dec);
      byHand();
      final open = a.pendingDraws.single.label;
      expect(view(), '99020 [98040, 98040, 98040] ${open}980@12/15');
      method(open.startsWith('動画') ? '保険' : '動画', '');
      expect(view(), '99020 [98040, 98040, 98040] ${open}980@12/15');
      mail();
      expect(view(), '99020 [98040, 98040, 98040] ${open}980@12/15');
    });
  });

  // デビットの動画 980 は、手で入れた明細で払ったことになっている。口座振替に直したあとで、その明細を消した（使っていなかった）
  test('支払いを数えていた明細を自分で消したら、その支払いはまだに戻る', () {
    once('動画', 980, debit, dec);
    a.addPayment(cardName: debit, amount: 980, date: DateTime(2026, 12, 15));
    method('動画', '');
    expect(view(), '99020 [99020, 99020, 99020] ');
    a.removePayment(a.payments.single.id);
    expect(view(), '100000 [99020, 99020, 99020] 動画980@12/15');
  });

  // 三井の見込み 1,980（利用 1,000 ＋ 動画 980）と Amazon の 10,000 を引いた。動画を B に、まだの音楽 1,500 を Amazon に直したあとで、
  // 合わせた確定 12,500（1,000 ＋ 10,000 ＋ 1,500）が届いた: 残りは音楽の 1,500 だけ
  test('引いた見込みから動かした支払いの記録を、あとから届いた合わせた確定の中身と混ぜない', () {
    at(DateTime(2026, 12, 29, 10));
    for (final c in [olive, amazon, 'B']) {
      a.setCardPaymentDay(c, 26);
    }
    a.addPayment(cardName: olive, amount: 1000, date: DateTime(2026, 11, 5));
    a.addPayment(cardName: amazon, amount: 10000, date: DateTime(2026, 11, 6));
    once('動画', 980, olive, nov);
    once('音楽', 1500, 'B', nov);
    draw(olive);
    draw(amazon);
    method('動画', 'B');
    method('音楽', amazon);
    expect(ends(), [86520, 86520, 86520]); // 88,020 − 1,500
    mails([(olive, 12500, DateTime(2026, 12, 28), bank)]);
    expect(view(), '88020 [86520, 86520, 86520] ${olive}1500@12/28');
  });

  // A の確定 4,960 ＝ 利用 4,500（12/5）− 返金 520（12/28）＋ 動画 980。動画を B に直したあとで、締め日を 25 日にした。
  // 返金は 2 月の請求の期間になるが、1/12 の確定で数えてある（1/10 は日曜、1/11 は祝日）。デビットに直しても、残高には足さない
  test('確定で数えた返金は、締め日・支払い方を変えても、もう一度は数えない', () {
    a.setCardPaymentDay('A', 10);
    a.setCardPaymentDay('B', 26);
    mails([('A', 4500, DateTime(2026, 12, 5), usage), ('A', -520, DateTime(2026, 12, 28), usage), ('A', 4960, DateTime(2027, 1, 12), bank)]);
    once('動画', 980, 'A', dec);
    at(DateTime(2027, 1, 20, 10));
    expect(ends(), [95040, 95040, 95040]);
    method('動画', 'B');
    a.setCardClosingDay('A', 25);
    expect(view(), '100000 [95040, 95040, 95040] A4960@1/12');
    a.cardRepository.setCardType('A', CardType.debit);
    expect(view(), '100000 [95040, 95040, 95040] A4960@1/12');
  });

  // X（デビット）の利用 2,180（12/5）は、ATM の 1,000 を引き出したときに台帳へ移した: 100,000 − 2,180 − 1,000 ＝ 96,820。
  // クレジットに直すと 99,000 に戻り、1/12 の請求になる
  group('デビット → クレジット → デビットと直しても、請求で数えた利用を、もう一度は残高から引かない:', () {
    setUp(() {
      a.cardRepository.saveCard('X', closingDay: 31, paymentDay: 10, type: CardType.debit);
      a.addPayment(cardName: 'X', amount: 2180, date: DateTime(2026, 12, 5));
      at(DateTime(2026, 12, 8, 10));
      a.addWithdrawal(date: DateTime(2026, 12, 8), amount: 1000);
      expect(a.effectiveBalance, 96820);
      a.cardRepository.setCardType('X', CardType.credit);
      expect(ends(), [99000, 96820, 96820]);
      at(DateTime(2027, 1, 20, 10));
      expect(view(), '99000 [96820, 96820, 96820] X（予定）2180@1/12');
    });

    test('入っていると確かめた請求', () {
      a.skipDraw(a.pendingDraws.single.id);
      expect(view(), '99000 [99000, 99000, 99000] ');
      a.cardRepository.setCardType('X', CardType.debit);
      expect(view(), '99000 [99000, 99000, 99000] ');
    });

    test('引いた請求', () {
      draw('X');
      a.cardRepository.setCardType('X', CardType.debit);
      expect(view(), '96820 [96820, 96820, 96820] ');
    });

    test('確定が来ている請求（確定の方を、確認待ちで聞く）', () {
      mails([('X', 2180, DateTime(2027, 1, 12), bank)]);
      a.cardRepository.setCardType('X', CardType.debit);
      expect(view(), '99000 [96820, 96820, 96820] X2180@1/12');
    });

    test('まだの請求（デビットの利用として、残高から引く）', () {
      a.cardRepository.setCardType('X', CardType.debit);
      expect(view(), '96820 [96820, 96820, 96820] ');
    });

    test('間にプリペイドを挟む', () {
      a.skipDraw(a.pendingDraws.single.id);
      a.cardRepository.setCardType('X', CardType.prepaid);
      expect(view(), '99000 [99000, 99000, 99000] ');
      a.cardRepository.setCardType('X', CardType.debit);
      expect(view(), '99000 [99000, 99000, 99000] ');
    });
  });

  // 12/5 の利用のメールがなくなった: まだの請求から外れるだけで、残高は動かない
  test('デビット → クレジットと直したあとで、まだの利用のメールがなくなっても、残高は減らない', () {
    a.cardRepository.saveCard('X', closingDay: 31, paymentDay: 10, type: CardType.debit);
    mails([('X', 2180, DateTime(2026, 12, 5, 12), usage)]);
    at(DateTime(2026, 12, 8, 10));
    a.addWithdrawal(date: DateTime(2026, 12, 8), amount: 1000);
    a.cardRepository.setCardType('X', CardType.credit);
    expect(ends(), [99000, 96820, 96820]);
    mails([]);
    expect(ends(), [99000, 99000, 99000]);
    expect(a.effectiveBalance, 99000);
  });

  // A の 1/12 の請求 3,000（12/2 の利用）は引いてある（97,000）。1/19 の 500 は、デビットの間だけ残高から引く
  test('クレジット → デビット → プリペイドと直しても、請求で引いた額は残高に戻さない', () {
    a.setCardPaymentDay('A', 10);
    a.addPayment(cardName: 'A', amount: 3000, date: DateTime(2026, 12, 2));
    at(DateTime(2027, 1, 20, 10));
    draw('A'); // 1/12
    a.addPayment(cardName: 'A', amount: 500, date: DateTime(2027, 1, 19));
    expect(a.effectiveBalance, 97000);
    a.cardRepository.setCardType('A', CardType.debit);
    expect(a.effectiveBalance, 96500);
    a.addWithdrawal(date: DateTime(2027, 1, 20), amount: 1000);
    a.cardRepository.setCardType('A', CardType.prepaid);
    expect(view(), '96000 [96000, 96000, 96000] ');
    a.cardRepository.setCardType('A', CardType.debit);
    expect(view(), '95500 [95500, 95500, 95500] ');
    a.cardRepository.setCardType('A', CardType.prepaid);
    a.cardRepository.setCardType('A', CardType.credit);
    expect(view(), '96000 [96000, 95500, 95500] ');
  });

  // デビットの動画 980（12/15）は確認待ちで引き、その利用の明細も届いた。クレジットにしても、明細はもう請求に入れない
  test('デビットの定期を引いて明細も届いたあとで、プリペイドを挟んでクレジットに直しても、請求に入れない', () {
    mails([]);
    once('動画', 980, debit, dec);
    at(DateTime(2026, 12, 16, 10));
    draw('動画');
    mails([(debit, 980, DateTime(2026, 12, 15, 12), usage)]);
    expect(view(), '99020 [99020, 99020, 99020] ');
    a.cardRepository.setCardType(debit, CardType.prepaid);
    expect(view(), '99020 [99020, 99020, 99020] ');
    a.cardRepository.setCardType(debit, CardType.credit);
    expect(view(), '99020 [99020, 99020, 99020] ');
  });

  test('デビット → プリペイド → デビットと直すと、残高は元に戻る', () {
    a.cardRepository.saveCard('X', closingDay: 31, paymentDay: 10, type: CardType.debit);
    a.addPayment(cardName: 'X', amount: 2180, date: DateTime(2026, 12, 5));
    at(DateTime(2026, 12, 8, 10));
    a.addWithdrawal(date: DateTime(2026, 12, 8), amount: 1000);
    a.cardRepository.setCardType('X', CardType.prepaid);
    expect(a.effectiveBalance, 99000); // チャージ済みの残高から払ったもの
    a.cardRepository.setCardType('X', CardType.debit);
    expect(a.effectiveBalance, 96820);
  });

  // A の 12/10: 動画 3,000 と、あとから移した保険 3,400（2 件目）が、どちらもまだ。動画だけの確定 3,000 が届いたあとで、動画を B に直す
  test('2 件に分かれた請求の、1 件目の確定で数えた支払いを移しても、2 件目がその確定に紛れて消えない', () {
    a.setCardPaymentDay('A', 10);
    a.setCardPaymentDay('B', 26);
    once('動画', 3000, 'A', nov);
    once('保険', 3400, 'B', nov);
    draw('A');
    method('保険', 'A');
    a.undoBalanceEntry(a.balanceHistory.first.id);
    mails([('A', 3000, DateTime(2026, 12, 10), bank)]);
    expect(ends(), [93600, 93600, 93600]);
    method('動画', 'B');
    expect(ends(), [93600, 93600, 93600]);
    expect([for (final d in a.pendingDraws) d.amount]..sort(), [3000, 3400]);
  });

  // 三井の見込み 1,000 だけを引いたあとで、Amazon の 10,000 も入った確定 11,000 が届いた: 残りは 10,000
  test('片方だけ引いてある合わせた確定は、カードの設定・名前を変えても、残りの額のまま', () {
    at(DateTime(2026, 12, 29, 10));
    a.setCardPaymentDay(olive, 26);
    a.setCardPaymentDay(amazon, 26);
    a.addPayment(cardName: olive, amount: 1000, date: DateTime(2026, 11, 5));
    a.addPayment(cardName: amazon, amount: 10000, date: DateTime(2026, 11, 6));
    draw(olive);
    mails([(olive, 11000, DateTime(2026, 12, 28), bank)]);
    expect(view(), '99000 [89000, 89000, 89000] ${olive}10000@12/28');
    a.setCardClosingDay(amazon, 25);
    expect(view(), '99000 [89000, 89000, 89000] ${olive}10000@12/28');
    expect(a.renameOrMergeCard(amazon, '買い物用'), isNull);
    expect(view(), '99000 [89000, 89000, 89000] ${olive}10000@12/28');
  });

  // A の 12/10 の請求で、机の 1 回目 20,000 を引いた。カードを決めていない分割にしても、1 回目はもう聞かない。
  // カードを決めていない分は 27 日に落ちる: 2 回目は 1/27、3 回目は 3/1（2/27 は土曜）
  test('引いた分割を、カードを決めていない分割にしても、済んだ回はもう一度引かない', () {
    a.setCardPaymentDay('A', 10);
    a.addInstallment(name: '机', totalAmount: 60000, count: 3, startDate: DateTime(2026, 11, 22), cardName: 'A');
    draw('A');
    expect(view(), '80000 [80000, 60000, 40000] ');
    a.commitmentRepository.editInstallment(a.installments.single.id, count: 3, cardName: '', interestFree: true);
    expect(view(), '80000 [80000, 60000, 60000] ');
    expect(a.forecastMonths(count: 4).last.end, 40000);
  });

  // 三井の見込み 1,980（利用 1,000 ＋ 動画 980）を引いたあとで、動画を Amazon に直した
  test('三井住友の見込みで引いた定期を Amazonマスターに直しても、もう一度は引かない', () {
    at(DateTime(2026, 12, 29, 10));
    a.setCardPaymentDay(olive, 26);
    a.setCardPaymentDay(amazon, 26);
    a.addPayment(cardName: olive, amount: 1000, date: DateTime(2026, 11, 5));
    once('動画', 980, olive, nov);
    draw(olive);
    method('動画', amazon);
    expect(view(), '98020 [98020, 98020, 98020] ');
  });

  // A の確定 3,980 ＝ 利用 3,000 ＋ 動画 980。あとから移した保険 5,000 は 2 件目の請求で、その確定も届いた。動画を B に直したあとで、
  // 3,980 の方のメールだけなくなった: 3,000 と動画は、まだに戻る。5,000 の確定はそのまま
  test('同じ月に 2 件の請求があるとき、片方の確定がなくなったら、その確定で数えた分だけ、まだに戻す', () {
    a.setCardPaymentDay('A', 10);
    a.setCardPaymentDay('B', 26);
    a.addPayment(cardName: 'A', amount: 3000, date: DateTime(2026, 11, 5));
    once('動画', 980, 'A', nov);
    once('保険', 5000, 'B', nov);
    final first = ('A', 3980, DateTime(2026, 12, 10), bank), second = ('A', 5000, DateTime(2026, 12, 10), bank);
    mails([first]);
    method('保険', 'A');
    mails([first, second]);
    expect(ends(), [91020, 91020, 91020]);
    method('動画', 'B');
    expect(ends(), [91020, 91020, 91020]);
    mails([second]);
    expect(ends(), [91020, 91020, 91020]);
  });

  // B の確定で数えた動画を、3,000 を引いてある A に直した。確定のメールがなくなったら、動画は 97,000 − 980 ＝ 96,020 で、もう一度聞く
  test('数えた確定がなくなって、まだに戻す支払いも、もう引いた請求に紛れて消えない', () {
    a.setCardPaymentDay('A', 10);
    a.setCardPaymentDay('B', 26);
    a.addPayment(cardName: 'A', amount: 3000, date: DateTime(2026, 11, 5));
    draw('A');
    once('動画', 980, 'B', nov);
    mails([('B', 980, DateTime(2026, 12, 28), bank)]);
    expect(ends(), [96020, 96020, 96020]);
    method('動画', 'A');
    expect(ends(), [96020, 96020, 96020]);
    mails([]);
    expect(ends(), [96020, 96020, 96020]);
    expect([for (final d in a.pendingDraws) d.amount], [980]);
  });

  // A の確定 3,980 ＝ 利用 3,000 ＋ 動画 980。動画を B に直したあとで、確定の明細を手で消した
  test('数えた確定の明細を自分で消したときも、まだに戻す', () {
    a.setCardPaymentDay('A', 10);
    a.setCardPaymentDay('B', 26);
    a.addPayment(cardName: 'A', amount: 3000, date: DateTime(2026, 11, 5));
    once('動画', 980, 'A', nov);
    mails([('A', 3980, DateTime(2026, 12, 10), bank)]);
    method('動画', 'B');
    expect(ends(), [96020, 96020, 96020]);
    a.removePayment(a.payments.singleWhere((p) => p.source == bank).id);
    expect(ends(), [96020, 96020, 96020]);
  });

  // A の 12/10: 動画 3,000 と、別に聞く保険 3,400（2 件目）。2 件の合計 6,400 の確定で数えた
  test('2 件の合計の確定で数えた 2 件目の支払いも、確定がなくなったら、まだに戻す', () {
    a.setCardPaymentDay('A', 10);
    a.setCardPaymentDay('B', 26);
    once('動画', 3000, 'A', nov);
    once('保険', 3400, 'B', nov);
    draw('A');
    method('保険', 'A');
    a.undoBalanceEntry(a.balanceHistory.first.id);
    mails([('A', 6400, DateTime(2026, 12, 10), bank)]);
    expect(ends(), [93600, 93600, 93600]);
    method('保険', 'B');
    expect(ends(), [93600, 93600, 93600]);
    mails([]);
    expect(ends(), [93600, 93600, 93600]);
    expect([for (final d in a.pendingDraws) d.amount], [3000]); // 保険は 12/28（B）
  });

  // 動画（12 月分）は A の 1/12 の請求 980 で引いた。デビットに直したあとの、同じ日・同じ額のデビットの利用は、別の買い物
  test('請求で引いた定期をデビットに直しても、同じ額のデビットの利用を、その定期の分とみなさない', () {
    a.setCardPaymentDay('A', 10);
    once('動画', 980, 'A', dec);
    at(DateTime(2027, 1, 20, 10));
    draw('A');
    method('動画', debit);
    expect(a.effectiveBalance, 99020);
    a.addPayment(cardName: debit, amount: 980, date: DateTime(2026, 12, 15));
    expect(view(), '98040 [98040, 98040, 98040] ');
  });

  // デビットの動画 980 は、利用の明細（12/15）で数えた。クレジットに直すと、明細が 1/12 の請求に入る。明細がなくなれば、定期の方で数える
  test('明細で数えた定期は、クレジットに直したあとで明細がなくなったら、もう一度聞く', () {
    a.setCardPaymentDay(debit, 10);
    once('動画', 980, debit, dec);
    mails([(debit, 980, DateTime(2026, 12, 15, 12), usage)]);
    expect(view(), '99020 [99020, 99020, 99020] ');
    a.cardRepository.setCardType(debit, CardType.credit);
    expect(view(), '100000 [100000, 99020, 99020] ');
    mails([]);
    expect(view(), '100000 [100000, 99020, 99020] ');
  });

  // 動画 980 を確認待ちで引き、その明細も届いた。クレジットの間は「引いた明細」として請求に入れないが、取り消したら、その明細はまだ
  test('確認待ちで引いた定期の明細は、引いたのを取り消したら、クレジットの請求に入る', () {
    a.setCardPaymentDay(debit, 10);
    once('動画', 980, debit, dec);
    draw('動画');
    mails([(debit, 980, DateTime(2026, 12, 15, 12), usage)]);
    a.cardRepository.setCardType(debit, CardType.credit);
    expect(view(), '99020 [99020, 99020, 99020] ');
    a.cardRepository.setCardType(debit, CardType.debit);
    a.undoBalanceEntry(a.balanceHistory.first.id);
    expect(view(), '99020 [99020, 99020, 99020] '); // 利用として引く
    a.cardRepository.setCardType(debit, CardType.credit);
    expect(view(), '100000 [100000, 99020, 99020] ');
  });

  group('三井住友と Amazonマスターの 1 通の確定:', () {
    setUp(() {
      at(DateTime(2026, 12, 29, 10));
      a.setCardPaymentDay(olive, 26);
      a.setCardPaymentDay(amazon, 26);
      a.setCardPaymentDay('B', 26);
    });

    // 確定 12,500 ＝ 三井 1,000 ＋ Amazon 10,000 ＋ 通知の来ない 1,500。11/28 の 3,000 は 1 月の請求（25 日締め）だった
    test('中身の分からない確定の月に、締め日を直して入った Amazon の利用は、確定に紛れて消えない', () {
      a.setCardClosingDay(amazon, 25);
      a.addPayment(cardName: olive, amount: 1000, date: DateTime(2026, 11, 5));
      a.addPayment(cardName: amazon, amount: 10000, date: DateTime(2026, 11, 6));
      a.addPayment(cardName: amazon, amount: 3000, date: DateTime(2026, 11, 28));
      mails([(olive, 12500, DateTime(2026, 12, 28), bank)]);
      expect(ends(), [87500, 84500, 84500]);
      a.setCardClosingDay(amazon, 31);
      expect(ends().last, 84500);
    });

    // 確定 11,000 ＝ 三井 1,000 ＋ Amazon（9,020 ＋ 動画 980）。動画を B に直し、Amazon の 500 があとから届いた（確定に入っている）。
    // B の保険 3,400 は、この確定の分ではない: 100,000 − 11,000 − 3,400 ＝ 85,600
    test('確定で数えたあとで、ほかの支払いを Amazonマスターに直しても、確定に紛れて消えない', () {
      a.addPayment(cardName: olive, amount: 1000, date: DateTime(2026, 11, 5));
      a.addPayment(cardName: amazon, amount: 9020, date: DateTime(2026, 11, 6));
      once('動画', 980, amazon, nov);
      once('保険', 3400, 'B', nov);
      mails([(olive, 11000, DateTime(2026, 12, 28), bank)]);
      expect(ends(), [85600, 85600, 85600]);
      method('動画', 'B');
      a.addPayment(cardName: amazon, amount: 500, date: DateTime(2026, 11, 20));
      expect(ends(), [85600, 85600, 85600]);
      method('保険', amazon);
      expect(ends(), [85600, 85600, 85600]);
    });

    // Amazon の 10,000 と、別に聞く保険 3,000。三井の中身は 1 件も届いていない。確定 10,500 に、保険 3,000 は入りきらない
    test('三井住友の中身が分からなくても、確定に入りきらない 2 件目は、まだに残す', () {
      a.addPayment(cardName: amazon, amount: 10000, date: DateTime(2026, 11, 6));
      once('保険', 3000, 'B', nov);
      draw(amazon);
      method('保険', amazon);
      a.undoBalanceEntry(a.balanceHistory.first.id);
      expect(ends(), [87000, 87000, 87000]);
      mails([(olive, 10500, DateTime(2026, 12, 28), bank)]);
      expect(ends(), [86500, 86500, 86500]);
    });
  });

  test('済んだ印だけが残っている（数えた確定が無い）データでも、別のカードに直したときに消えない', () async {
    a.setCardPaymentDay('A', 26);
    a.setCardPaymentDay('B', 27);
    once('動画', 980, 'A', nov);
    final key = 'sub:${a.subscriptions.single.id}:2026-11';
    final m = jsonDecode(a.exportJson()) as Map<String, dynamic>;
    (m['handledDrawIds'] as List).add(key);
    m['settledAt'] = {key: 'card:A:2026-12'};
    await a.importJson(jsonEncode(m));
    expect(ends(), [99020, 99020, 99020]);
    method('動画', 'B');
    expect(ends(), [99020, 99020, 99020]);
  });

  // 三井 1 通の確定 6,000 ＝ 三井の利用 1,000 ＋ Amazon の明細 2,000 ＋ Amazon の音楽 3,000
  test('確定に入っていた Amazon の明細を付け替えたら、その分だけ数え直す。残りの定期を移しても、もう一度は引かない', () {
    a.setCardPaymentDay(olive, 26);
    a.setCardPaymentDay(amazon, 26);
    a.setCardPaymentDay('C', 27);
    once('音楽', 3000, amazon, nov);
    a.reconcilePayments([
      (cardName: amazon, amount: 2000, date: DateTime(2026, 11, 8), source: usage, sourceId: 'amazon#m1', note: ''),
      (cardName: olive, amount: 1000, date: DateTime(2026, 11, 5), source: usage, sourceId: 'm2', note: ''),
      (cardName: olive, amount: 6000, date: DateTime(2026, 12, 28), source: bank, sourceId: 'm3', note: ''),
    ]);
    expect(ends(), [94000, 94000, 94000]);
    expect(a.moveAmazonPaymentTo(a.payments.singleWhere((p) => p.amount == 2000).id, 'C'), isTrue);
    expect(ends(), [92000, 92000, 92000]); // C の 12/28 の請求
    method('音楽', 'C');
    expect(ends(), [92000, 92000, 92000]);
  });

  // 上と同じ 6,000。音楽を C に直したあとで、Amazon の明細の日付が読み直されて（11/28 → 12/1）、1 月の請求の期間になった
  test('確定で数えた明細は、日付が読み直されて請求の月が変わっても、もう一度は引かない', () {
    a.setCardPaymentDay(olive, 26);
    a.setCardPaymentDay(amazon, 26);
    a.setCardPaymentDay('C', 27);
    once('音楽', 3000, amazon, nov);
    void load(DateTime day) => a.reconcilePayments([
          (cardName: amazon, amount: 2000, date: day, source: usage, sourceId: 'amazon#m1', note: ''),
          (cardName: olive, amount: 1000, date: DateTime(2026, 11, 5), source: usage, sourceId: 'm2', note: ''),
          (cardName: olive, amount: 6000, date: DateTime(2026, 12, 28), source: bank, sourceId: 'm3', note: ''),
        ]);
    load(DateTime(2026, 11, 28));
    method('音楽', 'C');
    expect(ends(), [94000, 94000, 94000]);
    load(DateTime(2026, 12, 1));
    expect(ends(), [94000, 94000, 94000]);
  });

  // 三井の利用は通知が来ない。確定 35,000 のうち、Amazon の 10,000 が入っているかは額からは分からないが、入っていることにしている
  test('三井住友の確定に入っていることにした Amazon の請求は、別のカードにまとめても、もう一度は引かない', () {
    a.setCardPaymentDay(olive, 26);
    a.setCardPaymentDay(amazon, 26);
    a.setCardPaymentDay('C', 27);
    a.addPayment(cardName: amazon, amount: 10000, date: DateTime(2026, 11, 18));
    a.addPayment(cardName: 'C', amount: 700, date: DateTime(2026, 12, 8)); // 1/27
    mails([(olive, 35000, DateTime(2026, 12, 28), bank)]);
    expect(ends(), [65000, 64300, 64300]);
    expect(a.renameOrMergeCard(amazon, 'C'), isNull);
    expect(ends(), [65000, 64300, 64300]);
  });

  // 12/15 に口座で引いた動画 980 と、A で 12/14 に使った 980（1/12 に請求で引いた）は別の支払い。どちらも残高から引いてある
  test('口座で引いた定期と同じ額の利用があるカードを、デビットに直しても、残高は変わらない', () {
    a.setCardPaymentDay('A', 10);
    once('動画', 980, '', dec);
    draw('動画');
    a.addPayment(cardName: 'A', amount: 980, date: DateTime(2026, 12, 14));
    at(DateTime(2027, 1, 20, 10));
    draw('A');
    method('動画', 'A');
    expect(a.effectiveBalance, 98040);
    a.cardRepository.setCardType('A', CardType.debit);
    expect(view(), '98040 [98040, 98040, 98040] ');
    a.cardRepository.setCardType('A', CardType.credit);
    expect(view(), '98040 [98040, 98040, 98040] ');
  });

  // A の 12/10: 3,000 を引き、あとから移した動画 980 を別の 1 件として引き、3,000 の方だけ取り消す。
  // 名前を変えても、これから届く利用が入るのは、まだの 3,000 の請求
  test('2 件に分かれた請求の、2 件目だけが処理済みのカードの名前を変えても、あとから届いた利用は消えない', () {
    a.setCardPaymentDay('A', 10);
    a.setCardPaymentDay('B', 26);
    a.addPayment(cardName: 'A', amount: 3000, date: DateTime(2026, 11, 5));
    draw('A');
    once('動画', 980, 'B', nov);
    method('動画', 'A');
    draw('A');
    a.undoBalanceEntry(a.balanceHistory.singleWhere((e) => e.amount == 3000).id);
    expect(view(), '99020 [96020, 96020, 96020] A（予定）3000@12/10');
    expect(a.renameOrMergeCard('A', 'メイン'), isNull);
    a.addPayment(cardName: 'メイン', amount: 500, date: DateTime(2026, 11, 25));
    expect(view(), '99020 [95520, 95520, 95520] メイン（予定）3500@12/10');
  });

  group('確定がどの月の請求かが変わったら、その確定で数えた支払いは、まだに戻す', () {
    // 引落日を設定していない A の確定 980（1/4）は 1 月の請求とみなす。12 月に使った動画 980 とぴったり合う
    setUp(() {
      a.setCardPaymentDay('B', 26);
      once('動画', 980, 'A', dec);
      once('音楽', 980, 'A', nov);
      mails([('A', 980, DateTime(2027, 1, 4), bank)]);
    });
    // 引落日は月末だった: 確定は 12 月の請求（11 月に使った音楽）のもので、動画は 2/1（1/31 は日曜）に落ちる
    test('引落日を設定した', () {
      a.setCardPaymentDay('A', 31);
      expect(ends(), [100000, 99020, 98040]);
      method('動画', 'B');
      expect(ends(), [100000, 98040, 98040]); // B の 1/26
    });
    test('動画を B に直してから、引落日を設定した', () {
      method('動画', 'B');
      a.setCardPaymentDay('A', 31);
      expect(ends(), [100000, 98040, 98040]);
    });
    test('動画を B に直してから、確定の月を選んだ', () {
      method('動画', 'B');
      a.setBankBillMonth(a.payments.singleWhere((p) => p.source == bank), dec);
      expect(ends(), [100000, 98040, 98040]);
    });
  });

  test('年末年始をはさんで届いたデビットの明細も、その定期の支払いとみなす', () {
    a.addSubscription(title: '家賃', amount: 5000, payDay: 31, method: debit, startMonth: dec, endMonth: dec);
    at(DateTime(2027, 1, 5, 9));
    expect(view(), '100000 [95000, 95000, 95000] 家賃5000@1/4');
    // カードの利用としては、12/30 に通っていた（1/4 の 5 日前。休みの前の日から数えれば 1 日）
    mails([(debit, 5000, DateTime(2026, 12, 29, 9), usage)]);
    expect(view(), '95000 [95000, 95000, 95000] ');
  });

  // 三井住友の確定 5,500 = 定期 1,500 ＋ Amazonマスター 4,000。そのあと三井住友に直した定期 3,000 は別の 1 件で、確定 3,000 が届いた。
  // さらに、口座払いの定期 980 を Amazonマスターに直す → どの確定にも入っていないので、別に聞く。
  // 残高 100,000 − (5,500 ＋ 3,000 ＋ 980) = 90,520
  test('三井住友の請求が 2 件ある月に、Amazonマスターに直した支払いも、別に聞く', () {
    a.setCardPaymentDay(olive, 26);
    a.setCardPaymentDay(amazon, 26);
    once('動画', 1500, olive, nov);
    a.addPayment(cardName: amazon, amount: 4000, date: DateTime(2026, 11, 12));
    once('音楽', 3000, 'B', nov);
    once('新聞', 980, '', nov);
    at(DateTime(2026, 12, 29, 10));
    mails([(olive, 5500, DateTime(2026, 12, 28), bank)]);
    method('音楽', olive);
    mails([(olive, 5500, DateTime(2026, 12, 28), bank), (olive, 3000, DateTime(2026, 12, 28), bank)]);
    expect(ends().first, 91500);
    method('新聞', amazon);
    expect(ends().first, 90520);
    expect([for (final d in a.pendingDraws) d.amount]..sort(), [980, 3000, 5500]);
  });

  // 三井住友の確定 6,480 = 三井の分だけでちょうど合う（Amazonマスターの 3,000 は、いつもどおり入っているとみなす）。
  // ローン 2,000 を Amazonマスターに直す → 確定には入っていないので、別に聞く。残高 100,000 − (6,480 ＋ 2,000) = 91,520
  test('三井住友の分だけで確定とちょうど合う月に、Amazonマスターに直した支払いは、別に聞く', () {
    a.setCardPaymentDay(olive, 26);
    a.setCardPaymentDay(amazon, 26);
    once('動画', 6480, olive, nov);
    a.addPayment(cardName: amazon, amount: 3000, date: DateTime(2026, 11, 12));
    once('音楽', 2000, '', nov);
    at(DateTime(2026, 12, 29, 10));
    mails([(olive, 6480, DateTime(2026, 12, 28), bank)]);
    method('音楽', amazon);
    expect(ends().first, 91520);
    expect([for (final d in a.pendingDraws) d.amount]..sort(), [2000, 6480]);
  });

  // A の 12/10 は 3,000 と、あとから直した動画 980 の 2 件。動画の方を見込みで引いてから（残高 99,020）、その確定 980 が届いた。
  // そのあと動画を口座払いに直しても、確定 980 はもう引いてある。待ちは 3,000 だけ
  test('見込みで引いた 2 件目の確定が届いたあとで、中身を別の支払い方に直しても、その確定はもう引いてある', () {
    a.setCardPaymentDay('A', 10);
    a.setCardPaymentDay('B', 10);
    a.addPayment(cardName: 'A', amount: 3000, date: DateTime(2026, 11, 5));
    once('動画', 980, 'B', nov);
    mails([('A', 3000, DateTime(2026, 12, 10), bank)]);
    method('動画', 'A');
    draw('A（予定）');
    mails([('A', 3000, DateTime(2026, 12, 10), bank), ('A', 980, DateTime(2026, 12, 10), bank)]);
    for (final to in ['', 'B', 'A']) {
      method('動画', to);
      expect(a.effectiveBalance, 99020, reason: to);
      expect(ends().first, 96020, reason: to);
      expect([for (final d in a.pendingDraws) d.amount], [3000], reason: to);
    }
  });

  // A の 12/10 は 1,000 の利用と、あとから直した動画 1,500 の 2 件。確定 900（値引きされた利用）を引いた（残高 99,100）。待ちは動画の 1,500。
  // そのあと利用の方を 3,000 に直しても（消して入れ直す）、引いた 900 は利用の方の請求のまま。動画はまだ
  test('引いた確定が、あとで中身が変わったせいで、もう 1 件の確定とみなされない', () {
    a.setCardPaymentDay('A', 10);
    a.setCardPaymentDay('B', 10);
    a.addPayment(cardName: 'A', amount: 1000, date: DateTime(2026, 11, 5));
    once('動画', 1500, 'B', nov);
    mails([('A', 1000, DateTime(2026, 12, 10), bank)]);
    method('動画', 'A');
    mails([]);
    mails([('A', 900, DateTime(2026, 12, 10), bank)]);
    final d = a.pendingDraws.singleWhere((d) => d.amount == 900);
    expect(a.applyDraw(d.id, 900), isTrue);
    expect([for (final d in a.pendingDraws) d.amount], [1500]);
    a.addPayment(cardName: 'A', amount: 3000, date: DateTime(2026, 11, 6));
    expect([for (final d in a.pendingDraws) d.amount], [1500]);
    expect(a.effectiveBalance, 99100);
    expect(ends().first, 97600);
  });

  // A（10 日払い）: 11/12 の利用 3,000 ＋定期 980 ＝ 3,980。12/10 の確定は 10,000（通知の来ない利用が 6,020 ある）。
  // 中身の分からない確定なので、定期もこの 10,000 に入っているとみなす。デビットに直して戻しても、10,000 だけを聞く: 月末 90,000
  test('額の合わない確定の月は、デビットに直して戻しても、定期を別に聞かない', () {
    a.setCardPaymentDay('A', 10);
    once('動画', 980, 'A', nov);
    mails([('A', 3000, DateTime(2026, 11, 12), usage), ('A', 10000, DateTime(2026, 12, 10), bank)]);
    expect(view(), '100000 [90000, 90000, 90000] A10000@12/10');
    expect(a.cardRepository.setCardType('A', CardType.debit), isTrue);
    expect(a.effectiveBalance, 100000);
    expect(a.cardRepository.setCardType('A', CardType.credit), isTrue);
    expect(view(), '100000 [90000, 90000, 90000] A10000@12/10');
  });

  // 三井OLIVE（28 日払い）1,500 を、見込みで引いた（98,500）。そのあと、Amazonマスター 21,000 と合わせた確定 22,500 が届いた → 残り 21,000 を聞く。
  // 定期 980 を三井OLIVE に直すと、引いた請求には入っていないので、2 件目として聞く。確定の残り 21,000 は、そのまま。
  // 月末 = 98,500 − 21,000 − 980 = 76,520
  test('一部だけ引いてある三井住友の確定は、2 件目の請求ができても、残りが消えない', () {
    at(DateTime(2026, 12, 29, 10));
    a.addPayment(cardName: '三井OLIVE', amount: 1500, date: DateTime(2026, 11, 5));
    a.addPayment(cardName: 'Amazonマスター', amount: 21000, date: DateTime(2026, 11, 6));
    once('動画', 980, '', nov);
    draw('三井OLIVE（予定）');
    mails([('三井OLIVE', 22500, DateTime(2026, 12, 28), bank)]);
    expect([for (final d in a.pendingDraws) d.amount]..sort(), [980, 21000]);
    method('動画', '三井OLIVE');
    expect([for (final d in a.pendingDraws) d.amount]..sort(), [980, 21000]);
    expect(a.effectiveBalance, 98500);
    expect(ends().first, 76520);
  });

  // A（10 日払い）: 11/12 の利用 3,000 ＋定期 980 ＝ 12/10 の確定 3,980。ぴったり合うので、どちらもこの確定で払う: 100,000 − 3,980 ＝ 96,020。
  // そのあとで 11 月の中身が増減しても（確定の額は変わらない）、支払い方を直した定期 980 を、もう一度は聞かない
  group('確定の額とぴったり合っていた請求の中身が、あとから増減しても、残りは払ったまま:', () {
    final mail = [('A', 3000, DateTime(2026, 11, 12), usage), ('A', 3980, DateTime(2026, 12, 10), bank)];
    String seen() => '残高 ${a.effectiveBalance} / 月末 ${a.thisMonthBalance} / 待ち ${[for (final d in a.pendingDraws) d.amount]}';
    setUp(() {
      a.setCardPaymentDay('A', 10);
      a.setCardPaymentDay('B', 10);
      once('動画', 980, 'A', nov);
      mails(mail);
      expect(seen(), '残高 100000 / 月末 96020 / 待ち [3980]');
    });
    Payment buy() => a.payments.singleWhere((p) => p.amount == 3000);
    final changes = <String, void Function()>{
      '手入力を足す': () => a.addPayment(cardName: 'A', amount: 500, date: DateTime(2026, 11, 20)),
      '通知が遅れて届く': () => mails([...mail, ('A', 500, DateTime(2026, 11, 20), usage)]),
      '通知がなくなる': () => mails([mail.last]),
      '利用を消す': () => a.removePayment(buy().id),
      '利用を分割にする': () => a.convertPaymentToInstallment(buy().id, 3),
      '利用を分割にして、消す': () {
        a.convertPaymentToInstallment(buy().id, 3);
        a.removeInstallment(a.installments.single.id);
      },
      '定期を足す': () => once('音楽', 700, 'A', nov),
      '分割を足す': () => a.addInstallment(name: '服', cardName: 'A', totalAmount: 3000, count: 3, startDate: DateTime(2026, 11, 3)),
      'カード払いのローンを足す': () => a.addLoan(name: '車', principal: 5000, totalCount: 5, startMonth: nov, method: 'A'),
    };
    for (final MapEntry(key: name, value: change) in changes.entries) {
      for (final to in ['', 'B']) {
        test('$name → 定期を${to.isEmpty ? '口座振替' : to}に直す', () {
          change();
          expect(seen(), '残高 100000 / 月末 96020 / 待ち [3980]');
          method('動画', to);
          expect(seen(), '残高 100000 / 月末 96020 / 待ち [3980]');
        });
      }
    }

    test('払った利用を分割にしてから、分割のカードを直しても、初回をもう一度は聞かない', () {
      a.convertPaymentToInstallment(buy().id, 3);
      a.editInstallment(a.installments.single.id, count: 3, cardName: 'B');
      expect(seen(), '残高 100000 / 月末 96020 / 待ち [3980]');
    });
  });
}
