// 💡 引き落とし・請求の規則（請求の月・引落日・締め期間・カード名のまとめ）。家計データから決まる部分。
//   日付だけで決まる規則は billing_dates.dart。ここはカードの設定・銀行確定・ローンを見る。
import '../household/household_data.dart';
import '../household/keys.dart';
import '../models/models.dart';
import '../pending/draw_ids.dart';
import 'bill_link.dart';
import 'billing_dates.dart';
import 'card_type.dart';
import 'date_keys.dart';
import 'japanese_holidays.dart';

// 引き落としの請求の月の決まり方
enum BillMonthStatus {
  matched, // 設定の引落日から一意に決まった
  userChosen, // 利用者が選んだ
  unresolved, // 判定できない（日付の月として扱い、確認待ちに出す）
  noSetting, // 引落日の設定が無い（日付の月として扱う）
}

class BillingRules with HouseholdView {
  BillingRules(this.data);

  @override
  final HouseholdData data;

  String resolveCardName(String name) => cardAliases[name] ?? name;

  // 💡 大小文字・全角英数・空白・法人略称・ジャックスの銀行表記を吸収する。
  //   類似度は候補の並び順にだけ使い、曖昧な名前では自動統合しない。
  static String billingNameKey(String name) {
    var s = String.fromCharCodes(name.runes.map((r) =>
        r >= 0xff01 && r <= 0xff5e ? r - 0xfee0 : r)).toLowerCase();
    s = s.replaceAll('ｼﾞｬｯｸｽ', 'jaccs')
        .replaceAll('ｼﾞﾔﾂｸｽ', 'jaccs')
        .replaceAll('ジャックス', 'jaccs')
        .replaceAll('ジヤツクス', 'jaccs')
        .replaceAll(RegExp(r'株式会社|有限会社|\(カ\)|（カ）|㈱'), '');
    return s.replaceAll(RegExp(r'[\s\u3000・（）()\-ー_]'), '');
  }

  static bool billingNamesSimilar(String a, String b) {
    final x = billingNameKey(a);
    final y = billingNameKey(b);
    return x.isNotEmpty && y.isNotEmpty &&
        (x.contains(y) || y.contains(x) ||
         (x.contains('jaccs') && y.contains('jaccs')));
  }

  Loan? loanForBankBillingName(String name) {
    final key = billingNameKey(resolveCardName(name));
    final matches = loans.where((l) =>
        l.bankBillingNames.any((n) => billingNameKey(resolveCardName(n)) == key));
    // ⚠️ 壊れたバックアップ等で複数に紐づいていたら、勝手に一方を消さない。
    return matches.length == 1 ? matches.single : null;
  }

  String billRecordKey(Payment p) =>
      p.sourceId.isNotEmpty ? p.sourceId : paymentDupKey(p.cardName, p.amount, p.paymentDate, p.source);

  // 設定から計算した、その請求の月の引落日（ローンは返済日、カードは引落日。未設定は27日）
  DateTime expectedDrawDate(String label, DateTime billMonth) {
    final loan = loanForBankBillingName(label);
    final day = loan?.payDay ?? cardPaymentDays[label] ?? drawDayOf(label);
    return drawDateInMonth(day, billMonth);
  }

