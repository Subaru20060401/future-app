// 💡 残高の予想（③）と、その材料（支払日の入出金②）。予想の式は _forecastLinesOf の 1 か所。
//   月末・内訳・日ごとの並び・最低残高・足りない日・カレンダーの引き落としは、すべてここから作る。
//   規則（何をいつ引くか）は材料の関数（incomeForecastIn と同じ分岐・transfersForecastIn・
//   drawBreakdownOf・subscriptionDrawsIn・oneTimeExpensesIn）にあり、_forecastLinesOf は行に並べるだけ。
//   ⚠️ 以前は「起点＋入金−引き落とし−一度きり」が 7 か所に書かれていた。足し引きを増やすときは _forecastLinesOf にだけ足す。
//   計算中に保存・通知・状態の変更はしない（読み取りだけ）。
import '../expense/card_bills.dart';
import '../expense/expense.dart';
import '../household/debit_ledger.dart';
import '../household/household_data.dart';
import '../household/keys.dart';
import '../income/income.dart';
import '../models/models.dart';
import '../pending/draw_ids.dart';
import '../rules/bill_link.dart';
import '../rules/billing_dates.dart';
import '../rules/billing_rules.dart';
import '../rules/date_keys.dart';
import 'forecast.dart';
import 'forecast_change.dart';

// 💡 日付つきのお金の動き（予想の谷を見つけるためだけに使う）。
//   amount は ＋が入金・−が引き落とし。
class CashEvent {
  final DateTime date;
  final String label;
  final int amount;
  const CashEvent({required this.date, required this.label, required this.amount});
}

class ForecastEngine with HouseholdView {
  ForecastEngine(this.data, this.now,
      {required this.billing, required this.income, required this.expense, required this.bills});

  @override
  final HouseholdData data;
  final DateTime now;
  final BillingRules billing;
  final IncomeCalc income;
  final ExpenseCalc expense;
  final CardBills bills;

  // 予測に足す予定入金（残高編集日より後のものだけ）
  int plannedIncomeForecastIn(DateTime month) => income.plannedIncomesIn(month)
      .where((e) => forecastInclude(e.date))
      .fold(0, (s, e) => s + e.income.amount);

  // 💡 n月に口座へ入る予定の出金（予想に足すぶん）。
  //   残高を書いた日より後に振り込まれる予定のものだけ（それ以前は残高に入っている）。
  List<PayPayTransfer> transfersForecastIn(DateTime month) => income.pendingTransfers
      .where((t) =>
          t.scheduledDate.year == month.year &&
          t.scheduledDate.month == month.month &&
          _unaskedInclude(t.scheduledDate))
      .toList();

  // ⚠️ 着いたかを聞く画面が無い入金だけは、残高が最後に動いた日（balanceUpdatedAt）より後のものだけ。
  //   ・PayPay の出金（銀行の入金のお知らせで受け取る）
  //   ・勤務先を 1 つも登録していないときの給料（確認待ちは勤務先ごとに聞く）
  //   予定日を過ぎて残高が動いたら、もう入っているとみなして外す。残すと、入金を手で足したあとも同じ額をもう一度足し、残高を書き直すまで
  //   見込みが多いままになる
  bool _unaskedInclude(DateTime d) => _isAfterDay(d, balanceUpdatedAt);

  int transferForecastIn(DateTime month) =>
      transfersForecastIn(month).fold(0, (s, t) => s + t.amount);

  // 月あたりの純増ペース（来月末 − 今月末）。収入(給料日入金)−支出の見込み。
  int get monthlyNetPace => nextMonthBalance - thisMonthBalance;

  // 目標到達の予測。目標未設定なら null。
  ({int goal, DateTime date, int monthsLeft, int pace, int projected, bool achievable, int requiredMonthly})?
      savingsForecast() {
    if (goalAmount <= 0 || goalDate == null) return null;
    final monthsLeft =
        ((goalDate!.year - now.year) * 12 + (goalDate!.month - now.month)).clamp(0, 600);
    final pace = monthlyNetPace;
    final projected = currentBalance + pace * monthsLeft;
    final required = monthsLeft > 0
        ? ((goalAmount - currentBalance) / monthsLeft).ceil()
        : (goalAmount - currentBalance);
    return (
      goal: goalAmount,
      date: goalDate!,
      monthsLeft: monthsLeft,
      pace: pace,
      projected: projected,
      achievable: projected >= goalAmount,
      requiredMonthly: required,
    );
  }

  // 💡 payMonth に口座から落ちる、口座払いのローンの返済（予想の drawBreakdownOf と同じ規則）。
  //   n月の返済＝n-1月の利用月のぶん。銀行の引落確定がある月は確定のほうを使うので出さない。
  //   日付は返済日（休みなら翌営業日）。確認待ちで処理済みかどうかは見ない（呼び出し側で見る）。
  List<({Loan loan, int amount, DateTime date})> accountLoanDrawsIn(DateTime payMonth) {
    final useMonth = DateTime(payMonth.year, payMonth.month - 1);
    final out = <({Loan loan, int amount, DateTime date})>[];
    for (final l in expense.activeLoansIn(useMonth)) {
      if (!l.isFromAccount && !billing.isDebitCard(l.method)) continue; // デビットの返済も、返済日に口座から出る
      if (billing.hasLoanBankBill(l, payMonth) || billing.isSpentByDebit(loanDrawId(l.id, payMonth))) continue;
      final amount = l.amountIn(useMonth);
      if (amount <= 0) continue;
      // ⚠️ 返済日はそのローンのもの。名前で引くと、同じ名前のローンが 2 本あるとき 2 本とも 1 本目の日になる（2026-12-24）
      out.add((loan: l, amount: amount, date: drawDateInMonth(l.payDay, payMonth)));
    }
    return out;
  }

