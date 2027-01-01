// 💡 明細がなくなる・戻る・作り直されるときに、もう引いたお金と「どこで数えたか」を保つ（docs/bill-and-debit-design.md §9）。
//   明細はメールから作り直すので、Gmail のメールを捨てると明細もなくなる。お金の動きまでなかったことになると困るので:
//   ① もう残高に反映した明細（引いた・残高に入っていると確かめた）は、メールがなくなっても残す（keepsWithoutMail）
//   ② まだ反映していない明細はなくす（取得結果が正本）。戻ってきたときに要ることだけ覚えておく（rowTraces）
//   ③ なくなった確定で数えていた支払いは、まだに戻す。同じ確定が戻ってきたら、もう一度その確定で数える
//   ④ 本人が消した確定をもう引いてあれば、その確定で払った請求の方を処理済みにする
//   ⚠️ 以前は、なくなった明細について何も覚えていなかった。引いた確定がなくなると見込みがもう一度出る・確定が戻ると別のカードに移した
//     定期が 2 回引かれる・メールが戻ると別の買い物が消える、など（2026-12-26。GPT 再レビュー R1・R4・R6・R8）
import 'dart:math';

import '../expense/card_bills.dart';
import '../models/models.dart';
import '../pending/draw_ids.dart';
import '../rules/bill_link.dart';
import '../rules/billing_rules.dart';
import '../rules/card_type.dart';
import '../rules/date_keys.dart';
import '../rules/row_records.dart';
import 'balance_fold.dart';
import 'bill_links.dart' show inheritLink;
import 'commitment_changes.dart';
import 'debit_ledger.dart';
import 'difference_notes.dart';
import 'household_calc.dart';
import 'household_state.dart';
import 'keys.dart';
import 'settled_marks.dart';

/// メールがなくなっても残す明細か: もう残高に反映してある・手入力の代わりに入った・本人がゴミ箱から戻した
bool keepsWithoutMail(HouseholdCalc calc, Payment p) {
  final ref = paymentRef(p), bills = calc.bills, handled = calc.data.handledDrawIds;
  if (calc.data.keptRows.contains(ref)) return true; // 一度残したものは、本人が消すまで残す
  if (p.infoOnly) return false;
  if (p.source == PaymentSource.bank) return bills.paymentsOf(p).keys.any((by) => bankRowId(by) == bankDrawId(p));
  // デビットは、使った時点で口座から引かれている（いまの残高からも引いて見せている）
  if (calc.billing.isDebitUse(p)) return true;
  final at = calc.data.settledAt[ref];
  if (handled.contains(ref) && (at == null || at.isEmpty || handled.contains(at))) return true;
  final bill = bills.billOf(p);
  return bill != null && bills.isPaid(bill);
}

/// 明細を作り直す・消す・戻す・確定が何月の請求かを変える（[change]）。
/// 支払いを数えた請求に確定がなくなったら（メールがなくなった・ほかの月の請求だったなど）、その支払いを、まだに戻す。確定が戻ったら、その逆。
/// 届いた確定が、もう見込みで引いた請求のものなら、引いた額を充てる（差額を聞く。difference_notes.dart）。[placed]: 本人が、何月の請求かを決めた確定
T changeRows<T>(HouseholdState s, DateTime now, T Function() change, {Payment? placed}) {
  final counted = confirmedMarks(s, now), rows = {for (final p in s.payments) if (p.source == PaymentSource.bank) p.id: p};
  final amounts = {for (final p in rows.values) bankDrawId(p): p.amount};
  final result = keepCounted(s, now, change);
  keepPaidAmounts(s, before: amounts);
  if (counted.isNotEmpty) _releaseGone(s, now, counted);
  final fresh = [for (final p in s.payments) if (p.source == PaymentSource.bank && !rows.containsKey(p.id)) p];
  final back = {for (final p in fresh) if (parseRowTrace(s.rowTraces[paymentRef(p)] ?? '')?.row?.amount == p.amount) p}; // なくなっていた確定
  _returnRows(s, now);
  final same = {for (final p in s.payments) if (rows[p.id]?.amount == p.amount && p.id != placed?.id) p.id};
  matchEstimates(s, now, back: back, arrived: [...fresh, for (final p in s.payments) if (p.id == placed?.id) p], touched: {
    for (final p in rows.values) if (!same.contains(p.id)) ...?parseRowPayments(s.rowPayments[bankDrawId(p)])?.keys,
  });
  linkPlacedRows(s, now, fresh: fresh);
  return result;
}