  // ════════════ 引き落としの「請求の月」 ════════════
  // 💡 実際の引落日（銀行確定・請求予定に載っている日付）と、その引き落としが「何月の請求か」は別の概念。
  //   ふだんは同じ月だが、月末払いが休みで翌月にずれると（10/31土 → 11/2）、11/2 の引落は10月の請求。
  //   ⚠️ 日付の月で数えると、11月の請求と取り違えて同じ額を2回引き、11月の請求が消えていた。
  //   決め方（金額では決めない。同じカード・同じ額でも別の請求のことがあるため）:
  //   ・利用者が選んだ月（bankBillMonths）があればそれ
  //   ・設定の引落日から計算した日付が、候補（日付の月・前月）のうち ちょうど1つと一致すれば、その月
  //   ・一致しない／両方と一致する（支払日の設定を変えた、通常と違う振替日など）→ 判定できない。
  //     集計は日付の月で扱い（以前と同じ）、確認待ちに出して利用者に選んでもらい、影響する予想に「要確認」を付ける
  // 💡 [key] は明細のキー（billRecordKey）。取り込み前の重複判定ではキーが無いこともある。
  ({DateTime month, BillMonthStatus status}) billMonthOfLabel(String label, DateTime date,
      {String? key}) {
    final dateMonth = DateTime(date.year, date.month);
    final chosen = key == null ? null : bankBillMonths[key];
    if (chosen != null) {
      final m = parseMonthKey(chosen);
      if (m != null) return (month: m, status: BillMonthStatus.userChosen);
    }
    // 💡 引落日の設定が無いカード（ローンでもない）は、照らし合わせる手がかりが無い。
    //   日付の月として扱い、確認待ちには出さない（出すと設定していないカードの確定がすべて「要確認」になる）。
    //   ⚠️ 未設定のカードは予想でも仮に27日として扱っているので、27日以降が全部休みの月（2月など）に
    //     翌月へずれると、この取り違えが残りうる。引落日を設定すれば判定に乗る。
    if (!cardPaymentDays.containsKey(label) && loanForBankBillingName(label) == null) {
      return (month: dateMonth, status: BillMonthStatus.noSetting);
    }
    final day = DateTime(date.year, date.month, date.day);
    final prev = DateTime(date.year, date.month - 1);
    final candidates = [
      for (final m in [prev, dateMonth])
        if (expectedDrawDate(label, m) == day) m,
    ];
    if (candidates.length == 1) return (month: candidates.single, status: BillMonthStatus.matched);
    return (month: dateMonth, status: BillMonthStatus.unresolved);
  }

  /// 銀行確定・請求予定の明細が何月の請求か（とその決まり方）
  ({DateTime month, BillMonthStatus status}) billMonthOf(Payment p) =>
      billMonthOfLabel(p.cardName, p.paymentDate, key: billRecordKey(p));

  bool isBillOf(Payment p, DateTime billMonth) {
    final m = billMonthOf(p).month;
    return m.year == billMonth.year && m.month == billMonth.month;
  }

  /// 請求の月の候補（日付の前月・日付の月）と、今の設定から計算した各月の引落日（選ぶ画面で見せる）
  List<({DateTime month, DateTime expectedDate})> billMonthCandidatesOf(Payment p) => [
        for (final m in [
          DateTime(p.paymentDate.year, p.paymentDate.month - 1),
          DateTime(p.paymentDate.year, p.paymentDate.month),
        ])
          (month: m, expectedDate: expectedDrawDate(p.cardName, m)),
      ];

  /// 請求の月を判定できない銀行確定（利用者が選んでいないもの）
  List<Payment> get unresolvedBankBills => [
        for (final p in payments)
          if (p.source == PaymentSource.bank && !p.infoOnly &&
              billMonthOf(p).status == BillMonthStatus.unresolved)
            p,
      ];

  // 💡 判定できない銀行確定が影響しうる「カード × 請求の月」（日付の月とその前月）
  Set<String> get billsNeedingReview => {
        for (final p in unresolvedBankBills) ...{
          '${p.cardName}|${ymNoPad(DateTime(p.paymentDate.year, p.paymentDate.month))}',
          '${p.cardName}|${ymNoPad(DateTime(p.paymentDate.year, p.paymentDate.month - 1))}',
        },
      };

  bool hasLoanBankBill(Loan loan, DateTime payMonth) => loanBankBills(loan, payMonth).isNotEmpty;

