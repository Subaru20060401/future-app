// 💡 確認待ちの ID（処理済みの記録 handledDrawIds のキー）。
//   予想も同じ ID で「処理済み（残高に反映した／入っていると確かめた）」を見て、二重に引かない。
//   ⚠️ 形を変えると、保存してある処理済みの記録と一致しなくなる。
import '../household/keys.dart';
import '../models/money.dart';
import '../rules/date_keys.dart';

/// カードの請求（[billMonth]＝請求の月。休みで翌月にずれても変わらない）
String cardDrawId(String card, DateTime billMonth) => 'card:$card:${monthKey(billMonth)}';

/// カードの名前を変えたときの、その請求の新しい ID（[card] の請求でなければそのまま）
String renameCardInDrawId(String drawId, String card, String to) {
  if (drawId.startsWith('bank:$card|')) return 'bank:$to|${drawId.substring('bank:$card|'.length)}'; // メールの ID が無い確定
  final prefix = 'card:$card:';
  if (!drawId.startsWith(prefix) || parseMonthKey(drawId.substring(prefix.length)) == null) return drawId;
  return 'card:$to:${drawId.substring(prefix.length)}';
}

/// 銀行の引落確定（メール 1 通ごと）
String bankDrawId(Payment p) =>
    'bank:${p.sourceId.isNotEmpty ? p.sourceId : paymentDupKey(p.cardName, p.amount, p.paymentDate, p.source)}';

String subDrawId(String subId, DateTime payMonth) =>
    'sub:$subId:${monthKey(payMonth)}';

String plannedDrawId(String expenseId, DateTime date) =>
    'plan:$expenseId:${monthKey(date)}';

String loanDrawId(String loanId, DateTime payMonth) =>
    'loan:$loanId:${monthKey(payMonth)}';

String downPaymentDrawId(String loanId) => 'down:$loanId';

// 確認待ちの予定支出の ID から、払い済みの記録（paidPlannedExpenseKeys）のキーへ
String? plannedKeyOfDrawId(String drawId) {
  if (!drawId.startsWith('plan:')) return null;
  final rest = drawId.substring('plan:'.length);
  final i = rest.lastIndexOf(':');
  if (i <= 0) return null;
  return '${rest.substring(0, i)}|${rest.substring(i + 1)}';
}
