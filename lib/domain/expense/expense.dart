// 💡 利用月の支出（①）の計算。カード・定期・ローン・分割・ATM を「月 M に使ったお金」として集計する。
//   残高のゲートは使わない（残高を書き直しても過去の支出は変わらない）。
import '../household/household_data.dart';
import '../household/keys.dart';
import '../models/models.dart';
import '../rules/billing_rules.dart';
import '../rules/date_keys.dart';

/// 支出の内訳の 1 行の種類（画面の色はこれとラベルから決める。lib/domain は色を持たない）
enum ExpenseKind {
  card, // カード（ラベル＝カード名）
  unassignedInstallment, // カード未設定の分割払い
  accountLoan, // 口座払いのローン（ラベル＝ローン名）
  subscription, // 定期支払い
  atm, // ATM の引き出し
}

class ExpenseCalc with HouseholdView {
  ExpenseCalc(this.data, this.now, this.billing);

  @override
  final HouseholdData data;
  final DateTime now;
  final BillingRules billing;

  // 💡 経過した引落回数から「残り回数」を動的に算出。
  //   利用日(startDate)から引落日ルールで各回の引落日を出し、今日までに過ぎた回数を引く。
  int remainingMonthsOf(Installment i) {
    final start = i.startDate;
    if (start == null) return i.remainingMonths; // 旧データは保存値を使用
    if (i.installmentCount <= 0) return 0;
    final first = billing.payMonthOf(i.cardName.trim(), start);
    var paid = 0;
    for (var k = 0; k < i.installmentCount; k++) {
      // 各回の引落日（土日祝・年末年始の調整も各回ごと）。過ぎた回数を「支払済み」に。
      // 💡 予想と同じ規則: 初回は利用日が入る請求の月（締め日で決まる）、そこから毎月、カードの引落日に落ちる。
      // ⚠️ 以前はカード名から引落日を決め打ちしていた（楽天=27日・三井/Amazon/メル=26日）。
      final d = billing.cardDrawDateOf(i.cardName, DateTime(first.year, first.month + k));
      if (d.isAfter(now)) break; // 引落日は月の順なので、ここから先は全部これから（⚠️ 桁違いの回数でも終わるように打ち切る）
      paid++;
    }
    return i.installmentCount - paid;
  }

  // 予算が設定されたカテゴリの、指定月の予算と実績。over=超過。
  List<({String label, int budget, int spent, bool over})> budgetStatus(DateTime month) {
    final spentByLabel = {for (final e in expenseBreakdownOf(month)) e.label: e.amount};
    final out = <({String label, int budget, int spent, bool over})>[];
    budgets.forEach((label, budget) {
      final spent = spentByLabel[label] ?? 0;
      out.add((label: label, budget: budget, spent: spent, over: spent > budget));
    });
    out.sort((a, b) => (b.spent / b.budget).compareTo(a.spent / a.budget));
    return out;
  }

  // 今月に予算超過しているカテゴリ
  List<({String label, int budget, int spent, bool over})> get overBudgetThisMonth =>
      budgetStatus(now).where((e) => e.over).toList();

  // 指定月の支出内訳（カード別＋定期＋分割＋ATM。円グラフ用）。金額>0のみ・降順。
  // 💡 月ごとの支出（利用月ベース）のカード分のソース。
  //   三井住友銀行の「口座引き落とし事前お知らせ」は引落日＝利用月の翌月。
  //   よって 月Mの支出 ＝ 翌月(M+1)に引き落とされる銀行確定額（1ヶ月戻して計上）。
  //   銀行確定がまだ無い先月・今月は、その月の支払い管理（利用通知/請求予定/手動）で代替。
  //   いずれも手修正した金額がそのまま反映される。
  // その月の支出が銀行確定（事前お知らせ）で確定しているか。
  //   ＝翌月(M+1)に引き落とされる bank 明細が存在するか。
  bool isExpenseConfirmedByBank(DateTime month) {
    final nextMonth = DateTime(month.year, month.month + 1);
    return payments.any((p) => p.source == PaymentSource.bank && billing.isBillOf(p, nextMonth));
  }

