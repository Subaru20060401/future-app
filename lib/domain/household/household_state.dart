// 💡 家計データの入れ物（Phase 4-6a。設計 §4.1）。端末に保存し、書き出し・ドライブ同期する家計データの全項目を 1 つにまとめる。
//   正本は HouseholdStore（lib/data/stores）が 1 つ持ち、外には読み取り専用の見え方（view() ＝ HouseholdData）だけを渡す。
//   ⚠️ 書き換えられるのは「まだ正本でない写し」だけ: Store の取引（copy() に当てて、成功したら差し替える）と、読込・取り込み
//     （新しい入れ物に読み、確かめてから差し替える）。正本になったものは書き換えない（途中で失敗した変更が残らない）。
//   ⚠️ 項目を足したら copy()・view() と household_codec.dart の 3 つの形（端末の保存・読込・書き出しと取り込み）にも足す。
//     足し忘れると、次の変更で消える・保存しても次の起動で消える・別の端末へ届かない（test/domain/household_codec_test.dart が落ちる）。
//   💡 端末ごとの設定（通知・表示・ドライブ同期の記録・自動バックアップ）は家計データではないので、ここに入れない。
import '../models/models.dart';
import '../rules/card_type.dart';
import 'household_data.dart';

class HouseholdState {
  // 💡 この端末のデータが最後に変わった時刻（ドライブ同期の判定に使う。変更のたびに Store が進める）
  DateTime? dataUpdatedAt;

  // ── シフト・勤務先・実給料 ──
  final Map<String, List<ShiftData>> shifts = {}; // "yyyy-MM-dd" → その日のシフト
  final List<Workplace> workplaces = [];
  final Map<String, int> actualSalaries = {}; // 旧: "yyyy-MM" → 月合計の実給料（後方互換のため残す）
  final Map<String, int> actualSalariesByWp = {}; // 新: "yyyy-MM|勤務先キー" → 実給料
  final List<SalaryReceipt> salaryReceipts = []; // 給料の受け取りの記録（正本。⚠️ 変えるのは income/salary_records.dart だけ）
  final Set<String> paidSalaryKeys = {}; // 以前の版のための写し "勤務先ID|入金日の月"（salaryReceipts から作る）
  DateTime? salaryPaidThroughMonth; // この月までの給料はすべて受け取り済みとみなす（初期移行用）

  // ── 予定・やること・カレンダー ──
  final Map<String, List<EventData>> events = {}; // "yyyy-MM-dd" → その日の予定
  final Map<String, List<TodoData>> todos = {}; // "yyyy-MM-dd"（期限）→ やること
  bool calendarAutoSync = false; // カレンダーへの自動書き出し
  // 給料日・不足の見込みなどのカレンダーのイベントID と「置いた日付・内容」（同じ Google アカウントで共通。二重に作らない）
  final Map<String, String> specialCalendarIds = {};
  final Map<String, String> specialCalendarSigs = {};

  // ── カード・明細 ──
  // ⚠️ 引落日の初期値をここに埋め込まない（既定のカードを消せなくなる・別端末で消したカードが復活する）。
  //   初回の読込でだけ kSeedCardPaymentDays を書き込む（household_codec.dart）
  Map<String, int> cardPaymentDays = {}; // カード → 引落日
  Map<String, int> cardClosingDays = {}; // カード → 締め日（1〜28、31＝月末。未設定＝31）
  Map<String, String> cardIcons = {}; // カード → 自分の画像（縮小した PNG の base64）
  final Map<String, double> cardInterestRates = {}; // カード → 分割の年率（%）
  final Map<String, String> cardAliases = {}; // 銀行表記のカード名 → まとめ先
  final Map<String, String> bankBillMonths = {}; // 銀行確定のキー → 利用者が選んだ請求の月 "yyyy-MM"
  final Map<String, CardType> cardTypes = {}; // カード → 支払い方（名前から決まるものと違うときだけ）
  final Map<String, String> chargeLinks = {}; // 請求の中身（明細・分割の 1 回など）→ 入る請求の ID（設定から決まるものと違うときだけ）
  final Map<String, String> settledAt = {}; // 済んだ支払いの ID → どこで数えたか（bill_link.dart）
  final Map<String, String> rowPayments = {}; // 銀行の確定 → どの処理が何円分を済ませたか（row_records.dart）
  final Map<String, String> rowTraces = {}; // なくなった明細 → 戻ってきたときに要ること（row_records.dart）
  final Set<String> keptRows = {}; // メールがなくなっても残す明細（paymentRef。row_changes.dart）
  final Map<String, String> unsureDraws = {}; // 前に引いた分か決められない確認待ちの ID → その、前に処理した ID（older_records.dart）
  final Map<String, String> billDifferences = {}; // 見込みで引いた請求に届いた確定との差額の記録（difference_records.dart）
  final Map<String, String> paymentNotes = {}; // メール由来の明細の sourceId → 手書きの利用先メモ
  final Map<String, String> amazonCardOverrides = {}; // Amazon 明細の sourceId → 付け替え先のカード
  List<Payment> payments = [];
  List<Installment> installments = [];
  List<Subscription> subscriptions = [];
  List<Loan> loans = [];
  final Set<String> foldedDebitKeys = {}; // 残高から引いたデビットの台帳（debit_ledger.dart）
  // 分割へ移した明細（再取得でカードに戻さない）。dupKey とメール由来の sourceId の両方で照合する
  final Set<String> convertedPaymentKeys = {};
  final Set<String> convertedSourceIds = {};
  // ゴミ箱と墓石（Gmail の作り直しで削除した明細を復活させない）
  List<Payment> trashedPayments = [];
  final Set<String> deletedSourceIds = {};
  final Set<String> deletedDupKeys = {};
  bool gmailFirstSyncDone = false; // 初回の全期間取得が済んだか

