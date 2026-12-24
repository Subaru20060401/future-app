// 💡 性質のテスト: 確認待ち（引き落とし・給料・予定入金）を予想どおりの額・日付で処理しても、月末の見込みは 1 円も変わらない。
//   変わるなら、予想・確認待ち・残高のどれかが、同じお金を 2 回数えているか、数え忘れている。
//   乱数で作った架空の家計データで、順番を変えて全部処理する（2026-12-24。これで「同じ請求の月に確定が 2 通」の二重を見つけた）。
//   💡 3 件ずつに分けてある（CI は手元の 4 倍ほど遅く、1 つのテストが 30 秒を超えると打ち切られる）。
@Timeout(Duration(minutes: 5)) // 乱数の家計をたくさん計算する。遅い端末（Windows で並列など）では既定の 30 秒に収まらない
library;

import 'dart:convert';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';

import 'support/household_harness.dart';
import 'support/random_household.dart';
import 'support/test_app.dart';

DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);

/// 種 [seed] の家計データを、「しばらく前に残高を書いたきり、何も処理していない」状態にする
Future<(HouseholdHarness, DateTime wrote)> _untouched(int seed) async {
  final src = await randomHousehold(seed);
  final now = src.clockNow();
  final wrote = now.subtract(Duration(days: 20 + seed * 37 % 180)); // 3 分の 2 は、確認待ちの 62 日より前
  final m = jsonDecode(src.exportJson()) as Map<String, dynamic>;
  m['balanceUpdatedAt'] = m['balanceEnteredAt'] = wrote.toIso8601String();
  for (final k in ['handledDrawIds', 'paidPlannedExpenseKeys', 'paidSalaryKeys', 'salaryReceipts']) {
    expect(m[k], isA<List<dynamic>>(), reason: '$k の形が変わった');
    m[k] = <dynamic>[];
  }
  m['salaryPaidThroughMonth'] = '2025-12-01T00:00:00.000'; // 記録を付け始める前（この月まで受け取り済みとみなす）は、対象にしない
  final app = await fixedApp(now);
  await app.importJson(jsonEncode(m));
  return (app, _day(wrote));
}