// 支払いを数えた確定（[counted]。変える前の confirmedMarks）がなくなった・替わったら、その支払いをまだに戻す
void _releaseGone(HouseholdState s, DateTime now, Map<String, List<Payment>> counted) {
  final after = confirmedMarks(s, now), gone = <String>{}, partly = <String>{};
  bool isIn(List<Payment> rows, Payment p) => rows.any((r) => r.id == p.id && r.amount == p.amount);
  counted.forEach((at, rows) {
    if (s.handledDrawIds.contains(at)) return; // 処理済みになった請求（handOverDeleted）で数えた支払いは、済んだまま
    final left = after[at];
    if (left != null && rows.every((p) => isIn(left, p))) return;
    // ⚠️ 確定が来ているかだけでなく、同じ確定かを見る。1 回の取得で、額の違う確定に替わると、入っていない支払いが、引かれないまま消える
    //   （2026-12-26。額が同じなら、送り直し）
    final isReplaced = left == null || !rows.any((p) => isIn(left, p)) && sumOf(left) != sumOf(rows);
    (isReplaced ? gone : partly).add(at);
  });
  if (gone.isEmpty && partly.isEmpty) return;
  final before = PaymentUses(s, now), places = {...s.settledAt}, released = releaseMarks(s, gone);
  // なくなっている間に、ほかの請求の見込みとして引いてあった支払いは、その請求で済んだまま。
  // ⚠️ まだに戻すと、確定の額が直っただけで、もう引いた支払いをもう一度聞く（2027-01-01。独立レビューの乱数）
  for (final MapEntry(:key, value: place) in _paidPlaces(s, {for (final at in gone) ...counted[at]!}).entries) {
    if (released.remove(key)) markSettled(s, key, place);
  }
  final uses = PaymentUses(s, now, keys: released);
  // いまもその請求の中身なら、替わった確定に入っている（別には聞かない）
  bool isInPlace(String key) {
    final bill = uses.byKey[key]?.bill, at = places[key];
    return bill != null && after.containsKey(at) && uses.calc.bills.sharing(bill).any((b) => b.id == at);
  }

  askSeparately(s, now, before, {
    for (final key in released) if (!isInPlace(key)) key,
    for (final at in partly) ...releaseMovedOut(s, now, at),
  });
}

/// 明細・支払いを足す・分割にする・戻す（[change]）。[adding]: 足す・戻す明細。[placed]: 本人が、何月の請求かを決めた確定
T changeContents<T>(HouseholdState s, DateTime now, T Function() change, {Payment? adding, Payment? placed}) =>
    withLostRows(s, now, () => changeRows(s, now, change, placed: placed), adding: adding);

/// なくなっている明細（メールがなくなった・本人が消した）があるときに、支払い方・カードの設定・処理の状態を変える（[change]）。
/// なくなる前の状態に戻してから変えて、もう一度なくす。なくなっていない時に変えたのと、いつも同じ結果になる。
/// [adding]: [change] で足す・戻す明細。[removing]: 本人が消す明細（なくなっている明細があるときの順番が要るので、ここで消す）
/// ⚠️ なくなったまま変えると、確定に入っていないと分かっている支払いを請求に混ぜたり（戻ってきた確定に入っているとみなされて、引かれない
///   まま消える）、確定で数えた支払いをまだに戻したり、別のカードの確定済みの請求に、戻ってきた利用が紛れたりする。操作ごとに条件を
///   足しても、足りない所が残る（2026-12-26。独立レビュー）
T withLostRows<T>(HouseholdState s, DateTime now, T Function() change, {Payment? adding, Payment? removing}) {
  final lost = _lostRows(s, now, adding);
  if (lost.isEmpty) {
    final result = change();
    dropRows(s, now, [?removing]);
    return result;
  }
  final letGo = holdPlacedRows(s, now);
  // あとでなくなったものから戻す（1 つずつ、その明細がなくなる直前の状態に戻っていく）。
  // ⚠️ 確定と利用のどちらかを先に決めて戻すと、なくなる前には無かった組み合わせで額が合うことがあり、別の支払いを済みとみなす
  for (final rows in _steps(s, [for (final t in lost.values.toList().reversed) t.row!])) {
    changeRows(s, now, () => s.payments.addAll(rows));
  }
  final result = change();
  final rows = {
    for (final p in s.payments)
      if (lost.containsKey(paymentRef(p))) paymentRef(p): p,
  };
  final twins = {for (final MapEntry(key: ref, value: p) in rows.entries) if (_hasTwin(s, p)) ref}; // まとめて、同じ内容になった
  // なくした順に
  for (final some in _steps(s, [for (final ref in lost.keys) ?rows[ref], ?removing], oneBank: true)) {
    dropRows(s, now, some);
  }
  // 同じ内容の別の 1 件と分かっているものは、そのまま
  for (final MapEntry(key: ref, value: was) in lost.entries) {
    final t = parseRowTrace(s.rowTraces[ref] ?? '');
    if (t == null || t.separate || !was.separate && !twins.contains(ref)) continue;
    s.rowTraces[ref] = rowTraceText((beside: t.beside, separate: true, counted: t.counted, bill: t.bill, total: t.total, row: t.row));
  }
  letGo();
  return result;
}