  // ── 予定の入出金・PayPay・ATM ──
  List<PlannedExpense> plannedExpenses = [];
  final Set<String> paidPlannedExpenseKeys = {}; // 払い済みの予定支出 "ID|yyyy-MM"
  List<PlannedIncome> plannedIncomes = [];
  final Set<String> receivedPlannedKeys = {}; // 受け取り済みの予定入金 "ID|yyyy-MM"
  List<DepositNotice> pendingDeposits = []; // 金額の入力を待っている入金のお知らせ
  final Set<String> handledDepositIds = {}; // 入力・スキップ済みの入金のお知らせ
  final List<PayPayTransfer> paypayTransfers = [];
  final Map<String, String> receivedTransfers = {}; // 着金した出金の ID → 反映した入金の識別子
  List<Withdrawal> withdrawals = [];

  // ── 残高と確認待ち ──
  int currentBalance = 0;
  int walletCash = 0; // 財布の現金（口座の予想には入れない）
  DateTime? balanceUpdatedAt; // 残高が最後に動いた時刻（入金・引落の反映でも進む）
  DateTime? balanceEnteredAt; // 残高そのものを入力した時刻（予想のゲート。旧データは null で、balanceUpdatedAt を使う）
  DateTime? balanceStartedAt; // 一度も入力していない残高を、最初に動かした時刻（入力したら null）
  final Set<String> handledDrawIds = {}; // 処理済みの確認待ちの ID
  List<BalanceEntry> balanceHistory = [];

  // ── 予算・目標 ──
  final Map<String, int> budgets = {}; // 支出の内訳のラベル → 月の予算
  int goalAmount = 0; // 0 = 未設定
  DateTime? goalDate; // 目標年月（その月末までに達成したい）
  int reserveAmount = 0; // 口座に残しておきたい金額（自由に使える金額から除く。0 = 決めていない）

