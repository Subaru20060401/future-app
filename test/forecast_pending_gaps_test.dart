// 💡 予想・確認待ち・残高の 3 つが食い違う場面（Phase 7 の独立レビューで見つかったもの。2026-12-24）。
//   どれも画面は壊れず、金額だけが静かに間違う。期待値はコメントの手計算から書いている。
import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/domain/pending/draw_ids.dart';
import 'package:my_counter_app/ui/features/planned/view_models/planned_expenses_view_model.dart';
import 'package:my_counter_app/ui/features/planned/view_models/planned_incomes_view_model.dart';

import 'support/household_harness.dart';
import 'support/test_app.dart';

/// 今月末・来月末・翌々月末（空白区切り）
String _ends(HouseholdHarness a) => a.forecastMonths().map((m) => m.end).join(' ');
int _end(HouseholdHarness a) => a.forecastMonths().first.end;

/// 確認待ちの引き落とし（「、」区切り）
String _pending(HouseholdHarness a) =>
    a.pendingDraws.map((d) => '${d.label} ${d.amount} ${d.date.month}/${d.date.day}').join('、');

void main() {
  late DateTime now;
  setUp(() => now = DateTime(2026, 12, 1, 9));

  group('見込みで処理したあとに、銀行の確定メールが遅れて届いた', () {
    // 楽天カード（毎月 10 日）の 11/5 の利用 10,000。残高 100,000 は 12/1 に入力 → 12/10 の引き落としで 90,000
    Future<HouseholdHarness> rakuten() async {
      final a = await clockApp(() => now);
      a.cardPaymentDays['楽天カード'] = 10;
      a.payments.add(usage('楽天カード', 10000, DateTime(2026, 11, 5)));
      a.balanceRepository.updateBalance(100000);
      now = DateTime(2026, 12, 12, 10);
      expect(_pending(a), '楽天カード（予定） 10000 12/10');
      return a;
    }

    test('カード: 引いたものは、もう出さない（まとめて引くでも、もう一度引かない）', () async {
      final a = await rakuten();
      a.applyDraw(a.pendingDraws.single.id, 10000);
      expect((a.currentBalance, _ends(a)), (90000, '90000 90000 90000'));
      a.payments.add(bank('楽天カード', 10000, DateTime(2026, 12, 10)));
      expect(_pending(a), '');
      a.applyLikelyNotIncludedDraws();
      expect((a.currentBalance, _ends(a)), (90000, '90000 90000 90000'));
    });

    test('カード: 「確認した」（残高に入っている）ものも、もう出さない', () async {
      final a = await rakuten();
      a.skipDraw(a.pendingDraws.single.id);
      expect((a.currentBalance, _ends(a)), (100000, '100000 100000 100000'));
      a.payments.add(bank('楽天カード', 10000, DateTime(2026, 12, 10)));
      expect((_pending(a), _ends(a)), ('', '100000 100000 100000'));
    });

    test('別の月・別のカードの確定は、いままでどおり出す', () async {
      final a = await rakuten();
      a.cardPaymentDays['三菱カード'] = 10;
      a.applyDraw(a.pendingDraws.single.id, 10000);
      a.payments
        ..add(bank('三菱カード', 3000, DateTime(2026, 12, 10)))
        ..add(bank('楽天カード', 7000, DateTime(2026, 11, 10)));
      expect(_pending(a), '楽天カード 7000 11/10、三菱カード 3000 12/10');
    });

    // 口座払いのローン 10,000/月（10 日）を、請求元の名前「ジャックス」につないである。
    //   残高 100,000 は 12/1 に入力。12/10・1/12（1/10 は日曜、1/11 は成人の日）・2/10 に 10,000 ずつ落ちる
    Future<HouseholdHarness> jaccs() async {
      final a = await clockApp(() => now);
      a.commitmentRepository
          .addLoan(name: 'バイク', principal: 240000, totalCount: 24, startMonth: DateTime(2026, 11), payDay: 10);
      a.loans[0] = a.loans.single.copyWith(bankBillingNames: ['ジャックス']);
      a.balanceRepository.updateBalance(100000);
      expect(_ends(a), '90000 80000 70000');
      now = DateTime(2026, 12, 12, 10);
      expect(_pending(a), 'バイク（返済） 10000 12/10');
      return a;
    }

    test('ローン: 「確認した」あとに確定が届いても、予想でもう一度引かない', () async {
      final a = await jaccs();
      a.skipDraw(a.pendingDraws.single.id);
      expect(_ends(a), '100000 90000 80000');
      a.payments.add(bank('ジャックス', 10000, DateTime(2026, 12, 10)));
      expect((_pending(a), _ends(a)), ('', '100000 90000 80000'));
    });

    test('ローン: 引いたあとに確定が届いても、もう一度引かない', () async {
      final a = await jaccs();
      a.applyDraw(a.pendingDraws.single.id, 10000);
      a.payments.add(bank('ジャックス', 10000, DateTime(2026, 12, 10)));
      a.applyLikelyNotIncludedDraws();
      expect((a.currentBalance, _pending(a), _ends(a)), (90000, '', '90000 80000 70000'));
    });

    test('ローンを処理していなければ、確定の方を 1 回だけ引く', () async {
      final a = await jaccs();
      a.payments.add(bank('ジャックス', 10000, DateTime(2026, 12, 10)));
      expect((_pending(a), _ends(a)), ('ジャックス 10000 12/10', '90000 80000 70000'));
      a.applyLikelyNotIncludedDraws();
      expect((a.currentBalance, _pending(a), _ends(a)), (90000, '', '90000 80000 70000'));
    });

    // 頭金 50,000 も口座から 12/10 に落ちる。確定は頭金と月々を合わせた 60,000 の 1 通
    test('頭金と月々が 1 通の確定で来たら、処理していない方だけが残る', () async {
      Future<HouseholdHarness> open() async {
        now = DateTime(2026, 12, 1, 9);
        final a = await clockApp(() => now);
        a.commitmentRepository
            .addLoan(name: 'バイク', principal: 240000, totalCount: 24, startMonth: DateTime(2026, 11), payDay: 10);
        a.loans[0] = a.loans.single.copyWith(
            bankBillingNames: ['ジャックス'], downPayment: 50000, downPaymentDate: DateTime(2026, 12, 10), downPaymentMethod: '');
        a.balanceRepository.updateBalance(100000);
        now = DateTime(2026, 12, 12, 10);
        return a;
      }

      for (final (skipped, rest) in [
        (['loan'], 50000),
        (['down'], 10000),
        (['loan', 'down'], 0),
        (const <String>[], 60000),
      ]) {
        final a = await open();
        expect(_end(a), 40000, reason: '100,000 − 50,000 − 10,000');
        for (final kind in skipped) {
          a.skipDraw(a.pendingDraws.singleWhere((d) => d.id.startsWith('$kind:')).id);
        }
        expect(_end(a), 100000 - rest, reason: '$skipped メールの前');
        a.payments.add(bank('ジャックス', 60000, DateTime(2026, 12, 10)));
        expect(_end(a), 100000 - rest, reason: '$skipped メールの後');
        expect(_pending(a), rest == 0 ? '' : 'ジャックス $rest 12/10', reason: '$skipped');
        a.applyLikelyNotIncludedDraws();
        expect((a.currentBalance, _end(a), _pending(a)), (100000 - rest, 100000 - rest, ''));
      }
    });

    // 月々 10,000（12/10）だけの確定が届いた。頭金は入っていないので、別に落ちるものとして残す
    for (final (name, down, day, rest) in [
      ('同じ日でも、額が頭金に届かなければ', 50000, 10, 40000), // 100,000 − 10,000 − 50,000
      ('額が頭金以上でも、日が違えば', 5000, 25, 85000), // 100,000 − 10,000 − 5,000
    ]) {
      test('月々だけの確定に、頭金を含めない（$name）', () async {
        final a = await clockApp(() => now);
        a.commitmentRepository
            .addLoan(name: 'バイク', principal: 240000, totalCount: 24, startMonth: DateTime(2026, 11), payDay: 10);
        a.loans[0] = a.loans.single.copyWith(
            bankBillingNames: ['ジャックス'],
            downPayment: down,
            downPaymentDate: DateTime(2026, 12, day),
            downPaymentMethod: '');
        a.balanceRepository.updateBalance(100000);
        a.payments.add(bank('ジャックス', 10000, DateTime(2026, 12, 10)));
        expect(_end(a), rest);
        now = DateTime(2026, 12, 26, 10);
        expect(_end(a), rest);
        expect(a.pendingDraws.map((d) => d.amount).toList()..sort(), [10000, down]..sort());
        a.applyLikelyNotIncludedDraws();
        expect((a.currentBalance, _end(a), _pending(a)), (rest, rest, ''));
      });
    }
  });

  group('締め日が月末以外の Amazonマスター', () {
    // OLIVE の確定 50,000（1/12）には Amazon の 10,000 が入っている。残高 100,000（12/20 に入力）→ 1 月末は 50,000
    for (final closing in [31, 15]) {
      test('OLIVE の確定に含まれる分を、もう一度引かない（$closing 日締め）', () async {
        now = DateTime(2027, 1, 13, 10);
        final a = await clockApp(() => now);
        a.cardPaymentDays
          ..['三井OLIVE'] = 10
          ..['Amazonマスター'] = 10;
        a.cardClosingDays
          ..['三井OLIVE'] = closing
          ..['Amazonマスター'] = closing;
        a.currentBalance = 100000;
        a.balanceUpdatedAt = DateTime(2026, 12, 20, 9);
        a.payments
          ..add(bank('三井OLIVE', 50000, DateTime(2027, 1, 12)))
          ..add(usage('Amazonマスター', 10000, DateTime(2026, 12, 5)));
        expect(_end(a), 50000);
        expect(_pending(a), '三井OLIVE 50000 1/12');
        final day = DateTime(2027, 1, 12);
        final forecast = a.session.calc.forecast;
        final cards = {for (final e in forecast.cardPaymentSummaryOnDay(day)) e.cardName: e.amount};
        expect((cards['三井OLIVE'], cards['Amazonマスター']), (50000, 0));
        expect(forecast.cardBillDetailOnDay('Amazonマスター', day), isEmpty, reason: '合計 0 のカードに明細を並べない');
      });
    }

    test('OLIVE が確定していない月は、いままでどおり Amazon を別に引く', () async {
      now = DateTime(2026, 12, 20, 10);
      final a = await clockApp(() => now);
      a.cardPaymentDays['Amazonマスター'] = 10;
      a.cardClosingDays['Amazonマスター'] = 15;
      a.balanceRepository.updateBalance(100000);
      a.payments.add(usage('Amazonマスター', 10000, DateTime(2026, 12, 5)));
      expect(_ends(a), '100000 90000 90000');
    });
  });

  group('引き落とし日を設定していないカード', () {
    // 予想は 27 日（12/27 は日曜 → 12/28）に引く。「その他」の 11/5 の利用 4,000、残高 100,000 は 12/20 に入力
    Future<HouseholdHarness> other() async {
      now = DateTime(2026, 12, 20, 9);
      final a = await clockApp(() => now);
      a.payments.add(usage('その他', 4000, DateTime(2026, 11, 5)));
      a.balanceRepository.updateBalance(100000);
      now = DateTime(2026, 12, 29, 9);
      return a;
    }

    test('日付が過ぎたら確認待ちに出し、入金の前にも知らせる', () async {
      final a = await other();
      expect(_ends(a), '96000 96000 96000');
      expect(_pending(a), 'その他（予定） 4000 12/28');
      expect(a.drawsAtRiskOnSnapshotAdvance, hasLength(1));
      a.applyDraw(a.pendingDraws.single.id, 4000);
      a.addDeposit(1000);
      expect((a.currentBalance, _ends(a), _pending(a)), (97000, '97000 97000 97000', ''));
    });

    test('「確認した」なら、予想からも外れる', () async {
      final a = await other();
      a.skipDraw(a.pendingDraws.single.id);
      expect((_ends(a), _pending(a)), ('100000 100000 100000', ''));
    });

    test('カードを決めていない分割払いも同じ', () async {
      now = DateTime(2026, 12, 20, 9);
      final a = await clockApp(() => now);
      a.installments.add(Installment(
          id: 'i', name: '家具', cardName: '', totalAmount: 30000, installmentCount: 10, remainingMonths: 10,
          monthlyAmount: 3000, startDate: DateTime(2026, 11, 5)));
      a.balanceRepository.updateBalance(100000);
      now = DateTime(2026, 12, 29, 9);
      // 12/28・1/27 に 3,000 ずつ（2/27 は土曜 → 3/1 なので、2 月末には入らない）
      expect(_ends(a), '97000 94000 94000');
      expect(_pending(a), '分割払い（カード未設定）（予定） 3000 12/28');
      a.applyDraw(a.pendingDraws.single.id, 3000);
      expect((a.currentBalance, _ends(a), _pending(a)), (97000, '97000 94000 94000', ''));
    });

    test('口座の引き落としではないもの（デビット・ATM・ポイント）は出さない', () async {
      now = DateTime(2026, 12, 20, 9);
      final a = await clockApp(() => now);
      a.payments
        ..add(usage('三井デビット', 500, DateTime(2026, 11, 5)))
        ..add(usage('Vポイントペイ', 500, DateTime(2026, 11, 5)));
      a.withdrawals.add(Withdrawal(id: 'w', amount: 5000, date: DateTime(2026, 11, 5)));
      now = DateTime(2026, 12, 29, 9);
      expect(_pending(a), '');
    });
  });

  group('予定の日付に時刻が付いている（以前の版が、最初から入っている「今日」のまま保存すると付いた）', () {
    // 残高 1,000 は 12/19 に入力。今日 12/20 に入金 5,000・支出 3,000。同じ日は出金が先 → いちばん少ないのは −2,000
    for (final time in [DateTime(2026, 12, 20), DateTime(2026, 12, 20, 14, 30)]) {
      test('$time の予定支出', () async {
        now = DateTime(2026, 12, 20, 14, 30);
        final a = await clockApp(() => now);
        a.currentBalance = 1000;
        a.balanceUpdatedAt = DateTime(2026, 12, 19, 9);
        a.plannedIncomes.add(PlannedIncome(id: 'i', title: '入金', amount: 5000, date: DateTime(2026, 12, 20)));
        a.plannedExpenses.add(PlannedExpense(id: 'e', title: '支出', amount: 3000, date: time));
        final f = a.session.calc.forecast;
        expect(f.lowestBalanceAhead(), (date: DateTime(2026, 12, 20), balance: -2000));
        expect([for (final d in f.shortfallDaysAhead()) d.balance], [-2000]);
        expect(_pending(a), '支出（予定支出） 3000 12/20');
        // その日の 18 時に残高を書き直した → 今日の分は、もう残高に入っている
        a.balanceUpdatedAt = DateTime(2026, 12, 20, 18);
        expect(_end(a), 1000);
      });

      test('$time の予定入金', () async {
        now = DateTime(2026, 12, 20, 14, 30);
        final a = await clockApp(() => now);
        a.currentBalance = 1000;
        a.balanceUpdatedAt = DateTime(2026, 12, 19, 9);
        a.plannedIncomes.add(PlannedIncome(id: 'i', title: '入金', amount: 5000, date: time));
        expect([for (final e in a.duePlannedIncomes) e.date], [DateTime(2026, 12, 20)]);
        a.balanceUpdatedAt = DateTime(2026, 12, 20, 18);
        expect(_end(a), 1000);
      });
    }

    test('残高に入っているかは、日付だけで比べる（ローンの頭金・メールの日付に時刻が付いていても同じ）', () async {
      now = DateTime(2026, 12, 20, 14, 30);
      final a = await clockApp(() => now);
      a.balanceUpdatedAt = DateTime(2026, 12, 20, 9);
      final f = a.session.calc.forecast;
      expect(f.forecastInclude(DateTime(2026, 12, 20, 23, 59)), isFalse, reason: '同じ日は入っている');
      expect(f.forecastInclude(DateTime(2026, 12, 21)), isTrue);
    });

    test('画面の最初の日付のまま保存しても、時刻は付かない', () async {
      now = DateTime(2026, 12, 20, 14, 30);
      final a = await clockApp(() => now);
      final c = containerFor(a);
      addTearDown(c.dispose);
      final out = c.read(plannedExpensesViewModelProvider), income = c.read(plannedIncomesViewModelProvider);
      c.read(plannedExpensesViewModelProvider.notifier).save(null, title: '支出', amountText: '3000', date: out.today, monthly: false);
      c.read(plannedIncomesViewModelProvider.notifier).save(null, title: '入金', amountText: '5000', date: income.today, monthly: false);
      expect((a.plannedExpenses.single.date, a.plannedIncomes.single.date), (DateTime(2026, 12, 20), DateTime(2026, 12, 20)));
    });
  });

  group('残高を長く書き直していないとき（62 日より前の、まだ反映していないもの）', () {
    // 残高 100,000 は 9/1 に入力したまま、今日は 12/20。10 日払いのカードの 8〜11 月の利用 1,000 ずつが、
    //   9/10・10/13（10 日土曜・12 日スポーツの日）・11/10・12/10 に落ちた。予想は 4,000 引いている
    Future<HouseholdHarness> stale() async {
      now = DateTime(2026, 9, 1, 9);
      final a = await clockApp(() => now);
      a.cardPaymentDays['楽天カード'] = 10;
      for (var m = 8; m <= 11; m++) {
        a.payments.add(usage('楽天カード', 1000, DateTime(2026, m, 5)));
      }
      a.plannedIncomes.add(PlannedIncome(id: 'i', title: '祝い金', amount: 5000, date: DateTime(2026, 9, 20)));
      a.balanceRepository.updateBalance(100000);
      now = DateTime(2026, 12, 20, 9);
      return a;
    }

    test('予想に入っているものは、古くても確認待ちに出す', () async {
      final a = await stale();
      expect(_end(a), 101000, reason: '100,000 − 4,000 ＋ 5,000');
      expect(_pending(a),
          '楽天カード（予定） 1000 9/10、楽天カード（予定） 1000 10/13、楽天カード（予定） 1000 11/10、楽天カード（予定） 1000 12/10');
      expect([for (final e in a.duePlannedIncomes) e.income.title], ['祝い金']);
      expect(a.drawsAtRiskOnSnapshotAdvance, hasLength(4), reason: '入金の前に、先に確かめてもらう');
      // まとめて引くと、4 件とも引かれる（62 日より前の 2 件だけが、黙って消えない）
      a.applyLikelyNotIncludedDraws();
      expect((a.currentBalance, _end(a), _pending(a)), (96000, 96000, ''));
    });

    // ⚠️ 以前は、起点が「残高の基準日」だった。基準日は 1 件引くたびに今日へ進むので、残りが聞かれずに消えた
    //   （1 件目を引いたあと、確認待ちは 11/10 と 12/10 だけ。9/10・10/13 の 2,000 と祝い金 5,000 が消える）
    test('1 件ずつ処理しても、残りは最後まで聞く', () async {
      final a = await stale();
      for (var i = 0; i < 4; i++) {
        final d = a.pendingDraws.first; // 古い順
        expect(a.applyDraw(d.id, d.amount), isTrue);
      }
      final i = a.duePlannedIncomes.single;
      a.receivePlannedIncome(i.income.id, 5000, i.date);
      expect((a.currentBalance, _end(a), _pending(a)), (101000, 101000, ''));
    });

    test('ほかの入金を反映しても、残りは消えない', () async {
      final a = await stale();
      a.addDeposit(3000);
      expect(a.pendingDraws, hasLength(4));
      expect([for (final e in a.duePlannedIncomes) e.income.title], ['祝い金']);
    });

    test('給料: 1 件受け取っても、残りの給料は消えない', () async {
      // 8/10・9/10 に 10 時間ずつ（時給 1,000）→ 2 つの勤務先から 9/25・10/23（25 日は日曜）に 10,000 ずつ
      //   （＋ 残高 100,000 ＝ 120,000）
      now = DateTime(2026, 9, 1, 9);
      final a = await clockApp(() => now);
      for (final (id, month) in [('カフェ', 8), ('書店', 9)]) {
        final w = Workplace(id: id, name: id, closingDay: 31, paydayMonthOffset: 1, paydayDay: 25, wagePeriods: [WagePeriod(hourlyWage: 1000)]);
        a.session.shiftRepository.addWorkplace(w);
        addShift(a, shiftAt(w, DateTime(2026, month, 10, 9), DateTime(2026, month, 10, 19)));
      }
      a.balanceRepository.updateBalance(100000);
      now = DateTime(2027, 1, 5, 9);
      a.store.debugBumpRevision();
      for (final due in ['カフェ 9/25、書店 10/23', '書店 10/23']) {
        expect(a.dueSalaries.map((s) => '${s.payday.workplace.name} ${s.payday.date.month}/${s.payday.date.day}').join('、'), due);
        final s = a.dueSalaries.first;
        expect(a.receiveSalary(s.payday.workplace.id, s.payday.date, s.amount), isTrue);
      }
      expect((a.currentBalance, _end(a)), (120000, 120000));
    });

    test('残高を書き直したら、いままでどおり 62 日前まで', () async {
      final a = await stale();
      a.balanceRepository.updateBalance(90000);
      expect(_pending(a), '楽天カード（予定） 1000 11/10、楽天カード（予定） 1000 12/10');
      expect(a.duePlannedIncomes, isEmpty);
      expect(_end(a), 90000);
    });
  });

  group('同じ請求の月に、銀行の確定が 2 通ある', () {
    // 楽天カード（毎月 10 日）。12/3 に 4,000（名前をまとめた別のカード・再振替など）、12/10 に 10,000 が落ちる。
    //   残高 100,000 は 12/5 に入力 → 12/3 の 4,000 はもう入っている。これから落ちるのは 10,000 だけ = 90,000
    //   ⚠️ 以前は「いちばん遅い確定の日付」1 つで両方を見込みに入れ、86,000 と出ていた（公開中の版にもある）
    for (final closing in [null, 15]) {
      test('残高を書いた日までに落ちた確定は、もう一度引かない（${closing == null ? '月末' : '$closing 日'}締め）', () async {
        now = DateTime(2026, 12, 5, 9);
        final a = await clockApp(() => now);
        a.cardPaymentDays['楽天カード'] = 10;
        if (closing != null) a.cardClosingDays['楽天カード'] = closing;
        a.payments
          ..add(bank('楽天カード', 4000, DateTime(2026, 12, 3)))
          ..add(bank('楽天カード', 10000, DateTime(2026, 12, 10)));
        a.balanceRepository.updateBalance(100000);
        expect(_ends(a), '90000 90000 90000');

        // 12/10 の分を引いても、「12/3 の分は残高に入っている」と確かめても、月末は変わらない
        now = DateTime(2026, 12, 12, 9);
        for (final d in [...a.pendingDraws]) {
          d.date.day == 10 ? a.applyDraw(d.id, d.amount) : a.skipDraw(d.id);
        }
        expect((_pending(a), a.currentBalance, _ends(a)), ('', 90000, '90000 90000 90000'));
      });
    }

    test('落ちる日が違えば、それぞれの日・それぞれの月に引く', () async {
      // 月末払いカード（毎月 31 日）。10/1 に 58,490、11/2（10/31 は土曜）に 9,720。残高 100,000 は 9/20 に入力
      //   10 月末 = 100,000 − 58,490 = 41,510、11 月末 = 41,510 − 9,720 = 31,790
      //   ⚠️ 以前は合計の 68,210 を遅い方の 11/2 に置き、10 月末が 100,000 のまま多く見えていた
      now = DateTime(2026, 9, 20, 9);
      final a = await clockApp(() => now);
      a.cardPaymentDays['月末払いカード'] = 31;
      a.balanceRepository.updateBalance(100000);
      a.payments
        ..add(bank('月末払いカード', 58490, DateTime(2026, 10, 1)))
        ..add(bank('月末払いカード', 9720, DateTime(2026, 11, 2)));
      now = DateTime(2026, 10, 30, 9);
      expect(_ends(a), '41510 31790 31790');
      expect(a.cashEventsAhead().map((e) => '${e.date.month}/${e.date.day} ${e.amount}').join('、'), '10/1 -58490、11/2 -9720');

      // 10/1 の分を処理しても、月末は変わらない
      a.applyDraw(a.pendingDraws.single.id, 58490);
      expect((a.currentBalance, _ends(a)), (41510, '41510 31790 31790'));
    });
  });

  test('処理済みの ID の形は変えない（保存してある記録と一致しなくなる）', () {
    expect(cardDrawId('楽天カード', DateTime(2026, 12)), 'card:楽天カード:2026-12');
  });
}
