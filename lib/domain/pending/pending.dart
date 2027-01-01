// 💡 確認待ち（日付が過ぎた支払い・入金）。処理したかどうか（handledDrawIds など）で消える。予想のゲートでは消さない。
import 'dart:math';

import '../expense/bill_differences.dart';
import '../expense/card_bills.dart';
import '../expense/expense.dart';
import '../forecast/forecast_engine.dart';
import '../household/household_data.dart';
import '../income/income.dart';
import '../models/models.dart';
import '../rules/billing_rules.dart';
import '../rules/date_keys.dart';
import '../rules/row_records.dart' show rowOfDrawId;
import 'draw_ids.dart';
import 'gone_draws.dart';

// 確認待ちの引き落としが、入力した残高に含まれているか（推定）
enum DrawReflection {
  maybeIncluded, // 含まれている可能性がある（引落日が残高を入力した日より前）
  likelyNotIncluded, // まだ含まれていない見込み（引落日が残高を入力した日より後）
  unknown, // 判断できない（同じ日・残高を入力した記録が無い）
  maybeDrawn, // 前に引いた記録があり、同じ引き落としかもしれない（gone_draws.dart）
}

/// 確認待ちの引き落とし（予想と同じ日付・金額の規則）
typedef PendingDraw = ({String id, String label, int amount, DateTime date});

/// 確定より多く引いている額（[rowId]: 確定の ID。[isUnsure]: いまの残高が、多く引いたままか分からない）
typedef OverpaidDraw = ({String rowId, String label, int amount, DateTime date, bool isUnsure});

/// 確定との差額 1 件（docs/bill-difference-proposal.md）。[draw]: まだ引いていない差額なら、確認待ちの引き落とし（[pendingDraws] にもある）。
/// [overpaid]: 多く引いているなら、その額。[confirmed]: 確定の額。[paid]: もう処理した額。[drawn]: そのうち、残高から引いた額。
/// [kept]: 多く引いているが「そのまま」でよいと答えた額。[isUnsure]: 残高に入っているか分からない（見込みに入れていない）
typedef BillDifference = ({
  PendingDraw? draw,
  OverpaidDraw? overpaid,
  String card,
  DateTime date,
  int confirmed,
  int paid,
  int drawn,
  int kept,
  bool isUnsure,
});

/// これより小さい差額は、1 件ずつ並べずにまとめて見せる（円）
const int kSmallDifference = 500;

extension BillDifferenceAmount on BillDifference {
  /// 差額（引く分も、多く引いた分も、正の数）
  int get amount => draw?.amount ?? overpaid!.amount;
  bool get isSmall => amount < kSmallDifference;
}

enum HomeNoticeKind {
  draw, // 引き落としの反映待ち
  difference, // 確定との差額（小さいものをまとめたもの。見込みには入れてある）
  unsureDifference, // 確定との差額のうち、見込みに入れていないもの（残高に入っているか分からない・多く引いた）
  deposit, // 入金の反映待ち（メールに金額が無いので入力が要る）
  plannedIncome, // 予定入金の受け取り確認
  salary, // 給料の入金確認（給料日が過ぎて、まだ受け取っていない）
  salaryRecord, // 以前の版の給料の記録が、どの給料のものか決められない（利用者が選ぶ）
  straySalary, // 以前の版が、実給料を別の月に書いている（利用者が確かめる）
  unlinkedShifts, // 勤務先とつながっていないシフト（給料が予想に入らない。利用者が勤務先を選ぶ）
  installmentWithoutCard, // カード未設定の分割払い（予想から漏れる可能性）
  bankBillMonthUnknown; // 請求の月を判定できない銀行確定（利用者が選ぶ）

  /// 答えるまで見込みの金額が正しくならないかもしれないもの（ホームの並びで確認待ちを隠していても知らせる）
  bool get changesForecast => switch (this) {
        salaryRecord || straySalary || unlinkedShifts || installmentWithoutCard || bankBillMonthUnknown || unsureDifference => true,
        draw || difference || deposit || plannedIncome || salary => false,
      };
}