  /// 写し（取引・取り込みで変えるため）。リスト・表は作り直し、中の 1 件ずつは同じもの（不変なので共有してよい）
  HouseholdState copy() => HouseholdState()
    ..dataUpdatedAt = dataUpdatedAt
    ..shifts.addAll(_copyBoxes(shifts))
    ..workplaces.addAll(workplaces)
    ..actualSalaries.addAll(actualSalaries)
    ..actualSalariesByWp.addAll(actualSalariesByWp)
    ..salaryReceipts.addAll(salaryReceipts)
    ..paidSalaryKeys.addAll(paidSalaryKeys)
    ..salaryPaidThroughMonth = salaryPaidThroughMonth
    ..events.addAll(_copyBoxes(events))
    ..todos.addAll(_copyBoxes(todos))
    ..calendarAutoSync = calendarAutoSync
    ..specialCalendarIds.addAll(specialCalendarIds)
    ..specialCalendarSigs.addAll(specialCalendarSigs)
    ..cardPaymentDays = {...cardPaymentDays}
    ..cardClosingDays = {...cardClosingDays}
    ..cardIcons = {...cardIcons}
    ..cardInterestRates.addAll(cardInterestRates)
    ..cardAliases.addAll(cardAliases)
    ..bankBillMonths.addAll(bankBillMonths)
    ..cardTypes.addAll(cardTypes)
    ..chargeLinks.addAll(chargeLinks)
    ..settledAt.addAll(settledAt)
    ..rowPayments.addAll(rowPayments)
    ..rowTraces.addAll(rowTraces)
    ..keptRows.addAll(keptRows)
    ..unsureDraws.addAll(unsureDraws)
    ..billDifferences.addAll(billDifferences)
    ..paymentNotes.addAll(paymentNotes)
    ..amazonCardOverrides.addAll(amazonCardOverrides)
    ..payments = [...payments]
    ..installments = [...installments]
    ..subscriptions = [...subscriptions]
    ..loans = [...loans]
    ..foldedDebitKeys.addAll(foldedDebitKeys)
    ..convertedPaymentKeys.addAll(convertedPaymentKeys)
    ..convertedSourceIds.addAll(convertedSourceIds)
    ..trashedPayments = [...trashedPayments]
    ..deletedSourceIds.addAll(deletedSourceIds)
    ..deletedDupKeys.addAll(deletedDupKeys)
    ..gmailFirstSyncDone = gmailFirstSyncDone
    ..plannedExpenses = [...plannedExpenses]
    ..paidPlannedExpenseKeys.addAll(paidPlannedExpenseKeys)
    ..plannedIncomes = [...plannedIncomes]
    ..receivedPlannedKeys.addAll(receivedPlannedKeys)
    ..pendingDeposits = [...pendingDeposits]
    ..handledDepositIds.addAll(handledDepositIds)
    ..paypayTransfers.addAll(paypayTransfers)
    ..receivedTransfers.addAll(receivedTransfers)
    ..withdrawals = [...withdrawals]
    ..currentBalance = currentBalance
    ..walletCash = walletCash
    ..balanceUpdatedAt = balanceUpdatedAt
    ..balanceEnteredAt = balanceEnteredAt
    ..balanceStartedAt = balanceStartedAt
    ..handledDrawIds.addAll(handledDrawIds)
    ..balanceHistory = [...balanceHistory]
    ..budgets.addAll(budgets)
    ..goalAmount = goalAmount
    ..goalDate = goalDate
    ..reserveAmount = reserveAmount;

  static Map<String, List<T>> _copyBoxes<T>(Map<String, List<T>> m) =>
      {for (final e in m.entries) e.key: [...e.value]};

  /// 読み取り専用の見え方。数値・日時はこの時点の値、コレクションは包むだけで写さない。
  HouseholdData view() => HouseholdData(
        shifts: shifts,
        events: events,
        todos: todos,
        workplaces: workplaces,
        cardPaymentDays: cardPaymentDays,
        cardClosingDays: cardClosingDays,
        cardInterestRates: cardInterestRates,
        cardIcons: cardIcons,
        payments: payments,
        trashedPayments: trashedPayments,
        installments: installments,
        subscriptions: subscriptions,
        loans: loans,
        plannedExpenses: plannedExpenses,
        paidPlannedExpenseKeys: paidPlannedExpenseKeys,
        withdrawals: withdrawals,
        currentBalance: currentBalance,
        balanceUpdatedAt: balanceUpdatedAt,
        balanceEnteredAt: balanceEnteredAt,
        balanceStartedAt: balanceStartedAt,
        foldedDebitKeys: foldedDebitKeys,
        cardAliases: cardAliases,
        bankBillMonths: bankBillMonths,
        cardTypes: cardTypes,
        chargeLinks: chargeLinks,
        settledAt: settledAt,
        rowPayments: rowPayments,
        rowTraces: rowTraces,
        keptRows: keptRows,
        unsureDraws: unsureDraws,
        billDifferences: billDifferences,
        plannedIncomes: plannedIncomes,
        receivedPlannedKeys: receivedPlannedKeys,
        salaryReceipts: salaryReceipts,
        paidSalaryKeys: paidSalaryKeys,
        salaryPaidThroughMonth: salaryPaidThroughMonth,
        pendingDeposits: pendingDeposits,
        paypayTransfers: paypayTransfers,
        receivedTransfers: receivedTransfers,
        handledDrawIds: handledDrawIds,
        balanceHistory: balanceHistory,
        budgets: budgets,
        goalAmount: goalAmount,
        goalDate: goalDate,
        reserveAmount: reserveAmount,
        actualSalaries: actualSalaries,
        actualSalariesByWp: actualSalariesByWp,
        dataUpdatedAt: dataUpdatedAt,
        calendarAutoSync: calendarAutoSync,
        specialCalendarIds: specialCalendarIds,
        specialCalendarSigs: specialCalendarSigs,
        walletCash: walletCash,
        paymentNotes: paymentNotes,
        amazonCardOverrides: amazonCardOverrides,
        convertedPaymentKeys: convertedPaymentKeys,
        convertedSourceIds: convertedSourceIds,
        deletedSourceIds: deletedSourceIds,
        deletedDupKeys: deletedDupKeys,
        handledDepositIds: handledDepositIds,
        gmailFirstSyncDone: gmailFirstSyncDone,
      );
}