  // 口座払いの頭金の日付（頭金が無い・カード払い・銀行確定済みなら null）。予想と確認待ちで同じ判定。
  DateTime? accountDownPaymentDateOf(Loan l) {
    final d = l.downPaymentDate;
    if (!l.hasDownPayment || d == null) return null;
    if (!l.isDownPaymentFromAccount && !billing.isDebitCard(l.downPaymentMethod)) return null;
    final month = DateTime(d.year, d.month);
    // ⚠️ 頭金は日付どおりの月。翌月の請求では消さない。
    return billing.hasDownPaymentBankBill(l, month) || billing.isSpentByDebit(downPaymentDrawId(l.id)) ? null : d;
  }

  // 💡 その月に一度だけ出ていくお金（ローンの頭金＋予定支出）。
  //   月々の返済や定期費用と違って、実際の日付の月にそのまま引く。
  List<({String key, String label, int amount, DateTime date})> oneTimeExpensesIn(DateTime month) {
    final out = <({String key, String label, int amount, DateTime date})>[];
    for (final l in loans) {
      final d = accountDownPaymentDateOf(l);
      if (d == null || d.year != month.year || d.month != month.month) continue;
      // 💡 確認待ちで処理した頭金は、もう残高に反映した（または入っていると確かめた）
      if (handledDrawIds.contains(downPaymentDrawId(l.id))) continue;
      out.add((key: downPaymentDrawId(l.id), label: '${l.name} 頭金', amount: l.downPayment, date: d));
    }
    for (final e in expense.plannedExpensesIn(month)) {
      final x = e.expense;
      // 💡 一度きりの予定は、日付を直しても同じものと分かるように、月を付けない
      out.add((key: x.monthly ? plannedDrawId(x.id, e.date) : 'plan:${x.id}', label: x.title, amount: x.amount, date: e.date));
    }
    out.sort((a, b) => a.date.compareTo(b.date));
    return out;
  }

  // 予想に入れるぶん（残高を書いた日より後のものだけ＝二重に引かない）
  int oneTimeExpenseForecastIn(DateTime month) => oneTimeExpensesIn(month)
      .where((e) => forecastInclude(e.date))
      .fold(0, (s, e) => s + e.amount);

  // 💡 デビットの利用が、本人が残高を入力したあとのものか（使った時点で口座から引かれるので、それまでの分は入力した残高に入っている）。
  //   残高を書いた日が無い（未編集）なら過去全部を引くと誤るので false。
  //   ・時刻の分かる利用（メール）は、入力した時刻と比べる。⚠️ 日付だけで比べると、入力する前に使ったデビットの通知が、同じ日のあとから
  //     届いたときに引いてしまう（2026-12-24。F7）
  //   ・日付だけの利用（手入力）は、入力した日のうちなら入っているとみなす
  //   ・入力した時刻の記録が無い以前のデータは、残高が最後に動いた日の始まりから数える（balanceWrittenAt）
  //   ・一度も入力していなければ、残高を最初に動かしたときから（それより前の利用を引くと、動かしただけで見込みが変わる）
  bool afterSnapshot(DateTime d) {
    final exact = _debitsSince, since = exact ?? balanceWrittenAt;
    if (since == null) return false;
    final hasTime = d != DateTime(d.year, d.month, d.day);
    if (exact != null && hasTime) return !d.isBefore(exact);
    return d.isAfter(DateTime(since.year, since.month, since.day));
  }

  // デビットを引き始める時刻（以前のデータには無い）
  DateTime? get _debitsSince => balanceEnteredAt ?? balanceStartedAt;

  /// 残高を入力したあとのデビット（記録のみは、ほかのカードの明細で数えている。確認待ちで処理した支払いの明細は、もう反映してある）
  late final List<Payment> debitsSinceEntered = [
    for (final p in payments)
      if (billing.isDebitCard(p.cardName) && !p.infoOnly && afterSnapshot(p.paymentDate) && !billing.isHandledAsDue(p)) p,
  ];

  // #5 #6 残高を入力したあとのデビットのうち、currentBalance からまだ引いていない額（引いたあとに消した・直したものがあれば負にもなる）。
  //   引いた額は台帳（debit_ledger.dart）で数える。1 件ずつの印としては見ない
  int debitsAfterSnapshot() => _debitsNotFolded;
  late final int _debitsNotFolded = () {
    if (_debitsSince == null) {
      // 入力した時刻の無い以前のデータ: 台帳には「入力した残高に入っている」という意味の行も混ざっているので、同じ内容なら引かない
      return debitsSinceEntered.where((p) => !foldedDebitKeys.contains(debitKeyOf(p))).fold(0, (s, p) => s + p.amount);
    }
    var sum = debitsSinceEntered.fold(0, (s, p) => s + p.amount);
    for (final e in foldedDebitKeys.map(debitLedgerEntryOf).nonNulls) {
      if (afterSnapshot(e.date)) sum -= e.amount;
    }
    return sum;
  }();

  // #5 #6 実効的な現在残高＝編集時の残高 − 編集後に使ったデビット。
  int get effectiveBalance => currentBalance - debitsAfterSnapshot();