  // 💡 その月（利用月）の請求が銀行の引落確定で決まっているカードと、その確定額。
  Map<String, int> bankConfirmedTotalsOf(DateTime month) {
    final nextMonth = DateTime(month.year, month.month + 1);
    final bank = <String, int>{};
    for (final p in payments) {
      if (p.source == PaymentSource.bank && billing.isBillOf(p, nextMonth)) {
        bank[p.cardName] = (bank[p.cardName] ?? 0) + p.amount;
      }
    }
    return bank;
  }

  // 💡 そのカードの請求が銀行確定で決まっているか。
  //   確定額には分割払い・カード払いのローン・定期が既に含まれるので、足すと二重計上になる。
  // ⚠️ 判定は必ずカードごと。isExpenseConfirmedByBank（どれか1枚でも確定したか）で
  //   止めると、三井OLIVEの確定メールが1通来ただけで、まだ確定していない
  //   楽天や三菱の分割払いまで予想から消える（実際に起きた）。
  bool isCardConfirmedByBank(String cardName, DateTime month) =>
      isConfirmedIn(cardName, bankConfirmedTotalsOf(month));

  bool isConfirmedIn(String cardName, Map<String, int> bank) =>
      bank.containsKey(cardName) || _coveredByOliveBank(cardName, bank);

  // 💡 Amazonマスターは三井住友(OLIVE)発行で、引き落としはOLIVEの請求に含まれる。
  //   OLIVEの銀行確定があるときはAmazon分を別計上しない（二重計上防止）。
  //   デビット/Vポイントペイは即時・プリペイドなので対象外（別枠のまま残す）。
  bool _coveredByOliveBank(String cardName, Map<String, int> bank) {
    if (!cardName.contains('Amazon')) return false;
    return bank.keys.any((k) =>
        !k.contains('デビット') &&
        !k.contains('ポイントペイ') &&
        (k.contains('OLIVE') || k.contains('三井')));
  }

  Map<String, int> paymentTotalsByCardOf(DateTime month) {
    bool sameYm(DateTime d, DateTime m) => d.year == m.year && d.month == m.month;
    final nextMonth = DateTime(month.year, month.month + 1);
    final result = <String, int>{};

    // ① 翌月に引き落とされる銀行確定（＝この月の利用分）
    final bank = <String, int>{};
    for (final p in payments) {
      if (p.source == PaymentSource.bank && billing.isBillOf(p, nextMonth)) {
        bank[p.cardName] = (bank[p.cardName] ?? 0) + p.amount;
      }
    }

    if (bank.isNotEmpty) {
      // 💡 銀行確定があるカードは、その確定額を正本にする（手動・利用通知も含んだ総額）。
      result.addAll(bank);
      // 💡 まだ確定していないカード（メルカード等）は消さず、その月の非bank明細
      //   （利用通知/請求予定/手動）で計上を続ける。確定したら上の確定額に置き換わる。
      for (final p in payments) {
        if (p.source == PaymentSource.bank) continue;
        if (p.infoOnly) continue; // 記録だけの明細は合計に足さない
        if (!sameYm(p.paymentDate, month)) continue;
        if (bank.containsKey(p.cardName)) continue; // 確定済み＝確定額が正本
        if (_coveredByOliveBank(p.cardName, bank)) continue; // Amazonは三井OLIVEの確定に含まれる
        result[p.cardName] = (result[p.cardName] ?? 0) + p.amount;
      }
      return result;
    }

    // ② 銀行確定が無い月（先月・今月）：その月の支払い管理（銀行確定以外）で代替
    // 💡 ここに infoOnly の除外が無かったため、確定メールが届くまでの期間だけ
    //   Amazonの買い物が二重計上されていた。
    for (final p in payments) {
      if (p.infoOnly) continue;
      if (p.source != PaymentSource.bank && sameYm(p.paymentDate, month)) {
        result[p.cardName] = (result[p.cardName] ?? 0) + p.amount;
      }
    }
    return result;
  }

