// 💡 家計データの正本（Phase 4-6a。設計 §4.1）。端末に保存し、書き出し・ドライブ同期する家計データの全項目を 1 つにまとめる。
//   持ち主は HouseholdStore（lib/data/stores）。AppState の同じ名前の項目はここを指す（画面・テストはそのまま使える）。
//   計算（lib/domain の各計算）は view() で作る読み取り専用の見え方（HouseholdData）だけを読む。
//   ⚠️ 書き換えられる入れ物（Phase 4-7 で不変にしないと決めた。docs/migration-progress.md）。書き換えるのは Store の取引（transact）の中
//     （Repository）と、読込・取り込み・自己修復だけ。画面から直接書き換えない（書き換えは Repository に関数で渡して取引の中で当てる）。
//   ⚠️ 項目を足したら household_codec.dart の 3 つの形（端末の保存・読込・書き出しと取り込み）にも足す。
//     足し忘れると、保存しても次の起動で消える・別の端末へ届かない（test/persistence_test.dart の往復テストが落ちる）。
//   💡 端末ごとの設定（通知・表示・ドライブ同期の記録・自動バックアップ）は家計データではないので、ここに入れない。
import '../models/models.dart';
import 'household_data.dart';

class HouseholdState {
  // 💡 この端末のデータが最後に変わった時刻（ドライブ同期の判定に使う。変更のたびに Store が進める）
  DateTime? dataUpdatedAt;

  // ── シフト・勤務先・実給料 ──
  final Map<String, List<ShiftData>> shifts = {}; // "yyyy-MM-dd" → その日のシフト
  final List<Workplace> workplaces = [];
  final Map<String, int> actualSalaries = {}; // 旧: "yyyy-MM" → 月合計の実給料（後方互換のため残す）
  final Map<String, int> actualSalariesByWp = {}; // 新: "yyyy-MM|勤務先キー" → 実給料
  final Set<String> paidSalaryKeys = {}; // 受け取り済みの給料 "勤務先ID|yyyy-MM"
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
  final Map<String, String> paymentNotes = {}; // メール由来の明細の sourceId → 手書きの利用先メモ
  final Map<String, String> amazonCardOverrides = {}; // Amazon 明細の sourceId → 付け替え先のカード
  List<Payment> payments = [];
  List<Installment> installments = [];
  List<Subscription> subscriptions = [];
  List<Loan> loans = [];
  final Set<String> foldedDebitKeys = {}; // 残高へ畳み込み済みのデビット（dupKey）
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
  DateTime? balanceUpdatedAt; // 予想のゲート（入金・引落の反映でも進む）
  DateTime? balanceEnteredAt; // 残高そのものを入力した時刻（反映の推定に使う。旧データは null）
  final Set<String> handledDrawIds = {}; // 処理済みの確認待ちの ID
  List<BalanceEntry> balanceHistory = [];

  // ── 予算・目標 ──
  final Map<String, int> budgets = {}; // 支出の内訳のラベル → 月の予算
  int goalAmount = 0; // 0 = 未設定
  DateTime? goalDate; // 目標年月（その月末までに達成したい）

  /// 計算に渡す読み取り専用の見え方。数値・日時はこの時点の値、コレクションは包むだけで写さない。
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
        foldedDebitKeys: foldedDebitKeys,
        cardAliases: cardAliases,
        bankBillMonths: bankBillMonths,
        plannedIncomes: plannedIncomes,
        receivedPlannedKeys: receivedPlannedKeys,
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
        actualSalaries: actualSalaries,
        actualSalariesByWp: actualSalariesByWp,
      );
}