  // 二重計上防止ゲート：日付が「本人が残高を書いた日」より後なら予想へ反映（true）。
  //   残高を書いた日が無ければ従来どおり全部反映（true）。
  //   💡 書いたあとに残高を動かした分（引いた・受け取った・入っていると確かめた）は、1 件ずつの印（handledDrawIds・salaryReceipts など）で外す。
  //   ⚠️ 残高が最後に動いた日（balanceUpdatedAt）で切らない。1 件引く・ATM で引き出す・入金するだけで今日まで進み、まだ処理していない
  //     ほかの引き落としが、残高からも引かれないまま見込みから外れて、月末が多く見えていた（2026-12-24）
  bool forecastInclude(DateTime d) => _isAfterDay(d, balanceWrittenAt);

  // 日付で比べる（時刻が付いた日付でも、その日は「残高に入っている」）
  static bool _isAfterDay(DateTime d, DateTime? since) =>
      since == null || DateTime(d.year, d.month, d.day).isAfter(DateTime(since.year, since.month, since.day));

  /// 残高を書いた月まで、何か月さかのぼるか（まだ反映していない古い行を拾うため。長くても 1 年）
  int get monthsBackToSnapshot => monthsBackTo(balanceWrittenAt ?? balanceStartedAt, now);

  // n月に口座から引き落とされるものの内訳（カードの請求・口座払いのローン・定期支払い）。
  //   デビット/Vポイント/ATMを除き、残高を書いた日より後の引き落としだけを残す。
  List<({String label, int amount, ExpenseKind kind})> drawBreakdownOf(DateTime payMonth) =>
      [for (final e in _drawsOf(payMonth)) (label: e.label, amount: e.amount, kind: e.kind)];

  // [bill]: カードの請求なら、その請求。[loan]: 口座払いのローンなら、そのローンと返済日（どちらも名前では見分けない）
  List<({String label, int amount, ExpenseKind kind, CardBill? bill, ({Loan loan, DateTime date})? loan})> _drawsOf(
      DateTime payMonth) {
    final out = <({String label, int amount, ExpenseKind kind, CardBill? bill, ({Loan loan, DateTime date})? loan})>[];
    for (final b in bills.of(payMonth)) {
      final amount = _forecastPartOf(b);
      if (amount > 0) out.add((label: b.card, amount: amount, kind: b.kind, bill: b, loan: null));
    }
    // 💡 口座払いのローンは 1 本ずつ、確認待ちと同じもの（accountLoanDrawsIn）。確認待ちで処理した返済は外す。
    //   ⚠️ 以前は名前で引き当てていた。同じ名前のローンが 2 本あると、片方を処理しただけでもう片方も予想から消えた（2026-12-24）
    for (final d in accountLoanDrawsIn(payMonth)) {
      if (handledDrawIds.contains(loanDrawId(d.loan.id, payMonth)) || !forecastInclude(d.date)) continue;
      out.add((label: d.loan.name, amount: d.amount, kind: ExpenseKind.accountLoan, bill: null, loan: (loan: d.loan, date: d.date)));
    }
    // ⚠️ 定期はまとめて1行だが、支払日は1件ずつ違う。まとめた行の日付（いちばん早い支払日）で
    //   判断すると、早い定期が過ぎただけで、まだ落ちていない月末の定期まで消えていた。
    //   1件ずつの引き落とし日で、残高を書き直した日より後のものだけ足す。
    // ⚠️ 前月の支出に「定期支払い」が有るかでは決めない。口座振替の定期は利用した月に落ちるので、
    //   開始月（その月が最初の利用）の引き落としが、前月に定期が無いせいで消えていた。
    final subAmount = subscriptionDrawsIn(payMonth).fold(0, (s, d) => s + d.amount);
    if (subAmount > 0) {
      out.add((label: '定期支払い', amount: subAmount, kind: ExpenseKind.subscription, bill: null, loan: null));
    }

    out.sort((a, b) => b.amount.compareTo(a.amount));
    return out;
  }

  // 💡 請求のうち、予想で引く分（残高を書いた日より後に落ちて、確認待ちでまだ処理していない額。カード払いの定期は別の行）。
  //   銀行の確定は 1 通ごとに処理するので、確かめた分の額だけ外す。
  //   ⚠️ 以前はカードだけ処理済みを見ていなかった。日付が残高を書いた日より後の引き落としを「残高に入っている」と
  //     確かめても、予想でもう一度引いていた（二重。2026-12-23）
  //   ⚠️ 残高を書いた日までに落ちた確定の分も外す（同じ月の先に落ちた 1 通まで、もう一度引いていた。2026-12-24）
  int _forecastPartOf(CardBill b) {
    if (!forecastInclude(b.date)) return 0;
    if (b.rows.isEmpty) return bills.isHandled(b) ? 0 : b.amount;
    return b.rows.fold(b.amount, (s, p) => s - p.amount + (forecastInclude(p.paymentDate) ? unhandledBankAmountOf(p) : 0));
  }

  /// 銀行の確定 1 通のうち、まだ処理していない額（予想と確認待ちで同じものを見る）。
  /// ⚠️ 確定メールは、見込みの方で処理したあとに届くことがある。確定の ID だけを見ていて、届いたとたんに
  ///   「まだ残高に入っていない」ともう一度出ていた（押すと二重に引く。2026-12-24）
  int unhandledBankAmountOf(Payment p) {
    final rest = p.amount - bills.settledPartOf(p);
    final loan = rest == p.amount ? billing.loanForBankBillingName(p.cardName) : null;
    if (loan == null || !loan.isFromAccount) return rest;
    // 口座払いのローンの請求。頭金と月々が 1 通で来ることもあるので、処理した方だけを外す
    final month = billing.billMonthOf(p).month;
    final down = billing.isDownPaymentBill(p, loan) ? loan.downPayment : 0;
    final monthly = p.amount - down;
    return (handledDrawIds.contains(downPaymentDrawId(loan.id)) ? 0 : down) +
        (handledDrawIds.contains(loanDrawId(loan.id, month)) ? 0 : monthly);
  }