// 順に処理する明細 [rows] を、いっしょに処理してよいものごとに分ける: 同じ請求の月の中では、続いている確定・続いている利用ごと。
// 違う月の請求は、互いに影響しないので、いっしょでよい（1 件ずつ家計の全部を計算し直すと、何十件も消した人では 1 秒近くかかる）。
// [oneBank]: 同じ月の確定は 1 件ずつ（handOverDeleted は、残っている確定を見る。覚える合計も、そのとき残っていた分だけ）
List<List<Payment>> _steps(HouseholdState s, List<Payment> rows, {bool oneBank = false}) {
  final billing = BillingRules(s.view());
  final out = <List<Payment>>[], last = <DateTime, (int, bool)>{}; // 請求の月 → いちばんあとの [out] の番号と、確定か
  for (final p in rows) {
    final isBank = p.source == PaymentSource.bank;
    final month = isBank ? billing.billMonthOf(p).month : billing.billMonthOfUsage(p);
    final (at, wasBank) = last[month] ?? (-1, !isBank);
    final step = wasBank != isBank || isBank && oneBank ? at + 1 : at;
    if (step == out.length) out.add([]);
    out[step].add(p);
    last[month] = (step, isBank);
  }
  return out;
}

// 戻ってきた確定（請求ごと）を、請求の月が重ならないように分ける（1 組ずつ、まとめて計算する）
Iterable<List<Map<Payment, RowTrace>>> _perMonth(Map<String, Map<Payment, RowTrace>> confirmed) {
  final out = <List<Map<Payment, RowTrace>>>[], count = <DateTime?, int>{};
  confirmed.forEach((id, traces) {
    final month = parseCardBillId(id)?.month, at = count.update(month, (n) => n + 1, ifAbsent: () => 0);
    if (at == out.length) out.add([]);
    out[at].add(traces);
  });
  return out;
}

// 戻すと、なくなる前の状態になる明細（なくした順）。
// ・代わりの明細がもうあるもの（送り直しのメール・手で打ち直した利用）は戻さない
// ・利用: もう済んだ請求に入るものは戻さない（なくなる前から済んでいた請求なら戻す）
// ・確定: 同じ請求の確定が何通かなくなっていることがある: 合わせて 1 つの請求だったもの・代わりの確定が届いて、それもなくなったもの。
//   あとになくなったものから順に戻していき、合計が、なくなったときの合計（RowTrace.total）と合う所まで。
//   ⚠️ 代わりの確定が届いている請求に、前の確定も戻すと、2 通を合わせた額の請求になる
Map<String, RowTrace> _lostRows(HouseholdState s, DateTime now, Payment? adding) {
  final except = adding == null ? null : paymentRef(adding);
  final lost = {
    for (final e in s.rowTraces.entries)
      if (e.key != except)
        if (parseRowTrace(e.value) case final t? when t.row != null && ![...s.payments, ?adding].any((o) => _standsFor(o, t))) e.key: t,
  };
  if (lost.isEmpty) return const {};
  final back = {
    for (final MapEntry(key: ref, value: t) in lost.entries)
      if (t.row!.source != PaymentSource.bank) ref,
  };
  CardBills billsWith(Iterable<Payment> rows) => HouseholdCalc((s.copy()..payments.addAll(rows)).view(), now).bills;
  final bills = billsWith([?adding]);
  for (final id in {for (final t in lost.values) if (t.row!.source == PaymentSource.bank) t.bill}) {
    final at = parseCardBillId(id);
    if (at == null) continue;
    final bill = bills.ofCard(at.card, at.month).where((b) => b.id == id).firstOrNull;
    var amount = bill == null ? 0 : bill.rows.fold(0, (sum, p) => sum + p.amount);
    final group = <String>[];
    for (final MapEntry(key: ref, value: t) in lost.entries.toList().reversed) {
      if (t.bill != id || t.row!.source != PaymentSource.bank) continue;
      amount += t.row!.amount;
      group.add(ref);
      if (amount == t.total) back.addAll(group);
    }
  }
  lost.removeWhere((ref, _) => !back.contains(ref));
  final all = billsWith([?adding, for (final t in lost.values) t.row!]);
  return lost
    ..removeWhere((_, t) {
      final bill = all.billOf(t.row!);
      return bill != null && bill.id != t.bill && all.isPaid(bill);
    });
}

// [o] は、なくなった明細 [t] の代わりか（手入力が代わりになるのは、利用だけ。引落確定の代わりにはならない）
bool _standsFor(Payment o, RowTrace t) {
  final row = t.row!;
  if (row.source == PaymentSource.manual || !_sameDayAmount(o, row)) return false;
  if (o.source == PaymentSource.manual) return row.source.isPurchase && !t.beside.contains(o.id);
  return !t.separate && o.source == row.source && o.paymentDate == row.paymentDate;
}

/// 買い物の明細 [p] を、分割払い [i] にする
void convertRow(HouseholdState s, DateTime now, Payment p, Installment i) => withLostRows(s, now, () {
      changeRows(s, now, () {
        s.installments.add(i);
        inheritLink(s, paymentRef(p), i.id);
        s.payments.removeWhere((e) => e.id == p.id);
      });
      inheritMark(s, paymentRef(p), installmentPartRef(i.id, 1)); // もう払った買い物なら、初回も済んでいる
    });

/// 明細 [rows] をなくす（本人が消した・withLostRows）
void dropRows(HouseholdState s, DateTime now, List<Payment> rows) {
  if (rows.isEmpty) return;
  final before = HouseholdCalc(s.view(), now), ids = {for (final p in rows) p.id};
  changeRows(s, now, () {
    rememberLostRows(s, before, rows);
    for (final p in rows) {
      handOverDeleted(s, before, p);
    }
    settleGoneRows(s, before.billing, rows, before.billing.isInHandledBill); // デビットの利用を消すと、残高に戻る
    s.payments.removeWhere((p) => ids.contains(p.id));
  });
}

