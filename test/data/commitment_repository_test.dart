// 💡 決まった支払い（分割・定期・ローン・予定支出）の Repository（Phase 4-6d）を AppState を通さずに試す。
//   画面の流れ・予想への効き方は test/loan_test.dart・loan_billing_link_test.dart・installment_plan_test.dart・
//   subscription_start_month_test.dart・planned_expense_paid_test.dart・widget_test.dart が AppState を通して確かめている。
//   ここは取引の決まりと、移したときに壊しやすい所を見る:
//   ・取り込み中はどの変更も始める前に断り、何も変えない
//   ・保存するかどうかは以前と同じ（二重の分割・無い ID・分割できない明細は保存しない）
//   ・金額は手計算（月額＝(元金＋元金×年率×回数/12)÷回数）
import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/data/repositories/commitment_repository_local.dart';
import 'package:my_counter_app/data/stores/household_store.dart';
import 'package:my_counter_app/domain/household/keys.dart';
import 'package:my_counter_app/domain/models/models.dart';

import '../support/failing_prefs.dart';

final now = DateTime(2026, 12, 18, 10);

void main() {
  late HouseholdStore store;
  late CommitmentRepositoryLocal repo;
  var n = 0;
  setUp(() async {
    await useCountingStore({});
    store = HouseholdStore(clock: () => now, onChanged: () {})..markLoaded();
    repo = CommitmentRepositoryLocal(store, () => 'id${n++}');
  });

  Payment usage(String id, String card, int amount, {String sourceId = ''}) => Payment(
      id: id,
      cardName: card,
      amount: amount,
      paymentDate: DateTime(2026, 12, 3, 12, 30),
      source: PaymentSource.usage,
      sourceId: sourceId);

  group('分割払い', () {
    test('足す: 月額は金利から。利用日が無ければ今日。同じものは二度足さない（保存もしない）', () {
      // 120,000 円・6 回・年 15%: 手数料 120,000×0.15×6/12＝9,000 → (120,000＋9,000)÷6＝21,500
      repo.addInstallment(name: 'PC', totalAmount: 120000, count: 6, cardName: 'A', interestRate: 15);
      final i = store.state.installments.single;
      expect(i.monthlyAmount, 21500);
      expect(i.remainingMonths, 6);
      expect(i.startDate, now);
      expect(store.revision, 1);

      // 同じカード・総額・回数・利用日（時刻は見ない）
      repo.addInstallment(
          name: '別の名前', totalAmount: 120000, count: 6, cardName: 'A', startDate: DateTime(2026, 12, 18, 23));
      expect(store.state.installments, hasLength(1));
      expect(store.revision, 1);
      // 日が違えば別の分割
      repo.addInstallment(name: 'PC', totalAmount: 120000, count: 6, cardName: 'A', startDate: DateTime(2026, 12, 19));
      expect(store.state.installments, hasLength(2));
    });

    test('回数とカードを変えると、金利と月額は新しいカードの規則で計算し直す', () {
      store.debugMutableState.cardInterestRates['A'] = 12.0;
      repo.addInstallment(name: 'PC', totalAmount: 120000, count: 6, cardName: 'A', interestRate: 12);
      final id = store.state.installments.single.id;

      // 設定の無いカード＝15%。10 回: 手数料 120,000×0.15×10/12＝15,000 → 135,000÷10＝13,500
      repo.editInstallment(id, count: 10, cardName: 'B');
      var i = store.state.installments.single;
      expect((i.cardName, i.interestRate, i.monthlyAmount, i.remainingMonths), ('B', 15.0, 13500, 10));

      // Amazon の 3 回は手数料無料: 120,000÷3＝40,000
      repo.editInstallment(id, count: 3, cardName: 'Amazonマスター');
      i = store.state.installments.single;
      expect((i.interestRate, i.monthlyAmount), (0.0, 40000));

      expect(() => repo.editInstallment('無い', count: 2), throwsStateError);
    });

    test('明細を分割へ移す: 墓石を残して明細を外し、そのカードの金利で分割を足す（1 回の保存）', () {
      store.debugMutableState.cardInterestRates['A'] = 12.0;
      store.debugMutableState.payments.add(usage('p1', 'A', 60000, sourceId: 'gmail#1'));
      repo.convertPaymentToInstallment('p1', 4);
      expect(store.state.payments, isEmpty);
      // 60,000 円・4 回・年 12%: 手数料 60,000×0.12×4/12＝2,400 → 62,400÷4＝15,600
      final i = store.state.installments.single;
      expect((i.name, i.cardName, i.interestRate, i.monthlyAmount), ('A (2026-12-03)', 'A', 12.0, 15600));
      expect(i.startDate, DateTime(2026, 12, 3, 12, 30));
      expect(store.state.convertedSourceIds, {'gmail#1'});
      expect(store.state.convertedPaymentKeys,
          {paymentDupKey('A', 60000, DateTime(2026, 12, 3, 12, 30), PaymentSource.usage)});
      expect(store.revision, 1);
    });

    test('移せない明細（無い・最低金額未満）は何もしない。同じ日・同じ額の別の明細は、別の分割になる', () {
      store.debugMutableState.payments.add(usage('small', '楽天カード', 2999)); // 楽天は 3,000 円から
      repo.convertPaymentToInstallment('small', 3);
      repo.convertPaymentToInstallment('無い', 3);
      expect(store.state.payments, hasLength(1));
      expect(store.state.convertedPaymentKeys, isEmpty);
      expect(store.revision, 0);

      store.debugMutableState.payments.add(usage('p1', 'A', 60000));
      repo.convertPaymentToInstallment('p1', 4);
      store.debugMutableState.payments.add(usage('p2', 'A', 60000)); // 同じ日・同じ額の、別の買い物
      repo.convertPaymentToInstallment('p2', 4);
      // ⚠️ 2026-12-24 まで「分割は 1 件のまま、明細だけ外す」を期待していた（60,000 円の買い物が 1 つ消える）
      expect(store.state.installments, hasLength(2));
      expect(store.state.payments.map((p) => p.id), ['small']);
    });
  });

  group('定期支払い', () {
    test('開始月は月の 1 日にそろえる。null は未設定。無い ID は何もしない（保存もしない）', () {
      repo.addSubscription(title: '動画', amount: 990, payDay: 10, method: 'A', startMonth: DateTime(2026, 12));
      final id = store.state.subscriptions.single.id;
      repo.editSubscription(id, method: '', startMonth: DateTime(2027, 2, 14, 9), endMonth: null);
      var s = store.state.subscriptions.single;
      expect((s.method, s.startMonth), ('', DateTime(2027, 2)));
      repo.editSubscription(id, method: '', startMonth: null, endMonth: null);
      expect(store.state.subscriptions.single.startMonth, isNull);
      repo.setSubscriptionMethod(id, 'B');
      s = store.state.subscriptions.single;
      expect(s.method, 'B');
      final rev = store.revision;
      repo.editSubscription('無い', method: 'A', startMonth: null, endMonth: null);
      repo.setSubscriptionMethod('無い', 'A');
      expect(store.revision, rev);
      repo.removeSubscription(id);
      expect(store.state.subscriptions, isEmpty);
    });
  });

  group('ローン', () {
    // test/loan_billing_link_test.dart と同じ形（初回 9,800 円の JACCS のローンと、その銀行確定）
    Payment bank() => Payment(
        id: 'bank',
        cardName: 'ジヤツクス',
        amount: 9800,
        paymentDate: DateTime(2026, 10, 27),
        source: PaymentSource.bank,
        sourceId: 'mail#0');

    test('足す: 名前の空白・回数・返済日・開始月をそろえ、銀行確定の行を照合して紐づける', () {
      store.debugMutableState.payments.add(bank());
      repo.addLoan(
        name: '  PC JACCSショッピングローン ',
        principal: 193800,
        totalCount: 24,
        startMonth: DateTime(2026, 9, 15),
        payDay: 27,
        monthlyOverride: 8000,
        firstPaymentAmount: 9800,
      );
      final l = store.state.loans.single;
      expect((l.name, l.startMonth, l.payDay), ('PC JACCSショッピングローン', DateTime(2026, 9), 27));
      expect(l.bankBillingNames, ['ジヤツクス']);
      expect(store.revision, 1);

      repo.addLoan(name: 'x', principal: 1000, totalCount: 0, startMonth: DateTime(2027, 1), payDay: 40);
      expect((store.state.loans.last.totalCount, store.state.loans.last.payDay), (1, 31));
    });

    test('頭金つきで足す: 1 回の取引（保存 1 回）で、頭金の銀行確定も紐づける', () {
      // 頭金 30,000 円を 2026/10/27（火）に口座から。返済は 2027 年から（10 月の返済とは一致しない）
      store.debugMutableState.payments.add(Payment(
          id: 'down',
          cardName: 'ジヤツクス',
          amount: 30000,
          paymentDate: DateTime(2026, 10, 27),
          source: PaymentSource.bank,
          sourceId: 'mail#1'));
      repo.addLoan(
        name: 'ジャックス',
        principal: 120000,
        totalCount: 12,
        startMonth: DateTime(2027, 1),
        downPayment: 30000,
        downPaymentDate: DateTime(2026, 10, 27),
      );
      final l = store.state.loans.single;
      expect((l.downPayment, l.downPaymentDate, l.downPaymentMethod), (30000, DateTime(2026, 10, 27), ''));
      expect(l.bankBillingNames, ['ジヤツクス']);
      expect(store.revision, 1);
    });

    test('変える: 書き換えは取引の中で当てて紐づけを照合し直す。無いローンなら書き換えを当てず保存もしない', () {
      store.debugMutableState.payments.add(bank());
      store.debugMutableState.loans.add(Loan(
          id: 'l1', name: 'PC JACCSショッピングローン', principal: 193800, totalCount: 24, startMonth: DateTime(2026, 9),
          autoLinkBankBills: true));
      // 返済日を 10 日に変える → 10/27 の銀行確定とは合わない。次に 27 日・初回 9,800 円へ戻すと紐づく
      repo.updateLoan('l1', (l) => l.copyWith(payDay: 10));
      expect(store.state.loans.single.payDay, 10);
      expect(store.state.loans.single.bankBillingNames, isEmpty);
      expect(store.revision, 1);
      repo.updateLoan('l1', (l) => l.copyWith(payDay: 27, monthlyOverride: 8000, firstPaymentAmount: 9800));
      expect(store.state.loans.single.bankBillingNames, ['ジヤツクス']);
      expect(store.revision, 2);

      var called = false;
      repo.updateLoan('none', (l) {
        called = true;
        return l;
      });
      expect(called, isFalse);
      expect(store.revision, 2);
    });

    test('請求元の紐づけ: 同じ請求元（別名・表記の揺れも）は他のローンから外す。カード払いだけのローンには紐づけない', () {
      store.debugMutableState.cardAliases['ｼﾞｬｯｸｽ'] = 'ジャックス';
      final a = Loan(id: 'a', name: 'A', principal: 1, totalCount: 1, startMonth: DateTime(2026, 1), bankBillingNames: ['ジャックス']);
      final b = Loan(id: 'b', name: 'B', principal: 1, totalCount: 1, startMonth: DateTime(2026, 1));
      // ⚠️ 頭金の払い方の既定は ''（口座）なので、カード払いだけのローンは頭金の払い方もカードにする（以前の判定のまま）
      final card = Loan(
          id: 'c', name: 'C', principal: 1, totalCount: 1, startMonth: DateTime(2026, 1), method: 'A', downPaymentMethod: 'A');
      store.debugMutableState.loans.addAll([a, b, card]);

      repo.linkBankBillingToLoan('ｼﾞｬｯｸｽ', 'b'); // 別名でまとめ先が「ジャックス」＝a の請求元と同じ
      List<String> namesOf(String id) => store.state.loans.singleWhere((l) => l.id == id).bankBillingNames;
      expect(namesOf('a'), isEmpty);
      expect(namesOf('b'), ['ｼﾞｬｯｸｽ']);
      expect(store.revision, 1);

      repo.linkBankBillingToLoan('ジャックス', 'c');
      expect(namesOf('c'), isEmpty);
      expect(store.revision, 1); // 保存もしない

      repo.unlinkBankBillingFromLoan('b', 'ｼﾞｬｯｸｽ');
      expect(namesOf('b'), isEmpty);
      expect(store.state.loans[1].autoLinkBankBills, isFalse); // 次の起動・取り込みで戻さない
      expect(() => repo.linkBankBillingToLoan('x', '無い'), throwsStateError);
    });
  });

  group('予定支出', () {
    test('消すとその払い済みの記録も消す（ID が前方一致する別の予定の記録は残す）', () {
      repo.addPlannedExpense(title: ' 車検 ', amount: 80000, date: DateTime(2027, 3, 10));
      repo.addPlannedExpense(title: '会費', amount: 5000, date: DateTime(2027, 4, 1), monthly: true);
      final e1 = store.state.plannedExpenses.first;
      expect(e1.title, '車検');
      // 💡 'id1' の記録を消すとき 'id10' の記録を巻き込まない（キーは「ID|年月」）
      store.debugMutableState.paidPlannedExpenseKeys.add(plannedExpenseKey('${e1.id}0', DateTime(2027, 3)));
      repo.markPlannedExpensePaid(e1.id, DateTime(2027, 3, 10));
      expect(store.state.paidPlannedExpenseKeys, contains(plannedExpenseKey(e1.id, DateTime(2027, 3))));

      repo.removePlannedExpense(e1.id);
      expect(store.state.plannedExpenses.map((e) => e.title), ['会費']);
      expect(store.state.paidPlannedExpenseKeys, {plannedExpenseKey('${e1.id}0', DateTime(2027, 3))});
    });

    test('変える: 題名の空白を落とす。無い ID は StateError', () {
      repo.addPlannedExpense(title: '車検', amount: 80000, date: DateTime(2027, 3, 10));
      final id = store.state.plannedExpenses.single.id;
      repo.updatePlannedExpense(id, title: ' 車検（見積もり） ', amount: 92000, date: DateTime(2027, 3, 12), monthly: false);
      final e = store.state.plannedExpenses.single;
      expect((e.title, e.amount, e.date), ('車検（見積もり）', 92000, DateTime(2027, 3, 12)));
      expect(() => repo.updatePlannedExpense('無い', title: 'x', amount: 1, date: now, monthly: false), throwsStateError);
    });
  });

  test('取り込み中はどの変更も始める前に断る（何も変えない）', () {
    store.debugMutableState.payments.add(usage('p1', 'A', 60000));
    store.debugMutableState.installments.add(Installment(
        id: 'i1', name: 'PC', cardName: 'A', totalAmount: 1, installmentCount: 1, remainingMonths: 1, monthlyAmount: 1));
    store.debugMutableState.subscriptions.add(Subscription(id: 's1', title: '動画', amount: 990, payDay: 10));
    store.debugMutableState.loans.add(Loan(id: 'l1', name: 'L', principal: 1, totalCount: 1, startMonth: DateTime(2026, 1)));
    store.debugMutableState.plannedExpenses.add(PlannedExpense(id: 'e1', title: '車検', amount: 1, date: DateTime(2027, 3)));
    final before = store.persistedValues();
    store.gate.acquire('取り込み');
    var edited = false;
    final calls = <String, Object? Function()>{
      'addInstallment': () => repo.addInstallment(name: 'x', totalAmount: 1, count: 1),
      'editInstallment': () => repo.editInstallment('i1', count: 2),
      'removeInstallment': () => repo.removeInstallment('i1'),
      'convertPaymentToInstallment': () => repo.convertPaymentToInstallment('p1', 3),
      'addSubscription': () => repo.addSubscription(title: 'x', amount: 1, payDay: 1),
      'editSubscription': () => repo.editSubscription('s1', method: 'A', startMonth: null, endMonth: null),
      'setSubscriptionMethod': () => repo.setSubscriptionMethod('s1', 'A'),
      'removeSubscription': () => repo.removeSubscription('s1'),
      'addLoan': () => repo.addLoan(name: 'x', principal: 1, totalCount: 1, startMonth: now),
      'updateLoan': () => repo.updateLoan(store.state.loans.single.id, (l) {
            edited = true;
            return l;
          }),
      'removeLoan': () => repo.removeLoan('l1'),
      'linkBankBillingToLoan': () => repo.linkBankBillingToLoan('x', 'l1'),
      'unlinkBankBillingFromLoan': () => repo.unlinkBankBillingFromLoan('l1', 'x'),
      'addPlannedExpense': () => repo.addPlannedExpense(title: 'x', amount: 1, date: now),
      'removePlannedExpense': () => repo.removePlannedExpense('e1'),
      'updatePlannedExpense': () => repo.updatePlannedExpense('e1', title: 'x', amount: 2, date: now, monthly: true),
      'markPlannedExpensePaid': () => repo.markPlannedExpensePaid('e1', DateTime(2027, 3)),
    };
    for (final c in calls.entries) {
      expect(c.value, throwsA(isA<DataLockedException>()), reason: c.key);
    }
    expect(edited, isFalse, reason: '取り込み中は書き換えを当てない（取引の前に断る）');
    expect(store.persistedValues(), before);
    expect(store.revision, 0);
  });
}