  // 💡 payMonth に口座から落ちる定期支払い（1件ずつ、その引き落とし日つき）。
  //   ・口座振替・手動払い … 定期の支払日（休みなら翌営業日）
  //   ・カード払い … そのカードの引き落とし日（カードの請求として落ちるため）
  //   どれを含めるかは subscriptionTotalOf と同じ（カード払いで銀行確定済みのカードは、
  //   確定額に含まれるので除く。開始月より前の利用は載せない）。残高を書き直した日より前に落ちたものも除く（二重計上ゲート）。
  List<({String id, CardBill? bill, String title, int amount, DateTime date})> subscriptionDrawsIn(DateTime payMonth) {
    final useMonth = DateTime(payMonth.year, payMonth.month - 1);
    final inBill = {
      for (final b in bills.of(payMonth))
        if (!b.isConfirmed)
          for (final c in b.subscriptions) c.ref: b,
    };
    final out = <({String id, CardBill? bill, String title, int amount, DateTime date})>[];
    final fromAccount = {for (final e in billing.subscriptionsFromAccountIn(payMonth)) e.subscription.id: e.date};
    for (final s in subscriptions) {
      // 💡 開始月＝最初の利用月。口座振替・手動払い・デビットは利用した月に、カード払いは翌月に、そのカードの請求の中で落ちる
      final bill = inBill[subscriptionRef(s.id, useMonth)];
      final date = bill?.date ?? fromAccount[s.id];
      if (date == null || !forecastInclude(date)) continue;
      // 💡 確認待ちで処理した口座振替・手動払いの定期は、もう残高に反映した（または入っていると確かめた）。
      //   ⚠️ 以前は「スキップ（入っている）」を選んでも、日付が残高を書いた日より後なら予想でも引いていた（二重）
      //   カード払いの定期はカードの請求の中なので、その請求を処理したら一緒に外す
      if (bill == null ? handledDrawIds.contains(subDrawId(s.id, payMonth)) : bills.isHandled(bill)) continue;
      out.add((id: s.id, bill: bill, title: s.title, amount: s.amount, date: date));
    }
    return out;
  }

  // n月に引き落とされる合計（＝ n-1月の支出詳細・除外分とゲート済みを除く）。
  int drawnInMonth(DateTime payMonth) =>
      drawBreakdownOf(payMonth).fold(0, (s, e) => s + e.amount);

  // 💡 [month] の予想に出ているカードの引き落としのうち、分割払いの分（参考表示用）。
  //   各カードの金額に既に含まれているので、合計には足さないこと。
  //   ⚠️ 処理した請求の行は予想から消えるので、月で数えると、無い行の分割まで「うち分割」に出る。行から数える
  int installmentPartIn(MonthForecast month) => CardBills.installmentPartOf({for (final l in month.lines) ?l.bill});

  // 予想用：n月に入金される給料のうち、給料日が編集日より後の勤務先分のみ。
  //   （既に受け取って残高に反映済みの給料を二重に足さない）
  int incomeForecastIn(DateTime payMonth) {
    if (workplaces.isEmpty) {
      // 勤務先ごとに分けられない（予定入金は足す）。起点は予想の行と同じ
      final arriving = _unaskedInclude(_undividedPaydayIn(payMonth)) ? income.incomeArrivingIn(payMonth) : 0;
      return arriving + plannedIncomeForecastIn(payMonth);
    }
    int total = 0;
    for (final w in workplaces) {
      final p = paydayOf(w, payMonth);
      if (income.hasReceipt(p)) continue; // 受け取り済み（予想の行と同じ）
      if (forecastInclude(p.date)) total += income.amountOf(p);
    }
    total += plannedIncomeForecastIn(payMonth); // 予定入金も足す
    return total;
  }

  // 勤務先ごとに分けられないときの給料日（既定の 25 日）
  static DateTime _undividedPaydayIn(DateTime payMonth) => DateTime(payMonth.year, payMonth.month, 25);

  // 今月の起点＝デビット調整済みの口座残高。
  // ⚠️ 財布の現金は足さない（口座の残高の予想なので。以前は財布を足していて、財布の表示を切り替えると
  //   月末・最低残高・足りない日・不足の通知まで変わっていた）。
  int get forecastStart => effectiveBalance;

