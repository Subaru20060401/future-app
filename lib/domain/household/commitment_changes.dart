// 💡 決まった支払い（定期・ローン・頭金・分割）を変える・消すときに、もう払った回を、もう一度引かない（docs/bill-and-debit-design.md §5）。
//   同じ 1 回の支払いでも、支払い方で「済んだ」の印の場所が違う:
//   ・口座振替・手動払い・デビット … 確認待ちの ID（sub:・loan:・down:）か、デビットの明細
//   ・カード払い … 入っている請求（card:）か、請求の確定
//   ⚠️ 印を移さずに支払い方だけを変えると、済んだ回が新しい支払い方の未処理としてもう一度出る（2026-12-24。口座振替で引いた定期を
//     カード払いにすると翌月の請求に入る・クレジットをデビットに直すと先月の分をもう一度聞く、など）
import '../expense/card_bills.dart';
import '../models/models.dart';
import '../pending/draw_ids.dart';
import '../rules/bill_link.dart';
import '../rules/billing_rules.dart';
import '../rules/date_keys.dart';
import 'household_calc.dart';
import 'household_state.dart';

/// [ids] の定期・ローン・分割を変える（[change] の中で変える・消す）
void changeCommitments(HouseholdState s, DateTime now, Set<String> ids, void Function() change) {
  final before = _Uses(s, now, ids);
  // デビットで処理した支払いの中身を残す（口座振替のときに処理して、あとからデビットに直したものは、まだ書いていない）
  for (final key in before.byKey.keys) {
    if (!s.handledDrawIds.contains(key) || s.handledDebitDues.containsKey(key)) continue;
    if (before.calc.billing.debitDueOf(key) case final due?) s.handledDebitDues[key] = debitDueText(due);
  }
  final settled = {for (final e in before.byKey.entries) if (e.value.settled) e.key};
  change();
  if (settled.isEmpty) return;

  final after = _Uses(s, now, ids);
  final parts = HandledParts(s, after.calc);
  for (final MapEntry(:key, value: use) in after.byKey.entries) {
    if (!settled.contains(key) || use.settled) continue;
    final bill = use.bill;
    if (bill == null) {
      // 明細は、もう別に数えてある（先に届いて残高から引いた・カードの請求で引いた）
      if (s.handledDrawIds.add(key)) s.handledDebitDues.putIfAbsent(key, () => kDebitDueWithoutRow);
    } else if (!bill.isConfirmed) {
      parts.put(use.ref, bill.card, bill.month);
    }
  }
}

/// もう引いた中身を、処理済みの別の 1 件（2 件目以降の請求）にする
class HandledParts {
  HandledParts(this._s, this._calc);

  final HouseholdState _s;
  final HouseholdCalc _calc; // 移す前の請求
  final Map<String, int> _parts = {};

  void put(String ref, String card, DateTime month) {
    final part = _parts[cardDrawId(card, month)] ??= () {
      final used = {for (final b in _calc.bills.ofCard(card, month)) b.part};
      var n = 2;
      while (used.contains(n) || _s.handledDrawIds.contains(cardBillId(card, month, n))) {
        n++;
      }
      return n;
    }();
    _s.chargeLinks[ref] = billLinkText((card: card, month: month, part: part, date: null));
    _s.handledDrawIds.add(cardBillId(card, month, part));
  }
}

typedef _Use = ({String ref, CardBill? bill, bool settled});

/// 決まった支払いの 1 回ずつ（予想・確認待ちがさかのぼる 1 年と、処理済みの印のある月）。
/// キーは支払い方によらない: 定期は利用月・ローンは返済の月（確認待ちの ID と同じ形）、分割は何回目か（bill_link.dart）
class _Uses {
  _Uses(HouseholdState s, DateTime now, Set<String> ids) : calc = HouseholdCalc(s.view(), now) {
    final months = {
      for (var i = -13; i <= 2; i++) DateTime(now.year, now.month + i),
      for (final id in s.handledDrawIds)
        if (id.startsWith('sub:') || id.startsWith('loan:'))
          if (ids.contains(id.substring(id.indexOf(':') + 1, id.lastIndexOf(':'))))
            if (parseMonthKey(id.substring(id.lastIndexOf(':') + 1)) case final m?) ...[m, DateTime(m.year, m.month + 1)],
    };
    for (final m in months) {
      _addBilled(ids, m);
      _addFromAccount(ids, m);
    }
  }

  final HouseholdCalc calc;
  final Map<String, _Use> byKey = {};

  BillingRules get _rules => calc.billing;

  void _addBilled(Set<String> ids, DateTime month) {
    final useMonth = DateTime(month.year, month.month - 1);
    for (final b in calc.bills.of(month)) {
      for (final c in [...b.charges, ...b.subscriptions]) {
        if (c.kind == ChargeKind.usage) continue;
        final end = c.kind == ChargeKind.downPayment ? c.ref.length : c.ref.lastIndexOf(':');
        final id = c.ref.substring(c.ref.indexOf(':') + 1, end);
        if (!ids.contains(id)) continue;
        final key = switch (c.kind) {
          ChargeKind.subscription => subDrawId(id, useMonth),
          ChargeKind.loan => loanDrawId(id, month),
          ChargeKind.downPayment => downPaymentDrawId(id),
          _ => c.ref,
        };
        byKey[key] = (ref: c.ref, bill: b, settled: calc.bills.isHandled(b) || calc.bills.isExplained(b));
      }
    }
  }

  void _addFromAccount(Set<String> ids, DateTime month) {
    final useMonth = DateTime(month.year, month.month - 1);
    void add(String key, String ref, {bool byBank = false}) => byKey[key] =
        (ref: ref, bill: null, settled: byBank || calc.data.handledDrawIds.contains(key) || _rules.isSpentByDebit(key));
    bool fromAccount(String method) => method.isEmpty || method == kManualPayMethod || _rules.isDebitCard(method);
    for (final x in calc.data.subscriptions) {
      if (ids.contains(x.id) && x.isUsedIn(month) && fromAccount(x.method)) add(subDrawId(x.id, month), subscriptionRef(x.id, month));
    }
    for (final l in calc.data.loans) {
      if (!ids.contains(l.id)) continue;
      final n = l.countIn(useMonth), down = l.downPaymentDate;
      if (n > 0 && fromAccount(l.method)) {
        add(loanDrawId(l.id, month), loanPartRef(l.id, n), byBank: _rules.hasLoanBankBill(l, month));
      }
      if (l.hasDownPayment && down != null && down.year == month.year && down.month == month.month && fromAccount(l.downPaymentMethod)) {
        add(downPaymentDrawId(l.id), downPaymentRef(l.id), byBank: _rules.hasDownPaymentBankBill(l, month));
      }
    }
  }
}