// 💡 ホームの「確認待ち」に並べる1件。
//   保存はしない。開くたびに未処理の入出金などから組み立てる
//   （金額や状態を二重に持つと、元のデータと食い違うため）。
class HomeNotice {
  final HomeNoticeKind kind;
  final String title;
  final String detail;
  final DateTime? date;
  final int? amount;
  // 操作に使う元データ（種類に応じてどれか1つ）
  final PendingDraw? draw;
  final List<BillDifference> differences; // 確定との差額（1 件か、小さいもののまとめ）
  final DepositNotice? deposit;
  final ({PlannedIncome income, DateTime date})? planned;
  final ({Payday payday, int amount})? salary;
  final UnresolvedSalary? salaryRecord;
  final StraySalary? straySalary;
  final Payment? bankRecord;

  const HomeNotice({
    required this.kind,
    required this.title,
    required this.detail,
    this.date,
    this.amount,
    this.draw,
    this.differences = const [],
    this.deposit,
    this.planned,
    this.salary,
    this.salaryRecord,
    this.straySalary,
    this.bankRecord,
  });
}

/// どの給料か決められない以前の記録と、その候補（古い順。額はいまの手取り）
typedef UnresolvedSalary = ({UnresolvedReceipt record, Workplace workplace, List<({Payday payday, int amount})> candidates});

/// 以前の版が別の勤務月（[receipt] の stray）に書いた実給料。[canMove]: 正しい勤務月がまだ空で、移せる
typedef StraySalary = ({SettledReceipt receipt, Workplace workplace, bool canMove});

class PendingQueue with HouseholdView {
  PendingQueue(this.data, this.now,
      {required this.billing, required this.income, required this.expense, required this.bills, required this.differences, required this.forecast});

  @override
  final HouseholdData data;
  final DateTime now;
  final BillingRules billing;
  final IncomeCalc income;
  final ExpenseCalc expense;
  final CardBills bills;
  final BillDifferences differences;
  final ForecastEngine forecast;

  /// 確認待ちに出すいちばん古い日。直近 62 日（kReceiptWindowDays）と、残高を入力した日の次の日の、早い方。
  /// ⚠️ 残高を書いた日より後のものは、まだ残高に入っていないので予想に入っている（同じ balanceWrittenAt から数える）。
  ///   62 日で切ると、残高を長く書き直していないとき、聞かれないまま予想に残る（2026-12-24）
  DateTime get _oldest {
    final window = DateTime(now.year, now.month, now.day - kReceiptWindowDays);
    final from = countedFrom;
    return from != null && from.isBefore(window) ? from : window;
  }

  /// さかのぼる月の数（[recent] か月か、残高を入力した月の前の月まで。予想と同じく、長くても 1 年）
  int _monthsBack(int recent) => max(recent, monthsBackTo(balanceWrittenAt ?? balanceStartedAt, now) + 2);

  // 予定日が過ぎて、まだ受け取っていない入金
  List<({PlannedIncome income, DateTime date})> get duePlannedIncomes {
    final today = DateTime(now.year, now.month, now.day);
    final oldest = _oldest;
    final out = <({PlannedIncome income, DateTime date})>[];
    for (var back = 0; back < _monthsBack(3); back++) {
      for (final e in income.plannedIncomesIn(DateTime(now.year, now.month - back))) {
        if (e.date.isAfter(today) || e.date.isBefore(oldest)) continue;
        out.add(e);
      }
    }
    out.sort((a, b) => a.date.compareTo(b.date));
    return out;
  }

