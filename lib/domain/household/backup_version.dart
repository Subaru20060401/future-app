/// 書き出しの形式の番号。⚠️ 項目を足す・意味を変えるときは上げる（古い版が、知らない項目を捨てて上書きしないように断れる）
///   2（2026-12-23）: 給料の受け取りの記録 salaryReceipts（paidSalaryKeys は、以前の版のための写しになった）・
///     勤務先の退職済みの日 workplaces[].retiredOn
///   3（2026-12-23）: 定期支払いの終了月 subscriptions[].endMonth・確保しておきたい金額 reserveAmount
///   4（2026-12-24）: カードの支払い方 cardTypes・請求の中身の行き先 chargeLinks・処理した、デビットで払う支払いの中身
///     settledAt・残高を最初に動かした時刻 balanceStartedAt
///     （docs/bill-and-debit-design.md）
///   5（2026-12-26）: 銀行の確定を済ませた処理と額 rowPayments・なくなった明細の覚え書き rowTraces・メールがなくなっても残す明細
///     keptRows（同 §9）
///   6（2026-12-26）: 前に引いた分か決められない引き落とし unsureDraws・以前の版のための控え（kept_records.dart。同 §10）
///   7（2026-12-28）: 見込みで引いた請求に届いた確定との差額 billDifferences（difference_records.dart）
const int kBackupVersion = 7;