  /// 今月から [count] か月ぶんの予想（[0] が今月）。
  /// 💡 行は「実際の日付の月」に入れる。引落日・給料日が休みで月をまたぐと
  ///   （月末払いの 10/31 土 → 11/2、12/31 → 1/4、1日払いの給料が前営業日へ など）、
  ///   元の月の月末予想ではなく、実際に動く月の予想に入る。
  ///   ⚠️ 以前は元の月で引いていたので、日ごとの並び（谷）と月末予想が食い違っていた。
  ///   ・日付が今月より前でも、残高を書いた日より後で、まだ処理していないもの（確認待ち）は今月に入れる（残高に入っていないため。
  ///     残高を書いた日より前のもの・処理したものは、行を作る時点で外している）
  ///     ⚠️ 以前は先月中の動きを入れず、確認待ちの引き落としが、月が変わった瞬間に見込みから黙って消えていた
  ///       （残高からも引かれていないので、その分だけ見込みが多く出る。2026-12-23）
  ///   ・残高を一度も書いていなければ、どこから数えるかが無いので、先月より前は入れない。動かし始めたあとは、動かし始めた月の分から入れる
  ///     （入れないと、月が変わった瞬間に、まだ処理していない支払いが見込みから黙って消える）
  List<MonthForecast> forecastMonths({int count = 3}) {
    final first = DateTime(now.year, now.month, 1);
    int bucketOf(DateTime d) =>
        (d.year - first.year) * 12 + (d.month - first.month); // 0 = 今月
    final buckets = List.generate(count, (_) => <ForecastLine>[]);
    // 残高を書いた月の前の月まで戻る（その月の行が、休みで翌月にずれて残高を書いた日より後になることがある）。長くても 1 年
    final back = (monthsBackToSnapshot + 1).clamp(1, 12);
    final from = countedFrom;
    // 今月以降の分を先に、先月より前の分を後に並べる（今月の並びを今までと同じにするため）
    for (final s in [for (var i = 0; i <= count; i++) i, for (var i = 1; i <= back; i++) -i]) {
      final source = DateTime(first.year, first.month + s, 1);
      for (final l in _forecastLinesOf(source)) {
        var b = bucketOf(l.date);
        final counted = s >= 0 || balanceWrittenAt != null || from != null && !(source.isBefore(from) && l.date.isBefore(from));
        if (b < 0 && counted) b = 0; // まだ残高に入っていない → 今月に入れる
        if (b < 0 || b >= count) continue;
        // 入金のまとめ名は、入った月で決める（今月だけ「編集後」）
        buckets[b].add(l.kind == ForecastKind.income
            ? ForecastLine(
                key: l.key,
                kind: l.kind,
                label: l.label,
                group: b == 0 ? '給料入金（編集後）' : '給料入金',
                amount: l.amount,
                date: l.date,
                certainty: l.certainty,
                needsReview: l.needsReview,
              )
            : l);
      }
    }
    final out = <MonthForecast>[];
    var start = forecastStart;
    for (var i = 0; i < count; i++) {
      final f = MonthForecast(
          month: DateTime(first.year, first.month + i, 1), start: start, lines: buckets[i]);
      out.add(f);
      start = f.end;
    }
    return out;
  }

  static String _salaryKey(String workplaceId, DateTime payMonth) => 'salary:$workplaceId:${monthKey(payMonth)}';

  /// いまの見込みの記録（前回と比べて、変わった理由を出すため。forecast_change.dart）
  ForecastRecord record() {
    final months = forecastMonths();
    final entries = <String, ForecastEntry>{};
    for (final m in months) {
      for (final l in m.lines) {
        final bill = l.bill;
        final confirmed = l.certainty == Certainty.confirmed;
        final e = ForecastEntry(
          key: l.key,
          label: bill?.card ?? l.label,
          amount: l.amount,
          date: l.date,
          billMonth: bill?.month,
          confirmed: confirmed,
          items: bill == null || confirmed ? null : _billItems(bill, l),
        );
        final same = entries[l.key];
        entries[l.key] = same == null ? e : mergeEntries(same, e);
      }
    }
    return ForecastRecord(
      at: now,
      since: balanceWrittenAt,
      firstMonth: months.first.month,
      monthCount: months.length,
      start: months.first.start,
      entries: entries.values.toList(),
    );
  }

  // 請求の中身を名前ごとに合計する（カード払いの定期の行は、その定期だけ）
  Map<String, int> _billItems(CardBill bill, ForecastLine l) {
    if (l.label != bill.card) return {l.label: -l.amount};
    final out = <String, int>{};
    for (final d in bills.detailOf(bill)) {
      out[d.title] = (out[d.title] ?? 0) + d.amount;
    }
    return out;
  }

  /// もう反映した（引いた・受け取った・残高に入っていると確かめた）行のキー
  Set<String> get settledKeys {
    (String, String) split(String key) {
      final i = key.lastIndexOf('|'); // 「ID|年月」
      return (key.substring(0, i), key.substring(i + 1));
    }

    return {
      ...handledDrawIds,
      ...billing.spentDrawIds,
      for (final p in payments)
        if (p.source == PaymentSource.bank && handledDrawIds.contains(bankDrawId(p)))
          bills.idOfRow(p),
      for (final r in salaryReceipts)
        if (r is SettledReceipt) _salaryKey(r.workplaceId, r.payMonth),
      for (final (id, month) in receivedPlannedKeys.where((k) => k.contains('|')).map(split)) ...['income:$id', 'income:$id:$month'],
      for (final (id, month) in paidPlannedExpenseKeys.where((k) => k.contains('|')).map(split)) ...['plan:$id', 'plan:$id:$month'],
      for (final id in receivedTransfers.keys) 'paypay:$id',
      for (final t in income.pendingTransfers)
        if (!_unaskedInclude(t.scheduledDate)) 'paypay:${t.id}', // もう入っているとみなして外した（給料の一括の行も同じ）
      if (workplaces.isEmpty)
        for (var i = 0; i <= monthsBackToSnapshot + 1; i++)
          if (DateTime(now.year, now.month - i) case final m when !_unaskedInclude(_undividedPaydayIn(m))) 'salary:*:${monthKey(m)}',
    };
  }

