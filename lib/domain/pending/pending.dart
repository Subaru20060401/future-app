// 💡 確認待ち（日付が過ぎた支払い・入金）。処理したかどうか（handledDrawIds など）で消える。予想のゲートでは消さない。
import '../expense/expense.dart';
import '../forecast/forecast_engine.dart';
import '../household/household_data.dart';
import '../household/keys.dart';
import '../income/income.dart';
import '../models/models.dart';
import '../rules/billing_dates.dart';
import '../rules/billing_rules.dart';
import '../rules/date_keys.dart';
import 'draw_ids.dart';

// 確認待ちの引き落としが、入力した残高に含まれているか（推定）
enum DrawReflection {
  maybeIncluded, // 含まれている可能性がある（引落日が残高を入力した日より前）
  likelyNotIncluded, // まだ含まれていない見込み（引落日が残高を入力した日より後）
  unknown, // 判断できない（同じ日・残高を入力した記録が無い）
}

enum HomeNoticeKind {
  draw, // 引き落としの反映待ち
  deposit, // 入金の反映待ち（メールに金額が無いので入力が要る）
  plannedIncome, // 予定入金の受け取り確認
  salary, // 給料の入金確認（給料日が過ぎて、まだ受け取っていない）
  installmentWithoutCard, // カード未設定の分割払い（予想から漏れる可能性）
  bankBillMonthUnknown, // 請求の月を判定できない銀行確定（利用者が選ぶ）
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
  final ({String id, String label, int amount, DateTime date})? draw;
  final DepositNotice? deposit;
  final ({PlannedIncome income, DateTime date})? planned;
  final ({Workplace workplace, DateTime payDate, int amount})? salary;
  final Payment? bankRecord;

  const HomeNotice({
    required this.kind,
    required this.title,
    required this.detail,
    this.date,
    this.amount,
    this.draw,
    this.deposit,
    this.planned,
    this.salary,
    this.bankRecord,
  });
}

class PendingQueue with HouseholdView {
  PendingQueue(this.data, this.now,
      {required this.billing, required this.income, required this.expense, required this.forecast});

  @override
  final HouseholdData data;
  final DateTime now;
  final BillingRules billing;
  final IncomeCalc income;
  final ExpenseCalc expense;
  final ForecastEngine forecast;

  // 予定日が過ぎて、まだ受け取っていない入金
  List<({PlannedIncome income, DateTime date})> get duePlannedIncomes {
    final today = DateTime(now.year, now.month, now.day);
    final oldest = today.subtract(const Duration(days: 62));
    final out = <({PlannedIncome income, DateTime date})>[];
    for (var back = 0; back < 3; back++) {
      for (final e in income.plannedIncomesIn(DateTime(now.year, now.month - back))) {
        if (e.date.isAfter(today) || e.date.isBefore(oldest)) continue;
        out.add(e);
      }
    }
    out.sort((a, b) => a.date.compareTo(b.date));
    return out;
  }

  // 💡 給料日が過ぎて、まだ受け取っていない給料（確認待ちに出す。直近 62 日）。
  //   ⚠️ 以前は入金のお知らせメールが来ないと確認が出ず、残高を書き直すと（基準日が進むと）
  //     受け取っていない給料まで予想から黙って消えた。
  //   金額は予想と同じ見込み（takeHomeOfWorkplace）。入金のお知らせ（pendingDeposits）がその給料日の近くに
  //   来ていて、その勤務先が候補なら出さない（お知らせのほうで勤務先を選んで反映する。二重にしない）。
  List<({Workplace workplace, DateTime payDate, int amount})> get dueSalaries {
    final today = DateTime(now.year, now.month, now.day);
    final oldest = today.subtract(const Duration(days: 62));
    final out = <({Workplace workplace, DateTime payDate, int amount})>[];
    for (final w in workplaces) {
      for (var back = 0; back < 3; back++) {
        final m = DateTime(now.year, now.month - back);
        final payDate = w.paydayIn(m);
        if (payDate.isAfter(today) || payDate.isBefore(oldest)) continue;
        if (income.isSalaryPaid(w.id, payDate)) continue;
        final wm = DateTime(m.year, m.month - w.paydayMonthOffset); // 予想と同じ労働月
        final amount = income.takeHomeOfWorkplace(wm, w.id);
        if (amount <= 0) continue;
        final noticed = pendingDeposits.any((n) =>
            income.workplacesWithPaydayNear(n.date).any((c) => c.id == w.id) &&
            n.date.difference(payDate).inDays.abs() <= 3);
        if (noticed) continue;
        out.add((workplace: w, payDate: payDate, amount: amount));
      }
    }
    out.sort((a, b) => a.payDate.compareTo(b.payDate));
    return out;
  }

