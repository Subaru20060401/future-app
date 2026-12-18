// 💡 確認待ちの ID（処理済みの記録 handledDrawIds のキー）。
//   予想も同じ ID で「処理済み（残高に反映した／入っていると確かめた）」を見て、二重に引かない。
//   ⚠️ 形を変えると、保存してある処理済みの記録と一致しなくなる。
import '../rules/date_keys.dart';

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