  // 💡 給料日が過ぎて、まだ受け取っていない給料（確認待ちに出す。直近 62 日か、残高を書いた日より後）。
  //   ⚠️ 以前は入金のお知らせメールが来ないと確認が出ず、残高を書き直すと（基準日が進むと）
  //     受け取っていない給料まで予想から黙って消えた。
  //   金額は予想と同じ見込み（takeHomeOfWorkplace）。入金のお知らせ（pendingDeposits）がその給料日の近くに
  //   来ていて、その勤務先が候補なら出さない（お知らせのほうで勤務先を選んで反映する。二重にしない）。
  List<({Payday payday, int amount})> get dueSalaries {
    final today = DateTime(now.year, now.month, now.day);
    final oldest = _oldest;
    final out = <({Payday payday, int amount})>[];
    for (final w in workplaces) {
      // 💡 入金日で探す（1 日払い・前営業日の 7/30 は、支払月が 8 月でも 7/30 から出す）
      for (final p in paydaysBetween(w, oldest, today)) {
        if (income.isReceived(p)) continue;
        final amount = income.amountOf(p); // 予想と同じ額
        if (amount <= 0) continue;
        if (pendingDeposits.any((n) => daysApart(n.date, p.date) <= kPaydayTolerance)) continue;
        out.add((payday: p, amount: amount));
      }
    }
    out.sort((a, b) => a.payday.date.compareTo(b.payday.date));
    return out;
  }

  // 💡 どの給料か決められない、以前の版の記録（docs/salary-month-design.md §4）。決めるまでは候補の全部を受け取り済みとして扱う
  //   （予想・確認待ちに出ない）ので、62 日以内かこれからの給料が隠れているときだけ聞く
  List<UnresolvedSalary> get unresolvedSalaries {
    final oldest = DateTime(now.year, now.month, now.day - kReceiptWindowDays);
    return [
      for (final r in salaryReceipts.whereType<UnresolvedReceipt>())
        if (income.workplaceById(r.workplaceId) case final w?)
          if ([for (final m in r.candidates) if (paydayOf(w, m) case final p) (payday: p, amount: income.amountOf(p))]
              case final candidates
              when candidates.any((c) =>
                  c.amount > 0 && !c.payday.date.isBefore(oldest) && !_settledElsewhere(c.payday, except: r)))
            (record: r, workplace: w, candidates: candidates),
    ];
  }

  // この記録が無くても受け取り済みか（答えを聞いても何も変わらない）
  bool _settledElsewhere(Payday p, {required SalaryReceipt except}) =>
      salaryReceipts.any((r) => r != except && r.covers(p.workplace.id, p.payMonth, p.date));

  // 💡 以前の版が別の勤務月に書いた実給料（本人に確かめるまで直さない）。実給料がもう書いた額でなければ、直した後なので聞かない
  List<StraySalary> get straySalaries {
    final oldest = DateTime(now.year, now.month, now.day - kReceiptWindowDays);
    return [
      for (final r in salaryReceipts.whereType<SettledReceipt>())
        if (r.stray case final stray? when !r.payDate.isBefore(oldest))
          if (income.workplaceById(r.workplaceId) case final w?)
            if (income.actualSalaryOfWorkplace(stray.month, w.id) == stray.amount)
              (receipt: r, workplace: w, canMove: income.actualSalaryOfWorkplace(r.workMonth, w.id) == null),
    ];
  }

