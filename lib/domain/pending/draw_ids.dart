// 💡 確認待ちの ID（処理済みの記録 handledDrawIds のキー）。
//   予想も同じ ID で「処理済み（残高に反映した／入っていると確かめた）」を見て、二重に引かない。
//   ⚠️ 形を変えると、保存してある処理済みの記録と一致しなくなる。
import '../household/keys.dart';
import '../models/money.dart';
import '../rules/date_keys.dart';

/// カードの請求（[billMonth]＝請求の月。休みで翌月にずれても変わらない）
String cardDrawId(String card, DateTime billMonth) => 'card:$card:${monthKey(billMonth)}';

/// 同じ月の [part] つ目の請求（2 枚を 1 枚にまとめたときなど、別々に落ちた・処理したもの。card_bills.dart）。1 つ目は [cardDrawId]
String cardBillId(String card, DateTime billMonth, int part) => part == 1 ? cardDrawId(card, billMonth) : '${cardDrawId(card, billMonth)}#$part';

/// カードの請求の ID を読む（カードの請求でなければ null）
({String card, DateTime month, int part})? parseCardBillId(String id) {
  if (!id.startsWith('card:')) return null;
  final i = id.lastIndexOf(':'), hash = id.indexOf('#', i);
  if (i < 'card:'.length) return null;
  final month = parseMonthKey(id.substring(i + 1, hash < 0 ? null : hash));
  final part = hash < 0 ? 1 : int.tryParse(id.substring(hash + 1));
  if (month == null || part == null || part < 1) return null;
  return (card: id.substring('card:'.length, i), month: month, part: part);
}

/// カードの名前を変えたときの、その請求の新しい ID（[card] の請求でなければそのまま）
String renameCardInDrawId(String drawId, String card, String to) {
  if (drawId.startsWith('bank:$card|')) return 'bank:$to|${drawId.substring('bank:$card|'.length)}'; // メールの ID が無い確定
  final bill = parseCardBillId(drawId);
  return bill == null || bill.card != card ? drawId : cardBillId(to, bill.month, bill.part);
}

/// 銀行の引落確定（メール 1 通ごと）
String bankDrawId(Payment p) =>
    'bank:${p.sourceId.isNotEmpty ? p.sourceId : paymentDupKey(p.cardName, p.amount, p.paymentDate, p.source)}';

/// 同じ確定の残りを、もう一度処理するときの ID（[handled]: 処理済みの ID）。ふだんは [bankDrawId]。もう一部を処理してあれば、+2・+3 …
/// 💡 1 回の処理ごとに分ける。⚠️ 同じ ID だと、1 回を取り消したときに、ほかの回の分まで戻る（2026-12-26。R3）
String nextBankDrawId(Payment p, Set<String> handled) {
  final id = bankDrawId(p);
  var n = 1;
  while (handled.contains(n == 1 ? id : '$id+$n')) {
    n++;
  }
  return n == 1 ? id : '$id+$n';
}

/// 確認待ちの ID [drawId] の、銀行の確定の ID（何回目かを除く）。銀行の確定でなければ null
String? bankRowId(String drawId) => drawId.startsWith('bank:') ? drawId.replaceFirst(RegExp(r'\+\d+$'), '') : null;

/// カードの請求・銀行の確定の ID か（あとから届く確定と、引いた額を比べるもの）
bool isBillDrawId(String drawId) => parseCardBillId(drawId) != null || bankRowId(drawId) != null;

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
