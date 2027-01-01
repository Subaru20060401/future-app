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

/// 確定 1 通を済ませた処理（確認待ちの ID）→ その処理で残高から引いた額（多く引いて残高に戻した分は除く）。引かずに「残高に入っている」と
/// 確かめただけなら、そのとき出ていた額。
/// ⚠️ これは済ませたときの事実なので、確定の額があとから変わっても書き換えない。いまの確定に何円充てるかは、読むときに決める
///   （CardBills.paymentsOf）。前は、確定が一時的に減ると記録の方を縮めていて、確定が戻ったときに、もう引いた分をもう一度聞いた
///   （2026-12-28。GPT 第 6 回レビュー F1）
typedef RowPayments = Map<String, int>;

/// 確定の残りを、出ていた額と違う額で引いた（本人が実際の額を打った）ときに、どこまで済んだと確かめたか。
/// [amount]: 出ていた額。この分は済んだ。[drawn]: 引いた額。[rows]: そのときの、その請求の確定と、残高に戻した行（ID → 額。CardBills.stateOf）。
/// [until]: そのあと、確定が変わってから残りを処理した ID（その処理がある間は、引いた額で数える）
/// ⚠️ 確かめたのは、そのときの確定について。確定の額が変わった・もう 1 通が届いた・多く引いた分を残高に戻したら、引いた額で数え直す。前は [amount] だけを書いていて、
///   4,000 円の差額を 3,000 円と打って引いたあとで確定が 1,500 円増えると、まだの 2,500 円のうち 1,000 円が、どこにも出なかった
///   （2027-01-01。GPT 第 7 回レビュー G2）。元の確定に戻れば、また済んだことになる
typedef SettledAs = ({int amount, int drawn, Map<String, int> rows, String? until});

/// 確定 1 通の記録。[was]: 引いた額 [paid] を説明できる確定の額（いまの確定の額で説明できるなら null。settled_marks.dart の keepPaidAmounts）
/// [settled]: 出ていた額と違う額で引いた処理 → どこまで済んだと確かめたか
typedef RowRecord = ({RowPayments paid, int? was, Map<String, SettledAs> settled});

// 処理の ID は「種類:…」の形なので、重ならない
const String _wasKey = 'was', _settledKey = 'settled';

String rowPaymentsText(RowPayments paid, {int? was, Map<String, SettledAs> settled = const {}}) => jsonEncode({
      ...paid,
      _wasKey: ?was,
      if (settled.keys.any(paid.containsKey))
        _settledKey: {
          for (final MapEntry(key: by, value: c) in settled.entries)
            if (paid.containsKey(by)) by: {'amount': c.amount, 'drawn': c.drawn, 'rows': c.rows, if (paid.containsKey(c.until)) 'until': c.until},
        },
    });

/// 記録 [text] を読む（無い・読めなければ null）
RowRecord? parseRowRecord(String? text) {
  if (text == null) return null;
  try {
    final m = jsonDecode(text) as Map<String, dynamic>, was = m.remove(_wasKey) as int?, settled = m.remove(_settledKey) as Map<String, dynamic>?;
    return (
      paid: {for (final e in m.entries) e.key: e.value as int},
      was: was,
      settled: {
        for (final MapEntry(key: by, value: c as Map) in (settled ?? const <String, dynamic>{}).entries)
          by: (
            amount: c['amount'] as int,
            drawn: c['drawn'] as int,
            rows: {for (final e in (c['rows'] as Map).entries) e.key as String: e.value as int},
            until: c['until'] as String?,
          ),
      },
    );
  } catch (_) {
    return null;
  }
}

RowPayments? parseRowPayments(String? text) => parseRowRecord(text)?.paid;

/// 記録 [text] の引いた額を説明できる確定の額（いまの確定の額で説明できる記録なら null）
int? confirmedWhenPaid(String? text) => parseRowRecord(text)?.was;

/// 記録 [r] の処理 [by] は、いまも、出ていた額が済んだと言えるか: 引いた額のうち残高に戻した分が無く、確定も変わっていない（[isSame]）
bool isStillSettled(RowRecord r, String by, bool Function(Map<String, int> rows) isSame) => switch (r.settled[by]) {
      final c? => r.paid[by] == c.drawn && !r.paid.containsKey(c.until) && isSame(c.rows),
      null => false,
    };

/// 記録 [r] の処理ごとに、確定の何円分が済んだか
RowPayments settledAmounts(RowRecord r, bool Function(Map<String, int> rows) isSame) => r.settled.isEmpty
    ? r.paid
    : {for (final e in r.paid.entries) e.key: isStillSettled(r, e.key, isSame) ? r.settled[e.key]!.amount : e.value};

/// 正しい形の記録か（kRecordFormats）
bool isRowRecord(String text) {
  final r = parseRowRecord(text);
  return r != null && isPossiblePayments(r.paid) && r.settled.values.every((c) => c.amount > 0 && c.drawn >= 0 && c.rows.isNotEmpty);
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