  // 💡 まだ口座残高に反映していない引き落とし。
  //   ・銀行の引き落とし事前お知らせ（金額つき）で、引き落とし日が過ぎたもの
  //   ・口座振替の定期支払いで、支払日が過ぎたもの
  //   残高を編集した日より後のものだけが対象（それ以前は残高に反映済みとみなす）。
  List<PendingDraw> get pendingDraws {
    final out = <PendingDraw>[];
    final today = DateTime(now.year, now.month, now.day);

    // 💡 対象は「直近2か月以内に引き落とし日が過ぎたもの」（残高を長く書き直していなければ、その日より後のもの全部）。
    //   残高の編集日では絞らない（入金を反映すると編集日が今日になり、
    //   それ以前の引き落としが消えてしまうため）。重複は handledDrawIds で防ぐ。
    final oldest = _oldest;
    bool inWindow(DateTime d) => !d.isAfter(today) && !d.isBefore(oldest);

    // ① 銀行確定の引き落とし（1 通ごと・金額はメールに載っている）
    for (final p in payments) {
      if (p.source != PaymentSource.bank || p.infoOnly || !inWindow(p.paymentDate)) continue;
      final rest = forecast.unhandledBankAmountOf(p); // 見込みの方で処理していれば、もう出さない（予想と同じ判定）
      if (rest <= 0) continue;
      final note = differences.isDifference(p) ? kDifferenceLabel : differences.returnedAloneOf(p) > 0 ? kReturnedLabel : '';
      out.add((id: nextBankDrawId(p, handledDrawIds), label: '${p.cardName}$note', amount: rest, date: p.paymentDate)); // 一部を処理してあれば、残り
    }

    // ①' 確定が来ていないカードの請求は、設定した引き落とし日で知らせる（金額は見込み。ダイアログで直せる）。
    // 💡 請求は予想と同じもの（card_bills.dart）。金額はカード払いの定期も足す（予想では別の行で引いている。足さないと、
    //   処理したときに定期の分が残高からも予想からも消える）。予想のゲート（残高を書いた日）はここでは使わない。
    //   引き落とし日を設定していないカード（「その他」など）・カードを決めていない分割払いも、予想は 27 日に引いているので出す。
    //   ⚠️ 以前は設定したカードと利用のあるカードだけで、定期だけのカードを設定から外すと、聞かれないまま予想に残っていた（2026-12-24。F8）
    for (var back = 0; back < _monthsBack(4); back++) {
      for (final b in bills.of(DateTime(now.year, now.month - back))) {
        if (b.isConfirmed || b.total <= 0 || !inWindow(b.date)) continue;
        // ⚠️ ID は「請求の月」。休みで翌月にずれた引落（10/31→11/2 など）も、翌月分と別の ID になる。
        //   ずれていない引落は以前と同じ ID（引落日の月＝請求の月）なので、処理済みの記録はそのまま効く。
        //   ⚠️ 以前の版で「ずれた引落」を処理した記録（引落日の月の ID）は、翌月の別の請求と同じ文字列なので
        //     ここでは使わない（使うと翌月の正当な請求まで処理済みに見える）。そのため、ずれた引落が
        //     一度だけ再び出ることがあるが、「入力した残高に含まれている可能性」が表示され、
        //     基本の操作は「残高はそのまま確認」なので二重には引かれにくい。
        if (bills.isHandled(b)) continue;
        out.add((id: b.id, label: '${b.card}（予定）', amount: b.total, date: b.date));
      }
    }

    // ② 口座振替＋手動払い＋デビットの定期支払い（直近3か月ぶんを確認。予想の subscriptionDrawsIn と同じもの）。
    //   カード払いはカード請求に含まれるので対象外（①' の額に足してある）。
    //   一度「引く」か「スキップ」した月は handledDrawIds に入り、二度と出ない。
    for (var back = 0; back < _monthsBack(3); back++) {
      final m = DateTime(now.year, now.month - back);
      for (final (subscription: sub, :date) in billing.subscriptionsFromAccountIn(m)) {
        if (!inWindow(date)) continue;
        final id = subDrawId(sub.id, m);
        if (handledDrawIds.contains(id)) continue;
        final label = sub.isManualPay ? '${sub.title}（手動）' : sub.title;
        out.add((id: id, label: label, amount: sub.amount, date: date));
      }
    }

    // ③ 予定支出（一度きり・毎月）。予定日が過ぎたら、払ったか確かめてもらう。
    // ⚠️ 以前は確認待ちに出ず、日付が過ぎても「いまの残高」から引かれなかった。さらに、入金などで
    //   残高の基準日が進むと予想からも黙って消えた（払ったお金が口座にも予想にも反映されない）。
    //   日付・金額は予想（plannedExpensesIn）と同じ。払い済みにしたもの（paidPlannedExpenseKeys）は出さない。
    for (var back = 0; back < _monthsBack(3); back++) {
      final m = DateTime(now.year, now.month - back);
      for (final e in expense.plannedExpensesIn(m)) {
        if (!inWindow(e.date)) continue;
        final id = plannedDrawId(e.expense.id, e.date);
        if (handledDrawIds.contains(id)) continue;
        out.add((id: id, label: '${e.expense.title}（予定支出）', amount: e.expense.amount, date: e.date));
      }
    }

    // ④ 口座払いのローンの月々の返済。銀行の引落確定がある月は ① に出るので、ここでは出さない。
    //   日付・金額は予想（accountLoanDrawsIn）と同じ。
    for (var back = 0; back < _monthsBack(4); back++) {
      final payMonth = DateTime(now.year, now.month - back);
      for (final d in forecast.accountLoanDrawsIn(payMonth)) {
        if (!inWindow(d.date)) continue;
        final id = loanDrawId(d.loan.id, payMonth);
        if (handledDrawIds.contains(id)) continue;
        out.add((id: id, label: '${d.loan.name}（返済）', amount: d.amount, date: d.date));
      }
    }

    // ⑤ 口座払いの頭金（一度きり）。日付・金額は予想（oneTimeExpensesIn）と同じ。
    for (final l in loans) {
      final d = forecast.accountDownPaymentDateOf(l);
      if (d == null || !inWindow(d)) continue;
      final id = downPaymentDrawId(l.id);
      if (handledDrawIds.contains(id)) continue;
      out.add((id: id, label: '${l.name} 頭金', amount: l.downPayment, date: d));
    }

    out.sort((a, b) => a.date.compareTo(b.date)); // 古い順
    return out;
  }