  /// 口座払いの頭金が入った確定が来ているか
  bool hasDownPaymentBankBill(Loan loan, DateTime payMonth) =>
      loanBankBills(loan, payMonth).any((p) => isDownPaymentBill(p, loan));

  /// ローン [loan] の請求元の、[payMonth] の確定
  Iterable<Payment> loanBankBills(Loan loan, DateTime payMonth) => payments.where((p) =>
      p.source == PaymentSource.bank &&
      !p.infoOnly &&
      isBillOf(p, payMonth) &&
      loanForBankBillingName(p.cardName)?.id == loan.id);

  /// ローンの請求元の確定 [p] に、口座払いの頭金が入っているか（頭金の引き落とし日と同じ日で、頭金以上の額）
  bool isDownPaymentBill(Payment p, Loan loan) {
    final d = loan.downPaymentDate;
    if (!loan.hasDownPayment || !loan.isDownPaymentFromAccount || d == null || p.amount < loan.downPayment) return false;
    final due = nextBusinessDay(d);
    return p.paymentDate.year == due.year && p.paymentDate.month == due.month && p.paymentDate.day == due.day;
  }

  /// [usedMonth] に使ったぶんが、口座から落ちる月（画面の説明用。開始月なら最初、終了月なら最後に落ちる月）。
  /// 口座振替・手動払い・デビットは使った月そのもの、カード払いは翌月（カードの請求として落ちる）。
  DateTime? subscriptionDrawMonthOf(String method, DateTime? usedMonth) {
    if (usedMonth == null) return null;
    return DateTime(usedMonth.year, usedMonth.month + (isBilledTo(method) ? 1 : 0));
  }

  // ────── #5 #6 デビット即時引き落とし ──────
  /// カードの支払い方。⚠️ カードの名前の文字を見ない（必ずこれを使う。card_type.dart）
  CardType typeOf(String card) => typeIn(cardTypes, card);

  /// 設定 [types] での [card] の支払い方（無ければ、名前から決まる既定）
  static CardType typeIn(Map<String, CardType> types, String card) => types[card] ?? CardType.ofName(card);

  bool isDebitCard(String card) => typeOf(card) == CardType.debit;

  /// 使っているカードか（設定にある・明細や支払いがある）。銀行の引落確定だけにある名前（請求元の表記）は、まだカードではない
  bool isCardInUse(String name) =>
      cardPaymentDays.containsKey(name) ||
      payments.any((p) => p.cardName == name && p.source != PaymentSource.bank) ||
      subscriptions.any((s) => s.method == name) ||
      isUsedForCredit(name);

  /// 分割払い・ローンに使っているか（デビット・プリペイドには変えられない）
  bool isUsedForCredit(String name) =>
      installments.any((i) => i.cardName.trim() == name) || loans.any((l) => l.method == name || l.downPaymentMethod == name);

  /// 1 枚にまとめられるか。⚠️ デビットとクレジットのように引かれ方が違うカードをまとめると、引いた利用がもう一度引かれる（か、引かれない）
  bool canMerge(String from, String to) => !isCardInUse(from) || !isCardInUse(to) || typeOf(from).settlesLike(typeOf(to));

  /// 支払い方法 [method] が、カードの請求に入って落ちるものか（'' は口座から）
  bool isBilledTo(String method) => method.isNotEmpty && method != kManualPayMethod && typeOf(method).hasBill;

  // 💡 定期支払いのうち、支払日に口座から出るもの（口座振替・手動払い・デビット）。[month] に払う分で、まだ口座から引かれていないもの。
  //   プリペイドで払うものは口座から出ない。カード払いは請求に入る（card_bills.dart）
  List<({Subscription subscription, DateTime date})> subscriptionsFromAccountIn(DateTime month) => [
        for (final s in subscriptions)
          if (s.isUsedIn(month) && (!s.isCardPayment || isDebitCard(s.method)) && !isSpentByDebit(subDrawId(s.id, month)))
            (subscription: s, date: drawDateInMonth(s.payDay, month)),
      ];