/// 利用の明細 [p] を外して取り込み直すあいだ、いま並んでいる、同じカード・日・額の手入力を、別の買い物として残す（[rows]: いまの明細）
void keepManualsBeside(HouseholdState s, Payment p, List<Payment> rows) {
  final beside = [for (final o in rows) if (o.source == PaymentSource.manual && _sameDayAmount(o, p)) o.id];
  if (p.source != PaymentSource.usage || beside.isEmpty) return;
  s.rowTraces.putIfAbsent(
      paymentRef(p), () => rowTraceText((beside: beside, separate: false, counted: const {}, bill: '', total: 0, row: null)));
}

/// なくなる明細 [lost]（メールがなくなった・本人が消した）について、戻ってきたときに要ることを覚える。⚠️ なくす前に呼ぶ（[before]: いまの計算）
void rememberLostRows(HouseholdState s, HouseholdCalc before, List<Payment> lost) {
  final bills = before.bills, places = <String, String>{};
  // いっしょになくなったものは、利用がそろってから確定が戻るように、確定を先に覚える（withLostRows は、あとのものから戻す）
  final inOrder = [for (final bank in [true, false]) ...lost.where((p) => (p.source == PaymentSource.bank) == bank)];
  for (final p in inOrder) {
    final isBank = p.source == PaymentSource.bank;
    if (isBank) {
      final month = before.billing.billMonthOf(p).month;
      if (bills.ofCard(p.cardName, month).length > 1) linkMonthRows(s, bills, p.cardName, month);
    }
    final isMail = p.source != PaymentSource.manual, key = paymentDupKey(p.cardName, p.amount, p.paymentDate, p.source);
    final bill = isBank ? _billOfRow(bills, before.billing, p) : null, paidIn = isBank ? null : bills.billOf(p);
    final trace = (
      beside: [
        for (final o in s.payments)
          if (p.source == PaymentSource.usage && o.source == PaymentSource.manual && _sameDayAmount(o, p)) o.id,
      ],
      separate: isMail && (s.deletedDupKeys.contains(key) || s.convertedPaymentKeys.contains(key) || _hasTwin(s, p)),
      counted: bill != null
          ? _countedBy(s, bills, bill, p)
          : {
              ...?parseRowTrace(s.rowTraces[paymentRef(p)])?.counted,
              for (final e in s.settledAt.entries) if (e.value == paymentRef(p)) e.key: e.value, // この利用で払った定期など
            },
      bill: bill?.id ?? (paidIn != null && bills.isPaid(paidIn) ? paidIn.id : ''),
      total: bill?.amount ?? 0,
      row: p.infoOnly ? null : p,
    );
    _paidPlaces(s, [p]).forEach((key, place) {
      if (s.settledAt[key] == bill?.id || s.settledAt[key] == bankDrawId(p)) places[key] = place;
    });
    s.rowTraces
      ..remove(paymentRef(p)) // なくなった順に並べる
      ..[paymentRef(p)] = rowTraceText(trace);
  }
  places.forEach((key, place) => markSettled(s, key, place));
  // 見込みも確認待ちも、1 年より前にはさかのぼらないので、それより前の明細は要らない
  final oldest = DateTime(before.now.year - 1, before.now.month);
  for (final MapEntry(:key, :value) in s.rowTraces.entries.toList()) {
    var t = parseRowTrace(value);
    if (t == null) continue;
    if (t.row?.paymentDate.isBefore(oldest) ?? false) {
      t = (beside: t.beside, separate: t.separate, counted: t.counted, bill: t.bill, total: t.total, row: null);
    }
    isEmptyTrace(t) ? s.rowTraces.remove(key) : s.rowTraces[key] = rowTraceText(t);
  }
}

// 確定 [rows] で数えている支払いのうち、ほかの請求の見込みとして引いてあるもの → その請求（覚え書き paidElsewhereNote）
Map<String, String> _paidPlaces(HouseholdState s, Iterable<Payment> rows) => {
      for (final p in rows)
        if (parseRowTrace(s.rowTraces[paymentRef(p)]) case final note? when isPaidElsewhereNote(p, note))
          for (final e in note.counted.entries) if (s.handledDrawIds.contains(e.value)) e.key: e.value,
    };

// 同じ内容のメールの明細が、もう 1 件あるか
bool _hasTwin(HouseholdState s, Payment p) {
  final key = paymentDupKey(p.cardName, p.amount, p.paymentDate, p.source);
  return p.source != PaymentSource.manual &&
      s.payments.any((o) => o.id != p.id && o.source == p.source && paymentDupKey(o.cardName, o.amount, o.paymentDate, o.source) == key);
}

bool _sameDayAmount(Payment a, Payment b) =>
    a.cardName == b.cardName && a.amount == b.amount && dayKey(a.paymentDate) == dayKey(b.paymentDate);

CardBill? _billOfRow(CardBills bills, BillingRules rules, Payment row) {
  final id = bills.idOfRow(row);
  return bills.ofCard(row.cardName, rules.billMonthOf(row).month).where((b) => b.id == id).firstOrNull;
}

