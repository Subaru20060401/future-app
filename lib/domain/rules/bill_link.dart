// 💡 請求の中身の行き先（chargeLinks。docs/bill-and-debit-design.md §4）。
//   利用・分割の 1 回などが「どの請求に入るか」は、ふだんはカードの設定（締め日・引落日）から決まる。設定・名前を変えたときに、
//   もう引いた請求の中身だけは前の行き先のまま残すための記録。
//   ⚠️ 設定から毎回決め直すだけだと、締め日を変えたとたんに、引いた利用が次の請求に入ってもう一度引かれる（2026-12-24。F3）
import '../models/models.dart';
import '../pending/draw_ids.dart';
import 'date_keys.dart';

/// 行き先の請求。[date]: 落ちる日が、いまの設定から決まる日と違うとき（まとめる前のカードの引落日）
typedef BillLink = ({String card, DateTime month, int part, DateTime? date});

/// 保存の形: 請求の ID（card:カード:yyyy-MM、2 つ目からは #2）。日があれば @yyyy-MM-dd を付ける
String billLinkText(BillLink l) => '${cardBillId(l.card, l.month, l.part)}${l.date == null ? '' : '@${dayKey(l.date!)}'}';

/// 読めなければ null（設定から決める）
BillLink? parseBillLink(String text) {
  final at = text.lastIndexOf('@'), hasDate = at > text.lastIndexOf(':');
  final bill = parseCardBillId(hasDate ? text.substring(0, at) : text);
  if (bill == null) return null;
  if (!hasDate) return (card: bill.card, month: bill.month, part: bill.part, date: null);
  final day = text.substring(at + 1);
  return isDayKey(day) ? (card: bill.card, month: bill.month, part: bill.part, date: DateTime.parse(day)) : null;
}

// ── 中身の見分け方（chargeLinks のキー） ──
/// 明細（利用・銀行の確定）。メールの明細は作り直しても変わらないメールの ID、無ければ明細の ID
String paymentRef(Payment p) => p.sourceId.isNotEmpty ? mailRef(p.sourceId) : 'p:${p.id}';
String mailRef(String sourceId) => 'm:$sourceId';

/// 分割の全部の回（初回の請求の月を表す。2 回目からは 1 か月ずつ後）
String installmentRef(String id) => 'i:$id';

/// 分割の 1 回（[count]＝何回目か。開始日の無い以前のデータは利用月）
String installmentPartRef(String id, Object count) => 'i:$id:$count';

/// カード払いのローンの 1 回
String loanPartRef(String id, int count) => 'l:$id:$count';

/// カード払いの頭金
String downPaymentRef(String loanId) => 'd:$loanId';

/// その分割・そのローンのものか
bool isRefOfInstallment(String ref, String id) => ref == installmentRef(id) || ref.startsWith('${installmentRef(id)}:');
bool isRefOfLoan(String ref, String id) => ref == downPaymentRef(id) || ref.startsWith('l:$id:');

/// カード払いの定期の 1 か月（[useMonth]＝利用月）
String subscriptionRef(String id, DateTime useMonth) => 's:$id:${monthKey(useMonth)}';

// ── 済んだ支払いを、どこで数えたか（settledAt。キーは handledDrawIds と同じ） ──
// 💡 確認待ちの ID だけでは「済んだ」しか分からない。支払い方・カードを変えたあとも正しく数えるために、どこで数えたかを残す:
//   ・`カード|額|支払日` … デビットで払う支払いを、確認待ちで処理した。その明細（あとから届くこともある）は、もう引かない
//   ・`m:…`・`p:…`（明細の見分け方） … その明細で数えた。その明細は、ほかの支払いのものとみなさない
//   ・`card:…`（請求の ID） … そのカードの請求で数えた。その請求の処理を取り消したら、まだに戻す。確定で数えたなら、確定のある請求
//     （三井住友の確定に入っている Amazonマスターの分は、三井住友の請求）
//   ・`bank:…`（確定の ID） … その確定で数えた（ローンの請求元の確定・中身と額の合わない確定・本人が消した確定で払ってあった請求）。
//     その確定がなくなったら・引いたのを取り消したら、まだに戻す
//   ・空 … どこかは分からない（以前の記録など）
//   無ければ（以前のデータ・口座振替の支払い）、確認待ちで処理した

/// デビットで払った支払い: カード・引いた額・支払日。💡 処理したときの中身を残す。⚠️ いまの設定から決め直すと、定期を消した・支払い方法や
///   支払日を変えた・違う額で引いたときに、あとから届いた明細（届いていた明細も）を別の利用とみなして、もう一度引く（2026-12-24）
typedef DebitDue = ({String card, int amount, DateTime date});

/// [at]（settledAt の値）は、明細で数えたという記録か
bool isSettledByRow(String at) => (at.startsWith('m:') || at.startsWith('p:')) && parseDebitDue(at) == null;

String debitDueText(DebitDue d) => '${d.card}|${d.amount}|${dayKey(d.date)}';

/// 読めなければ null（いまの設定の中身で探す）
DebitDue? parseDebitDue(String text) {
  final parts = text.split('|'); // カードの名前に | が入っていても、後ろから読む
  if (parts.length < 3 || !isDayKey(parts.last)) return null;
  final amount = int.tryParse(parts[parts.length - 2]);
  return amount == null ? null : (card: parts.sublist(0, parts.length - 2).join('|'), amount: amount, date: DateTime.parse(parts.last));
}