  // 💡 実給料が入っていれば確定、無ければシフトからの見込み
  Certainty _salaryCertainty(DateTime workMonth, String? wpKey) {
    if (wpKey != null) {
      return income.actualSalaryOfWorkplace(workMonth, wpKey) != null
          ? Certainty.confirmed
          : Certainty.estimated;
    }
    final keys = income.salaryByWorkplaceOf(workMonth).keys;
    final allActual = keys.isNotEmpty &&
        keys.every((k) => actualSalariesByWp[workplaceSalaryKey(workMonth, k)] != null);
    final legacy = keys.every((k) => actualSalariesByWp[workplaceSalaryKey(workMonth, k)] == null) &&
        actualSalaries[monthKey(workMonth)] != null;
    return allActual || legacy ? Certainty.confirmed : Certainty.estimated;
  }

  // 💡 1 つの計算（同じデータ・同じ「今」）の中では、同じ月の行を 1 回だけ作る。
  //   月末・最低残高・足りない日・自由に使える金額・確認待ちが、同じ月の行を何度も作り直していた（Phase 9 の計測）。
  // ⚠️ このクラスを作ったあとでデータを変えて、同じものに聞き直さない（前の行が返る）。
  //   画面は householdCalcProvider がデータの変更のたびに作り直し、取引の中では必要なときに作る（持ち続けない）
  final Map<String, List<ForecastLine>> _linesMemo = {};

  List<ForecastLine> _forecastLinesOf(DateTime m) =>
      _linesMemo[monthKey(m)] ??= List.unmodifiable(_buildLinesOf(m));

  // 予想の行（その月ぶん）。並び順: 入金 → 予定入金 → PayPay → 引き落とし（金額の大きい順）→ 一度きり
  List<ForecastLine> _buildLinesOf(DateTime m) {
    final out = <ForecastLine>[];
    final isThisMonth = () {
      final n = now;
      return n.year == m.year && n.month == m.month;
    }();
    final incomeGroup = isThisMonth ? '給料入金（編集後）' : '給料入金';

    // ── 入金（incomeForecastIn と同じ分岐） ──
    if (workplaces.isEmpty) {
      // 💡 勤務先ごとに分けられない経路。日付は既定の給料日（25 日）に寄せる。
      // ⚠️ 残高を一度も動かしていないときも、勤務先があれば勤務先ごとに見る。まとめて足すと、受け取り済みにした給料が見込みに残り、
      //   次に残高を動かした瞬間に消えていた（2026-12-24。F4 の類似）
      final amount = income.incomeArrivingIn(m);
      final date = _undividedPaydayIn(m);
      // ⚠️ 残高が動いた日より後の給料日だけ足す（_unaskedInclude）。以前はこの経路だけゲートが無く、勤務先を登録せずにシフトを
      //   入れていると、給料が入った後に残高を書き直しても、その給料をもう一度足していた
      if (amount != 0 && _unaskedInclude(date)) {
        final wm = DateTime(m.year, m.month - income.paydayOffsetMonths);
        out.add(ForecastLine(
          key: 'salary:*:${monthKey(m)}',
          kind: ForecastKind.income,
          label: '給料',
          group: incomeGroup,
          amount: amount,
          date: date,
          certainty: _salaryCertainty(wm, null),
        ));
      }
    } else {
      for (final w in workplaces) {
        final p = paydayOf(w, m); // m は支払月。行は実際の入金日（p.date）の月に入る（forecastMonths）
        if (!forecastInclude(p.date)) continue;
        // 💡 受け取り済み（確認待ちで「入っている」にした・入金で反映した）なら足さない（二重にしない）
        if (income.hasReceipt(p)) continue;
        final amount = income.amountOf(p);
        if (amount == 0) continue;
        out.add(ForecastLine(
          key: _salaryKey(w.id, p.payMonth),
          kind: ForecastKind.income,
          label: w.name,
          group: incomeGroup,
          amount: amount,
          date: p.date,
          certainty: _salaryCertainty(p.workMonth, w.id),
        ));
      }
    }
    for (final e in income.plannedIncomesIn(m)) {
      if (!forecastInclude(e.date)) continue;
      out.add(ForecastLine(
        key: e.income.monthly ? 'income:${e.income.id}:${monthKey(e.date)}' : 'income:${e.income.id}',
        kind: ForecastKind.income,
        label: e.income.title,
        group: incomeGroup,
        amount: e.income.amount,
        date: e.date,
        certainty: Certainty.scheduled,
      ));
    }
    // PayPayからの出金（振込予定日に入る）
    for (final t in transfersForecastIn(m)) {
      out.add(ForecastLine(
        key: 'paypay:${t.id}',
        kind: ForecastKind.transfer,
        label: 'PayPayからの入金',
        group: 'PayPayからの入金（${t.scheduledDate.month}/${t.scheduledDate.day}頃）',
        amount: t.amount,
        date: t.scheduledDate,
        certainty: Certainty.scheduled,
      ));
    }

    // ── 引き落とし（drawBreakdownOf がゲート済み。日付と確からしさを付ける） ──
    final review = billing.billsNeedingReview;
    for (final e in _drawsOf(m)) {
      final group = billing.drawLabelOf(e.label, m);
      if (e.label == '定期支払い') {
        // 定期は1件ずつの引き落とし日に置く（まとめた日付にすると谷の日がずれる）
        for (final d in subscriptionDrawsIn(m)) {
          out.add(ForecastLine(
            key: d.bill?.id ?? subDrawId(d.id, m),
            bill: d.bill,
            kind: ForecastKind.draw,
            label: '定期: ${d.title}',
            group: group,
            amount: -d.amount,
            date: d.date,
            certainty: Certainty.scheduled,
          ));
        }
        continue;
      }
      if (e.loan case (:final loan, :final date)) {
        out.add(ForecastLine(
          key: loanDrawId(loan.id, m),
          kind: ForecastKind.draw,
          label: e.label,
          group: e.label,
          amount: -e.amount,
          date: date,
          certainty: Certainty.scheduled, // 自分で登録したもの（銀行の確定が来た月は、確定の方が並ぶ）
          // 💡 何月の請求か分からない確定があれば、この返済の分かもしれない
          needsReview: {loan.name, ...loan.bankBillingNames}.any((n) => review.contains('$n|${ymNoPad(m)}')),
        ));
        continue;
      }
      final bill = e.bill!;
      void add(String key, int amount, DateTime at) => out.add(ForecastLine(
            key: key,
            bill: bill,
            kind: ForecastKind.draw,
            label: e.label,
            group: group,
            amount: -amount,
            date: at,
            certainty: bill.isConfirmed ? Certainty.confirmed : Certainty.estimated,
            // 💡 請求の月を判定できない銀行確定があるカードは、その前後の請求を「要確認」にする
            needsReview: review.contains('${e.label}|${ymNoPad(m)}'),
          ));
      // 💡 同じ請求の月に、落ちる日の違う確定が 2 通以上あれば、先に落ちる分はその日の行にする。
      //   ⚠️ 以前は合計を遅い方の日に置いていた。月をまたぐと、今月末が先に落ちた分だけ多く見えた（2026-12-24）
      var rest = e.amount;
      for (final p in bill.rows) {
        final at = DateTime(p.paymentDate.year, p.paymentDate.month, p.paymentDate.day);
        final part = unhandledBankAmountOf(p);
        if (at == bill.date || part <= 0 || part > rest || !forecastInclude(at)) continue;
        add(bankDrawId(p), part, at);
        rest -= part;
      }
      if (rest > 0) add(bill.id, rest, bill.date);
    }

    // ── 一度きりの出費（頭金・予定支出。月ズレさせず日付どおり） ──
    for (final e in oneTimeExpensesIn(m)) {
      if (!forecastInclude(e.date)) continue;
      out.add(ForecastLine(
        key: e.key,
        kind: ForecastKind.oneTime,
        label: e.label,
        group: '${e.label}（${e.date.month}/${e.date.day}）',
        amount: -e.amount,
        date: e.date,
        certainty: Certainty.scheduled,
      ));
    }
    return out;
  }