// 確定 [row]（請求 [bill]）で数えている支払い（→ 印の値。印が無く、額がぴったり合うことから分かるだけなら、空）。
Map<String, String> _countedBy(HouseholdState s, CardBills bills, CardBill bill, Payment row) => {
      for (final e in s.settledAt.entries)
        if (e.value == bankDrawId(row) || e.value == bill.id && !bills.isHandled(bill)) e.key: e.value,
      for (final e in countedInConfirmation(bills, bill).entries)
        if (e.value.id == bill.id && !s.settledAt.containsKey(e.key)) e.key: '',
      // そのものを引いてあって、その分をこの確定に充ててある支払い（_countAgain）
      for (final by in (parseRowPayments(s.rowPayments[bankDrawId(row)]) ?? const <String, int>{}).keys)
        if (isOwnPayer(by)) by: bill.id,
    };

// 戻ってきた明細を、なくなる前と同じに数える
void _returnRows(HouseholdState s, DateTime now) {
  final rows = {for (final p in s.payments) if (p.source == PaymentSource.bank) bankDrawId(p)};
  for (final key in [for (final e in s.settledAt.entries) if (parseCardBillId(e.key) != null && rows.contains(e.value)) e.key]) {
    unmarkSettled(s, key); // 消した確定で済ませたことにしてあった請求（handOverDeleted）は、確定の方で見る
  }
  if (s.rowTraces.isEmpty) return;
  // あとでなくなったものから（同じ支払いを 2 通で数えていたことがあれば、あとの方が正しい）
  final byRef = {for (final p in s.payments) paymentRef(p): p}, back = <Payment, RowTrace>{};
  for (final ref in s.rowTraces.keys.toList().reversed) {
    final p = byRef[ref], trace = p == null ? null : parseRowTrace(s.rowTraces[ref]);
    if (p == null || trace != null && isPaidElsewhereNote(p, trace)) continue;
    s.rowTraces.remove(ref);
    if (trace != null) back[p] = trace;
  }
  final confirmed = <String, Map<Payment, RowTrace>>{}; // 請求 → 戻ってきた確定（1 つの請求に何通か来ていることもある）
  for (final MapEntry(key: row, value: trace) in back.entries) {
    if (row.source == PaymentSource.bank) {
      (confirmed[trace.bill] ??= {})[row] = trace;
      continue;
    }
    // この利用で払った支払い。なくなっている間に払ったものは、そのまま（同じ支払いなら、本人が明細の方を消す）。それを取り消したら、また
    // この利用で払ったことにする（reopenDraw）ので、覚えておく
    final paid = {...trace.counted}..removeWhere((key, _) => !s.handledDrawIds.contains(key));
    trace.counted.forEach((key, at) {
      if (!paid.containsKey(key)) markSettled(s, key, at);
    });
    if (paid.isNotEmpty) {
      s.rowTraces[paymentRef(row)] = rowTraceText((beside: const [], separate: false, counted: paid, bill: '', total: 0, row: null));
    }
  }
  for (final group in _perMonth(confirmed)) {
    _countAgain(s, now, group);
  }
}

typedef _Counted = ({CardBill bill, Map<String, int> elsewhere, Map<Payment, Map<String, String>> places, bool folded});

// 戻ってきた確定 [group]（請求ごと。月は重ならない）で、なくなる前に数えていた支払いを、もう一度その確定で数える
void _countAgain(HouseholdState s, DateTime now, List<Map<Payment, RowTrace>> group) {
  final uses = PaymentUses(s, now), confirmed = confirmedMarks(s, now).keys.toSet();
  final counted = [for (final traces in group) ?_markAgain(s, uses, confirmed, traces)];
  if (counted.isEmpty) return;
  // ⚠️ 印を付けてから数える（印の無いうちは、三井住友の確定に入っていない Amazonマスターの分まで、この確定で済ませたように見える）
  final marked = HouseholdCalc(s.view(), now).bills;
  for (final c in counted) {
    _payAgain(s, marked, c);
  }
  if (counted.any((c) => c.folded)) foldDebits(s, now); // デビットの利用として引いてあった分は、残高に戻した（確定の方で引く）
}

