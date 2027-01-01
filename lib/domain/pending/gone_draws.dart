// 💡 確定のメールで引いたのに、いまはその確定が無い記録（履歴の行）と、それがどの請求・ローンの分だったかの候補。
//   以前の版は、引いた確定のメールがなくなると明細も消していた。請求の見込みがもう一度出て、もう一度引くよう聞いてしまう
//   （2026-12-26。GPT 再レビュー R4）。いまの版は明細を残す（row_changes.dart）ので、新しくは起きない。
//   ・まだの候補がちょうど 1 つで、引いた日にいちばん近く、額も合うなら、その請求は済んでいる（linkGoneDraws）
//   ・それ以外は決めつけない。確認待ちで「引いた記録がある」と知らせて、本人に確かめてもらう（earlierDrawFor）
//   ⚠️ 額が近いだけで済みにすると、まだの請求が黙って消える。毎月同じ額のカードもあるので、日付も見る
import '../expense/card_bills.dart';
import '../household/household_data.dart';
import '../income/paydays.dart' show kReceiptWindowDays;
import '../models/models.dart';
import '../rules/billing_dates.dart';
import '../rules/billing_rules.dart';
import '../rules/date_keys.dart';
import 'draw_ids.dart';

/// 以前の版の履歴の行で、カードの名前が分からないときの言葉
const String kDefaultDrawLabel = '引き落とし';

/// 引いた記録の候補（確認待ちの ID・額・引き落とし日）。[open]: まだ引いていない見込み
typedef GoneDrawCandidate = ({String id, int amount, DateTime date, bool open});

class GoneDraws with HouseholdView {
  GoneDraws(this.data, {required this.billing, required this.bills});

  @override
  final HouseholdData data;
  final BillingRules billing;
  final CardBills bills;

  /// 確定（[rowId]＝bankDrawId）は無く、どの請求で済ませたことにしたかの印も無い、引いた記録
  late final List<({BalanceEntry entry, String rowId})> entries = () {
    final known = {
      for (final p in payments) if (p.source == PaymentSource.bank) bankDrawId(p),
      ...settledAt.values,
    };
    return [
      for (final e in balanceHistory)
        if (e.kind == BalanceEntryKind.draw && e.amount != 0 && handledDrawIds.contains(e.sourceKey)) // 0 円なら、引いていない
          if (bankRowId(e.sourceKey!) case final id? when !known.contains(id)) (entry: e, rowId: id),
    ];
  }();

  /// [entry] で引いたと言えるもの: まだの候補がそれだけで（カードの名前が無い記録なら、どのカードにも）、引いた日までのいちばん近い
  /// 引き落とし日のもので、額も同じ。決められなければ null。
  /// ⚠️ 額が同じだけでは決めない。額の違う今月の請求（通知の来ない利用がある）を引いた記録で、同じ額の先月の請求や、ほかのカードの
  ///   請求が済んだことになり、まだの請求が黙って消える（2026-12-26。独立レビュー）
  GoneDrawCandidate? matchOf(BalanceEntry entry) {
    final all = candidatesOf(entry), open = [for (final c in all) if (c.open) c];
    if (open.length != 1 || open.single.amount != entry.amount) return null;
    return all.any((c) => c.date.isAfter(open.single.date)) ? null : open.single;
  }

  /// [entry] で引いたかもしれないもの（同じカード・ローンで、引いた日までの 62 日。済んでいる・確定が来ているものも含む）。
  /// 記録にカードの名前が無い（以前の版の「引き落とし」）なら、どのカードでもありうる
  List<GoneDrawCandidate> candidatesOf(BalanceEntry entry) {
    final anyCard = entry.label.isEmpty || entry.label == kDefaultDrawLabel;
    // 💡 名前を変えたあとで、前の名前をほかのカードに使っていることもある（どちらのカードか分からないので、両方を候補にする）
    final cards = {entry.label, billing.resolveCardName(entry.label)}, loan = billing.loanForBankBillingName(entry.label);
    final last = DateTime(entry.at.year, entry.at.month, entry.at.day);
    bool near(DateTime d) => !d.isAfter(last) && daysApart(d, last) <= kReceiptWindowDays;
    final out = <GoneDrawCandidate>[];
    for (var back = 0; back <= 3; back++) {
      final month = DateTime(last.year, last.month - back);
      for (final b in bills.of(month)) {
        if (b.total > 0 && near(b.date) && (anyCard || cards.contains(b.card))) {
          out.add((id: b.id, amount: b.total, date: b.date, open: !b.isConfirmed && !handledDrawIds.contains(b.id)));
        }
      }
      for (final l in loans) {
        final amount = l.isFromAccount ? l.amountIn(DateTime(month.year, month.month - 1)) : 0;
        final date = drawDateInMonth(l.payDay, month);
        if (amount > 0 && near(date) && (anyCard || l.id == loan?.id)) {
          final id = loanDrawId(l.id, month);
          out.add((id: id, amount: amount, date: date, open: !billing.hasLoanBankBill(l, month) && !handledDrawIds.contains(id)));
        }
      }
    }
    return out;
  }

  /// 確認待ちの [drawId] を、もう引いたかもしれない記録（いちばん新しいもの。無ければ null）
  BalanceEntry? earlierDrawFor(String drawId) {
    if (parseCardBillId(drawId) == null && !drawId.startsWith('loan:')) return null;
    BalanceEntry? found;
    for (final (:entry, rowId: _) in entries) {
      if (found != null && !entry.at.isAfter(found.at)) continue;
      if (candidatesOf(entry).any((c) => c.open && c.id == drawId)) found = entry;
    }
    return found;
  }
}