  // 指定月の分割払いの月額合計（分割後の月額・金利込み）。
  // 💡 利用月ベース: 利用開始月(startDateの月)を1回目として、その月から installmentCount か月ぶん計上。
  //   （引き落とし月ではなく利用月で集計。例: 4月利用→4月の支出に表示）
  int installmentTotalOf(DateTime month) {
    int total = 0;
    for (final i in installments) {
      total += i.amountIn(month, now: now);
    }
    return total;
  }

  // 💡 分割払いの月額を、組んだカードごとに分ける。
  //   実際の引き落としは「分割払い」という独立した請求ではなく、
  //   それぞれのカードの請求に含まれて、そのカードの引き落とし日に落ちるため。
  Map<String, int> installmentTotalByCardOf(DateTime month) {
    final out = <String, int>{};
    for (final i in installments) {
      final card = i.cardName.trim();
      if (card.isEmpty) continue; // カード未設定は割り当てられない
      final amount = i.amountIn(month, now: now);
      if (amount > 0) out[card] = (out[card] ?? 0) + amount;
    }
    return out;
  }

  // 💡 締め期間で集計するカード（締め日が月末以外）の [payMonth] の請求に合算されるぶん（分割払い・カード払いのローン・頭金）。
  //   月末締めのカードは expenseBreakdownOf の中で足されている。
  //   ⚠️ 分割の初回と頭金は、使った日が入る請求の月（締め日で決まる）に落ちる。以前はいつも利用の翌月に入れていて、
  //     締め日を過ぎてから使った分割が 1 か月早く引かれていた（2026-12-23）。ローンは月で登録するので、今までどおり翌月。
  int cardBillExtrasOf(String card, DateTime payMonth) =>
      cardBillExtrasDetailOf(card, payMonth).fold(0, (s, e) => s + e.amount);

  List<({String title, String subtitle, int amount})> cardBillExtrasDetailOf(String card, DateTime payMonth) {
    final useMonth = DateTime(payMonth.year, payMonth.month - 1);
    if (isCardConfirmedByBank(card, useMonth)) return []; // 確定額に含まれる
    return _cardExtrasDetailOf(
      card,
      loanMonth: useMonth,
      installmentMonth: (i) => _monthInBill(i, payMonth),
      hasDownPayment: (date) => billing.payMonthOf(card, date) == DateTime(payMonth.year, payMonth.month),
    );
  }

  /// [payMonth] の請求で落ちるのは、分割の「利用した月から数えて何か月目」の分か
  DateTime _monthInBill(Installment i, DateTime payMonth) {
    final start = i.startDate;
    if (start == null) return DateTime(payMonth.year, payMonth.month - 1);
    final first = billing.payMonthOf(i.cardName.trim(), start);
    final lag = (first.year - start.year) * 12 + first.month - start.month; // 1 か 2
    return DateTime(payMonth.year, payMonth.month - lag);
  }

  /// [payMonth] の引き落としのうち、分割払いの分（銀行で確定したカードは、確定額に含まれるので数えない）。[card] で 1 枚に絞る
  int installmentPartOfDraw(DateTime payMonth, {String? card}) {
    final bank = bankConfirmedTotalsOf(DateTime(payMonth.year, payMonth.month - 1));
    var total = 0;
    for (final i in installments) {
      final of = i.cardName.trim();
      if (of.isEmpty || (card != null && of != card) || isConfirmedIn(of, bank)) continue;
      total += i.amountIn(_monthInBill(i, payMonth), now: now);
    }
    return total;
  }