// 戻ってきた確定 [traces]（同じ請求のもの）で数える支払いに、印を付ける。数え直すものが無ければ null。
// [confirmed]: 確定が来ている印（ここで付けた分も足す）
_Counted? _markAgain(HouseholdState s, PaymentUses uses, Set<String> confirmed, Map<Payment, RowTrace> traces) {
  final bills = uses.calc.bills, bill = _billOfRow(bills, uses.rules, traces.keys.first);
  if (bill == null || bill.id != traces.values.first.bill) return null;
  if (!traces.values.any((t) => t.total == bill.amount)) {
    // 2 通の合計で数えていて、もう 1 通がまだ戻っていないなら、そろうまで待つ。額が変わったのなら、もう一度確かめてもらう。
    // ⚠️ 合計がもう前より多ければ、待っても合わない（待たせておくと、代わりに来ていた確定がなくなって戻っただけで、数え直してしまう。2026-12-26）
    final waiting = traces.values.any((t) => bill.amount < t.total) &&
        s.rowTraces.values.map(parseRowTrace).nonNulls.any((t) => t.bill == bill.id && t.row?.source == PaymentSource.bank);
    if (waiting) traces.forEach((p, t) => s.rowTraces[paymentRef(p)] = rowTraceText(t));
    return null;
  }
  // 印の無かった支払いは、中身がなくなる前のままなら、また額から分かる。
  // ⚠️ 印のあったものは、中身が同じでも付け直す（三井住友の確定に入っていない、別の 1 件の Amazonマスターの分は、印から決めている。
  //   付け直さないと、入っているとみなして、引かれないまま消える。2026-12-26）
  final known = countedInConfirmation(bills, bill), counted = <String, String>{};
  for (final t in traces.values.toList().reversed) {
    t.counted.forEach((key, at) => counted[key] = at.isEmpty ? counted[key] ?? '' : at);
  }
  counted.removeWhere((key, at) => at.isEmpty && known.containsKey(key));
  if (counted.isEmpty) return null;

  final rowOf = {for (final MapEntry(key: p, value: t) in traces.entries) for (final key in t.counted.keys) key: p};
  // なくなっている間に、ほかの確定で数えたか（⚠️ Amazonマスターの分など、同じ確定に入っているほかの請求は、ほかの確定ではない）
  bool isCountedElsewhere(String key) {
    if (s.handledDrawIds.contains(key)) return s.settledAt[key] != bill.id && confirmed.contains(s.settledAt[key]);
    final at = uses.byKey[key]?.bill, by = at == null ? null : countedInConfirmation(bills, at)[key];
    return by != null && by.id != bill.id;
  }

  final elsewhere = <String, int>{}, places = <Payment, Map<String, String>>{};
  var folded = false;
  for (final MapEntry(:key, value: at) in counted.entries) {
    if (isCountedElsewhere(key)) continue;
    // なくなっている間に、ほかの所（いまの支払い方）で払ったなら、その分は、もう引いてある
    final other = _paidMeanwhile(s, uses, bill, key), place = other?.$1;
    if (other case (final by, final amount)?) elsewhere[by] = (elsewhere[by] ?? 0) + amount;
    // ⚠️ そのもの（定期など）を引いた・入っている請求を「確認した」（取り消しは無い）なら、印は書き換えない（どこで済んだかが消えて、
    //   確定がまたなくなると、もう一度聞く）
    // 💡 なくなっている間に見込みで引いた請求では、そのとき入っていた支払いだけを払った。もう動かしてあった支払いは、この確定で数える
    if (other == null || other.$1 != key && bills.drawnFor(other.$1) != null) {
      final isOutside = !s.handledDrawIds.contains(key) && isOutsideDrawn(bills, bill.id, key);
      final to = isOutside ? bankDrawId(rowOf[key]!) : (at.isEmpty ? bill.id : at);
      markSettled(s, key, to);
      confirmed.add(to);
      if (place != null) (places[rowOf[key]!] ??= {})[key] = place;
    }
    folded = folded || s.payments.any((p) => paymentRef(p) == key && s.foldedDebitKeys.contains(debitKeyOf(p)));
  }
  // ⚠️ その処理で引いた額まで（0 円と打って済ませた請求の中身を、引いたことにして確定から引かない。2027-01-01。独立レビューの乱数）
  elsewhere.updateAll((by, amount) => min(amount, bills.drawnFor(by) ?? amount));
  return (bill: bill, elsewhere: elsewhere, places: places, folded: folded);
}

// 数え直した請求の確定に、もう済ませた処理と額を残す（[marked]: 印を付けたあとの計算）
void _payAgain(HouseholdState s, CardBills marked, _Counted counted) {
  // なくなっている間に見込みで引いた請求は、引いた額だけ。
  // ⚠️ 見込みで処理した請求の確定は、額が違っても差を聞かない（全額を済みとみなす）。そのまま使うと、この確定で数えていた支払いが
  //   決まらず、見込みの方を取り消したときに、確定とその支払いの両方をもう一度聞く
  final paid = <String, int>{}, rows = counted.bill.rows, ids = {for (final p in rows) bankDrawId(p)};
  for (final written in [true, false]) {
    for (final p in rows.where((p) => s.rowPayments.containsKey(bankDrawId(p)) == written)) {
      marked.paymentsOf(p).forEach((by, amount) {
        // 確定そのものの処理は、その 1 通の分だけ。⚠️ その確定がなくなっている間に、ほかの 1 通へ充ててあった分も足すと、引いた額より多く済んだ
        //   ことになって、残りが消える（2027-01-01。独立レビューの乱数）
        if (bankRowId(by) case final row? when row != bankDrawId(p) && ids.contains(row)) return;
        final was = paid[by] ?? 0, drawn = written ? null : marked.paidByEstimate(by);
        paid[by] = drawn == null || was + amount <= drawn ? was + amount : (was > drawn ? was : drawn);
      });
    }
  }
  counted.elsewhere.forEach((by, amount) => paid.putIfAbsent(by, () => amount));
  // なくなっている間に、この請求そのものを見込みで引いた。⚠️ 見ないと、先に Amazonマスターを引いた記録のある確定が戻ったときに、
  //   三井住友の分をもう一度聞く（2026-12-28）
  final own = marked.paidByEstimate(counted.bill.id) ?? 0;
  if (own > 0) paid.putIfAbsent(counted.bill.id, () => own);
  _splitPayments(s, rows, paid);
  counted.places.forEach((p, places) => s.rowTraces[paymentRef(p)] = rowTraceText(paidElsewhereNote(places)));
}