  // ── デビットで払う決まった支払い（定期・ローン・頭金）と、その利用の明細 ──
  // 💡 デビットは、使うと明細（メール）が届いて残高から引かれる。決まった支払いの方でも見込み・確認待ちに出しているので、同じ支払いを
  //   2 回数えないように、同じカード・同じ額で、支払日の前後にある明細を 1 件ずつ対応させる:
  //   ・明細が届いた支払いは、見込み・確認待ちに出さない（もう引かれている）
  //   ・確認待ちで処理した支払いの明細があとから届いたら、その明細は残高から引かない（もう引いた・入っている）。
  //     処理した支払いは、処理したときの中身（settledAt。引いた額・そのときのカードと支払日）で探し、無ければいまの設定で探す
  //   ・支払い方を変えた・消した支払いの明細は、どの明細だったかを記録してある（ほかの支払いのものとみなさない）
  //   ⚠️ 以前はデビットの定期も、翌月のカードの引き落としとして予想に入れたまま、確認待ちでは聞いていなかった（明細と二重に引き、
  //     消す方法も無かった。2026-12-24）
  static const _kDebitDayGap = 5; // 支払日と、実際に使われた日のずれ（休みなどで前後する）

  /// デビットの利用か（使った日に口座から引かれる）。
  /// ⚠️ 銀行の確定は利用ではない。クレジットの頃の請求なので、請求の方で数える（両方で数えて、2 回引いていた。2026-12-24）
  bool isDebitUse(Payment p) => p.source != PaymentSource.bank && !p.infoOnly && isDebitCard(p.cardName);

  /// 利用 [p] は、クレジットの頃の請求（処理済み・確定が来ている）で数えたか。デビットに直しても、残高からは引かない（請求の方で引く）。
  /// ⚠️ 以前は「もう引いた利用」として台帳に載せていた。まだ引いていない確定のメールがなくなると、どこからも引かれなくなった（2026-12-26。R2）
  bool isCountedInBill(Payment p) {
    final ref = paymentRef(p), at = settledAt[ref];
    return at != null && handledDrawIds.contains(ref) && (parseCardBillId(at) != null || bankRowId(at) != null);
  }

  /// 利用 [p] の入っている請求は、処理済みか
  bool isInHandledBill(Payment p) => !excludedFromDraw(p.cardName) && handledDrawIds.contains(billIdOfUsage(p));

  /// 利用 [p] が、記録してある行き先・設定から入る請求の ID
  String billIdOfUsage(Payment p) => cardBillId(p.cardName, billMonthOfUsage(p), linkOf(paymentRef(p), p.cardName)?.part ?? 1);

  /// 確認待ちの ID [drawId] の支払いは、デビットの明細が届いて、もう口座から引かれているか
  bool isSpentByDebit(String drawId) => _debitRows.containsKey(drawId);

  /// 支払い [key]（settledAt のキー）の額（いまの設定から。もう無ければ null）
  int? amountOf(String key) {
    final month = parseMonthKey(key.substring(key.lastIndexOf(':') + 1));
    for (final s in subscriptions) {
      if (month != null && key == subDrawId(s.id, month)) return s.amount;
    }
    for (final l in loans) {
      if (key == downPaymentDrawId(l.id)) return l.downPayment;
      if (month != null && key == loanDrawId(l.id, month)) return l.amountIn(DateTime(month.year, month.month - 1));
    }
    for (final i in installments) {
      if (isRefOfInstallment(key, i.id)) return i.monthlyAmount;
    }
    return payments.where((p) => paymentRef(p) == key).firstOrNull?.amount;
  }

  /// 明細 [p] は、確認待ちで処理した支払いのものか（もう残高に反映してある）
  bool isHandledAsDue(Payment p) => _handledRows.contains(p.id);

  /// 明細が届いた支払いの、確認待ちの ID
  Iterable<String> get spentDrawIds => _debitRows.keys;