  // 💡 まだ口座残高に反映していない引き落とし。
  //   ・銀行の引き落とし事前お知らせ（金額つき）で、引き落とし日が過ぎたもの
  //   ・口座振替の定期支払いで、支払日が過ぎたもの
  //   残高を編集した日より後のものだけが対象（それ以前は残高に反映済みとみなす）。
  List<({String id, String label, int amount, DateTime date})> get pendingDraws {
    final out = <({String id, String label, int amount, DateTime date})>[];
    final today = DateTime(now.year, now.month, now.day);

    // 💡 対象は「直近2か月以内に引き落とし日が過ぎたもの」。
    //   残高の編集日では絞らない（入金を反映すると編集日が今日になり、
    //   それ以前の引き落としが消えてしまうため）。重複は handledDrawIds で防ぐ。
    final oldest = today.subtract(const Duration(days: 62));
    bool inWindow(DateTime d) => !d.isAfter(today) && !d.isBefore(oldest);

    // ① 銀行確定の引き落とし（カードごと・金額はメールに載っている）
    final bankDone = <String>{}; // 「カード|yyyy-MM」= 事前お知らせが来ている
    for (final p in payments) {
      if (p.source != PaymentSource.bank) continue;
      // 💡 請求の月で記録する（休みで翌月にずれた引落の確定が、翌月の別の請求を隠さないように）
      bankDone.add('${p.cardName}|${monthKey(billing.billMonthOf(p).month)}');
      if (!inWindow(p.paymentDate)) continue;
      final id = 'bank:${p.sourceId.isNotEmpty ? p.sourceId : paymentDupKey(p.cardName, p.amount, p.paymentDate, p.source)}';
      if (handledDrawIds.contains(id)) continue;
      out.add((id: id, label: p.cardName, amount: p.amount, date: p.paymentDate));
    }

    // ①' 事前お知らせメールが来ていないカードは、設定した引き落とし日で知らせる。
    //   金額は前月の利用合計から見込みで出す（ダイアログで直せる）。
    // 💡 日付・金額は予想と同じ規則（cardDrawDateOf・cardBillAmountOf）。締め日が月末以外のカードは
    //   締め期間で集計し、分割払い・カード払いのローン・頭金も合算する（以前は暦月の利用合計だけ）。
    //   ⚠️ 予想のゲート（残高を書いた日）はここでは使わない。確認待ちは「処理したか」で消える。
    for (final card in cardPaymentDays.keys) {
      if (billing.excludedFromDraw(card)) continue; // デビットなどは口座の引き落としではない
      for (var back = 0; back < 4; back++) {
        final m = DateTime(now.year, now.month - back); // 請求の月
        final date = billing.cardDrawDateOf(card, m); // 土日祝・年末年始は翌営業日
        if (!inWindow(date)) continue;
        final ym = monthKey(m); // 請求の月
        if (bankDone.contains('$card|$ym')) continue; // 事前お知らせ優先
        final amount = forecast.cardBillAmountOf(card, m);
        if (amount <= 0) continue;
        // ⚠️ ID は「請求の月」。休みで翌月にずれた引落（10/31→11/2 など）も、翌月分と別の ID になる。
        //   ずれていない引落は以前と同じ ID（引落日の月＝請求の月）なので、処理済みの記録はそのまま効く。
        //   ⚠️ 以前の版で「ずれた引落」を処理した記録（引落日の月の ID）は、翌月の別の請求と同じ文字列なので
        //     ここでは使わない（使うと翌月の正当な請求まで処理済みに見える）。そのため、ずれた引落が
        //     一度だけ再び出ることがあるが、「入力した残高に含まれている可能性」が表示され、
        //     基本の操作は「残高はそのまま確認」なので二重には引かれにくい。
        final id = 'card:$card:$ym';
        if (handledDrawIds.contains(id)) continue;
        out.add((id: id, label: '$card（予定）', amount: amount, date: date));
      }
    }

    // ② 口座振替＋手動払いの定期支払い（直近3か月ぶんを確認）。
    //   カード払いはカード請求に含まれるので対象外。
    //   一度「引く」か「スキップ」した月は handledDrawIds に入り、二度と出ない。
    for (final sub in subscriptions.where((e) => !e.isCardPayment)) {
      for (var back = 0; back < 3; back++) {
        final m = DateTime(now.year, now.month - back);
        // 💡 開始月より前の月は払っていない（口座振替・手動払いは、利用した月に払う）
        if (!sub.isUsedIn(m)) continue;
        // 💡 予想（subscriptionDrawsIn）と同じく、休みなら翌営業日（以前はそのままの日付だった）
        final date = drawDateInMonth(sub.payDay, m);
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
    for (var back = 0; back < 3; back++) {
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
    for (var back = 0; back < 4; back++) {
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

  // 💡 入金などで残高の基準日が進んだら、予想から外れてしまう未処理の引き落とし。
  // ⚠️ 予想は「基準日より後」の引き落としだけを引く。未処理のまま入金を反映すると
  //   基準日が今日に進み、日付の過ぎた引き落としが予想からも残高からも抜ける
  //   （画面は壊れず、予想が実際より多く見えるだけなので気づけない）。
  //   入金を反映する前に、これを先に確認してもらう。
  List<({String id, String label, int amount, DateTime date})>
      get drawsAtRiskOnSnapshotAdvance =>
          pendingDraws.where((d) => forecast.forecastInclude(d.date)).toList();

  // 💡 ホームの「確認待ち」。重要な順（＝処理すべき順）に並べる。
  //   引き落としを入金より先に置く（上の drawsAtRiskOnSnapshotAdvance の理由）。
  List<HomeNotice> get homeNotices {
    final out = <HomeNotice>[];
    for (final d in pendingDraws) {
      out.add(HomeNotice(
        kind: HomeNoticeKind.draw,
        title: '引き落としの確認：${d.label}',
        detail: '${d.date.month}/${d.date.day} の引き落とし・${switch (drawReflectionOf(d.date)) {
          DrawReflection.maybeIncluded => '入力した残高に含まれている可能性があります',
          DrawReflection.likelyNotIncluded => 'まだ残高に入っていない見込みです',
          DrawReflection.unknown => '残高に入っているか確かめてください',
        }}',
        date: d.date,
        amount: d.amount,
        draw: d,
      ));
    }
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
        title: '給料の入金確認：${e.workplace.name}',
        detail: '${e.payDate.month}/${e.payDate.day} の給料日・${switch (drawReflectionOf(e.payDate)) {
          DrawReflection.maybeIncluded => '入力した残高に含まれている可能性があります',
          DrawReflection.likelyNotIncluded => '受け取ったら金額を入れて反映します',
          DrawReflection.unknown => '受け取ったか確かめてください',
        }}',
        date: e.payDate,
        amount: e.amount,
        salary: e,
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

  // 💡 確認待ちの引き落としが、利用者が入力した残高に含まれているか（推定）。
  //   ⚠️ 前後関係だけで「反映済み」とは断定しない。表示も「可能性」「見込み」と言う。
  //   ・引落日が、残高を入力した日より前 → 含まれている可能性がある（基本は「残高はそのまま確認」）
  //   ・引落日が、残高を入力した日より後 → まだ含まれていない見込み
  //   ・同じ日・残高を入力した記録が無い → 判断できない（利用者に聞く）
  DrawReflection drawReflectionOf(DateTime drawDate) {
    final at = balanceEnteredAt;
    if (at == null) return DrawReflection.unknown;
    final d = DateTime(drawDate.year, drawDate.month, drawDate.day);
    final b = DateTime(at.year, at.month, at.day);
    if (d.isBefore(b)) return DrawReflection.maybeIncluded;
    if (d.isAfter(b)) return DrawReflection.likelyNotIncluded;
    return DrawReflection.unknown;
  }
}
