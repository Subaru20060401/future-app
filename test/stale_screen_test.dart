// 💡 開いたままの画面の古い内容で、残高を動かさない（GPT 再レビュー R2）。
//   以前は ID と月だけを見ていたので、金額・日付を変えたあとに、変える前の画面から受け取れた・引けた。
//   受け取り・引き落とし・払った の操作ごとに、①画面を開く ②別の操作（編集・取り込み・Gmail・シフトの変更）で内容が変わる
//   ③古い画面で押す、を行い、残高・記録が何も変わらないこと、④見直せば（最新の内容なら）処理できることを確かめる。
//   ⚠️ 給料・入金は、利用者が実際の額を入力したなら、見込みが変わっていても入力した額で処理する（入力したのは、その 1 回の入金の全額）。
//     引き落としは断る（入力した額のほかに「出ていた分は済んだ」とも記録するので、見ていない分まで済んだことになる。GPT 第 7 回レビュー G2b）。
//   ⚠️ 正当な別の入金・毎月の繰り返しは今までどおり処理できる。期待する残高はコメントの式の手計算。
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/app/household_session.dart';
import 'package:my_counter_app/app/providers.dart';
import 'package:my_counter_app/domain/models/models.dart';
import 'package:my_counter_app/domain/repositories/balance_repository.dart';
import 'package:my_counter_app/ui/features/balance/view_models/balance_actions_view_model.dart';
import 'package:my_counter_app/ui/features/balance/widgets/balance_dialogs.dart' show showDepositDialog, showDrawDialog, showDrawSheet, showSalaryDialog;
import 'package:my_counter_app/ui/features/planned/view_models/planned_expenses_view_model.dart';
import 'package:my_counter_app/ui/features/planned/view_models/planned_incomes_view_model.dart';
import 'package:my_counter_app/ui/features/planned/widgets/planned_expense_sheet.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'support/salary_targets.dart';

final _now = DateTime(2026, 12, 28, 10);
final _payday = DateTime(2026, 12, 25);

Future<HouseholdSession> _boot() async {
  SharedPreferences.resetStatic();
  final s = HouseholdSession(clock: () => _now);
  await s.load();
  return s;
}

// 💡 勤務先は関係するデータがあると削除できないので、無くなるのは取り込み（以前の版で削除した内容）のとき
void _dropWorkplace(HouseholdSession s) => s.store.transact('取り込み', (tx) => tx.data.workplaces.clear());

ShiftData _shift(int day, int hours) => ShiftData(
    workplace: 'カフェ', workplaceId: 'w1', hourlyWage: 1000,
    start: DateTime(2026, 11, day, 9), end: DateTime(2026, 11, day, 9 + hours));

/// 残高 100,000 円（12/12 に入力）・11/2 に 5 時間のシフト（時給 1,000 円 → 12/25 の給料の見込み 5,000 円）・
/// 予定入金 500 円（12/20）・予定支出 車検 30,000 円（12/15）と保険 8,000 円（12/18）・
/// カード A: 11 月に 12,000 円（12/14 に落ちる見込み。12/12 は土曜なので翌営業日）・PayPay の出金 3,000 円・入金のお知らせ 2 件
Future<HouseholdSession> _start() async {
  SharedPreferences.setMockInitialValues({});
  final s = await _boot();
  s.shiftRepository
    ..addWorkplace(Workplace(id: 'w1', name: 'カフェ', closingDay: 31, paydayMonthOffset: 1, paydayDay: 25))
    ..addShift(DateTime(2026, 11, 2), _shift(2, 5));
  s.commitmentRepository
    ..addPlannedExpense(title: '車検', amount: 30000, date: DateTime(2026, 12, 15))
    ..addPlannedExpense(title: '保険', amount: 8000, date: DateTime(2026, 12, 18));
  s.cardRepository
    ..setCardPaymentDay('A', 12)
    ..addPayment(cardName: 'A', amount: 12000, date: DateTime(2026, 11, 5));
  s.balanceRepository
    ..updateBalance(100000)
    ..addPlannedIncome(title: '返金', amount: 500, date: DateTime(2026, 12, 20))
    ..addDepositNotices([(sourceId: 'mail1', date: _payday), (sourceId: 'mail2', date: DateTime(2026, 12, 8))])
    ..addPayPayTransfers([
      PayPayTransfer(
          id: 'pp1', amount: 3000, acceptedAt: DateTime(2026, 12, 5), scheduledDate: DateTime(2026, 12, 8), bank: '三井住友銀行'),
    ]);
  // 残高を入力した日を 12/12 にする（それより後の引き落としは「まだ入っていない見込み」）
  s.store.transact('12/12 に入力した', (tx) {
    tx.data.balanceUpdatedAt = tx.data.balanceEnteredAt = DateTime(2026, 12, 12, 9);
  });
  await s.store.drain();
  return s;
}