  /// 支払い [drawId] の明細（デビットの利用）
  Payment? debitRowOf(String drawId) => _debitRows[drawId];

  late final Set<String> _handledRows = {
    for (final e in _debitRows.entries)
      if (handledDrawIds.contains(e.key) && !_countedByRow.containsKey(e.key)) e.value.id,
  };

  // その明細で数えた支払い（確認待ちの ID → 明細の見分け方）
  late final Map<String, String> _countedByRow = {
    for (final e in settledAt.entries)
      if (handledDrawIds.contains(e.key) && isSettledByRow(e.value)) e.key: e.value,
  };

  // 確認待ちの ID → 明細
  late final Map<String, Payment> _debitRows = () {
    final rows = [
      for (final p in payments)
        if (isDebitUse(p) && !isCountedInBill(p)) p,
    ]..sort((a, b) => a.paymentDate.compareTo(b.paymentDate));
    final out = <String, Payment>{};
    if (rows.isEmpty) return out;
    if (_countedByRow.isNotEmpty) {
      final byRef = {for (final p in rows) paymentRef(p): p};
      for (final e in _countedByRow.entries) {
        if (byRef[e.value] case final p?) out[e.key] = p;
      }
    }
    final used = {for (final p in out.values) p.id};
    void match(String id, DebitDue due) {
      // 💡 デビットは休みの日でも使われる。支払日が休みで後ろにずれたときは、ずれる前の日からを支払日とみなす（年末年始は 6 日ずれる）
      var from = due.date;
      while (isBankHoliday(DateTime(from.year, from.month, from.day - 1))) {
        from = DateTime(from.year, from.month, from.day - 1);
      }
      int gap(Payment p) {
        final day = DateTime(p.paymentDate.year, p.paymentDate.month, p.paymentDate.day);
        return day.isBefore(from) ? daysApart(day, from) : (day.isAfter(due.date) ? daysApart(day, due.date) : 0);
      }

      Payment? best;
      for (final p in rows) {
        if (p.cardName != due.card || p.amount != due.amount || used.contains(p.id) || gap(p) > _kDebitDayGap) continue;
        if (best == null || gap(p) < gap(best)) best = p;
      }
      if (best != null && used.add(best.id)) out[id] = best;
    }

    final handled = [
      for (final e in settledAt.entries)
        if (handledDrawIds.contains(e.key))
          if (parseDebitDue(e.value) case final due?) (id: e.key, due: due),
    ]..sort((a, b) => a.due.date != b.due.date ? a.due.date.compareTo(b.due.date) : a.id.compareTo(b.id));
    for (final (:id, :due) in handled) {
      match(id, due);
    }
    // ⚠️ 明細の日は、支払日と前後する。最後の明細の次の月まで見る（1 日が支払日の定期の明細は、前の月の末日に届くことがある）
    final first = rows.first.paymentDate, last = rows.last.paymentDate, end = DateTime(last.year, last.month + 1);
    for (var m = DateTime(first.year, first.month - 1); !m.isAfter(end); m = DateTime(m.year, m.month + 1)) {
      for (final (:id, :due) in _debitDuesIn(m)) {
        // 記録があれば、上で対応させた（請求で数えたもの・明細がなくなったものは、どの明細とも対応させない）
        final at = handledDrawIds.contains(id) ? settledAt[id] : null;
        final elsewhere = at != null && (at.isEmpty || isSettledByRow(at) || parseCardBillId(at) != null || bankRowId(at) != null);
        if (!out.containsKey(id) && !elsewhere) match(id, due);
      }
    }
    return out;
  }();