// 請求の確定 [rows] を済ませた処理と額 [paid] を、1 通ずつに分けて残す（確定そのものの処理は、その 1 通に。ほかは、もう書いてある 1 通、
// 額の同じ 1 通、無ければ前から順に）
// ⚠️ もう書いてある分を、額の同じ別の 1 通へ移すと、移された方は記録がなくなって、全額が済んだことになる（9,000 円の確定に 1,500 円と書いて
//   あったのを、1,500 円の確定へ移して、残りの 7,500 円が消えた。2027-01-01）
void _splitPayments(HouseholdState s, List<Payment> rows, Map<String, int> paid) {
  final rest = {...paid};
  final splits = {for (final p in rows) p: <String, int>{bankDrawId(p): ?rest.remove(bankDrawId(p))}};
  int left(Payment p) => p.amount - splits[p]!.values.fold(0, (sum, v) => sum + v);
  for (final MapEntry(key: by, value: amount) in rest.entries) {
    if (amount == 0) {
      // 見込みで引いてあるけれど、この確定には入っていない、という記録（putNoPayment）。⚠️ 消すと、確定の全額が済んだことになる
      for (final p in rows) {
        if (parseRowPayments(s.rowPayments[bankDrawId(p)])?.containsKey(by) ?? false) splits[p]![by] = 0;
      }
      continue;
    }
    var more = amount;
    void give(Payment p, int most) {
      final part = [more, left(p), most].reduce(min);
      if (part <= 0) return;
      splits[p]!.update(by, (v) => v + part, ifAbsent: () => part);
      more -= part;
    }

    for (final p in rows) {
      give(p, parseRowPayments(s.rowPayments[bankDrawId(p)])?[by] ?? 0);
    }
    final same = [for (final p in rows) if (more > 0 && left(p) == more) p];
    for (final p in same.isEmpty ? rows : [same.first]) {
      give(p, more);
    }
  }
  splits.forEach((p, split) {
    final id = bankDrawId(p), record = parseRowRecord(s.rowPayments[id]);
    // 済ませたあとで確定の額が変わった・出ていた額と違う額で引いた。いまの額で分け直すと、引いた額の記録が変わる
    if (record != null && (record.was != null || record.settled.isNotEmpty)) return;
    // 全額をその 1 通として引いたなら、書かなくても、確定の印で分かる。⚠️ 一部だけなら残す（消すと、全額を引いたことになる。2027-01-01。独立レビュー）
    final isWhole = split.length == 1 && split[id] == p.amount;
    split.isEmpty || isWhole ? s.rowPayments.remove(id) : s.rowPayments[id] = rowPaymentsText(split);
  });
}

// 支払い [key] を払った処理と、その額（見込みで引いた、ほかの請求の分として払ったなら、その請求）
(String, int)? _paidMeanwhile(HouseholdState s, PaymentUses uses, CardBill bill, String key) {
  final bills = uses.calc.bills;
  if (s.handledDrawIds.contains(key)) {
    final at = s.settledAt[key], amount = bills.drawnFor(key) ?? uses.rules.amountOf(key);
    if (amount == null) return null;
    // 引いたあとで、また別の支払い方に直した
    if (at != null && at != bill.id && parseCardBillId(at) != null && bills.drawnFor(at) != null) return (at, amount);
    return at != null && parseDebitDue(at) == null ? null : (key, amount); // ほかの確定・明細で数えた
  }
  final use = uses.byKey[key], other = use?.bill;
  if (use == null || other == null || other.id == bill.id || !bills.isHandled(other)) return null;
  return (other.id, use.charge!.amount);
}

/// 明細 [gone] がなくなった・消したとき。その明細で数えていた支払いは、お金をもう引いてあれば（[isPaid]）済んだまま、
/// まだならもう一度聞く。[rules]: なくなる前の判定
void settleGoneRows(HouseholdState s, BillingRules rules, Iterable<Payment> gone, bool Function(Payment p) isPaid) {
  for (final p in gone) {
    final ref = paymentRef(p), paid = isPaid(p);
    final keys = {
      if (!rules.isHandledAsDue(p))
        for (final id in rules.spentDrawIds) if (rules.debitRowOf(id)?.id == p.id) id,
      for (final e in s.settledAt.entries) if (e.value == ref) e.key,
    };
    for (final key in keys) {
      paid ? markSettled(s, key, ref) : unmarkSettled(s, key);
    }
  }
}

