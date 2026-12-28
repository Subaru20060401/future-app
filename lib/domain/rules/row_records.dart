// 💡 明細 1 件ずつについて残しておく記録（docs/bill-and-debit-design.md §9）。
//   明細はメールから作り直すので、メールがなくなると「何を数えていたか」「どの処理が何円分を済ませたか」が分からなくなり、
//   あとから計算し直すと、引いた額がもう一度出る・引かれないまま消える（2026-12-26。GPT 再レビュー R1〜R8）。
//   ・rowPayments … 銀行の確定 1 通を、どの処理が何円分済ませたか（[RowPayments]。キーは bankDrawId）
//   ・rowTraces … なくなった明細が戻ってきたときに要ること（[RowTrace]。キーは paymentRef）
//   ・keptRows … メールがなくなっても残す明細（キーは paymentRef。残す理由は row_changes.dart の keepsWithoutMail）
//   ⚠️ どれも文字で保存する。読めないものは、取り込み・起動のときに断る（kRecordFormats。無いものとして扱うと、一部だけ引いた確定が、
//     全額済んだことになる）
import 'dart:convert';

import '../household/household_data.dart';
import '../models/models.dart';
import '../pending/draw_ids.dart';

/// 確定 1 通を済ませた処理（確認待ちの ID）→ その処理が済ませた額。
/// 💡 額は「確認待ちで見せた額」。本人が直した実際の引き落とし額（履歴の額）とは別。
/// ⚠️ これは済ませたときの事実なので、確定の額があとから変わっても書き換えない。いまの確定に何円充てるかは、読むときに決める
///   （CardBills.paymentsOf）。前は、確定が一時的に減ると記録の方を縮めていて、確定が戻ったときに、もう引いた分をもう一度聞いた
///   （2026-12-28。GPT 第 6 回レビュー F1）
typedef RowPayments = Map<String, int>;

// 済ませたときの確定の額を書いておく所（処理の ID は「種類:…」の形なので、重ならない）。
// 💡 あるのは、確定の額があとから変わって、いまの額では記録を説明できない間だけ（settled_marks.dart の keepPaidAmounts）
const String _wasKey = 'was';

String rowPaymentsText(RowPayments paid, {int? was}) => jsonEncode({...paid, _wasKey: ?was});

/// 記録 [text] を書いたときの確定の額（いまの確定の額で説明できる記録なら null）
int? confirmedWhenPaid(String? text) => parseRowPayments(text) == null ? null : (jsonDecode(text!) as Map)[_wasKey] as int?;

RowPayments? parseRowPayments(String? text) {
  if (text == null) return null;
  try {
    return {for (final e in (jsonDecode(text) as Map).entries) e.key as String: e.value as int}..remove(_wasKey);
  } catch (_) {
    return null;
  }
}

/// ありえる記録か: 空でない・確定の額（[amount]。分からなければ null）と同じ向きで、合計が確定の額を超えない。
/// ⚠️ 0 円は正しい（その確定の一部を引いたものではない、という記録。putNoPayment）。払い戻しの確定（マイナス）なら、マイナスが正しい。
///   ありえない記録を読むと、まだ引いていない残りが、何も言わずに済んだことになる（2026-12-28。GPT 第 5 回レビュー R4）
bool isPossiblePayments(RowPayments? paid, {int? amount}) {
  if (paid == null || paid.isEmpty) return false;
  final values = paid.values;
  if (amount == null) return !(values.any((v) => v < 0) && values.any((v) => v > 0));
  final sign = amount < 0 ? -1 : 1;
  return values.every((v) => v * sign >= 0) && values.fold(0, (sum, v) => sum + v) * sign <= amount * sign;
}

/// 済ませた額 [paid] のうち、いまの確定の額 [amount] に充てる分。確定の額が減って [paid] の方が多い（0 円・払い戻しになったときも）なら、
/// 全額が済んでいることにして、割合で分ける。💡 読むときだけ使う（記録は変えない）
RowPayments fittedPayments(RowPayments paid, int amount) {
  final sum = paid.values.fold(0, (sum, v) => sum + v), result = {for (final e in paid.entries) e.key: e.value * amount ~/ sum};
  final last = paid.keys.last;
  result[last] = result[last]! + amount - result.values.fold(0, (sum, v) => sum + v);
  return result;
}

/// なくなった明細について覚えておくこと（戻ってきたら、なくなる前と同じに数えるため）。
/// [beside]: 同じ日・同じ額で、その明細とは別にあった手入力（明細の ID）。戻ってきても、置き換えない。
/// [separate]: 同じ内容の別の 1 通と、別々に受け付けていた。戻ってきても、同じ内容の 1 件にまとめない。
/// [counted]: その明細で数えていた支払い（handledDrawIds のキー → settledAt の値。印が無く、額から分かっていただけなら、空）。
/// [bill]・[total]: 確定なら、その請求の ID と、確定の合計。同じ請求・同じ額で戻ってきたら、数えていた支払いも戻す。違えば戻さない
///   （確認待ちで、もう一度確かめてもらう）。利用なら、もう済んでいた請求の ID（まだなら空）
/// [row]: その明細（記録のみの行なら null）。なくなっている間に支払い方・カードの設定を変えるとき、なくなる前に戻してから変える（withLostRows）
typedef RowTrace = ({List<String> beside, bool separate, Map<String, String> counted, String bill, int total, Payment? row});

/// 戻ってきた確定についての覚え書き: その確定で数えている支払いのうち、なくなっている間に、ほかの請求の見込みとして引いてあったもの
/// （支払い → その請求の ID）。確定がまたなくなったら、その請求で済んだことに戻す（まだに戻すと、もう一度聞く）
RowTrace paidElsewhereNote(Map<String, String> places) =>
    (beside: const [], separate: false, counted: places, bill: '', total: 0, row: null);

bool isPaidElsewhereNote(Payment p, RowTrace t) => p.source == PaymentSource.bank && t.row == null && t.bill.isEmpty && t.counted.isNotEmpty;

bool isEmptyTrace(RowTrace t) => t.beside.isEmpty && !t.separate && t.counted.isEmpty && t.row == null;

String rowTraceText(RowTrace t) => jsonEncode({
      if (t.beside.isNotEmpty) 'beside': t.beside,
      if (t.separate) 'separate': true,
      if (t.counted.isNotEmpty) 'counted': t.counted,
      if (t.bill.isNotEmpty) ...{'bill': t.bill, 'total': t.total},
      'row': ?t.row?.toJson(),
    });

RowTrace? parseRowTrace(String? text) {
  if (text == null) return null;
  try {
    final m = jsonDecode(text) as Map;
    return (
      beside: [for (final v in m['beside'] as List? ?? const []) v as String],
      separate: m['separate'] == true,
      counted: {for (final e in (m['counted'] as Map? ?? const {}).entries) e.key as String: e.value as String},
      bill: m['bill'] as String? ?? '',
      total: m['total'] as int? ?? 0,
      row: m['row'] == null ? null : Payment.fromJson(m['row'] as Map<String, dynamic>),
    );
  } catch (_) {
    return null;
  }
}

/// 確認待ちの ID [drawId] が、銀行の確定のものなら、その明細（無ければ null）
Payment? rowOfDrawId(HouseholdData data, String drawId) {
  final id = bankRowId(drawId);
  return id == null ? null : data.payments.where((p) => p.source == PaymentSource.bank && bankDrawId(p) == id).firstOrNull;
}