  // 今月末・来月末・翌々月末の予想残高
  int get thisMonthBalance => forecastMonths(count: 1)[0].end;

  int get nextMonthBalance => forecastMonths(count: 2)[1].end;

  int get monthAfterNextBalance => forecastMonths(count: 3)[2].end;

  // ────── 予想の谷（月末と月末のあいだ） ──────
  // 💡 月末の予想は「その月の引き落としを全部引いた後」なので、
  //   月末を越えてから次の給料日までに落ちるぶん（例：10日引き落としのカード）で
  //   足りなくなる谷が見えない。日付に並べ直して、いちばん減る日を出す。
  List<CashEvent> cashEventsAhead({int monthsAhead = 2}) => [
        for (final l in linesByDate(forecastMonths(count: monthsAhead + 1)))
          CashEvent(date: l.date, label: l.label, amount: l.amount),
      ];

  // 日付順の予想の行（確からしさつき）。次の引き落としの一覧などに使う
  List<ForecastLine> forecastLinesAhead({int monthsAhead = 2}) =>
      linesByDate(forecastMonths(count: monthsAhead + 1));

  // 💡 これから口座から出ていくもの（今日から [days] 日以内、日付順）。ホームの「次の引き落とし」。
  //   予想と同じ行なので、金額・日付・確定／見込みは月末の予想と一致する。
  List<ForecastLine> upcomingOutflows({int days = 30}) {
    final n = now;
    final today = DateTime(n.year, n.month, n.day);
    final until = today.add(Duration(days: days));
    return [
      for (final l in forecastLinesAhead())
        if (l.amount < 0 && !l.date.isBefore(today) && l.date.isBefore(until)) l,
    ];
  }

  // 💡 残高を書いてから何日たったか（未入力なら null）。古い残高は予想もずれるので画面で知らせる。
  int? get daysSinceBalanceUpdate {
    final at = balanceWrittenAt;
    if (at == null) return null;
    final n = now;
    return DateTime(n.year, n.month, n.day)
        .difference(DateTime(at.year, at.month, at.day))
        .inDays;
  }

  // 💡 今日から先で、残高がいちばん少なくなる日とそのときの残高。先に入出金が無ければ null
  ({DateTime date, int balance})? lowestBalanceAhead({int monthsAhead = 2}) {
    final events = forecastLinesAhead(monthsAhead: monthsAhead);
    return events.isEmpty ? null : lowestBalance(start: forecastStart, events: events, today: now);
  }

  // 💡 自由に使える金額（今日から翌々月末まで。財布の現金は入れない）
  FreeToSpend freeToSpendAhead() =>
      freeToSpend(start: forecastStart, events: forecastLinesAhead(), today: now, reserve: data.reserveAmount);

  /// 残高が足りなくなる最初の日（いまの残高がもう足りなければ、今日）。無ければ null
  ({DateTime date, int balance})? firstShortageAhead() =>
      firstShortage(start: forecastStart, events: forecastLinesAhead(), today: now);