  /// 確認待ちの ID [drawId] が、デビットで払う支払いなら、その中身（いまの設定から）
  DebitDue? debitDueOf(String drawId) {
    final down = loans.where((l) => downPaymentDrawId(l.id) == drawId).firstOrNull?.downPaymentDate;
    final month = down ?? parseMonthKey(drawId.substring(drawId.lastIndexOf(':') + 1));
    if (month == null) return null;
    return _debitDuesIn(DateTime(month.year, month.month)).where((e) => e.id == drawId).firstOrNull?.due;
  }

  Iterable<({String id, DebitDue due})> _debitDuesIn(DateTime month) sync* {
    for (final s in subscriptions) {
      if (isDebitCard(s.method) && s.isUsedIn(month)) {
        yield (id: subDrawId(s.id, month), due: (card: s.method, amount: s.amount, date: drawDateInMonth(s.payDay, month)));
      }
    }
    for (final l in loans) {
      final amount = l.amountIn(DateTime(month.year, month.month - 1)), down = l.downPaymentDate;
      if (isDebitCard(l.method) && amount > 0) {
        yield (id: loanDrawId(l.id, month), due: (card: l.method, amount: amount, date: drawDateInMonth(l.payDay, month)));
      }
      if (down != null && l.hasDownPayment && isDebitCard(l.downPaymentMethod) && down.year == month.year && down.month == month.month) {
        yield (id: downPaymentDrawId(l.id), due: (card: l.downPaymentMethod, amount: l.downPayment, date: down));
      }
    }
  }

  // 💡 予想残高の引き落としソース判定：口座から実際に引き落とされないものは除外。
  bool excludedFromDraw(String label) => !typeOf(label).hasBill || label == 'ATM';

  // 引き落とし項目の「引き落とし日(日)」を推定（ゲート判定用）。
  // 💡 そのカードの、その月の実際の引き落とし日。
  //   設定した日が土日祝なら翌営業日にずれる（カードの引き落としは後ろ倒しが一般的）。
  DateTime cardDrawDateOf(String cardName, DateTime month) =>
      drawDateInMonth(cardPaymentDays[cardName] ?? 27, month);

  int drawDayOf(String label) {
    final card = cardPaymentDays[label];
    if (card != null) return card;
    if (label == '定期支払い' && subscriptions.isNotEmpty) {
      return subscriptions.map((s) => s.payDay).reduce((a, b) => a < b ? a : b);
    }
    return 27; // 分割など、日付が無いものは月末寄りの27日とみなす
  }

  // 💡 n月にその項目が口座から引き落とされる日。
  //   銀行の引落確定が来ていれば、そこに載っている実際の日付を使う。
  //   無ければ設定した引き落とし日（土日祝なら翌営業日）。
  // ⚠️ 反映済みかどうか（残高を書いた日より前か）の判定はこの日付で行う。
  //   設定日で判定すると、実際の日付とズレたとき「残高から引いたのに予想でも
  //   また引く」二重計上や、逆に「まだ落ちていないのに予想から消える」が起きる。
  DateTime drawDateOf(String label, DateTime payMonth) {
    DateTime? bankDate;
    for (final p in payments) {
      if (p.source != PaymentSource.bank || p.cardName != label) continue;
      if (!isBillOf(p, payMonth)) continue; // 請求の月で選ぶ（日付は実際の引落日のまま）
      final d = DateTime(p.paymentDate.year, p.paymentDate.month, p.paymentDate.day);
      if (bankDate == null || d.isAfter(bankDate)) bankDate = d;
    }
    if (bankDate != null) return bankDate; // ⚠️ 確定の日付は再調整しない
    return drawDateInMonth(drawDayOf(label), payMonth);
  }

  // 💡 この日に使ったら、どの引き落とし日に入るか（手入力の画面と明細の詳細で見せる）。
  //   締め日・引落日が設定されていないカードは null（推測で日付を出さない）。
  //   ⚠️ 計算（drawBreakdownOf / cardClosingPeriodOf）と同じ決まりにすること：
  //     月末締め … 利用月の翌月
  //     n日締め  … n日までの利用は翌月、n+1日以降は翌々月
  DateTime? drawDateForUsage(String cardName, DateTime usageDate) =>
      cardPaymentDays.containsKey(cardName) ? drawDateOf(cardName, payMonthOf(cardName, usageDate)) : null;