  // 💡 支払い画面の一覧の合計。表示中の明細（記録のみを除く）と、そのカードの請求に合算される分割払い。
  //   ・検索で絞っているときは明細の合計だけ（分割は足さない）
  //   ・カードで絞っているときはそのカードの分割（銀行確定済みなら確定額に含まれるので 0）
  //   ・絞っていないときは、確定していないカードの分割の合計（installmentFoldedInto）
  //   ⚠️ 以前は画面の中で同じ判定を書いていた（確定済みの判定を画面が複製していた）。
  ({int shownTotal, int installmentPart}) paymentListTotals({
    required DateTime month,
    required Iterable<Payment> shown,
    String? card,
    bool searching = false,
  }) {
    final shownTotal = shown.where((p) => !p.infoOnly).fold(0, (s, p) => s + p.amount);
    final installmentPart = searching
        ? 0
        : (card == null
            ? installmentFoldedInto(month)
            : (isCardConfirmedByBank(card, month)
                ? 0
                : (installmentTotalByCardOf(month)[card] ?? 0)));
    return (shownTotal: shownTotal, installmentPart: installmentPart);
  }

  // 💡 「うち分割払い」の注記に出す額＝実際にカードへ足し込んだ分割払いの合計。
  //   確定済みのカードは確定額の中に入っていて内訳が分からないので数えない
  //   （注記が合計より大きくなる、という食い違いを出さないため）。
  int installmentFoldedInto(DateTime month) {
    final bank = bankConfirmedTotalsOf(month);
    var total = 0;
    installmentTotalByCardOf(month).forEach((card, amount) {
      if (!isConfirmedIn(card, bank)) total += amount;
    });
    return total;
  }

  // 💡 カードが設定されていない分割払い（古いデータ）。
  //   どのカードにも足せないため、そのままだと予想から消えてしまう。
  //   別枠で残して、カードを設定するよう促す。
  int unassignedInstallmentTotalOf(DateTime month) {
    var total = 0;
    for (final i in installments) {
      if (i.cardName.trim().isNotEmpty) continue;
      total += i.amountIn(month, now: now);
    }
    return total;
  }

  // カード未設定のまま残っている分割払い（設定を促すために一覧で使う）
  List<Installment> get installmentsWithoutCard =>
      installments.where((i) => i.cardName.trim().isEmpty).toList();