  // 💡 残高が足りなくなる日と、その日の引き落とし。
  //   最低残高（＝いちばん低い1日）だけだと「どの引き落としで割ったか」が分からず、
  //   どれを遅らせればいいか判断できないので、割る日を全部返す。
  List<({DateTime date, int balance, List<String> labels})> shortfallDaysAhead(
          {int monthsAhead = 2}) =>
      shortfallDays(
        start: forecastStart,
        events: forecastLinesAhead(monthsAhead: monthsAhead),
        today: now,
      );

  // 💡 カレンダー: その日に口座から落ちるカードの請求（カード別）。請求は予想・確認待ちと同じもの（card_bills.dart）。
  //   ・休みで翌月にずれた引落（10/31土 → 11/2）は、ずれた先の日に出す
  //   ・銀行確定は 1 通ずつ、その確定の日に、その額だけ出す。
  //     ⚠️ 以前は同じ請求の月の確定を合計して、いちばん遅い日に出していた。先に落ちる 1 通はその日にも出ていたので、
  //       12/10 の 3,000 円と 12/15 の 5,000 円が「3,000 円」と「8,000 円」に見えた（2026-12-24。F9）
  //   ・設定したカードは、まだ利用が無くても、引落日に 0 円で出す
  //   ・カード払いの定期は入れない（cardSubscriptionsBesideBillOnDay）
  //   ⚠️ 予想のゲート（残高を書いた日）は使わない。残高を書く前の引落もカレンダーには残す。処理済みのものも残す。
  List<({String cardName, int amount, bool isConfirmed})> cardPaymentSummaryOnDay(DateTime date) => [
        for (final b in _billsOnDay(date))
          (cardName: b.card, amount: b.details.fold(0, (s, d) => s + d.amount), isConfirmed: b.isConfirmed),
      ];

  // 💡 カレンダーの引き落としの詳細: その日に落ちるカードの請求ごとの中身。
  //   並びと額は cardPaymentSummaryOnDay と同じ（同じ _billsOnDay から作る）。中身の合計は額と一致する。
  List<BillDetail> cardBillDetailOnDay(String cardName, DateTime date) => [
        for (final b in _billsOnDay(date))
          if (b.card == cardName) ...b.details,
      ];

  // 💡 その日の請求と一緒に落ちるが、カレンダーの額（cardPaymentSummaryOnDay）には入れていない、カード払いの定期の合計。
  //   カレンダーは定期を出さない決まりなので、確認待ち・予想の額と違って見える理由を画面で言えるようにする。
  //   銀行の確定が来ていれば、確定額に含まれるので 0
  int cardSubscriptionsBesideBillOnDay(String cardName, DateTime date) =>
      _billsOnDay(date).where((b) => b.card == cardName).fold(0, (s, b) => s + b.subscriptions);

  // その日に落ちるもの（カードと請求の月ごと）
  List<({String card, bool isConfirmed, List<BillDetail> details, int subscriptions})> _billsOnDay(DateTime date) {
    final day = DateTime(date.year, date.month, date.day);
    final out = <({String card, bool isConfirmed, List<BillDetail> details, int subscriptions})>[];
    for (final m in [DateTime(day.year, day.month - 1), DateTime(day.year, day.month)]) {
      final here = bills.of(m);
      for (final card in {...cardPaymentDays.keys, for (final b in here) b.card}) {
        final own = [for (final b in here) if (b.card == card) b];
        final rows = [
          for (final b in own)
            for (final p in b.rows)
              if (DateTime(p.paymentDate.year, p.paymentDate.month, p.paymentDate.day) == day) p,
        ];
        final estimated = [for (final b in own) if (b.rows.isEmpty && b.date == day) b];
        final noUsageYet = own.isEmpty && !billing.excludedFromDraw(card) && billing.cardDrawDateOf(card, m) == day;
        if (rows.isEmpty && estimated.isEmpty && !noUsageYet) continue;
        out.add((
          card: card,
          isConfirmed: rows.isNotEmpty,
          details: [for (final p in rows) expense.paymentDetailOf(p), for (final b in estimated) ...bills.detailOf(b)],
          subscriptions: estimated.fold(0, (s, b) => s + b.subscriptionAmount),
        ));
      }
    }
    return out;
  }

  // 💡 月末の予想の内訳（タップ詳細用）。forecastMonths と同じ行を group ごとにまとめる。
  //   今月は起点を「現在の残高・デビット」に分けて見せ、翌月以降は前月末から始める（財布は口座の予想に入れない）。
  Map<String, int> breakdownOf(int offset) {
    final months = forecastMonths(count: offset + 1);
    final f = months[offset];
    final out = <String, int>{};
    if (offset == 0) {
      out['現在の残高'] = currentBalance;
      final debit = debitsAfterSnapshot();
      if (debit != 0) out['デビット利用（編集後・即時引落）'] = -debit; // 引いたあとで明細を消した・直したときは ＋（残高に戻す）
    } else {
      out[offset == 1 ? '今月末残高' : '来月末残高'] = f.start;
    }
    for (final g in f.grouped()) {
      out[g.group] = (out[g.group] ?? 0) + g.amount;
    }
    return out;
  }

  Map<String, int> get thisMonthBreakdown => breakdownOf(0);

  Map<String, int> get nextMonthBreakdown => breakdownOf(1);

  Map<String, int> get monthAfterNextBreakdown => breakdownOf(2);
}
