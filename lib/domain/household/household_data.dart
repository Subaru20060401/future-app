// 💡 家計データの読み取り専用の見え方（設計 §4.1）。計算（lib/domain の各計算）・画面・同期が読むのはこれだけ。
//   ・全部の項目を持つ（正本 HouseholdState と同じ。正本そのものは Store の外に出さない）
//   ・コレクションは変更できない包みで渡す（日ごとの箱は中のリストも）。1 件ずつの型（Payment など）も不変なので、
//     ここから読んだものを書き換えて正本を変えることはできない（GPT 第 2 回レビュー。以前は中の 1 件が書き換えられた）
//   ・作った時点の値のまま変わらない。Store の取引は写しを変えてから差し替えるので、包んでいるリストは後から変わらない
//     （⚠️ 取引の途中の写しを view() で包んだものは別。取引の中だけで使い、持ち出さない）
import 'dart:collection';

import '../models/models.dart';
import '../rules/card_type.dart';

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
    required this.balanceStartedAt,
    required Set<String> foldedDebitKeys,
    required Map<String, String> cardAliases,
    required Map<String, String> bankBillMonths,
    required Map<String, CardType> cardTypes,
    required Map<String, String> chargeLinks,
    required Map<String, String> settledAt,
    required Map<String, String> rowPayments,
    required Map<String, String> rowTraces,
    required Set<String> keptRows,
    required Map<String, String> unsureDraws,
    required Map<String, String> billDifferences,
    required List<PlannedIncome> plannedIncomes,
    required Set<String> receivedPlannedKeys,
    required List<SalaryReceipt> salaryReceipts,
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
    required this.reserveAmount,
    required Map<String, int> actualSalaries,
    required Map<String, int> actualSalariesByWp,
    required this.dataUpdatedAt,
    required this.calendarAutoSync,
    required this.walletCash,
    required this.gmailFirstSyncDone,
    required Map<String, String> specialCalendarIds,
    required Map<String, String> specialCalendarSigs,
    required Map<String, String> paymentNotes,
    required Map<String, String> amazonCardOverrides,
    required Set<String> convertedPaymentKeys,
    required Set<String> convertedSourceIds,
    required Set<String> deletedSourceIds,
    required Set<String> deletedDupKeys,
    required Set<String> handledDepositIds,
  })  : shifts = _DayBoxes(shifts),
        events = _DayBoxes(events),
        todos = _DayBoxes(todos),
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
        cardTypes = UnmodifiableMapView(cardTypes),
        chargeLinks = UnmodifiableMapView(chargeLinks),
        settledAt = UnmodifiableMapView(settledAt),
        rowPayments = UnmodifiableMapView(rowPayments),
        rowTraces = UnmodifiableMapView(rowTraces),
        keptRows = UnmodifiableSetView(keptRows),
        unsureDraws = UnmodifiableMapView(unsureDraws),
        billDifferences = UnmodifiableMapView(billDifferences),
        plannedIncomes = UnmodifiableListView(plannedIncomes),
        receivedPlannedKeys = UnmodifiableSetView(receivedPlannedKeys),
        salaryReceipts = UnmodifiableListView(salaryReceipts),
        paidSalaryKeys = UnmodifiableSetView(paidSalaryKeys),
        pendingDeposits = UnmodifiableListView(pendingDeposits),
        paypayTransfers = UnmodifiableListView(paypayTransfers),
        receivedTransfers = UnmodifiableMapView(receivedTransfers),
        handledDrawIds = UnmodifiableSetView(handledDrawIds),
        balanceHistory = UnmodifiableListView(balanceHistory),
        budgets = UnmodifiableMapView(budgets),
        actualSalaries = UnmodifiableMapView(actualSalaries),
        actualSalariesByWp = UnmodifiableMapView(actualSalariesByWp),
        specialCalendarIds = UnmodifiableMapView(specialCalendarIds),
        specialCalendarSigs = UnmodifiableMapView(specialCalendarSigs),
        paymentNotes = UnmodifiableMapView(paymentNotes),
        amazonCardOverrides = UnmodifiableMapView(amazonCardOverrides),
        convertedPaymentKeys = UnmodifiableSetView(convertedPaymentKeys),
        convertedSourceIds = UnmodifiableSetView(convertedSourceIds),
        deletedSourceIds = UnmodifiableSetView(deletedSourceIds),
        deletedDupKeys = UnmodifiableSetView(deletedDupKeys),
        handledDepositIds = UnmodifiableSetView(handledDepositIds);

  // ── シフト・予定・勤務先・実給料 ──
  final Map<String, List<ShiftData>> shifts; // "yyyy-MM-dd" → その日のシフト
  final Map<String, List<EventData>> events; // "yyyy-MM-dd" → その日の予定（直近の予定の表示に使う）
  final Map<String, List<TodoData>> todos; // "yyyy-MM-dd"（期限）→ やること
  final List<Workplace> workplaces;
  final Map<String, int> actualSalaries; // 旧: "yyyy-MM" → 月合計の実給料
  final Map<String, int> actualSalariesByWp; // "yyyy-MM|勤務先キー" → 実給料
  final List<SalaryReceipt> salaryReceipts; // 給料の受け取りの記録（正本）
  final Set<String> paidSalaryKeys; // 以前の版のための写し（計算には使わない）
  final DateTime? salaryPaidThroughMonth; // この月までの給料は受け取り済み（初期移行用）

  // ── カード・明細 ──
  final Map<String, int> cardPaymentDays; // カード → 引落日
  final Map<String, int> cardClosingDays; // カード → 締め日（31＝月末）
  final Map<String, double> cardInterestRates; // カード → 分割の金利（年率%）
  final Map<String, String> cardIcons; // カード → 自分の画像（縮小した PNG の base64）
  final Map<String, String> cardAliases; // 銀行表記のカード名 → まとめ先
  final Map<String, String> bankBillMonths; // 銀行確定のキー → 利用者が選んだ請求の月 "yyyy-MM"
  final Map<String, CardType> cardTypes; // カード → 支払い方（読むときは BillingRules.typeOf）
  final Map<String, String> chargeLinks; // 請求の中身 → 入る請求の ID（card_bills.dart）
  final Map<String, String> settledAt; // 済んだ支払いの ID → どこで数えたか（bill_link.dart）
  final Map<String, String> rowPayments; // 銀行の確定 → どの処理が何円分を済ませたか（row_records.dart）
  final Map<String, String> rowTraces; // なくなった明細 → 戻ってきたときに要ること（row_records.dart）
  final Set<String> keptRows; // メールがなくなっても残す明細（paymentRef）
  final Map<String, String> unsureDraws; // 前に引いた分か決められない確認待ち（older_records.dart）
  final Map<String, String> billDifferences; // 確定との差額の記録（difference_records.dart）
  final List<Payment> payments;
  final List<Payment> trashedPayments; // ゴミ箱（削除した明細。復元できる）
  final List<Installment> installments;
  final List<Subscription> subscriptions;
  final List<Loan> loans;
  final Set<String> foldedDebitKeys; // 残高から引いたデビットの台帳（debit_ledger.dart）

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
  final DateTime? balanceUpdatedAt; // 残高が最後に動いた時刻（入金・引落の反映でも進む）
  final DateTime? balanceEnteredAt; // 残高そのものを入力した時刻（以前のデータは null）
  final DateTime? balanceStartedAt; // 一度も入力していない残高を、最初に動かした時刻（入力してあれば null）
  final Set<String> handledDrawIds; // 処理済みの確認待ちの ID
  final List<BalanceEntry> balanceHistory; // 入出金の履歴（入出金の一覧に使う）

  // ── 予算・目標 ──
  final Map<String, int> budgets; // 支出の内訳のラベル → 月の予算
  final int goalAmount; // 0 = 未設定
  final DateTime? goalDate;
  final int reserveAmount; // 口座に残しておきたい金額（0 = 決めていない）

  // ── 計算には使わない記録（書き出し・同期・取り込みが読む） ──
  final DateTime? dataUpdatedAt; // この端末のデータが最後に変わった時刻
  final bool calendarAutoSync; // カレンダーへの自動書き出し
  final Map<String, String> specialCalendarIds; // 給料日・不足の見込みなどのカレンダーの予定の ID
  final Map<String, String> specialCalendarSigs; // その「置いた日付・内容」
  final int walletCash; // 財布の現金（口座の予想には入れない）
  final Map<String, String> paymentNotes; // メール由来の明細の sourceId → 手書きの利用先メモ
  final Map<String, String> amazonCardOverrides; // Amazon 明細の sourceId → 付け替え先のカード
  final Set<String> convertedPaymentKeys; // 分割へ移した明細（dupKey）
  final Set<String> convertedSourceIds; // 分割へ移した明細（sourceId）
  final Set<String> deletedSourceIds; // 削除した明細（sourceId）
  final Set<String> deletedDupKeys; // 削除した明細（dupKey）
  final Set<String> handledDepositIds; // 入力・スキップ済みの入金のお知らせ
  final bool gmailFirstSyncDone; // Gmail の初回の取得が済んだか
}