  // 💡 利用月の支出（①）。カード・定期・ローン・分割・ATM を、月 M に使ったお金として集計する。
  //   残高のゲートは使わない（残高を書き直しても過去の支出は変わらない）。
  //   fromSettings は「明細の記録ではなく、今の設定（定期・分割・ローン）から計算したぶん」。
  //   定期には開始日が無いので、過去の月の定期は今の設定からの推定になる。
  List<({String label, int amount, ExpenseKind kind, int fromSettings})> expenseItemsOf(
      DateTime month) {
    final totals = Map<String, int>.from(paymentTotalsByCardOf(month));
    final settings = <String, int>{};
    final bank = bankConfirmedTotalsOf(month);

    // 💡 分割払い・カード払いのローン・頭金はカードの請求に含めて落ちるので、
    //   カードの金額に足し込む。そのカードが銀行確定済みなら確定額に既に
    //   含まれているため足さない（二重計上）。⚠️ 判定はカードごと。
    void fold(Map<String, int> byCard) {
      byCard.forEach((card, amount) {
        if (isConfirmedIn(card, bank)) return;
        totals[card] = (totals[card] ?? 0) + amount;
        settings[card] = (settings[card] ?? 0) + amount;
      });
    }

    fold(installmentTotalByCardOf(month));
    fold(loanTotalByCardOf(month));
    fold(downPaymentByCardOf(month));

    final out = <({String label, int amount, ExpenseKind kind, int fromSettings})>[];
    totals.forEach((card, amount) {
      if (amount > 0) {
        out.add((
          label: card,
          amount: amount,
          kind: ExpenseKind.card,
          fromSettings: settings[card] ?? 0,
        ));
      }
    });

    // カードが決まっていない分割は足せないので、消さずに別枠で残す
    // 💡 どのカードの請求に入っているか分からないので、ここだけは
    //   「どれか1枚でも確定したら出さない」のまま（確定額に入っているかもしれないため）。
    //   カードを設定すればカードごとの判定に乗る。
    if (!isExpenseConfirmedByBank(month)) {
      final unassigned = unassignedInstallmentTotalOf(month);
      if (unassigned > 0) {
        out.add((
          label: '分割払い（カード未設定）',
          amount: unassigned,
          kind: ExpenseKind.unassignedInstallment,
          fromSettings: unassigned,
        ));
      }
    }
    // 💡 口座から直接引かれるローンは、返済日が個別なので1本ずつ出す
    for (final l in activeLoansIn(month)) {
      if (!l.isFromAccount) continue;
      // 💡 この利用月の翌月に銀行確定があれば、手動の予定額は足さない。
      if (billing.hasLoanBankBill(l, DateTime(month.year, month.month + 1))) continue;
      final amount = l.amountIn(month);
      out.add((
        label: l.name,
        amount: amount,
        kind: ExpenseKind.accountLoan,
        fromSettings: amount,
      ));
    }
    final subTotal = subscriptionTotalOf(month);
    if (subTotal > 0) {
      out.add((
        label: '定期支払い',
        amount: subTotal,
        kind: ExpenseKind.subscription,
        fromSettings: subTotal,
      ));
    }
    final atm = withdrawalsOf(month);
    if (atm > 0) {
      out.add((label: 'ATM', amount: atm, kind: ExpenseKind.atm, fromSettings: 0));
    }
    out.sort((a, b) => b.amount.compareTo(a.amount));
    return out;
  }

  List<({String label, int amount, ExpenseKind kind})> expenseBreakdownOf(DateTime month) => [
        for (final e in expenseItemsOf(month))
          (label: e.label, amount: e.amount, kind: e.kind),
      ];

  /// 利用月の支出の合計と、そのうち今の設定から計算したぶん（推定）。
  ({int total, int fromSettings}) expenseSummaryOf(DateTime month) {
    var total = 0, settings = 0;
    for (final e in expenseItemsOf(month)) {
      total += e.amount;
      settings += e.fromSettings;
    }
    return (total: total, fromSettings: settings);
  }

  /// 年間支出（利用月の支出を 1〜12 月ぶん足したもの）と、そのうち設定から計算したぶん。
  /// 💡 12 月の利用は翌年 1 月に引き落とされても、その年（12 月）の支出に入る。
  ({int total, int fromSettings}) expenseSummaryOfYear(int year) {
    var total = 0, settings = 0;
    for (var m = 1; m <= 12; m++) {
      final s = expenseSummaryOf(DateTime(year, m));
      total += s.total;
      settings += s.fromSettings;
    }
    return (total: total, fromSettings: settings);
  }

  // 支払い種別の表示名（明細詳細のサブ情報用）
  String sourceLabelOf(PaymentSource s) {
    switch (s) {
      case PaymentSource.manual:
        return '手動';
      case PaymentSource.usage:
        return '利用';
      case PaymentSource.billing:
        return '請求予定';
      case PaymentSource.bank:
        return '銀行確定';
    }
  }

  // 💡 明細 1 件の詳細の行（支出の内訳・カレンダーの引き落としの詳細で同じ形）
  ({String title, String subtitle, int amount}) paymentDetailOf(Payment p) => (
        title: p.note.isNotEmpty ? p.note : sourceLabelOf(p.source),
        subtitle: '${sourceLabelOf(p.source)} ・ ${monthDay(p.paymentDate)}',
        amount: p.amount,
      );