const _not = DrawReflection.likelyNotIncluded;
PendingDraw _draw(HouseholdSession s, String label) =>
    s.calc.pending.pendingDraws.singleWhere((d) => d.label.startsWith(label));
PlannedIncome _income(HouseholdSession s) => s.store.state.plannedIncomes.first;
PlannedExpense _expense(HouseholdSession s, String title) =>
    s.store.state.plannedExpenses.singleWhere((e) => e.title == title);
SeenSalary _salary(HouseholdSession s) => salaryOn(s.calc, 'w1', _payday);
SeenPayday _pay(HouseholdSession s) => paydayOn(s.calc, 'w1', _payday);

/// 操作 1 つ: 開いたときの内容を覚え、押すと実行する関数を返す
typedef _Open = bool Function() Function(HouseholdSession s);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final ops = <String, _Open>{
    '予定入金を受け取った': (s) {
      final p = _income(s);
      return () => s.balanceRepository.receivePlannedIncome(p.id, p.amount, p.date);
    },
    '予定入金を受け取らなかった': (s) {
      final p = _income(s);
      return () => s.balanceRepository.skipPlannedIncome(p.id, p.amount, p.date);
    },
    '予定支出を払った（引く）': (s) {
      final e = _expense(s, '車検');
      return () => s.balanceRepository.payPlannedExpense(e.id, e.amount, e.date, subtract: true);
    },
    '予定支出を払った（残高に入っている）': (s) {
      final e = _expense(s, '車検');
      return () => s.balanceRepository.payPlannedExpense(e.id, e.amount, e.date, subtract: false);
    },
    '確認待ちを引く（予定支出）': (s) {
      final d = _draw(s, '車検');
      return () => s.balanceRepository.applyDraw(d, reflection: _not);
    },
    '確認待ちを確認した（予定支出）': (s) {
      final d = _draw(s, '車検');
      return () => s.balanceRepository.skipDraw(d);
    },
    '確認待ちを引く（カード）': (s) {
      final d = _draw(s, 'A');
      return () => s.balanceRepository.applyDraw(d, reflection: _not);
    },
    'まとめて引く（1 件）': (s) {
      final d = _draw(s, '車検');
      return () => s.balanceRepository.applyDraws([d], reflection: _not).count == 1;
    },
    'まとめて確認（1 件）': (s) {
      final d = _draw(s, '車検');
      return () => s.balanceRepository.skipDraws([d]) == 1;
    },
    '給料を受け取った（見込みのまま）': (s) {
      final seen = _salary(s);
      return () => s.balanceRepository.receiveSalary(seen);
    },
    '給料は残高に入っている': (s) {
      final seen = _salary(s);
      return () => s.balanceRepository.markSalaryIncluded(seen);
    },
    '入金のお知らせ（見込みの給料のまま）': (s) {
      final est = _salary(s).amount, pay = _pay(s);
      return () => s.balanceRepository.applyDepositNotice('mail1', est, salary: pay, prefilled: est);
    },
    '入金のお知らせ（PayPay の出金の額のまま）': (s) =>
        () => s.balanceRepository.applyDepositNotice('mail2', 3000, transferId: 'pp1', prefilled: 3000),
  };

  // 開いている間に起きる変更（どの操作に効くか）
  void changeIncome(HouseholdSession s, {int? amount, DateTime? date}) =>
      s.balanceRepository.updatePlannedIncome(_income(s).id, amount: amount, date: date);
  void changeExpense(HouseholdSession s, {String title = '車検', int? amount, DateTime? date}) {
    final e = _expense(s, title);
    s.commitmentRepository.updatePlannedExpense(e.id,
        title: e.title, amount: amount ?? e.amount, date: date ?? e.date, monthly: e.monthly);
  }
  final changes = <String, ({void Function(HouseholdSession s) run, bool Function(String op) affects})>{
    '額を変えた（予定入金 500 → 900）': (run: (s) => changeIncome(s, amount: 900), affects: (op) => op.startsWith('予定入金')),
    '同じ月の別の日に変えた（予定入金 12/20 → 12/27）': (
      run: (s) => changeIncome(s, date: DateTime(2026, 12, 27)),
      affects: (op) => op.startsWith('予定入金'),
    ),
    '予定入金を消した': (
      run: (s) => s.balanceRepository.removePlannedIncome(_income(s).id),
      affects: (op) => op.startsWith('予定入金'),
    ),
    '額を変えた（車検 30,000 → 35,000）': (run: (s) => changeExpense(s, amount: 35000), affects: (op) => _isExpense(op)),
    '同じ月の別の日に変えた（車検 12/15 → 12/22）': (
      run: (s) => changeExpense(s, date: DateTime(2026, 12, 22)),
      affects: (op) => _isExpense(op),
    ),
    '予定支出を消した': (
      run: (s) => s.commitmentRepository.removePlannedExpense(_expense(s, '車検').id),
      affects: (op) => _isExpense(op),
    ),
    'カードの利用が増えた（12,000 → 15,000）': (
      run: (s) => s.cardRepository.addPayment(cardName: 'A', amount: 3000, date: DateTime(2026, 11, 20)),
      affects: (op) => op.contains('カード'),
    ),
    // 💡 以前は見込み（card:…）で引いたあと、銀行の確定（bank:…）がもう一度出て、同じ請求を二度引けた
    '銀行の引落確定が届いた（見込み → 確定）': (
      run: (s) => s.store.transact('確定', (tx) => tx.data.payments.add(Payment(
          id: 'b1', cardName: 'A', amount: 12000, paymentDate: DateTime(2026, 12, 14), source: PaymentSource.bank, sourceId: 'bank1'))),
      affects: (op) => op.contains('カード'),
    ),
    'シフトを足した（給料の見込み 5,000 → 8,000）': (
      run: (s) => s.shiftRepository.addShift(DateTime(2026, 11, 3), _shift(3, 3)),
      affects: (op) => op.contains('給料'),
    ),
    '給料日を変えた（25 日 → 28 日）': (
      run: (s) => s.shiftRepository.updateWorkplace(s.store.state.workplaces.first.copyWith(paydayDay: 28)),
      // 💡 入金のお知らせも断る（2026-12-23 から。画面が「12/25 の給料」と見せて選んだものなので）
      affects: (op) => op.contains('給料'),
    ),
    '勤務先が無くなった（取り込み）': (run: _dropWorkplace, affects: (op) => op.contains('給料')),
    '出金の記録が置き換わった（3,000 → 4,000）': (
      run: (s) => s.store.transact(
          '取り込み',
          (tx) => tx.data.paypayTransfers[0] = PayPayTransfer(
              id: 'pp1', amount: 4000, acceptedAt: DateTime(2026, 12, 5), scheduledDate: DateTime(2026, 12, 8), bank: '三井住友銀行')),
      affects: (op) => op.contains('PayPay'),
    ),
    '出金の記録が無くなった': (
      run: (s) => s.store.transact('取り込み', (tx) => tx.data.paypayTransfers.clear()),
      affects: (op) => op.contains('PayPay'),
    ),
    'お知らせが無くなった': (
      run: (s) => s.store.transact('取り込み', (tx) => tx.data.pendingDeposits.clear()),
      affects: (op) => op.startsWith('入金のお知らせ'),
    ),
    // 含まれている見込みが変わった: 引く操作だけに効く（二重に引くおそれ）
    '残高を入れ直した（12/26 に入力。もう引かれているはず）': (
      run: (s) => s.store.transact('入れ直した', (tx) => tx.data.balanceEnteredAt = DateTime(2026, 12, 26, 9)),
      affects: (op) => op.startsWith('確認待ちを引く') || op.startsWith('まとめて引く'),
    ),
    '関係のない変更（別の予定支出・別の予定入金・財布）': (
      run: (s) {
        changeExpense(s, title: '保険', amount: 9000);
        s.balanceRepository
          ..addPlannedIncome(title: '返金', amount: 500, date: DateTime(2026, 12, 20))
          ..updateWalletCash(1234);
      },
      affects: (_) => false,
    ),
  };

  for (final change in changes.entries) {
    test('開いている間に「${change.key}」: 変わった内容に関わる操作だけを断り、残高・記録は変わらない', () async {
      for (final op in ops.entries) {
        final s = await _start();
        final press = op.value(s); // 画面を開いた（内容を覚えた）
        change.value.run(s);
        final values = s.store.persistedValues(), revision = s.store.revision;
        if (!change.value.affects(op.key)) {
          expect(press(), isTrue, reason: '${op.key}: 関係のない変更では止めない');
          continue;
        }
        expect(press(), isFalse, reason: op.key);
        expect(s.store.revision, revision, reason: '${op.key}: 保存もしない');
        expect(s.store.persistedValues(), values, reason: '${op.key}: 何も変えない');
        await s.store.drain();
        // 💡 シフトが残っている勤務先は、消しても起動時の自己修復が名前から作り直す（以前からの動き。R2 とは別の既知の問題）。
        //   ここで確かめたいのは残高・記録なので、勤務先の一覧とその保存の時刻は比べない
        Map<String, Object?> records(Map<String, Object?> v) =>
            {...v}..removeWhere((k, _) => k == 'saved_workplaces' || k == 'saved_data_updated_at');
        expect(records((await _boot()).store.persistedValues()), records(values), reason: '${op.key}: 再起動しても同じ');
      }
    });
  }

  group('見直せば（最新の内容なら）処理できる', () {
    test('予定入金: 900 円に変えたら 900 円を足す（100,000 + 900 = 100,900）', () async {
      final s = await _start();
      final stale = ops['予定入金を受け取った']!(s);
      changeIncome(s, amount: 900, date: DateTime(2026, 12, 27));
      expect(stale(), isFalse);
      expect(ops['予定入金を受け取った']!(s)(), isTrue);
      expect(s.store.state.currentBalance, 100900);
      expect(stale(), isFalse, reason: '受け取ったあとも、古い画面からは足さない');
    });

    test('毎月の予定入金: 月ごとに、その月の日付で受け取れる（月末は短い月の最後の日）。別の月の日付では受け取れない', () async {
      final s = await _start();
      s.balanceRepository.addPlannedIncome(title: '仕送り', amount: 7000, date: DateTime(2026, 12, 31), monthly: true);
      final id = s.store.state.plannedIncomes.last.id;
      bool receive(DateTime on) => s.balanceRepository.receivePlannedIncome(id, 7000, on);
      expect(receive(DateTime(2026, 12, 31)), isTrue);
      expect(receive(DateTime(2027, 2, 27)), isFalse, reason: '2 月の回は 28 日');
      expect(receive(DateTime(2027, 1, 31)), isTrue);
      expect(receive(DateTime(2027, 2, 28)), isTrue);
      expect(s.store.state.currentBalance, 121000); // 100,000 + 7,000 × 3
    });
  });

  group('利用者が実際の額を入力したときは、見込みと分ける', () {
    test('給料: 見込みが変わっても、入力した 5,300 円で受け取る（100,000 + 5,300）。給料日が変わっていたら断る', () async {
      final s = await _start();
      final seen = _salary(s);
      expect(seen.amount, 5000); // 1,000 円 × 5 時間
      s.shiftRepository.addShift(DateTime(2026, 11, 3), _shift(3, 3));
      expect(s.balanceRepository.receiveSalary((workplaceId: 'w1', payMonth: DateTime(2026, 12), payDate: DateTime(2026, 12, 24), amount: 5000), actual: 5300), isFalse);
      expect(s.balanceRepository.receiveSalary(seen, actual: 5300), isTrue);
      expect(s.store.state.currentBalance, 105300);
      expect(s.store.state.actualSalariesByWp.values, [5300]);
    });

    test('引き落とし: 見込みが変わったら、入力していても断る。見直せば、入力した 11,800 円で引く（100,000 − 11,800）', () async {
      final s = await _start();
      final seen = _draw(s, 'A');
      expect((seen.amount, seen.date), (12000, DateTime(2026, 12, 14)));
      s.cardRepository.addPayment(cardName: 'A', amount: 3000, date: DateTime(2026, 11, 20));
      // 前は引けた（残高 88,200）。12,000 円を見て打った額で、15,000 円の全部が済んだことになった
      expect(s.balanceRepository.applyDraw(seen, reflection: _not, actual: 11800), isFalse);
      expect(s.store.state.currentBalance, 100000);
      final now = _draw(s, 'A');
      expect(now.amount, 15000); // 12,000 + 3,000
      expect(s.balanceRepository.applyDraw(now, reflection: _not, actual: 11800), isTrue);
      expect(s.store.state.currentBalance, 88200);
    });

    test('入金のお知らせ: 入れておいた見込みを直していれば、見込みが変わっても入力した額で足す', () async {
      final s = await _start();
      s.shiftRepository.addShift(DateTime(2026, 11, 3), _shift(3, 3));
      expect(s.balanceRepository.applyDepositNotice('mail1', 5300, salary: _pay(s), prefilled: 5000), isTrue);
      expect(s.store.state.currentBalance, 105300);
    });

    test('手入力の入金: 選んだ勤務先が開いている間に無くなったら、給料として記録できないので足さない', () async {
      final s = await _start();
      final pay = _pay(s);
      _dropWorkplace(s);
      expect(s.balanceRepository.addDeposit(5000, salary: pay), isFalse);
      expect(s.balanceRepository.addDeposit(5000), isTrue, reason: 'その他の入金としては足せる');
      expect(s.store.state.currentBalance, 105000);
    });
  });

  test('まとめて引く・確認する: 確認の画面に出したものだけ。開いている間に増えたもの・変わったものは処理しない', () async {
    final s = await _start();
    final seen = s.calc.pending.pendingDraws;
    expect({for (final d in seen) d.label: d.amount}, {'A（予定）': 12000, '車検（予定支出）': 30000, '保険（予定支出）': 8000});
    changeExpense(s, amount: 35000);
    s.commitmentRepository.addPlannedExpense(title: '後から', amount: 1000, date: DateTime(2026, 12, 16));
    final r = s.balanceRepository.applyDraws(seen, reflection: _not);
    expect((r.count, r.amount), (2, 20000)); // A 12,000 + 保険 8,000
    expect(s.store.state.currentBalance, 80000);
    expect({for (final d in s.calc.pending.pendingDraws) d.label: d.amount}, {'車検（予定支出）': 35000, '後から（予定支出）': 1000});
    expect(s.balanceRepository.skipDraws(seen), 0);
    // 同じものを 2 回渡しても 1 回だけ
    final now = s.calc.pending.pendingDraws;
    expect(s.balanceRepository.applyDraws([...now, ...now], reflection: _not), (count: 2, amount: 36000));
    expect(s.store.state.currentBalance, 44000);
  });

  test('月末の給料日が休みで翌月にずれたときも、確認待ちに出た日付・額で受け取れる', () async {
    // 2026-05-31 は日曜 → 後ろにずらす勤務先では 6/1 が給料日
    SharedPreferences.setMockInitialValues({});
    final s = HouseholdSession(clock: () => DateTime(2026, 6, 3, 10));
    SharedPreferences.resetStatic();
    await s.load();
    s.store.transact('以前の移行の印を外す', (tx) => tx.data.salaryPaidThroughMonth = null);
    s.shiftRepository
      ..addWorkplace(Workplace(id: 'w1', name: 'カフェ', closingDay: 31, paydayMonthOffset: 1, paydayDay: 31, paydayAdjust: PaydayAdjust.after))
      ..addShift(DateTime(2026, 4, 2), ShiftData(
          workplace: 'カフェ', workplaceId: 'w1', hourlyWage: 1000, start: DateTime(2026, 4, 2, 9), end: DateTime(2026, 4, 2, 14)));
    final due = s.calc.pending.dueSalaries.single;
    expect((due.payDate, due.amount), (DateTime(2026, 6, 1), 5000));
    expect(s.balanceRepository.receiveSalary(salaryOn(s.calc, 'w1', due.payDate)), isTrue);
    expect(s.store.state.currentBalance, 5000);
  });

  group('画面: 断ったら理由を出し、残高は変わらない', () {
    Future<HouseholdSession> pump(WidgetTester t, void Function(BuildContext c, HouseholdSession s) open) async {
      late HouseholdSession s;
      await t.runAsync(() async => s = await _start());
      await t.pumpWidget(ProviderScope(
        overrides: [householdSessionProvider.overrideWithValue(s)],
        child: MaterialApp(
          home: Scaffold(body: Builder(builder: (c) => TextButton(onPressed: () => open(c, s), child: const Text('開く')))),
        ),
      ));
      await t.tap(find.text('開く'));
      await t.pumpAndSettle();
      return s;
    }

    Future<void> press(WidgetTester t, String label) async {
      await t.tap(find.text(label).last); // 下のシートに同じ言葉のボタンがある。上のダイアログのほうを押す
      await t.pumpAndSettle();
    }

    testWidgets('引き落とし: 確認の途中で見込みが変わった', (t) async {
      final s = await pump(t, (c, s) => showDrawDialog(c, _draw(s, 'A')));
      await press(t, '残高から引く…');
      s.cardRepository.addPayment(cardName: 'A', amount: 3000, date: DateTime(2026, 11, 20));
      await press(t, '引く');
      expect(find.text(BalanceActions.drawChanged), findsOneWidget);
      expect(s.store.state.currentBalance, 100000);
    });

    testWidgets('引き落としのシート: まとめて引く確認の途中で 1 件が変わった → 残りだけ引き、引かなかった件数を知らせる', (t) async {
      final s = await pump(t, (c, _) => showDrawSheet(c));
      await t.ensureVisible(find.textContaining('まだ入っていない見込みの3件を引く'));
      await press(t, 'まだ入っていない見込みの3件を引く（−¥50,000）…');
      changeExpense(s, amount: 35000);
      await press(t, '引く');
      expect(find.textContaining('3件のうち2件を引きました。残りの1件は'), findsOneWidget);
      expect(s.store.state.currentBalance, 80000); // 100,000 − 12,000 − 8,000
    });

    testWidgets('引き落としのシート: すべて確認済みにする確認の途中で増えたものは、確認済みにしない', (t) async {
      final s = await pump(t, (c, _) => showDrawSheet(c));
      await t.ensureVisible(find.text('すべて確認済みにする（残高はそのまま）'));
      await press(t, 'すべて確認済みにする（残高はそのまま）');
      s.commitmentRepository.addPlannedExpense(title: '後から', amount: 1000, date: DateTime(2026, 12, 16));
      await press(t, '確認済みにする');
      expect(s.calc.pending.pendingDraws.map((d) => d.label), ['後から（予定支出）']);
      expect(s.store.state.currentBalance, 100000);
    });

    testWidgets('給料: 入っている額のまま押すまでにシフトが変わった → 足さない。実際の額を入れれば足す', (t) async {
      SalaryDue due(HouseholdSession s) => salaryDueOn(s.calc, 'w1', _payday);
      final s = await pump(t, (c, s) => showSalaryDialog(c, due(s)));
      s.commitmentRepository
        ..removePlannedExpense(_expense(s, '車検').id)
        ..removePlannedExpense(_expense(s, '保険').id);
      s.balanceRepository.skipDraw(_draw(s, 'A')); // 先に確かめる引き落としを無くす
      s.shiftRepository.addShift(DateTime(2026, 11, 3), _shift(3, 3));
      await press(t, '受け取った（残高に足す）');
      expect(find.text(BalanceActions.alreadyReceived), findsOneWidget);
      expect(s.store.state.currentBalance, 100000);

      await press(t, '開く');
      expect(find.widgetWithText(TextField, '8000'), findsOneWidget);
      await t.enterText(find.byKey(const Key('salary-amount')), '7900');
      s.shiftRepository.addShift(DateTime(2026, 11, 4), _shift(4, 1));
      await press(t, '受け取った（残高に足す）');
      expect(s.store.state.currentBalance, 107900); // 100,000 + 7,900
    });

    testWidgets('入金のお知らせ: 入れてあった見込みのまま押すまでにシフトが変わった → 足さずに閉じる', (t) async {
      final s = await pump(t, (c, s) {
        s.balanceRepository.skipDraws(s.calc.pending.pendingDraws);
        showDepositDialog(c, s.store.state.pendingDeposits.singleWhere((d) => d.sourceId == 'mail1'));
      });
      expect(find.widgetWithText(TextField, '5000'), findsOneWidget);
      s.shiftRepository.addShift(DateTime(2026, 11, 3), _shift(3, 3));
      await press(t, '残高に追加');
      expect(find.text(BalanceActions.alreadyReceived), findsOneWidget);
      expect(find.text('入金がありました'), findsNothing);
      expect(s.store.state.currentBalance, 100000);
      expect(s.store.state.pendingDeposits, hasLength(2), reason: 'お知らせは残る（もう一度開ける）');
    });

    testWidgets('予定支出: 「払った」の確認の途中で額が変わった → 引かない', (t) async {
      final s = await pump(t, (c, s) {
        s.commitmentRepository.addPlannedExpense(title: '旅行', amount: 40000, date: DateTime(2026, 12, 30));
        showPlannedExpenseSheet(c);
      });
      await t.tap(find.byTooltip('払い済みにする'));
      await t.pumpAndSettle();
      changeExpense(s, title: '旅行', amount: 45000);
      await press(t, '残高から引く');
      expect(find.text(PlannedExpensesViewModel.changed), findsOneWidget);
      expect(s.store.state.currentBalance, 100000);
    });

    test('予定入金の行（画面が持っている値）: 額が変わったら受け取れない・飛ばせない', () async {
      final s = await _start();
      final c = ProviderContainer(retry: noAutomaticRetry, overrides: [householdSessionProvider.overrideWithValue(s)]);
      addTearDown(c.dispose);
      c.listen(plannedIncomesViewModelProvider, (_, _) {});
      final vm = c.read(plannedIncomesViewModelProvider.notifier);
      final seen = c.read(plannedIncomesViewModelProvider).due.single;
      changeIncome(s, amount: 900);
      expect((vm.receive(seen), vm.skip(seen)), (false, false));
      final latest = c.read(plannedIncomesViewModelProvider).due.single;
      expect(latest.amount, 900);
      expect(vm.receive(latest), isTrue);
      expect(s.store.state.currentBalance, 100900);
    });
  });
}

bool _isExpense(String op) => op.startsWith('予定支出') || op.contains('（予定支出）') || op.startsWith('まとめて');