  /// 確定より多く引いている額（銀行の確定 1 通ごと）。💡 返金・取り消し・見込みの多すぎのどれかは決められないので、見込みには入れずに聞く
  late final List<OverpaidDraw> overpaidDraws = [
    for (final p in payments)
      if (p.source == PaymentSource.bank && !p.infoOnly && !p.paymentDate.isBefore(_oldest))
        if (differences.overpaidOf(p) case final amount when amount > 0)
          (rowId: bankDrawId(p), label: '${p.cardName}$kOverpaidLabel', amount: amount, date: p.paymentDate, isUnsure: differences.isOverpaidUnsure(p)),
  ];

  /// 確定との差額（引き落とし日の順）
  late final List<BillDifference> billDifferenceList = _billDifferences();

  List<BillDifference> _billDifferences() {
    final byRow = {for (final d in overpaidDraws) d.rowId: d};
    BillDifference of(Payment p, {PendingDraw? draw, OverpaidDraw? overpaid}) =>
        (
          draw: draw,
          overpaid: overpaid,
          card: p.cardName,
          date: p.paymentDate,
          confirmed: p.amount,
          paid: differences.paidOf(p),
          drawn: differences.drawnOf(p),
          kept: differences.noteOf(p)!.kept,
          isUnsure: overpaid?.isUnsure ?? differences.isUnsure(p),
        );
    return [
      for (final d in pendingDraws)
        if (rowOfDrawId(data, d.id) case final row? when differences.isDifference(row)) of(row, draw: d),
      for (final p in payments)
        if (byRow[bankDrawId(p)] case final over? when p.source == PaymentSource.bank) of(p, overpaid: over),
    ]..sort((a, b) => a.date.compareTo(b.date));
  }

