// ホームの ViewModel（home_view_model・home_notices_view_model・home_guides_view_model）と、
// ホームの入力ダイアログのテスト（Phase 5-6a）。
// 期待値は下のデータから手で計算した（計算式はそれぞれのテストのコメント）。データは架空。
// 💡 今日は 2026-11-10（火）10:00 に固定する。
//   暦: 11/25 水、11/27 金、12/5 土、12/25 金、12/27 日 → 12/28 月
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderListenable;
import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/app/device_settings.dart';
import '../../support/household_harness.dart';
import 'package:my_counter_app/ui/features/home/view_models/home_guides_view_model.dart';
import 'package:my_counter_app/ui/features/home/view_models/home_notices_view_model.dart';
import 'package:my_counter_app/ui/features/home/view_models/home_view_model.dart';
import 'package:my_counter_app/ui/features/home/widgets/home_cards.dart';
import 'package:my_counter_app/ui/features/home/widgets/home_guides.dart';
import 'package:my_counter_app/ui/features/home/widgets/home_screen.dart';

import '../../support/test_app.dart';

void main() {
  final today = DateTime(2026, 11, 10, 10);

  // 口座の残高 200,000（11/5 9:00 に入力）、財布 3,000。
  //   テストカード（27 日引落・月末締め）: 10/15 に 30,000 → 11/27、11/3 に 12,000 → 12/27 日曜 → 12/28
  //   テストデビット: 11/8 に 1,500（残高を入力した後のデビット → いまの残高から引く。予想の引き落としには出ない）
  //   予定支出「旅行」12/5 に 50,000
  //   給料: カフェ（翌月 25 日払い）10/6 10:00〜15:00 時給 1,000 → 5,000 を 11/25、
  //         11/2 10:00〜14:00 → 4,000 を 12/25
  void seed(HouseholdHarness a, {int balance = 200000}) {
    a.cardPaymentDays['テストカード'] = 27;
    a.currentBalance = balance;
    a.balanceUpdatedAt = DateTime(2026, 11, 5, 9);
    a.balanceEnteredAt = DateTime(2026, 11, 5, 9);
    a.walletCash = 3000;
    a.payments.addAll([
      usage('テストカード', 30000, DateTime(2026, 10, 15)),
      usage('テストカード', 12000, DateTime(2026, 11, 3)),
      usage('テストデビット', 1500, DateTime(2026, 11, 8)),
    ]);
    a.plannedExpenses.add(PlannedExpense(id: 'trip', title: '旅行', amount: 50000, date: DateTime(2026, 12, 5)));
    final w = Workplace(id: 'cafe', name: 'カフェ', paydayDay: 25, paydayMonthOffset: 1);
    a.workplaces.add(w);
    addShift(a, shiftAt(w, DateTime(2026, 10, 6, 10), DateTime(2026, 10, 6, 15)));
    addShift(a, shiftAt(w, DateTime(2026, 11, 2, 10), DateTime(2026, 11, 2, 14)));
  }

  Future<(HouseholdHarness, ProviderContainer)> setup({void Function(HouseholdHarness a)? with_, DateTime? now}) async {
    final app = await fixedApp(now ?? today);
    (with_ ?? seed)(app);
    final c = containerFor(app);
    addTearDown(c.dispose);
    return (app, c);
  }

  /// autoDispose の Provider を読む（読み終えても捨てられないように聞いておく）
  T watch<T>(ProviderContainer c, ProviderListenable<T> p) {
    c.listen<T>(p, (_, _) {});
    return c.read(p);
  }

  group('いまの残高', () {
    test('いまの残高＝入力した残高 − その後のデビット。財布は別に出す', () async {
      final (_, c) = await setup();
      final s = watch(c, balanceCardProvider);
      // 200,000 − 1,500 = 198,500
      expect(s.effectiveBalance, 198500);
      expect(s.enteredBalance, 200000);
      expect(s.debitsAfter, 1500);
      expect(s.walletCash, 3000);
      expect(s.showWallet, isTrue);
      expect(s.updatedAt, DateTime(2026, 11, 5, 9));
      // 11/5 → 11/10 は 5 日
      expect(s.daysSinceUpdate, 5);
      expect(s.stale, isFalse);
    });

    test('2 週間（14 日）以上書き直していなければ知らせる。13 日なら知らせない', () async {
      final (a13, c13) = await setup(now: DateTime(2026, 11, 18, 23, 59));
      expect(a13.balanceUpdatedAt, DateTime(2026, 11, 5, 9));
      // 11/5 → 11/18 は 13 日
      expect(watch(c13, balanceCardProvider).daysSinceUpdate, 13);
      expect(watch(c13, balanceCardProvider).stale, isFalse);
      final (_, c14) = await setup(now: DateTime(2026, 11, 19, 0, 1));
      expect(watch(c14, balanceCardProvider).daysSinceUpdate, 14);
      expect(watch(c14, balanceCardProvider).stale, isTrue);
    });

    // 引き落としの反映で基準日は進むが、残高を書き直したわけではない
    test('引き落としを反映しても、書き直していない日数は続く', () async {
      final (a, c) = await setup(now: DateTime(2026, 12, 1, 9));
      a.applyDraw(a.pendingDraws.first.id, a.pendingDraws.first.amount);
      expect(a.balanceUpdatedAt, DateTime(2026, 12, 1, 9));
      final s = watch(c, balanceCardProvider);
      expect((s.updatedAt, s.daysSinceUpdate, s.stale), (DateTime(2026, 11, 5, 9), 26, true)); // 11/5 → 12/1
    });

    test('まだ残高を入力していなければ日付も日数も無い（知らせではなく、入力の案内）', () async {
      final (_, c) = await setup(with_: (_) {});
      final s = watch(c, balanceCardProvider);
      expect(s.updatedAt, isNull);
      expect(s.daysSinceUpdate, isNull);
      expect(s.stale, isFalse);
    });

    test('財布を出さない設定（端末ごと）は、残高のカード・お金の操作の両方に届く', () async {
      final (_, c) = await setup();
      expect(watch(c, balanceCardProvider).showWallet, isTrue);
      expect(watch(c, moneyActionsProvider).showWallet, isTrue);
      await c.read(deviceSettingsProvider.notifier).setShowWalletCash(false);
      expect(c.read(balanceCardProvider).showWallet, isFalse);
      expect(c.read(moneyActionsProvider).showWallet, isFalse);
    });
  });

  group('月末の見込み', () {
    // 起点 198,500（いまの残高）
    //   11 月: +5,000（11/25 カフェ）−30,000（11/27 テストカード）→ 173,500
    //   12 月: −50,000（12/5 旅行）+4,000（12/25 カフェ）−12,000（12/28 テストカード）→ 115,500
    //    1 月: 動きなし → 115,500
    test('今月・来月・翌々月の月末と、いちばん少なくなる日', () async {
      final (_, c) = await setup();
      final s = watch(c, forecastCardProvider);
      expect(s.months, [
        MonthEnd(month: DateTime(2026, 11), end: 173500),
        MonthEnd(month: DateTime(2026, 12), end: 115500),
        MonthEnd(month: DateTime(2027, 1), end: 115500),
      ]);
      // 日付順に足すと 203,500 → 173,500 → 123,500 → 127,500 → 115,500。底は 12/28
      expect(s.low, (date: DateTime(2026, 12, 28), balance: 115500));
    });

    test('翌々月を出さない設定（端末ごと）なら 2 か月だけ', () async {
      final (_, c) = await setup();
      expect(watch(c, forecastCardProvider).months, hasLength(3));
      await c.read(deviceSettingsProvider.notifier).setShowMonthAfterNext(false);
      expect(c.read(forecastCardProvider).months.map((m) => m.end), [173500, 115500]);
    });

    test('根拠（今月）: 起点は入力した残高とその後のデビット。起点＋行の合計＝月末', () async {
      final (_, c) = await setup();
      final d = watch(c, forecastDetailProvider(0));
      expect(d.month, DateTime(2026, 11));
      expect(d.previousMonth, isNull);
      expect((d.enteredBalance, d.debitsAfter, d.start), (200000, 1500, 198500));
      expect(d.incomes, [
        (label: 'カフェ', amount: 5000, date: DateTime(2026, 11, 25), certainty: Certainty.estimated, needsReview: false),
      ]);
      expect(d.outgoes, [
        (label: 'テストカード', amount: -30000, date: DateTime(2026, 11, 27), certainty: Certainty.estimated, needsReview: false),
      ]);
      expect(d.installmentPart, 0);
      // 198,500 + 5,000 − 30,000 = 173,500
      expect(d.end, 173500);
      expect(d.start + [...d.incomes, ...d.outgoes].fold<int>(0, (s, l) => s + l.amount), d.end);
    });

    test('根拠の「うち分割払い」は、予想に出ている引き落としの分だけ（処理した請求の分は出さない）', () async {
      final (a, c) = await setup(now: DateTime(2026, 11, 27, 12));
      a.addInstallment(cardName: 'テストカード', totalAmount: 30000, count: 3, startDate: DateTime(2026, 10, 1), name: 'カメラ');
      final part = watch(c, forecastDetailProvider(0)).installmentPart;
      expect(part, 10000);
      a.applyDraw(a.pendingDraws.single.id, a.pendingDraws.single.amount);
      expect(c.read(forecastDetailProvider(0)).outgoes, isEmpty);
      expect(c.read(forecastDetailProvider(0)).installmentPart, 0);
      expect(watch(c, forecastDetailProvider(1)).installmentPart, 10000); // 来月の分はそのまま
    });

    test('根拠（来月）: 起点は前の月末の見込み。出金は日付順', () async {
      final (_, c) = await setup();
      final d = watch(c, forecastDetailProvider(1));
      expect(d.previousMonth, DateTime(2026, 11));
      expect(d.start, 173500);
      expect(d.incomes.map((l) => (l.label, l.amount, l.date)), [('カフェ', 4000, DateTime(2026, 12, 25))]);
      expect(d.outgoes.map((l) => (l.label, l.amount, l.date, l.certainty)), [
        ('旅行', -50000, DateTime(2026, 12, 5), Certainty.scheduled),
        ('テストカード', -12000, DateTime(2026, 12, 28), Certainty.estimated),
      ]);
      // 173,500 + 4,000 − 50,000 − 12,000 = 115,500
      expect(d.end, 115500);
    });

    test('収支の内訳（今月）: 月末の見込みと同じ数字', () async {
      final (_, c) = await setup();
      final f = watch(c, monthFlowProvider);
      expect((f.month, f.start, f.incomeTotal, f.outgoTotal, f.end), (DateTime(2026, 11), 198500, 5000, 30000, 173500));
      expect(f.outGroups, [(group: 'テストカード', amount: -30000)]);
      expect(f.end, watch(c, forecastCardProvider).months.first.end);
    });
  });

  group('次の引き落とし・足りない日・最低残高の内訳', () {
    test('次の引き落とし: 今日から 30 日以内（11/10〜12/9）の出金だけ。入金・12/28 は出さない', () async {
      final (_, c) = await setup();
      final rows = watch(c, upcomingDrawsProvider).rows;
      expect(rows.map((r) => (r.line.label, r.line.amount, r.line.date, r.short)), [
        ('テストカード', -30000, DateTime(2026, 11, 27), false),
        ('旅行', -50000, DateTime(2026, 12, 5), false),
      ]);
      expect(watch(c, shortfallProvider).days, isEmpty);
    });

    test('最低残高までの内訳: いまの残高から、底の日（12/28）までの入出金', () async {
      final (_, c) = await setup();
      final d = watch(c, lowPointDetailProvider)!;
      expect(d.start, 198500);
      expect(d.low, (date: DateTime(2026, 12, 28), balance: 115500));
      expect(d.events.map((e) => (e.date, e.label, e.amount)), [
        (DateTime(2026, 11, 25), 'カフェ', 5000),
        (DateTime(2026, 11, 27), 'テストカード', -30000),
        (DateTime(2026, 12, 5), '旅行', -50000),
        (DateTime(2026, 12, 25), 'カフェ', 4000),
        (DateTime(2026, 12, 28), 'テストカード', -12000),
      ]);
      // 内訳を足すと底の残高になる
      expect(d.start + d.events.fold<int>(0, (s, e) => s + e.amount), d.low.balance);
    });

    test('最低残高までの内訳: 底の日より後の入出金は入れない', () async {
      // 12/1 10:00〜15:00 のシフト → 5,000 を 1/25 に受け取る（底の 12/28 より後）
      final (_, c) = await setup(with_: (a) {
        seed(a);
        addShift(a, shiftAt(a.workplaces.single, DateTime(2026, 12, 1, 10), DateTime(2026, 12, 1, 15)));
      });
      // 1 月末は 115,500 + 5,000 = 120,500 になるが、底は 12/28 の 115,500 のまま
      expect(watch(c, forecastCardProvider).months.last.end, 120500);
      final d = watch(c, lowPointDetailProvider)!;
      expect(d.low, (date: DateTime(2026, 12, 28), balance: 115500));
      expect(d.events.map((e) => e.date).last, DateTime(2026, 12, 28));
      expect(d.events, hasLength(5));
    });

    test('最低残高までの内訳: 底の日の入金は、引き落としの後に入るので入れない（足すと底の残高になる）', () async {
      final (_, c) = await setup(with_: (a) {
        seed(a);
        a.plannedIncomes.add(PlannedIncome(id: 'pi', title: '返金', amount: 7000, date: DateTime(2026, 12, 28)));
      });
      final d = watch(c, lowPointDetailProvider)!;
      expect(d.low, (date: DateTime(2026, 12, 28), balance: 115500));
      expect(d.events.map((e) => e.label), isNot(contains('返金')));
      expect(d.start + d.events.fold<int>(0, (s, e) => s + e.amount), d.low.balance);
    });

    test('残高 40,000 なら、旅行（12/5）とカード（12/28）の日に足りなくなる', () async {
      final (_, c) = await setup(with_: (a) => seed(a, balance: 40000));
      // 起点 40,000 − 1,500 = 38,500
      //   11/25 +5,000 → 43,500、11/27 −30,000 → 13,500
      //   12/5 −50,000 → −36,500（足りない）、12/25 +4,000 → −32,500（出金なし）、12/28 −12,000 → −44,500（足りない）
      final days = watch(c, shortfallProvider).days;
      expect(days.map((d) => (d.date, d.balance, d.labels.join('・'))), [
        (DateTime(2026, 12, 5), -36500, '旅行'),
        (DateTime(2026, 12, 28), -44500, 'テストカード'),
      ]);
      // 次の引き落としにも「足りない日」の印が付く（30 日以内の 12/5 だけ）
      expect(watch(c, upcomingDrawsProvider).rows.map((r) => (r.line.date, r.short)), [
        (DateTime(2026, 11, 27), false),
        (DateTime(2026, 12, 5), true),
      ]);
      expect(watch(c, forecastCardProvider).low, (date: DateTime(2026, 12, 28), balance: -44500));
    });

    test('いちばん少なくなる日が無ければ（予想の行が無い）内訳も無い', () async {
      final (_, c) = await setup(with_: (a) => a.currentBalance = 1000);
      expect(watch(c, forecastCardProvider).low, isNull);
      expect(watch(c, lowPointDetailProvider), isNull);
    });
  });

  group('画面の枠・確認待ち', () {
    test('何も入っていなければ最初の案内を出す。残高・明細・シフトのどれかがあれば出さない', () async {
      final (_, empty) = await setup(with_: (_) {});
      final f = watch(empty, homeFrameProvider);
      expect((f.loaded, f.isEmpty, f.noticeCount, f.today), (true, true, 0, DateTime(2026, 11, 10)));
      final (_, onlyShift) = await setup(with_: (a) {
        final w = Workplace(id: 'w', name: 'W');
        a.workplaces.add(w);
        addShift(a, shiftAt(w, DateTime(2026, 11, 2, 10), DateTime(2026, 11, 2, 12)));
      });
      expect(watch(onlyShift, homeFrameProvider).isEmpty, isFalse);
      final (_, full) = await setup();
      expect(watch(full, homeFrameProvider).isEmpty, isFalse);
    });

    test('日付が過ぎた予定支出は確認待ちに出る（件数・お金の操作の印・行の値）', () async {
      // 11/9 の予定支出 7,000（残高を入力した 11/5 より後・今日 11/10 より前）
      final (_, c) = await setup(with_: (a) {
        seed(a);
        a.plannedExpenses.add(PlannedExpense(id: 'past', title: '修理', amount: 7000, date: DateTime(2026, 11, 9)));
      });
      expect(watch(c, homeFrameProvider).noticeCount, 1);
      expect(watch(c, moneyActionsProvider).pendingDraws, 1);
      final row = watch(c, homeNoticesProvider).rows.single;
      expect(row.kind, HomeNoticeKind.draw);
      expect(row.amount, 7000);
      expect((row.draw!.amount, row.draw!.date), (7000, DateTime(2026, 11, 9)));
      expect(row.bankBill, isNull);
    });

    test('請求の月を判定できない銀行確定: 選べる月と、選んだら確認待ちから消える', () async {
      // 設定は 27 日引落。11/2 の確定は 10/27・11/27 のどちらとも合わない
      final (a, c) = await setup(
        now: DateTime(2026, 11, 3, 10),
        with_: (a) {
          a.cardPaymentDays['B'] = 27;
          a.payments.add(bank('B', 6000, DateTime(2026, 11, 2)));
        },
      );
      final row = watch(c, homeNoticesProvider).rows.singleWhere((r) => r.kind == HomeNoticeKind.bankBillMonthUnknown);
      final b = row.bankBill!;
      expect((b.cardName, b.amount, b.date), ('B', 6000, DateTime(2026, 11, 2)));
      expect(b.candidates, [
        (month: DateTime(2026, 10), expectedDate: DateTime(2026, 10, 27)),
        (month: DateTime(2026, 11), expectedDate: DateTime(2026, 11, 27)),
      ]);
      expect(c.read(homeActionsProvider).setBankBillMonth(b.paymentId, DateTime(2026, 10)), isTrue);
      expect(a.bankBillMonths, {'bank-B-2026-11-02T00:00:00.000': '2026-10'});
      expect(c.read(homeNoticesProvider).rows.where((r) => r.kind == HomeNoticeKind.bankBillMonthUnknown), isEmpty);
    });

    test('請求の月を選ぶ前に明細が消えていたら、何も記録しない（false）', () async {
      final (a, c) = await setup();
      final rev = a.store.revision;
      expect(c.read(homeActionsProvider).setBankBillMonth('無い明細', DateTime(2026, 10)), isFalse);
      expect(a.bankBillMonths, isEmpty);
      expect(a.store.revision, rev);
    });
  });

  group('残高・財布・目標の入力', () {
    test('残高: 桁区切り・前後の空白・負の数を読む', () async {
      final (a, c) = await setup();
      final actions = c.read(homeActionsProvider);
      expect(actions.updateBalance(' 12,000 '), isNull);
      expect(a.currentBalance, 12000);
      expect(actions.updateBalance('-5,000'), isNull);
      expect(a.currentBalance, -5000);
    });

    test('残高: 空・読めない入力は保存しない（以前は 0 円で保存されていた）', () async {
      final (a, c) = await setup();
      final rev = a.store.revision;
      final actions = c.read(homeActionsProvider);
      for (final t in ['', '  ', 'abc', '1.5']) {
        expect(actions.updateBalance(t), '金額を数字で入力してください', reason: t);
      }
      expect(a.currentBalance, 200000);
      expect(a.store.revision, rev);
    });

    test('財布: 読めれば保存、読めなければ理由を返して保存しない', () async {
      final (a, c) = await setup();
      final actions = c.read(homeActionsProvider);
      expect(actions.updateWalletCash('2,500'), isNull);
      expect(a.walletCash, 2500);
      expect(watch(c, balanceCardProvider).walletCash, 2500);
      expect(actions.updateWalletCash(''), '金額を数字で入力してください');
      expect(a.walletCash, 2500);
    });

    test('目標: 金額と月（1 日にそろえる）を保存。0・負・空・読めない入力は保存しない', () async {
      final (a, c) = await setup();
      final actions = c.read(homeActionsProvider);
      for (final t in ['', '0', '-1', 'abc']) {
        expect(actions.setGoal(t, DateTime(2027, 5, 20)), '目標額を入力してください', reason: t);
      }
      expect((a.goalAmount, a.goalDate), (0, null));
      expect(actions.setGoal('300,000', DateTime(2027, 5, 20)), isNull);
      expect((a.goalAmount, a.goalDate), (300000, DateTime(2027, 5)));
      actions.clearGoal();
      expect((a.goalAmount, a.goalDate), (0, null));
    });
  });

  group('目安', () {
    test('目標貯金の見込み（手計算）', () async {
      final (a, c) = await setup();
      c.read(homeActionsProvider).setGoal('300000', DateTime(2027, 5));
      final g = watch(c, goalProvider);
      // 残り月数: (2027−2026)×12 + (5−11) = 6
      // ペース: 来月末 115,500 − 今月末 173,500 = −58,000
      // 予測: 入力した残高 200,000 + (−58,000 × 6) = −148,000 → 届かない
      // 必要月額: (300,000 − 200,000) ÷ 6 = 16,666.6… → 切り上げて 16,667
      expect(g.forecast, (
        goal: 300000,
        date: DateTime(2027, 5),
        monthsLeft: 6,
        pace: -58000,
        projected: -148000,
        achievable: false,
        requiredMonthly: 16667,
      ));
      expect((g.amount, g.date, g.hasGoal), (300000, DateTime(2027, 5), true));
      // 200,000 ÷ 300,000
      expect(g.ratio, closeTo(2 / 3, 1e-9));
      expect(a.goalAmount, 300000);
    });

    test('目標額だけあって年月が無い古いデータ: 見込みは出さないが、目標はある（削除できる）', () async {
      final (_, c) = await setup(with_: (a) {
        seed(a);
        a.goalAmount = 100000;
      });
      final g = watch(c, goalProvider);
      expect(g.forecast, isNull);
      expect((g.hasGoal, g.amount, g.date), (true, 100000, null));
      expect(g.ratio, 0);
    });

    test('扶養・社保の壁: 今年の見込み 9,000（5,000 + 4,000）。次は 103 万まであと 1,021,000', () async {
      final (_, c) = await setup();
      final w = watch(c, incomeWallProvider)!;
      expect((w.year, w.income, w.estimated, w.actual), (2026, 9000, 9000, null));
      expect(w.nextWall, (amount: 1030000, label: '103万（所得税）'));
      // 1,030,000 − 9,000
      expect(w.remaining, 1021000);
      expect(w.near, isFalse);
      expect(w.ratio, closeTo(9000 / 1030000, 1e-12));
    });

    test('扶養・社保の壁: 給料が無い年は出さない', () async {
      final (_, c) = await setup(with_: (_) {});
      expect(watch(c, incomeWallProvider), isNull);
    });

    test('壁の手前 5 万円以内で注意（ちょうど 50,000 は注意、50,001 は注意しない）。全部超えたら進み具合は 1', () {
      IncomeWallState st(int remaining, {bool over = false}) => IncomeWallState(
            year: 2026,
            income: 1030000 - remaining,
            estimated: 0,
            actual: null,
            nextWall: over ? null : (amount: 1030000, label: '103万（所得税）'),
            remaining: over ? 0 : remaining,
          );
      expect(st(50000).near, isTrue);
      expect(st(50001).near, isFalse);
      expect(st(0, over: true).near, isFalse);
      expect(st(0, over: true).ratio, 1.0);
    });

    test('固定費の見直し: 金額の大きい順、同じ金額は ID の順。月額の合計', () async {
      final (_, c) = await setup(with_: (a) {
        a.subscriptions.addAll([
          Subscription(id: 'sub-b', title: '動画', amount: 980, payDay: 10),
          Subscription(id: 'sub-c', title: 'クラウド', amount: 1300, payDay: 10),
          Subscription(id: 'sub-a', title: '音楽', amount: 980, payDay: 10),
        ]);
      });
      final g = watch(c, fixedCostsProvider);
      expect(g.subs.rows, [
        (title: 'クラウド', amount: 1300),
        (title: '音楽', amount: 980),
        (title: '動画', amount: 980),
      ]);
      // 1,300 + 980 + 980
      expect(g.monthly, 3260);
    });

    test('年間サマリー: 2026 年の支出 43,500（30,000 + 12,000 + 1,500）と年収の見込み 9,000', () async {
      final (_, c) = await setup();
      expect(watch(c, yearSummaryProvider).rows, [
        (year: 2026, spending: 43500, fromSettings: 0, estimatedSalary: 9000, actualSalary: null),
      ]);
    });
  });

  group('ダイアログ', () {
    Future<(HouseholdHarness, ProviderContainer)> pumpButton(
      WidgetTester tester,
      void Function(BuildContext context, ProviderContainer c) onTap, {
      void Function(HouseholdHarness a)? with_,
      DateTime? now,
    }) async {
      late HouseholdHarness app;
      await tester.runAsync(() async => app = await fixedApp(now ?? today));
      (with_ ?? seed)(app);
      // 💡 入れ物は画面の木と一緒に片づける。⚠️ addTearDown で片づけると、残りのタイマーの検査より後になる版の Flutter（3.47）で落ちる
      late ProviderContainer c;
      await tester.pumpWidget(hostApp(
        app,
        MaterialApp(
          home: Scaffold(
            body: Builder(builder: (context) {
              c = ProviderScope.containerOf(context);
              return FilledButton(onPressed: () => onTap(context, c), child: const Text('開く'));
            }),
          ),
        ),
      ));
      await tester.tap(find.text('開く'));
      await tester.pumpAndSettle();
      return (app, c);
    }

    testWidgets('残高: 空で保存すると理由を出して閉じない。直して保存すると閉じる', (tester) async {
      final (app, _) = await pumpButton(
        tester,
        (context, c) => showAmountEditDialog(context, '口座の残高', 200000, c.read(homeActionsProvider).updateBalance),
      );
      expect(find.text('口座の残高を編集'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '');
      await tester.tap(find.text('保存'));
      await tester.pump();
      expect(find.text('金額を数字で入力してください'), findsOneWidget);
      expect(find.text('口座の残高を編集'), findsOneWidget);
      expect(app.currentBalance, 200000);
      // 入力し直すと理由は消える
      await tester.enterText(find.byType(TextField), '12,345');
      await tester.pump();
      expect(find.text('金額を数字で入力してください'), findsNothing);
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(find.text('口座の残高を編集'), findsNothing);
      expect(app.currentBalance, 12345);
    });

    testWidgets('目標: 空で保存すると理由を出して閉じない（目標は消えない）。削除は「目標を削除」だけ', (tester) async {
      final (app, _) = await pumpButton(
        tester,
        (context, c) {
          c.listen(goalProvider, (_, _) {});
          showGoalDialog(context, c.read(goalProvider));
        },
        with_: (a) {
          seed(a);
          a.goalAmount = 300000;
          a.goalDate = DateTime(2027, 5);
        },
      );
      // 保存してある目標額が入っている
      expect(find.widgetWithText(TextField, '300000'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '');
      await tester.tap(find.text('保存'));
      await tester.pump();
      expect(find.text('目標額を入力してください'), findsOneWidget);
      expect((app.goalAmount, app.goalDate), (300000, DateTime(2027, 5)));
      await tester.tap(find.text('目標を削除'));
      await tester.pumpAndSettle();
      expect(find.text('目標貯金の設定'), findsNothing);
      expect((app.goalAmount, app.goalDate), (0, null));
    });

    testWidgets('目標: 目標が無ければ「目標を削除」は出さない', (tester) async {
      await pumpButton(tester, (context, c) {
        c.listen(goalProvider, (_, _) {});
        showGoalDialog(context, c.read(goalProvider));
      });
      expect(find.text('目標貯金の設定'), findsOneWidget);
      expect(find.text('目標を削除'), findsNothing);
    });

    testWidgets('請求の月: 選んだ月を記録する。「あとで」なら何も記録しない', (tester) async {
      void addBank(HouseholdHarness a) {
        a.cardPaymentDays['B'] = 27;
        a.payments.add(bank('B', 6000, DateTime(2026, 11, 2)));
      }

      void open(BuildContext context, ProviderContainer c) {
        c.listen(homeNoticesProvider, (_, _) {});
        final row = c.read(homeNoticesProvider).rows.singleWhere((r) => r.kind == HomeNoticeKind.bankBillMonthUnknown);
        openHomeNotice(context, row);
      }

      final (later, _) = await pumpButton(tester, open, with_: addBank, now: DateTime(2026, 11, 3, 10));
      expect(find.text('どの月の請求ですか？'), findsOneWidget);
      await tester.tap(find.text('あとで'));
      await tester.pumpAndSettle();
      expect(later.bankBillMonths, isEmpty);

      final (chosen, _) = await pumpButton(tester, open, with_: addBank, now: DateTime(2026, 11, 3, 10));
      await tester.tap(find.text('10月の請求'));
      await tester.pumpAndSettle();
      expect(chosen.bankBillMonths, {'bank-B-2026-11-02T00:00:00.000': '2026-10'});
    });
  });
}
