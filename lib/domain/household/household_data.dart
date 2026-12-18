// 💡 家計データの読み取り専用の見え方（設計 §4.1）。計算（lib/domain の各計算）はこれだけを読む。
//   ・コレクションは変更できない包み（Unmodifiable*View）で渡す。計算の中から家計データを書き換えられない
//   ・数値・日時は作った時点の値。正本（HouseholdState。Phase 4-6a）の view() で、計算を呼ぶたびに今の値で作り直す（Phase 4-3）
//   ⚠️ 中の 1 件ずつ（Payment など）は変更できるクラスのまま（Phase 4-7 で不変にしないと決めた。docs/migration-progress.md）。
//     計算の中で書き換えない（test/regression/parity_test.dart が、出力を求める前後で家計データが同じことを確かめる）。
//     ⚠️ この見え方を取引の外で持ち続けない（中のリストは正本と同じもの。後の変更が見えてしまう）。派生の値は revision ごとに作り直す
import 'dart:collection';

import '../models/models.dart';

class HouseholdData {
  HouseholdData({
    required Map<String, List<ShiftData>> shifts,
    required Map<String, List<EventData>> events,
    required Map<String, List<TodoData>> todos,
    required List<Workplace> workplaces,
    required Map<String, int> cardPaymentDays,
    required Map<String, int> cardClosingDays,
    required Map<String, double> cardInterestRates,
    required Map<String, String> cardIcons,
    required List<Payment> payments,
    required List<Payment> trashedPayments,
    required List<Installment> installments,
    required List<Subscription> subscriptions,
    required List<Loan> loans,
    required List<PlannedExpense> plannedExpenses,
    required Set<String> paidPlannedExpenseKeys,
    required List<Withdrawal> withdrawals,
    required this.currentBalance,
    required this.balanceUpdatedAt,
    required this.balanceEnteredAt,
    required Set<String> foldedDebitKeys,
    required Map<String, String> cardAliases,
    required Map<String, String> bankBillMonths,
    required List<PlannedIncome> plannedIncomes,
    required Set<String> receivedPlannedKeys,
    required Set<String> paidSalaryKeys,
    required this.salaryPaidThroughMonth,
    required List<DepositNotice> pendingDeposits,
    required List<PayPayTransfer> paypayTransfers,
    required Map<String, String> receivedTransfers,
    required Set<String> handledDrawIds,
    required List<BalanceEntry> balanceHistory,
    required Map<String, int> budgets,
    required this.goalAmount,
    required this.goalDate,
    required Map<String, int> actualSalaries,
    required Map<String, int> actualSalariesByWp,
  })  : shifts = UnmodifiableMapView(shifts),
        events = UnmodifiableMapView(events),
        todos = UnmodifiableMapView(todos),
        workplaces = UnmodifiableListView(workplaces),
        cardPaymentDays = UnmodifiableMapView(cardPaymentDays),
        cardClosingDays = UnmodifiableMapView(cardClosingDays),
        cardInterestRates = UnmodifiableMapView(cardInterestRates),
        cardIcons = UnmodifiableMapView(cardIcons),
        payments = UnmodifiableListView(payments),
        trashedPayments = UnmodifiableListView(trashedPayments),
        installments = UnmodifiableListView(installments),
        subscriptions = UnmodifiableListView(subscriptions),
        loans = UnmodifiableListView(loans),
        plannedExpenses = UnmodifiableListView(plannedExpenses),
        paidPlannedExpenseKeys = UnmodifiableSetView(paidPlannedExpenseKeys),
        withdrawals = UnmodifiableListView(withdrawals),
        foldedDebitKeys = UnmodifiableSetView(foldedDebitKeys),
        cardAliases = UnmodifiableMapView(cardAliases),
        bankBillMonths = UnmodifiableMapView(bankBillMonths),
        plannedIncomes = UnmodifiableListView(plannedIncomes),
        receivedPlannedKeys = UnmodifiableSetView(receivedPlannedKeys),
        paidSalaryKeys = UnmodifiableSetView(paidSalaryKeys),
        pendingDeposits = UnmodifiableListView(pendingDeposits),
        paypayTransfers = UnmodifiableListView(paypayTransfers),
        receivedTransfers = UnmodifiableMapView(receivedTransfers),
        handledDrawIds = UnmodifiableSetView(handledDrawIds),
        balanceHistory = UnmodifiableListView(balanceHistory),
        budgets = UnmodifiableMapView(budgets),
        actualSalaries = UnmodifiableMapView(actualSalaries),
        actualSalariesByWp = UnmodifiableMapView(actualSalariesByWp);

  // ── シフト・予定・勤務先・実給料 ──
  final Map<String, List<ShiftData>> shifts; // "yyyy-MM-dd" → その日のシフト
  final Map<String, List<EventData>> events; // "yyyy-MM-dd" → その日の予定（直近の予定の表示に使う）
  final Map<String, List<TodoData>> todos; // "yyyy-MM-dd"（期限）→ やること
  final List<Workplace> workplaces;
  final Map<String, int> actualSalaries; // 旧: "yyyy-MM" → 月合計の実給料
  final Map<String, int> actualSalariesByWp; // "yyyy-MM|勤務先キー" → 実給料
  final Set<String> paidSalaryKeys; // 受け取り済みの給料 "勤務先ID|yyyy-MM"
  final DateTime? salaryPaidThroughMonth; // この月までの給料は受け取り済み（初期移行用）