/// 本人が確定 [row] を消すとき: もう全部引いてあれば、その確定で払った請求・ローンの方を処理済みにする（確定がなくなると見込みに戻り、
/// もう一度聞いてしまう）。引いたのを取り消したら、まだに戻る（reopenDraw）。
/// 💡 一部だけ引いてあるときは、どの請求の分か決められないので、しない（確認待ちで「引いた記録がある」と知らせる。pending.dart）
void handOverDeleted(HouseholdState s, HouseholdCalc before, Payment row) {
  final bills = before.bills, id = bankDrawId(row);
  if (row.source != PaymentSource.bank || row.infoOnly || bills.settledPartOf(row) < row.amount) return;
  if (!bills.paymentsOf(row).keys.any((by) => bankRowId(by) == id)) return; // 見込みの方で処理した
  // 同じ請求の、先になくなった確定に、まだ引いていないものがある（引いたのを取り消した）なら、全部は引いていない
  final bill = _billOfRow(bills, before.billing, row)?.id;
  for (final MapEntry(:key, :value) in s.rowTraces.entries) {
    final t = parseRowTrace(value);
    final other = key == paymentRef(row) || t?.bill != bill ? null : t?.row;
    if (other != null && other.source == PaymentSource.bank && t!.total >= other.amount + row.amount && !s.handledDrawIds.contains(bankDrawId(other))) return;
  }
  for (final key in _paidBy(before, row)) {
    if (!s.handledDrawIds.contains(key)) markSettled(s, key, id);
  }
}

/// 引いた確定の明細がもう無い記録を、請求とつなぐ（形式 4 までの版は、メールがなくなると明細も消していた）。変えたら true。
/// ・ゴミ箱に残っている確定なら、その請求（ほかのカードをまとめてあれば、確定の額で中身を説明できるときだけ）
/// ・履歴だけなら、合う請求が 1 つに決まるときだけ（GoneDraws.matchOf）。決められなければ何もしない（確認待ちで知らせる）
/// 残高・履歴は変えない。何度走らせても同じ
bool linkGoneDraws(HouseholdState s, DateTime now) {
  var changed = false;
  for (final p in s.trashedPayments) {
    if (p.source != PaymentSource.bank || s.payments.any((o) => paymentRef(o) == paymentRef(p))) continue;
    if (s.settledAt.containsValue(bankDrawId(p))) continue;
    final was = s.handledDrawIds.length, calc = HouseholdCalc((s.copy()..payments.add(p)).view(), now), bill = _billOfRow(calc.bills, calc.billing, p);
    // ⚠️ 確定を消したあとでほかのカードをまとめたのなら、いまの中身は、まとめたカードの、まだの請求かもしれない（2026-12-28）
    if (bill != null && bill.hasContents && s.cardAliases.entries.any((e) => e.value == bill.card && e.key != e.value) && !calc.bills.countsAll(bill)) {
      final isDrawn = s.handledDrawIds.contains(bankDrawId(p)), isOpen = !s.handledDrawIds.contains(bill.id);
      if (isDrawn && isOpen && !s.handledDrawIds.contains(s.unsureDraws[bill.id])) {
        s.unsureDraws[bill.id] = bankDrawId(p);
        changed = true;
      }
      continue;
    }
    handOverDeleted(s, calc, p);
    changed = changed || s.handledDrawIds.length > was;
  }
  // 古い記録から。1 つ決まれば、次の月の候補も絞れる
  final gone = HouseholdCalc(s.view(), now).pending.goneDraws.entries.toList()..sort((a, b) => a.entry.at.compareTo(b.entry.at));
  for (final (:entry, :rowId) in gone) {
    final match = HouseholdCalc(s.view(), now).pending.goneDraws.matchOf(entry);
    if (match == null) continue;
    markSettled(s, match.id, rowId);
    changed = true;
  }
  return changed;
}

// 確定 [row] だけで払っている請求・ローン（ほかの確定も来ている請求は、確定のまま）
Iterable<String> _paidBy(HouseholdCalc calc, Payment row) sync* {
  final bills = calc.bills, rules = calc.billing, month = rules.billMonthOf(row).month;
  final loan = rules.loanForBankBillingName(row.cardName), bill = _billOfRow(bills, rules, row);
  if (loan != null) {
    yield loanDrawId(loan.id, month);
    if (rules.isDownPaymentBill(row, loan)) yield downPaymentDrawId(loan.id);
  }
  if (bill == null || bill.rows.length > 1) return;
  if (loan == null || bill.hasContents) yield bill.id;
  for (final b in bills.of(month)) {
    if (b.covered && bills.confirmationOf(b)?.id == bill.id) yield b.id; // Amazonマスターの分など
  }
  // 遅れて届く Amazonマスターの利用も、この確定に入っている（三井住友のカードが 2 枚あれば、どちらの確定に入るか分からないので、聞く）
  final cards = {
    rules.resolveCardName(kAmazonDefaultCard), // 一覧から外していても、注文の利用はこの名前で届く
    ...calc.data.cardPaymentDays.keys,
    for (final p in calc.data.payments) p.cardName,
  };
  if (bill.part > 1 || rules.typeOf(bill.card) != CardType.smbc || cards.any((c) => c != bill.card && rules.typeOf(c) == CardType.smbc)) return;
  for (final card in cards) {
    if (rules.typeOf(card) == CardType.amazon && bills.ofCard(card, month).isEmpty) yield cardBillId(card, month, 1);
  }
}