void main() {
  for (var from = 0; from < 60; from += 3) {
    test('確認待ちを全部処理しても、月末の見込みは変わらない（種 $from〜${from + 2}）', () async {
      var handled = 0;
      for (var seed = from; seed < from + 3; seed++) {
        final (app, wrote) = await _untouched(seed);
        List<int> ends() => [for (final m in app.forecastMonths(count: 4)) m.end];
        final before = ends();

        // 残高を書いた日までのものは、残高に入っている（引かずに「確認した」）
        // 💡 PayPay からの入金は、銀行の入金のお知らせが来たときに受け取る（確認待ちには出ない）。
        //   来ないうちに残高が動くと見込みから外れる（聞く画面が無いので、残さない。少なく見える側）
        final waiting = app.pendingTransfers
            .where((t) => _day(t.scheduledDate).isAfter(wrote) && !_day(t.scheduledDate).isAfter(_day(app.clockNow())))
            .fold(0, (s, t) => s + t.amount);
        // 1 件ずつ、処理するたびに確かめる（途中でも変わらない。⚠️ 以前は、1 件処理しただけで残りが見込みから外れていた）
        var moved = false;
        void same(String what) => expect([for (final e in ends()) e + (moved ? waiting : 0)], before, reason: '種 $seed: $what のあと');

        for (final d in [...app.pendingDraws]..shuffle(Random(seed))) {
          if (_day(d.date).isAfter(wrote)) {
            app.applyDraw(d.id, d.amount);
            moved = true;
            handled++;
          } else {
            app.skipDraw(d.id);
          }
          same('${d.label} ${d.amount}');
        }
        for (final s in [...app.dueSalaries]) {
          if (!_day(s.payday.date).isAfter(wrote)) continue;
          app.receiveSalary(s.payday.workplace.id, s.payday.date, s.amount);
          moved = true;
          same('給料 ${s.payday.date}');
        }
        for (final i in [...app.duePlannedIncomes]) {
          if (!_day(i.date).isAfter(wrote)) continue;
          app.receivePlannedIncome(i.income.id, i.income.amount, i.date);
          moved = true;
          same('予定入金 ${i.date}');
        }
        expect(app.pendingDraws, isEmpty, reason: '種 $seed: 処理し終えた');
        // ⚠️ 聞いたものを全部処理したのに、今日までの日付の行が見込みに残っていたら、その行はどこでも聞いていない（残高を動かしても
        //   ずっと残り、入金・引き落としを手で足すと二重になる）。聞く画面が無い PayPay の出金だけは別の決まり（下のテスト）
        final today = _day(app.clockNow());
        expect([
          for (final l in app.forecastMonths().first.lines)
            if (!_day(l.date).isAfter(today) && !l.key.startsWith('paypay:')) '${l.key} ${l.amount} ${l.date}',
        ], isEmpty, reason: '種 $seed: 今日までの行は、全部どこかで聞いている');
      }
      expect(handled, greaterThan(3), reason: '確かめた引き落としが少なすぎる（データの作り方が変わった）');
    });
  }

  // ⚠️ 残高を一度も入力していないときも同じ。以前は、1 件引いただけで残りが見込みから全部消えた（2026-12-24。GPT 最終レビューの F4）
  for (var from = 0; from < 40; from += 5) {
    test('残高を一度も入力していなくても、確認待ちの処理と日付の進みでは、月末の見込みは変わらない（種 $from〜${from + 4}）', () async {
      var handled = 0;
      for (var seed = from; seed < from + 5; seed++) {
        var (src, _) = await _untouched(seed);
        var now = src.clockNow();
        final m = jsonDecode(src.exportJson()) as Map<String, dynamic>;
        m['balanceUpdatedAt'] = m['balanceEnteredAt'] = m['balanceStartedAt'] = null;
        m['paypayTransfers'] = <dynamic>[]; // 聞く画面が無い入金は、別の決まり（下のテスト）
        (m['installments'] as List).removeWhere((i) => (i as Map)['startDate'] == null); // 以前の分割は「今月だけ」に数える
        final app = await clockApp(() => now);
        await app.importJson(jsonEncode(m));
        List<int> ends(int count) => [for (final m in app.forecastMonths(count: count)) m.end];
        final before = ends(4), first = DateTime(now.year, now.month);

        for (final (i, d) in ([...app.pendingDraws]..shuffle(Random(seed))).indexed) {
          if (i.isOdd && handled > 0) continue; // 半分は処理しないまま残す
          // 先月までのものは、どこから数えるかが無いので見込みに入っていない（引けば、その分だけ減る）
          d.date.isBefore(first) ? app.skipDraw(d.id) : app.applyDraw(d.id, d.amount);
          if (!d.date.isBefore(first)) handled++;
          expect(ends(4), before, reason: '種 $seed: ${d.label} ${d.amount} のあと');
        }
        expect(app.session.calc.balanceWrittenAt, isNull);
        if (app.store.state.balanceStartedAt == null) continue; // 残高をまだ動かしていない
        now = DateTime(now.year, now.month + 1, 3, 9);
        app.store.debugBumpRevision();
        expect(ends(3), before.sublist(1), reason: '種 $seed: 月が変わったあと');
      }
      expect(handled, greaterThan(1), reason: '確かめた引き落としが少なすぎる（データの作り方が変わった）');
    });
  }

  // 手計算: 12/1 に残高 200,000 を書き、12/10 の引き落とし 50,000 と 30,000 はまだ処理していない。月末は 120,000
  group('まだ処理していない引き落としがあるまま、ほかの操作で残高を動かす', () {
    Future<HouseholdHarness> start() async {
      var now = DateTime(2026, 12, 1, 9);
      final a = await clockApp(() => now);
      a.cardPaymentDays.addAll({'A': 10, 'B': 10});
      a.balanceRepository.updateBalance(200000);
      a.payments.addAll([usage('A', 50000, DateTime(2026, 11, 5, 9)), usage('B', 30000, DateTime(2026, 11, 5, 9))]);
      now = DateTime(2026, 12, 18, 10);
      expect(a.thisMonthBalance, 120000);
      return a;
    }

    void check(String name, void Function(HouseholdHarness) act, int end) => test(name, () async {
          final a = await start();
          act(a);
          expect(a.thisMonthBalance, end);
          expect(a.pendingDraws.map((d) => d.amount).toSet().intersection({50000, 30000}), isNotEmpty, reason: '確認待ちは残っている');
        });

    check('ATM で 10,000 引き出す', (a) => a.addWithdrawal(date: DateTime(2026, 12, 18), amount: 10000), 110000);
    check('手で 10,000 引く', (a) => a.subtractFromBalance(10000), 110000);
    check('10,000 入金する', (a) => a.addDeposit(10000), 130000);
    check('片方の引き落とし 30,000 だけ引く', (a) => a.applyDraw(a.pendingDraws.firstWhere((d) => d.amount == 30000).id, 30000), 120000);
    check('片方を引いてから取り消す', (a) {
      a.applyDraw(a.pendingDraws.firstWhere((d) => d.amount == 30000).id, 30000);
      a.undoBalanceEntry(a.balanceHistory.first.id);
    }, 120000);
    check('予定支出 5,000 を足して、払って引く', (a) {
      a.addPlannedExpense(title: '本', amount: 5000, date: DateTime(2026, 12, 18));
      a.applyDraw(a.pendingDraws.firstWhere((d) => d.amount == 5000).id, 5000);
    }, 115000);

    test('操作のあとに届いた、操作より前のデビットの利用も引く', () async {
      final a = await start();
      a.subtractFromBalance(10000); // 12/18
      a.payments.add(usage('三菱UFJデビット', 3000, DateTime(2026, 12, 17, 15))); // 12/17 に使い、お知らせはあとから届いた
      expect(a.effectiveBalance, 187000, reason: '200,000 − 10,000 − 3,000');
      a.subtractFromBalance(1000); // ここで残高に畳み込む。二度は引かない
      expect(a.currentBalance, 186000);
      expect(a.effectiveBalance, 186000);
    });

    // 💡 聞く画面が無い PayPay の出金だけは、予定日を過ぎて残高が動いたら、もう入っているとみなして外す（残高を書き直すまで
    //   多く見えたままにしない）。外れた理由は「なくなった」ではなく、残高の変化として扱う
    test('予定日を過ぎた PayPay の出金は、残高が動いたら見込みから外す', () async {
      final a = await start();
      a.paypayTransfers.add(PayPayTransfer(
          id: 't', amount: 7000, acceptedAt: DateTime(2026, 12, 14), scheduledDate: DateTime(2026, 12, 16), bank: 'テスト銀行'));
      expect(a.thisMonthBalance, 127000);
      final before = a.forecastRecord();
      a.subtractFromBalance(1);
      expect(a.thisMonthBalance, 119999);
      final change = a.changeSince(before, DateTime(2026, 12))!;
      expect(change.amount, -7001);
      expect([for (final r in change.reasons) (r.kind.name, r.amount)], [('balance', -7001)]);
    });

    // 💡 勤務先を 1 つも登録していないと、給料を受け取ったかを聞く画面が出ない（勤務先ごとに聞くので）。PayPay と同じく、
    //   給料日を過ぎて残高が動いたら外す。残すと、入金を手で足したあとも、同じ給料をもう一度足して見せる
    test('勤務先を登録していないときの給料は、給料日を過ぎて残高が動いたら見込みから外す', () async {
      var t = DateTime(2026, 12, 1, 9);
      final a = await clockApp(() => t);
      a.updateBalance(100000);
      // 11/10 に 8 時間 × 1,000 円 = 8,000 円。12/25 に入る
      a.shifts['2026-11-10'] = [
        ShiftData(workplace: 'バイト', hourlyWage: 1000, start: DateTime(2026, 11, 10, 9), end: DateTime(2026, 11, 10, 17)),
      ];
      expect(a.workplaces, isEmpty);
      expect(a.thisMonthBalance, 108000);
      t = DateTime(2026, 12, 26, 9);
      expect(a.thisMonthBalance, 108000); // まだ入金を足していない
      final before = a.forecastRecord();
      a.addDeposit(8000);
      expect((a.currentBalance, a.thisMonthBalance), (108000, 108000));
      expect(a.changeSince(before, DateTime(2026, 12))?.amount ?? 0, 0);
      a.subtractFromBalance(1000);
      expect(a.thisMonthBalance, 107000);
      final change = a.changeSince(before, DateTime(2026, 12))!;
      expect([for (final r in change.reasons) (r.kind.name, r.amount)], [('balance', -1000)]);
    });

    test('予定日を過ぎた予定支出を、残高を動かしたあとに消したら、理由は「なくなった」', () async {
      final a = await start();
      a.plannedExpenses.add(PlannedExpense(id: 'p', title: '本', amount: 5000, date: DateTime(2026, 12, 15)));
      a.subtractFromBalance(1);
      expect(a.thisMonthBalance, 114999);
      final before = a.forecastRecord();
      a.removePlannedExpense('p');
      final change = a.changeSince(before, DateTime(2026, 12))!;
      expect((change.amount, change.reasons.single.kind.name, change.reasons.single.label), (5000, 'removed', '本'));
    });

    test('残高を書いた時刻の無い以前のデータでも、動かしたときに起点を残す', () async {
      final a = await start();
      a.balanceEnteredAt = null; // 2026-11-20 より前の版の形（balanceUpdatedAt だけ）
      a.subtractFromBalance(10000);
      a.addDeposit(3000);
      expect(a.thisMonthBalance, 113000);
      expect(a.pendingDraws.map((d) => d.amount).toSet(), {50000, 30000});
    });

    test('残高を書き直したら、その日までのものは引かない', () async {
      final a = await start();
      a.updateBalance(120000); // 通帳の値（80,000 はもう落ちている）
      expect(a.thisMonthBalance, 120000);
    });
  });
}