/// 日ごとの箱（日付のキー → その日のもの）の読み取り専用の見え方。
/// ⚠️ UnmodifiableMapView だけだと、取り出した中のリストは書き換えられてしまう（`shifts['2026-12-01']!.clear()`）
class _DayBoxes<T> extends UnmodifiableMapBase<String, List<T>> {
  _DayBoxes(this._map);
  final Map<String, List<T>> _map;

  @override
  List<T>? operator [](Object? key) {
    final list = _map[key];
    return list == null ? null : UnmodifiableListView(list);
  }

  @override
  Iterable<String> get keys => _map.keys;
  @override
  int get length => _map.length;
  @override
  bool containsKey(Object? key) => _map.containsKey(key);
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
  List<SalaryReceipt> get salaryReceipts => data.salaryReceipts;
  DateTime? get salaryPaidThroughMonth => data.salaryPaidThroughMonth;
  Map<String, int> get cardPaymentDays => data.cardPaymentDays;
  Map<String, int> get cardClosingDays => data.cardClosingDays;
  Map<String, double> get cardInterestRates => data.cardInterestRates;
  Map<String, String> get cardIcons => data.cardIcons;
  Map<String, String> get cardAliases => data.cardAliases;
  Map<String, String> get bankBillMonths => data.bankBillMonths;
  Map<String, CardType> get cardTypes => data.cardTypes;
  Map<String, String> get chargeLinks => data.chargeLinks;
  Map<String, String> get settledAt => data.settledAt;
  Map<String, String> get rowPayments => data.rowPayments;
  Map<String, String> get rowTraces => data.rowTraces;
  Set<String> get keptRows => data.keptRows;
  Map<String, String> get unsureDraws => data.unsureDraws;
  Map<String, String> get billDifferences => data.billDifferences;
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
  DateTime? get balanceStartedAt => data.balanceStartedAt;