  /// 請求の中身 [ref] の、記録してある行き先（bill_link.dart）。無ければ null（設定から決める）。
  /// ⚠️ [card] が違う行き先は使わない（明細のカードを直したら、直したカードの請求に入る）
  BillLink? linkOf(String ref, String card) {
    final link = _links[ref];
    return link == null || link.card != card ? null : link;
  }

  late final Map<String, BillLink> _links = {
    for (final e in chargeLinks.entries)
      if (parseBillLink(e.value) case final link?) e.key: link,
  };

  /// この明細が落ちる請求の月（カードの利用）
  DateTime billMonthOfUsage(Payment p) => linkOf(paymentRef(p), p.cardName)?.month ?? payMonthOf(p.cardName, p.paymentDate);

  /// 分割の初回が落ちる請求の月（開始日の無い以前のデータは null）
  DateTime? firstBillMonthOf(Installment i) {
    final card = i.cardName.trim(), start = i.startDate;
    return start == null ? null : linkOf(installmentRef(i.id), card)?.month ?? payMonthOf(card, start);
  }

  /// その日にカードで使ったものが（分割なら初回が）、何月の請求で落ちるか（その月の 1 日）。締め日で決まる
  DateTime payMonthOf(String cardName, DateTime usageDate) =>
      payMonthOfUsage(closingDay: closingDayOf(cardName), usageDate: usageDate);

  // 💡 カード選択に出す一覧。設定で登録したカードに加え、
  //   既存の明細・分割・定期に出てくるカード名も拾う。
  //   （設定で追加したのに選べない／過去データのカードが選べない、を防ぐ）
  static const String kOtherCard = 'その他';

  List<String> get cardChoices {
    final out = <String>[];
    void add(String? name) {
      final n = (name ?? '').trim();
      if (n.isEmpty || n == kOtherCard) return;
      if (!out.contains(n)) out.add(n);
    }

    for (final k in cardPaymentDays.keys) {
      add(k);
    }
    for (final p in payments) {
      add(p.cardName);
    }
    for (final i in installments) {
      add(i.cardName);
    }
    for (final s in subscriptions) {
      if (s.isCardPayment) add(s.method);
    }
    out.add(kOtherCard); // 「その他」は必ず最後
    return out;
  }

  // カードの締め日（未設定＝31＝月末締め）
  int closingDayOf(String cardName) => cardClosingDays[cardName] ?? 31;

  bool isMonthEndClosing(String cardName) => isMonthEndClosingDay(closingDayOf(cardName));

  // 締め日の表示用ラベル
  String closingLabelOf(String cardName) =>
      isMonthEndClosing(cardName) ? '月末締め' : '${closingDayOf(cardName)}日締め';

  // 💡 内訳に出す表示名。締め日が月末以外のカードは対象期間も添える
  //   （「なぜこの金額なのか」が分からなくなるため）。
  String drawLabelOf(String label, DateTime payMonth) {
    if (!cardPaymentDays.containsKey(label) || isMonthEndClosing(label)) return label;
    final r = cardClosingPeriodOf(label, payMonth);
    return '$label（${r.start.month}/${r.start.day}〜${r.end.month}/${r.end.day}利用）';
  }

  // 💡 payMonth に引き落とされる利用の対象期間。
  //   締め日 C なら「前々月C日の翌日 〜 前月C日」。
  //   月末締め(31)ならちょうど前月1日〜前月末日になり、従来の暦月集計と一致する。
  ({DateTime start, DateTime end}) cardClosingPeriodOf(String cardName, DateTime payMonth) =>
      closingPeriod(closingDay: closingDayOf(cardName), payMonth: payMonth);
}