  // 💡 このカードの請求に合算されるもの（分割払い・カード払いのローン・頭金）の、[month]（利用月）の明細。
  //   利用月の支出（①）に足す分。請求（②）の方は cardBillExtrasDetailOf。銀行確定済みなら確定額に含まれるので出さない。
  // ⚠️ 以前は分割払いだけを出していて、ローン・頭金は合計にだけ入っていた（内訳を足しても届かない＝B5）。
  List<({String title, String subtitle, int amount})> cardFoldedExtrasDetailOf(String label, DateTime month) {
    if (isConfirmedIn(label, bankConfirmedTotalsOf(month))) return [];
    return _cardExtrasDetailOf(
      label,
      loanMonth: month,
      installmentMonth: (_) => month,
      hasDownPayment: (d) => d.year == month.year && d.month == month.month,
    );
  }

  List<({String title, String subtitle, int amount})> _cardExtrasDetailOf(
    String label, {
    required DateTime loanMonth,
    required DateTime Function(Installment i) installmentMonth,
    required bool Function(DateTime date) hasDownPayment,
  }) {
    final out = <({String title, String subtitle, int amount})>[];
    // ⚠️ 合計（installmentTotalByCardOf）と同じ判定で並べる（開始日の無い旧データも出す）
    for (final inst in installments.where((e) => e.cardName.trim() == label)) {
      final month = installmentMonth(inst);
      final amount = inst.amountIn(month, now: now);
      if (amount > 0) {
        out.add((
          title: '分割: ${inst.name}',
          subtitle: '分割 ${inst.countLabelIn(month)}',
          amount: amount,
        ));
      }
    }
    for (final l in loans) {
      if (!l.isCardPayment || l.method != label || !l.isActiveIn(loanMonth)) continue;
      out.add((
        title: 'ローン: ${l.name}',
        subtitle: '${l.countIn(loanMonth)}/${l.totalCount}回目',
        amount: l.amountIn(loanMonth),
      ));
    }
    for (final l in loans) {
      final d = l.downPaymentDate;
      if (!l.hasDownPayment || l.isDownPaymentFromAccount || l.downPaymentMethod != label) {
        continue;
      }
      if (!hasDownPayment(d!)) continue;
      out.add((
        title: '頭金: ${l.name}',
        subtitle: '${d.month}/${d.day}',
        amount: l.downPayment,
      ));
    }
    return out;
  }

  // 💡 指定月・指定カテゴリ（支出内訳のラベル）の個々の明細。合計は expenseBreakdownOf と一致。
  List<({String title, String subtitle, int amount})> expenseDetailOf(DateTime month, String label) {
    final out = <({String title, String subtitle, int amount})>[];
    bool sameYm(DateTime d, DateTime m) => d.year == m.year && d.month == m.month;

    if (label == '定期支払い') {
      // 💡 合計（subscriptionTotalOf）と同じ判定で並べる（開始月・銀行確定済みのカード）
      for (final s in subscriptionsUsedIn(month)) {
        out.add((title: s.title, subtitle: '毎月${s.payDay}日', amount: s.amount));
      }
    } else if (label == '分割払い（カード未設定）') {
      // 💡 合計（unassignedInstallmentTotalOf）と同じ判定で並べる
      for (final i in installments) {
        if (i.cardName.trim().isNotEmpty) continue;
        final amount = i.amountIn(month, now: now);
        if (amount > 0) {
          out.add((title: i.name, subtitle: i.countLabelIn(month), amount: amount));
        }
      }
    } else if (label == '分割払い') {
      // ⚠️ 合計（installmentTotalOf）と同じ判定で並べる。以前は開始日の無い旧データを
      //   合計には入れて内訳からは外していたので、内訳を足しても合計に届かなかった。
      for (final i in installments) {
        final amount = i.amountIn(month, now: now);
        if (amount > 0) {
          out.add((title: i.name, subtitle: i.countLabelIn(month), amount: amount));
        }
      }
    } else if (loans.any((l) => l.isFromAccount && l.name == label &&
        !billing.hasLoanBankBill(l, DateTime(month.year, month.month + 1)))) {
      for (final l in loans.where((e) => e.isFromAccount && e.name == label &&
          !billing.hasLoanBankBill(e, DateTime(month.year, month.month + 1)))) {
        final n = l.countIn(month);
        if (n == 0) continue;
        out.add((
          title: l.name,
          subtitle: '$n/${l.totalCount}回目 ・ 毎月${l.payDay}日',
          amount: l.amountForCount(n),
        ));
      }
    } else if (label == 'ATM') {
      for (final w in withdrawals) {
        if (sameYm(w.date, month)) {
          out.add((
            title: 'ATM引き出し',
            subtitle: '${monthDay(w.date)}${w.memo.isNotEmpty ? ' ・ ${w.memo}' : ''}',
            amount: w.amount,
          ));
        }
      }
    } else {
      return cardDetailOf(month, label);
    }
    out.sort((a, b) => b.amount.compareTo(a.amount));
    return out;
  }