  /// 残高を本人が入力した時刻。予想のゲート・「いつより後の支払いを聞くか」・「何日書き直していないか」は、全部これで数える。
  /// ⚠️ [balanceUpdatedAt] は入金・引き落としの反映でも進むので使わない（以前のデータには入力した時刻が無いので、そのときだけ使う）
  /// ⚠️ 一度も入力していなければ、動かしたあとでも null（起点が無い）。動かした日を起点にすると、1 件処理しただけで残りが予想から消える
  ///   （2026-12-24。F4）
  DateTime? get balanceWrittenAt => data.balanceEnteredAt ?? (data.balanceStartedAt == null ? data.balanceUpdatedAt : null);

  /// 見込み・確認待ちに入れる、いちばん古い日。残高を書いた日の次の日か、一度も書いていなければ、残高を動かし始めた月の 1 日
  /// （その月の分は、動かす前の見込みに入っていた）。どちらも無ければ null（今月の分だけ見込みに入れる）
  DateTime? get countedFrom => switch ((balanceWrittenAt, data.balanceStartedAt)) {
        (final d?, _) => DateTime(d.year, d.month, d.day + 1),
        (_, final d?) => DateTime(d.year, d.month),
        _ => null,
      };
  Set<String> get handledDrawIds => data.handledDrawIds;
  List<BalanceEntry> get balanceHistory => data.balanceHistory;
  Map<String, int> get budgets => data.budgets;
  int get goalAmount => data.goalAmount;
  DateTime? get goalDate => data.goalDate;
  int get reserveAmount => data.reserveAmount;
}
