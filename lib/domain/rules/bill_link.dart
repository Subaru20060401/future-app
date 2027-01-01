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

/// [ref] が分割の 1 回なら、その分割の全部の回（違えば null）
String? wholeInstallmentRef(String ref) => ref.startsWith('i:') ? ref.substring(0, ref.lastIndexOf(':')) : null;

/// カード払いのローンの 1 回
String loanPartRef(String id, int count) => '${loanRef(id)}:$count';

/// カード払いのローンの全部の回
String loanRef(String id) => 'l:$id';

/// カード払いの頭金
String downPaymentRef(String loanId) => 'd:$loanId';

/// その分割・そのローンのものか
bool isRefOfInstallment(String ref, String id) => ref == installmentRef(id) || ref.startsWith('${installmentRef(id)}:');
bool isRefOfLoan(String ref, String id) => ref == downPaymentRef(id) || ref.startsWith('${loanRef(id)}:');

/// カード払いの定期の 1 か月（[useMonth]＝利用月）
String subscriptionRef(String id, DateTime useMonth) => '${subscriptionAllRef(id)}:${monthKey(useMonth)}';

/// カード払いの定期の全部の月
String subscriptionAllRef(String id) => 's:$id';

/// まだの支払い [ref] を、[month] の請求では、どの 1 件に入れてあったか（値＝その請求。カードごとに 1 つずつ、改行で区切る。支払いを直した・
/// 締め日を変えたとき）:
///   ・来ている確定に「入っているかもしれない」と入れてある … 入っていると分かったわけではないので、ほかの所へ直したら、まだのまま
///     （⚠️ 書いておかないと、間違えて直して戻しただけで、済んだことになって、引かれないまま消える。2026-12-27。独立レビュー）
///   ・いまはほかの所にある … 戻したら、前と同じ所に入れる（中身の分からない確定に入れてあったもの・確定とは別の 1 件に分けてあったもの）
String enteredRef(String ref, DateTime month) => 'e:${monthKey(month)}:$ref';

/// [enteredRef] の記録なら、その支払い（違えば null）
String? refOfEntered(String key) => key.startsWith('e:') ? key.substring(_enteredHead) : null;
DateTime monthOfEntered(String key) => readMonthKey(key.substring(2, _enteredHead - 1))!;
final int _enteredHead = enteredRef('', DateTime(2000)).length;

/// 三井住友の確定 [row]（paymentRef）には入っていない（別に引く）と決めた、Amazonマスターの請求（値＝請求の ID。改行で区切る）。
/// 💡 1 通の確定に、Amazonマスターの分がどこまで入っているかは書かれていないので、額で決める。⚠️ 決めたことを書かずに、ほかの操作のたびに
///   額で決め直すと、別に引くことにした、まだの 2,100 円が、もう 1 枚の三井住友の確定（余り 3,500 円）に入って、引かれないまま消える
///   （2026-12-27。独立レビュー）
String apartRef(String row) => 'n:$row';

/// [apartRef] の記録なら、その確定（違えば null）
String? rowOfApart(String key) => key.startsWith('n:') ? key.substring(2) : null;

/// 確定 [row] には入っていないと書いてある請求の ID
Set<String> apartFrom(Map<String, String> links, String row) => switch (links[apartRef(row)]) { final text? => {...text.split('\n')}, _ => const {} };

/// [enteredRef]・[apartRef] の記録か（いまの行き先ではない）
bool isPlaceNote(String key) => refOfEntered(key) != null || rowOfApart(key) != null;

/// 記録（chargeLinks の 1 件）として読めるか。⚠️ 読めない行き先を「無い」とみなすと、引いた利用を、次の請求でもう一度引く
bool isBillLinkRecord(String key, String text) {
  bool isList() => text.split('\n').every((at) => parseBillLink(at) != null);
  if (rowOfApart(key) case final row?) return row.isNotEmpty && isList();
  if (!key.startsWith('e:')) return parseBillLink(text) != null;
  return key.length > _enteredHead && key[_enteredHead - 1] == ':' && parseMonthKey(key.substring(2, _enteredHead - 1)) != null && isList();
}

/// 記録 [links]（chargeLinks）のうち、いまの行き先（[isPlaceNote] を除く）
Iterable<String> placedLinks(Map<String, String> links) => [for (final e in links.entries) if (!isPlaceNote(e.key)) e.value];

/// カード [card] の [month] の請求では、支払い [ref] をどの 1 件に入れてあったか（[enteredRef]。無ければ null）
BillLink? enteredPlaceOf(Map<String, String> links, String ref, DateTime month, String card) => [
      for (final text in (links[enteredRef(ref, month)] ?? '').split('\n'))
        if (parseBillLink(text) case final at? when at.card == card) at,
    ].firstOrNull;

/// [enteredPlaceOf] を [billId] にする（同じカードの前の記録は消す）
void putEnteredPlace(Map<String, String> links, String ref, DateTime month, String billId) {
  final key = enteredRef(ref, month), card = parseCardBillId(billId)?.card;
  if (card == null || card.contains('\n')) return; // 改行で区切るので、書けない（名前の欄は 1 行だが、読めない記録は作らない）
  links[key] = [
    billId,
    for (final text in (links[key] ?? '').split('\n'))
      if (parseBillLink(text) case final at? when at.card != card) text,
  ].join('\n');
}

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