  // ── カード・明細 ──
  final Map<String, int> cardPaymentDays; // カード → 引落日
  final Map<String, int> cardClosingDays; // カード → 締め日（31＝月末）
  final Map<String, double> cardInterestRates; // カード → 分割の金利（年率%）
  final Map<String, String> cardIcons; // カード → 自分の画像（縮小した PNG の base64）
  final Map<String, String> cardAliases; // 銀行表記のカード名 → まとめ先
  final Map<String, String> bankBillMonths; // 銀行確定のキー → 利用者が選んだ請求の月 "yyyy-MM"
  final List<Payment> payments;
  final List<Payment> trashedPayments; // ゴミ箱（削除した明細。復元できる）
  final List<Installment> installments;
  final List<Subscription> subscriptions;
  final List<Loan> loans;
  final Set<String> foldedDebitKeys; // 残高へ畳み込み済みのデビット

  // ── 予定の入出金・PayPay・ATM ──
  final List<PlannedExpense> plannedExpenses;
  final Set<String> paidPlannedExpenseKeys; // 払い済みの予定支出 "ID|yyyy-MM"
  final List<PlannedIncome> plannedIncomes;
  final Set<String> receivedPlannedKeys; // 受け取り済みの予定入金 "ID|yyyy-MM"
  final List<DepositNotice> pendingDeposits; // 金額の入力を待っている入金のお知らせ
  final List<PayPayTransfer> paypayTransfers;
  final Map<String, String> receivedTransfers; // 着金した出金の ID → 入金のお知らせの ID
  final List<Withdrawal> withdrawals;

  // ── 残高と確認待ち ──
  final int currentBalance;
  final DateTime? balanceUpdatedAt; // 予想のゲート（入金・引落の反映でも進む）
  final DateTime? balanceEnteredAt; // 残高そのものを入力した時刻（反映の推定に使う）
  final Set<String> handledDrawIds; // 処理済みの確認待ちの ID
  final List<BalanceEntry> balanceHistory; // 入出金の履歴（入出金の一覧に使う）

  // ── 予算・目標 ──
  final Map<String, int> budgets; // 支出の内訳のラベル → 月の予算
  final int goalAmount; // 0 = 未設定
  final DateTime? goalDate;
}

/// 💡 計算のクラスが家計データの項目を名前だけで読めるようにする（AppState から移した本文をそのまま読めるように）。
mixin HouseholdView {
  HouseholdData get data;

  Map<String, List<ShiftData>> get shifts => data.shifts;
  Map<String, List<EventData>> get events => data.events;
  Map<String, List<TodoData>> get todos => data.todos;
  List<Workplace> get workplaces => data.workplaces;
  Map<String, int> get actualSalaries => data.actualSalaries;
  Map<String, int> get actualSalariesByWp => data.actualSalariesByWp;
  Set<String> get paidSalaryKeys => data.paidSalaryKeys;
  DateTime? get salaryPaidThroughMonth => data.salaryPaidThroughMonth;
  Map<String, int> get cardPaymentDays => data.cardPaymentDays;
  Map<String, int> get cardClosingDays => data.cardClosingDays;
  Map<String, double> get cardInterestRates => data.cardInterestRates;
  Map<String, String> get cardIcons => data.cardIcons;
  Map<String, String> get cardAliases => data.cardAliases;
  Map<String, String> get bankBillMonths => data.bankBillMonths;
  List<Payment> get payments => data.payments;
  List<Payment> get trashedPayments => data.trashedPayments;
  List<Installment> get installments => data.installments;
  List<Subscription> get subscriptions => data.subscriptions;
  List<Loan> get loans => data.loans;
  Set<String> get foldedDebitKeys => data.foldedDebitKeys;
  List<PlannedExpense> get plannedExpenses => data.plannedExpenses;
  Set<String> get paidPlannedExpenseKeys => data.paidPlannedExpenseKeys;
  List<PlannedIncome> get plannedIncomes => data.plannedIncomes;
  Set<String> get receivedPlannedKeys => data.receivedPlannedKeys;
  List<DepositNotice> get pendingDeposits => data.pendingDeposits;
  List<PayPayTransfer> get paypayTransfers => data.paypayTransfers;
  Map<String, String> get receivedTransfers => data.receivedTransfers;
  List<Withdrawal> get withdrawals => data.withdrawals;
  int get currentBalance => data.currentBalance;
  DateTime? get balanceUpdatedAt => data.balanceUpdatedAt;
  DateTime? get balanceEnteredAt => data.balanceEnteredAt;
  Set<String> get handledDrawIds => data.handledDrawIds;
  List<BalanceEntry> get balanceHistory => data.balanceHistory;
  Map<String, int> get budgets => data.budgets;
  int get goalAmount => data.goalAmount;
  DateTime? get goalDate => data.goalDate;
}