  /// カード [label] の [month] の利用の明細（金額の大きい順）。
  /// ⚠️ 請求の中身を出すときは expenseDetailOf ではなくこちら（同じ名前の口座払いのローンがあると、ローンの方が返る）
  List<({String title, String subtitle, int amount})> cardDetailOf(DateTime month, String label) {
    final out = <({String title, String subtitle, int amount})>[];
    bool sameYm(DateTime d, DateTime m) => d.year == m.year && d.month == m.month;
    // カード：paymentTotalsByCardOf と同じ抽出ロジックで、そのカードの明細を返す。
    final nextMonth = DateTime(month.year, month.month + 1);
    // 💡 集計 paymentTotalsByCardOf と同じルール（合計と明細を一致させる）:
    //   ・このカードに銀行確定がある → 確定明細だけ（手動/利用通知は確定額に含まれる）
    //   ・まだ確定していない       → その月の非bank明細（利用通知/請求予定/手動）
    //   ・Amazon で三井(OLIVE)の確定がある → OLIVE の確定額に含まれる（合計も 0）ので並べない
    //     ⚠️ 以前はこの判定が無く、合計 0 のカードに明細が並んだ（カレンダーの引き落としの詳細で見えた）
    final cardHasBank = payments.any((p) =>
        p.cardName == label &&
        p.source == PaymentSource.bank &&
        billing.isBillOf(p, nextMonth));
    final coveredByOlive = !cardHasBank && _coveredByOliveBank(label, bankConfirmedTotalsOf(month));
    for (final p in payments) {
      if (p.cardName != label || coveredByOlive) continue;
      final belongs = cardHasBank
          ? (p.source == PaymentSource.bank && billing.isBillOf(p, nextMonth))
          : (p.source != PaymentSource.bank && sameYm(p.paymentDate, month));
      if (!belongs) continue;
      if (p.infoOnly) continue; // 記録のみ（他カードで計上済み）は合計に入っていない
      out.add(paymentDetailOf(p));
    }
    out.addAll(cardFoldedExtrasDetailOf(label, month));
    out.sort((a, b) => b.amount.compareTo(a.amount));
    return out;
  }

  // 指定年の総支出（各月の支出内訳合計を12か月ぶん。円グラフ中央の年支出用）
  int expenseOfYear(int year) => expenseSummaryOfYear(year).total;

  // 定期支払い（毎月固定）合計。💡 終了した定期は、もう毎月の固定費ではないので除く
  int get subscriptionTotal => currentSubscriptions.fold(0, (sum, s) => sum + s.amount);

  /// 終了していない定期支払い
  List<Subscription> get currentSubscriptions => [for (final s in subscriptions) if (!s.hasEndedBy(now)) s];