  // 💡 ホームの「確認待ち」。重要な順（＝処理すべき順）に並べる。
  //   引き落としを入金より先に置く（足りなくなる側を先に確かめる）。
  List<HomeNotice> get homeNotices {
    final out = <HomeNotice>[], asDifference = {for (final d in billDifferenceList) d.draw?.id};
    for (final d in pendingDraws) {
      if (asDifference.contains(d.id)) continue; // 下でまとめて出す
      out.add(HomeNotice(
        kind: HomeNoticeKind.draw,
        title: '引き落としの確認：${d.label}',
        detail: '${d.date.month}/${d.date.day} の引き落とし・${switch (reflectionOf(d)) {
          DrawReflection.maybeDrawn => '前に処理した記録があります。同じものか確かめてください',
          DrawReflection.maybeIncluded => '入力した残高に含まれている可能性があります',
          DrawReflection.likelyNotIncluded => 'まだ残高に入っていない見込みです',
          DrawReflection.unknown => '残高に入っているか確かめてください',
        }}',
        date: d.date,
        amount: d.amount,
        draw: d,
      ));
    }
    out.addAll(_differenceNotices);
    for (final n in [...pendingDeposits]..sort((a, b) => a.date.compareTo(b.date))) {
      // 💡 PayPayの出金の着金と見られるなら、金額まで分かっているのでそう出す
      final t = income.transferForDeposit(n);
      out.add(HomeNotice(
        kind: HomeNoticeKind.deposit,
        title: t != null ? 'PayPayからの入金' : '入金がありました',
        detail: t != null
            ? '${n.date.month}/${n.date.day} の振込入金（PayPayの出金 ${t.acceptedAt.month}/${t.acceptedAt.day}受付）'
            : '${n.date.month}/${n.date.day} の振込入金。金額を入れて反映します',
        date: n.date,
        amount: t?.amount,
        deposit: n,
      ));
    }
    for (final e in dueSalaries) {
      out.add(HomeNotice(
        kind: HomeNoticeKind.salary,
        title: '給料の入金確認：${e.payday.workplace.name}',
        detail: '${monthDay(e.payday.date)} の給料日・${switch (drawReflectionOf(e.payday.date)) {
          DrawReflection.maybeIncluded => '入力した残高に含まれている可能性があります',
          DrawReflection.likelyNotIncluded => '受け取ったら金額を入れて反映します',
          DrawReflection.unknown || DrawReflection.maybeDrawn => '受け取ったか確かめてください',
        }}',
        date: e.payday.date,
        amount: e.amount,
        salary: e,
      ));
    }
    for (final e in unresolvedSalaries) {
      out.add(HomeNotice(
        kind: HomeNoticeKind.salaryRecord,
        title: '給料の記録の確認：${e.workplace.name}',
        detail: '以前の記録が、どの給料のものか分かりません（${[for (final c in e.candidates) monthDay(c.payday.date)].join('・')}）',
        date: e.candidates.first.payday.date,
        salaryRecord: e,
      ));
    }
    for (final e in straySalaries) {
      out.add(HomeNotice(
        kind: HomeNoticeKind.straySalary,
        title: '実給料の月の確認：${e.workplace.name}',
        detail: '${e.receipt.stray!.month.month}月分の実給料が、${e.receipt.workMonth.month}月分として受け取った額と同じです',
        date: e.receipt.payDate,
        amount: e.receipt.stray!.amount,
        straySalary: e,
      ));
    }
    for (final e in duePlannedIncomes) {
      out.add(HomeNotice(
        kind: HomeNoticeKind.plannedIncome,
        title: '予定入金の確認：${e.income.title.isEmpty ? '入金' : e.income.title}',
        detail: '${e.date.month}/${e.date.day} の予定です。受け取ったか確認してください',
        date: e.date,
        amount: e.income.amount,
        planned: e,
      ));
    }
    // 💡 請求の月を判定できない銀行確定（直近62日）。利用者が選ぶまで、影響する予想は「要確認」
    final recentFrom = DateTime(now.year, now.month, now.day)
        .subtract(const Duration(days: 62));
    for (final p in billing.unresolvedBankBills) {
      if (p.paymentDate.isBefore(recentFrom)) continue;
      out.add(HomeNotice(
        kind: HomeNoticeKind.bankBillMonthUnknown,
        title: 'どの月の請求か確認してください：${p.cardName}',
        detail: '${p.paymentDate.month}/${p.paymentDate.day} の引落確定（設定の引落日と合いません）',
        date: p.paymentDate,
        amount: p.amount,
        bankRecord: p,
      ));
    }
    // 💡 以前の版で勤務先を削除したシフト。給料が確認待ちに出る範囲（直近 2 か月）に働いた分があるものだけ
    for (final u in income.unlinkedShifts) {
      if (u.last.isBefore(DateTime(now.year, now.month - 2))) continue;
      out.add(HomeNotice(
        kind: HomeNoticeKind.unlinkedShifts,
        title: '勤務先とつながっていないシフト：${u.name}',
        detail: 'シフト ${u.count} 件の給料が残高の予想に入っていません。勤務先を選んでください',
      ));
    }
    final noCard = expense.installmentsWithoutCard.where((i) => expense.remainingMonthsOf(i) > 0);
    if (noCard.isNotEmpty) {
      out.add(HomeNotice(
        kind: HomeNoticeKind.installmentWithoutCard,
        title: 'カード未設定の分割払いが${noCard.length}件あります',
        detail: 'どのカードの請求に入るか決めると、予想が正確になります',
      ));
    }
    return out;
  }

  // 確定との差額。引くものと戻すものは分けて、小さいものは、それぞれ 1 行にまとめる（⚠️ 差し引きした 1 つの額にはしない）
  List<HomeNotice> get _differenceNotices {
    HomeNotice of(List<BillDifference> all) {
      final due = all.first.draw != null, unsure = !due || all.any((d) => d.isUnsure);
      return HomeNotice(
        kind: unsure ? HomeNoticeKind.unsureDifference : all.length == 1 ? HomeNoticeKind.draw : HomeNoticeKind.difference,
        title: '確定との差額の確認：${all.first.card}',
        detail: '',
        date: all.first.date,
        amount: all.fold<int>(0, (s, d) => s + d.amount),
        draw: all.length == 1 ? all.first.draw : null,
        differences: all,
      );
    }

    return [
      for (final side in [
        for (final due in [true, false]) [for (final d in billDifferenceList) if ((d.draw != null) == due) d],
      ]) ...[
        for (final d in side)
          if (!d.isSmall) of([d]),
        if ([for (final d in side) if (d.isSmall) d] case final small when small.isNotEmpty) of(small),
      ],
    ];
  }

  // 💡 確認待ちの引き落としが、利用者が入力した残高に含まれているか（推定）。
  //   ⚠️ 前後関係だけで「反映済み」とは断定しない。表示も「可能性」「見込み」と言う。
  //   ・引落日が、残高を入力した日より前 → 含まれている可能性がある（基本は「残高はそのまま確認」）
  //   ・引落日が、残高を入力した日より後 → まだ含まれていない見込み
  //   ・同じ日・残高を入力した記録が無い → 判断できない（利用者に聞く）
  /// 支払日 [drawDate] だけで見た判定（給料の入金にも使う）
  DrawReflection drawReflectionOf(DateTime drawDate) {
    final at = balanceEnteredAt;
    if (at == null) return DrawReflection.unknown;
    final d = DateTime(drawDate.year, drawDate.month, drawDate.day);
    final b = DateTime(at.year, at.month, at.day);
    if (d.isBefore(b)) return DrawReflection.maybeIncluded;
    if (d.isAfter(b)) return DrawReflection.likelyNotIncluded;
    return DrawReflection.unknown;
  }

  /// 確認待ちの [d] が、入力した残高に含まれているか・もう引いたかもしれないか
  DrawReflection reflectionOf(PendingDraw d) =>
      unsureDrawFor(d) != null || goneDraws.earlierDrawFor(d.id) != null
          ? DrawReflection.maybeDrawn
          : isUnsureDifference(d)
              ? DrawReflection.unknown
              : drawReflectionOf(d.date);

  /// [d] は、残高に入っているか分からない、確定との差額か（見込みには入れていない。まとめて処理するものにも入れない）
  bool isUnsureDifference(PendingDraw d) => switch (rowOfDrawId(data, d.id)) { final row? => differences.isUnsure(row), _ => false };

  /// [d] が、以前の版で処理した分の残りで、もう引いた分に入っていたかもしれないなら、その、前に処理した確認待ちの ID（older_records.dart）
  String? unsureDrawFor(PendingDraw d) {
    if (unsureDraws.isEmpty) return null;
    final row = rowOfDrawId(data, d.id), at = unsureDraws[row == null ? d.id : bills.idOfRow(row)];
    return at != null && handledDrawIds.contains(at) ? at : null; // 前の方を取り消したら、もう当てはまらない
  }

  late final GoneDraws goneDraws = GoneDraws(data, billing: billing, bills: bills);

  /// [d] を、もう引いたかもしれない記録（確定のメールがなくなる前に引いた・名前を変える前のカードの請求で引いた、以前の版の記録）
  BalanceEntry? earlierDrawFor(PendingDraw d) => switch (unsureDrawFor(d)) {
        final id? => balanceHistory.where((e) => e.kind == BalanceEntryKind.draw && !e.recordOnly && e.sourceKey == id).firstOrNull,
        _ => goneDraws.earlierDrawFor(d.id),
      };
}