  // 💡 指定月の支出に載せる定期支払いの合計。
  //   カード払いの定期は、その月が銀行確定していればカードの引き落とし額に既に含まれるので除く
  //   （分割払いと同じ二重計上対策）。口座振替の定期は常に計上する。
  //   開始月より前の月には載せない（開始月が未設定なら、従来どおりどの月にも載せる）。
  int subscriptionTotalOf(DateTime month) =>
      subscriptionsUsedIn(month).fold(0, (sum, s) => sum + s.amount);

  // 指定月の支出（利用月）に載せる定期支払い。subscriptionTotalOf と支出の明細で同じものを使う。
  List<Subscription> subscriptionsUsedIn(DateTime month) {
    // ⚠️ 判定は定期ごとの支払いカード単位。どれか1枚の確定で全部止めると、
    //   まだ確定していないカードで払っている定期まで予想から消える。
    final bank = bankConfirmedTotalsOf(month);
    return subscriptions
        .where((s) => s.isUsedIn(month))
        .where((s) => !s.isCardPayment || !isConfirmedIn(s.method, bank))
        .toList();
  }

  // ───── ローン ─────
  // 💡 口座から直接引かれるローンは、返済日が個別なので1本ずつのスライスにする。
  //   （まとめて1つにすると、分割払いで起きたのと同じ「引き落とし日のズレ」が出る）
  List<Loan> activeLoansIn(DateTime month) =>
      loans.where((l) => l.isActiveIn(month)).toList();

  // カード払いのローンは、そのカードの請求に含めて落ちる
  Map<String, int> loanTotalByCardOf(DateTime month) {
    final out = <String, int>{};
    for (final l in loans) {
      if (!l.isCardPayment || !l.isActiveIn(month)) continue;
      out[l.method] = (out[l.method] ?? 0) + l.amountIn(month);
    }
    return out;
  }

  bool isPlannedExpensePaid(String id, DateTime date) =>
      paidPlannedExpenseKeys.contains(plannedExpenseKey(id, date));

  // 💡 次に来る、まだ払っていない回の予定日（今日以降。1年先まで探す）。
  //   毎月の予定支出は、今月分を払い済みにすると来月分になる。
  DateTime? nextUnpaidPlannedExpenseDate(PlannedExpense e, {DateTime? now}) {
    final n = now ?? this.now;
    final today = DateTime(n.year, n.month, n.day);
    for (var dm = 0; dm <= 12; dm++) {
      final d = e.dateIn(DateTime(n.year, n.month + dm));
      if (d == null || d.isBefore(today)) continue;
      if (isPlannedExpensePaid(e.id, d)) continue;
      return d;
    }
    return null;
  }

  // その月に出ていく予定の出費（まだ払っていないもの）
  List<({PlannedExpense expense, DateTime date})> plannedExpensesIn(DateTime month) {
    final out = <({PlannedExpense expense, DateTime date})>[];
    for (final e in plannedExpenses) {
      final d = e.dateIn(month);
      if (d == null) continue;
      if (paidPlannedExpenseKeys.contains(plannedExpenseKey(e.id, d))) continue;
      out.add((expense: e, date: d));
    }
    out.sort((a, b) => a.date.compareTo(b.date));
    return out;
  }

  // カード払いの頭金は、そのカードの請求に含まれて落ちる
  Map<String, int> downPaymentByCardOf(DateTime month) {
    final out = <String, int>{};
    for (final l in loans) {
      final d = l.downPaymentDate;
      if (!l.hasDownPayment || l.isDownPaymentFromAccount) continue;
      if (d!.year != month.year || d.month != month.month) continue;
      out[l.downPaymentMethod] = (out[l.downPaymentMethod] ?? 0) + l.downPayment;
    }
    return out;
  }

  // 指定月のATM引き出し合計
  int withdrawalsOf(DateTime month) {
    final prefix = monthKey(month);
    return withdrawals
        .where((w) => monthKey(w.date) == prefix)
        .fold(0, (sum, w) => sum + w.amount);
  }
}
