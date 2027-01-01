// 💡 Gmail の取得結果を正本として、確認できた範囲の自動明細を作り直す（Phase 4-6f で AppState.reconcilePayments から移した。
//   中身は以前のまま。反映はカードの Repository の取引の中で呼ぶ＝lib/data/repositories/card_repository_local.dart）。
//   ・重複は「カード＋金額＋利用日時」で1件に統合
//   ・銀行確定(bank)が同カード・同じ請求の月の請求予定(billing)を上書き
//   ・同日・同額で付け替え先のカード通知と重複したAmazon明細は記録のみ残す
//   ・支払済み(paid)は引き継ぎ、手動追加(manual)・変換済みは保持
//   ・同じメールの明細は、ID と並び順も引き継ぐ。同じメールをもう一度取り込んでも何も変わらない（Phase 6c。phase6-risks.md P2）
//   ・メールがなくなった明細は消す。ただし、もう残高に反映した明細は残す（row_changes.dart。使ったお金・引いたお金は、メールを捨てても戻らない）
//   ・同じ取引かは、まずメールの ID で見る（前に別々に受け付けた 2 通は、内容が同じでも別の取引）。内容で見るのは、初めて届いたメールだけ
//   ⚠️ 1 件でも取得に失敗したら呼ばない（決めるのは呼び出し側の lib/app/sync/gmail_sync.dart）。ここは渡された結果を正本として作り直す。
//   ⚠️ 渡された家計データをその場で作り直す（repair.dart と同じ。渡すのは取引の写しだけ）。
//   時計を読まない（今・明細の ID は呼び出し側から受け取る）。
import '../household/debit_ledger.dart';
import '../household/household_calc.dart';
import '../household/household_state.dart';
import '../household/keys.dart';
import '../household/repair.dart' as repair;
import '../household/row_changes.dart';
import '../household/settled_marks.dart';
import '../models/models.dart';
import '../rules/bill_link.dart';
import '../rules/billing_rules.dart';
import '../rules/card_type.dart';
import '../rules/date_keys.dart';
import '../rules/row_records.dart';

/// メールから読んだ明細 1 件（lib/app/sync/gmail_sync.dart がメールの解析結果から作る）
typedef MailPayment = ({String cardName, int amount, DateTime date, PaymentSource source, String sourceId, String note});

/// [s] の自動明細を [rawItems] で作り直す。自動明細の (追加, 削除) の件数を返す（キーの差で数える）。
/// [since]: 既存の明細を消す範囲（受信日時の無い旧データは明細の日付で判定）。[mailReceivedAt]: 確認できたメールの ID → 受信日時。
/// [newId]: 新しく作る明細の ID の採番。[isResolved]: [rawItems] のカードは、もう自分が付けた名前（いまの明細から作り直すとき）
({int added, int removed}) reconcileMailPayments(
  HouseholdState s,
  Iterable<MailPayment> rawItems, {
  required String Function() newId,
  required DateTime now,
  DateTime? since,
  Map<String, DateTime>? mailReceivedAt,
  bool isResolved = false,
}) {
  final before = HouseholdCalc(s.view(), now)..billing.spentDrawIds; // 作り直す前の判定
  // 💡 カード名のまとめ・請求の月の判定は、いまの家計データの見え方で行う（明細の増減には左右されない）
  final billing = BillingRules(s.view());
  final payments = s.payments;
  bool inWindow(DateTime d) => since == null || !d.isBefore(since);
  String mailId(String sourceId) => isAmazonSourceId(sourceId) ? sourceId : sourceId.split('#').first;
  bool isAmazonPayment(Payment p) => isAmazonSourceId(p.sourceId);

  // 💡 銀行表記などの別名を、自分が付けたカード名に寄せてから照合する。
  //   ⚠️ 明細（payments）のカードは、もう自分が付けた名前なので、別名を引かない。前の名前をほかのカードにもう一度使っていると（B を C に変えて、
  //     A を B に変えた）、B の明細を C のものとみなして、B の手入力が次の取り込みで消えた（2026-12-26。独立レビュー）
  final items = rawItems
      .map((it) => (
            cardName: isResolved ? it.cardName : billing.resolveCardName(it.cardName),
            amount: it.amount,
            date: it.date,
            source: it.source,
            sourceId: it.sourceId,
            note: it.note,
          ))
      .toList();

  // ⚠️ 請求予定の引落日は受信日より後になる。明細の日付で削除すると、
  //   検索範囲外のメールから作った明細まで消える。受信日時と確認済みIDで範囲を決める。
  //   受信日時の無い旧データは、元メールを再取得できるまで保持する。
  final checkedIds = {
    ...?mailReceivedAt?.keys,
    for (final it in items)
      if (it.sourceId.isNotEmpty) mailId(it.sourceId),
  };
  // 確かめた範囲の明細なのに、そのメールが無い
  bool isMailGone(Payment p) {
    if (p.source == PaymentSource.manual || checkedIds.contains(mailId(p.sourceId))) return false;
    if (mailReceivedAt == null) return inWindow(p.paymentDate);
    return p.mailReceivedAt != null && inWindow(p.mailReceivedAt!);
  }

  String contentKey(MailPayment it) => paymentDupKey(it.cardName, it.amount, it.date, it.source);
  String rowKey(Payment p) => paymentDupKey(p.cardName, p.amount, p.paymentDate, p.source);
  final kept = Set<Payment>.identity()..addAll([for (final p in payments) if (isMailGone(p) && keepsWithoutMail(before, p)) p]);
  s.keptRows.addAll(kept.map(paymentRef));
  bool replace(Payment p) =>
      p.source != PaymentSource.manual && !kept.contains(p) && (checkedIds.contains(mailId(p.sourceId)) || isMailGone(p));

  final retained = payments.where((p) => p.source != PaymentSource.manual && !replace(p)).toList();

  // 銀行確定があるカード月（請求予定を抑制）
  // 💡 「カード|請求の月」。日付の月ではなく請求の月で比べる（休みで翌月にずれた引落の
  //   銀行確定が、翌月の別の請求予定を消さないように）。
  String billKeyOf(String card, DateTime date, String sourceId) =>
      '$card|${ymNoPad(billing.billMonthOfLabel(card, date, key: sourceId.isEmpty ? null : sourceId).month)}';
  final bankKeys = <String>{
    for (final p in retained.where((p) => p.source == PaymentSource.bank))
      '${p.cardName}|${ymNoPad(billing.billMonthOf(p).month)}',
  };
  for (final it in items.where((e) => e.source == PaymentSource.bank)) {
    bankKeys.add(billKeyOf(it.cardName, it.date, it.sourceId));
  }

  // 望ましい自動集合を構築（重複・変換済み・銀行に上書きされた予測を除外）
  final desired = <MailPayment>[];
  final seen = <String>{ // 受け付けた内容
    // ⚠️ Amazonは後でカード通知と照合する。ここで通知を落とすと正本が入らない。
    for (final p in retained.where((p) => !isAmazonPayment(p))) rowKey(p),
  };
  // 💡 同じ内容のメールが 2 通あるときは、前に取り込んだ方を選ぶ（あとから届いた方に替わると、手書きのメモや付け替えが外れる）
  final knownIds = {for (final p in payments) if (p.sourceId.isNotEmpty) p.sourceId};
  bool isKnown(MailPayment it) => knownIds.contains(it.sourceId);
  // 前からある明細（なくなっていて、いま戻ってきたものも、別々に受け付けたと分かっていれば: 印があるか、受け付けたときは違う内容だった）。
  // 💡 内容（カード・額・日時）は、別の取引でも同じになる（2 枚をまとめたあとの、同じ日・同じ額の確定など）。この明細は、もう別の 1 件と
  //   分かっているので、内容だけを見て「同じもの」「消したもの」「分割にしたもの」とみなさない
  //   ⚠️ 以前は内容だけで見ていて、2 枚をまとめたあとの取り込みで、確定の片方が消えた（2026-12-26。R5）
  //   ⚠️ 内容が前と同じときだけ、別の 1 件とみなしていて、額が直って、本人が消した別の確定と同じ額になると、消したものとみなして一緒に消えた
  //     （2027-01-01。GPT 第 7 回レビュー G3）。本人が消したのは、消した明細のメール（deletedSourceIds）だけ
  bool isOwn(MailPayment it) {
    if (it.sourceId.isEmpty) return false;
    final trace = isKnown(it) ? null : parseRowTrace(s.rowTraces[mailRef(it.sourceId)]), row = trace?.row;
    return trace == null ? isKnown(it) : trace.separate || row != null && rowKey(row) != contentKey(it);
  }
  // 💡 分割へ移動済みは復活させない。dupKey（日時・金額が変われば外れる）に加え、
  //   sourceId と「既存の分割払いのもとの明細か」でも照合して取りこぼしを防ぐ。
  bool isConverted(MailPayment it) =>
      !isOwn(it) && s.convertedPaymentKeys.contains(contentKey(it)) ||
      it.sourceId.isNotEmpty && s.convertedSourceIds.contains(it.sourceId);
  // ⚠️ 分割へ移したと分かっている明細を、先に分割と結び付ける（同じ日・同じ額の別の買い物を、その分割のものとみなさないため）
  final sources = repair.InstallmentSources(s.installments);
  for (final it in items.where(isConverted)) {
    sources.takes(s.amazonCardOverrides[it.sourceId] ?? it.cardName, it.amount, it.date,
        sourceId: it.sourceId, source: it.source, converted: true);
  }
  // 前に取り込んだことがある（なくなったあとも、行き先・メモなどの記録が残っている）
  bool isRemembered(MailPayment it) {
    final ref = mailRef(it.sourceId);
    return s.rowTraces.containsKey(ref) || s.chargeLinks.containsKey(ref) || s.paymentNotes.containsKey(it.sourceId) ||
        s.amazonCardOverrides.containsKey(it.sourceId) || s.bankBillMonths.containsKey(it.sourceId);
  }

  // どれも初めてなら、先に届いた方。⚠️ 取得した順に選ぶと、取得のたびに別の方が残り、請求の行き先などが変わる
  bool isEarlier(MailPayment a, MailPayment b) {
    final at = mailReceivedAt?[mailId(a.sourceId)], bt = mailReceivedAt?[mailId(b.sourceId)];
    final byTime = at == null || bt == null ? 0 : at.compareTo(bt);
    return byTime < 0 || byTime == 0 && a.sourceId.compareTo(b.sourceId) < 0;
  }

  final first = <String, MailPayment>{};
  for (final it in items) {
    first.update(contentKey(it), (o) => isEarlier(it, o) ? it : o, ifAbsent: () => it);
  }
  int order(MailPayment it) => isOwn(it) ? 0 : (isRemembered(it) ? 1 : (first[contentKey(it)]!.sourceId == it.sourceId ? 2 : 3));
  for (final it in [for (var n = 0; n < 4; n++) ...items.where((it) => order(it) == n)]) {
    // 💡 取得できた明細は日付にかかわらず追加する。since は既存明細を消す範囲だけ。
    final key = contentKey(it), own = isOwn(it);
    if (isConverted(it)) continue;
    if (sources.takes(it.cardName, it.amount, it.date, sourceId: it.sourceId, source: it.source)) continue;
    // 💡 ユーザーが削除した明細は更新で復活させない（墓石照合）。
    if (!own && s.deletedDupKeys.contains(key)) continue;
    if (it.sourceId.isNotEmpty && s.deletedSourceIds.contains(it.sourceId)) continue;
    if (it.source == PaymentSource.billing && bankKeys.contains(billKeyOf(it.cardName, it.date, it.sourceId))) {
      continue; // 銀行確定が優先
    }
    // 同内容（同時刻）は1件に統合。前からある明細（先に見る）は、同じ内容でも別の 1 件
    if (seen.contains(key) && (!own || desired.any((d) => d.sourceId == it.sourceId))) continue;
    seen.add(key);
    desired.add(it);
  }

  // 💡 確認できる範囲だけ入れ替え、保持した請求予定も銀行確定があれば除く。
  final replaced = [
    for (final p in payments)
      if (replace(p) ||
          (p.source == PaymentSource.billing &&
              bankKeys.contains(billKeyOf(p.cardName, p.paymentDate, p.sourceId))))
        p,
  ];
  // 入れ替わる前の明細（同じメール、無ければ同じ内容）。⚠️ 1 件につき 1 回だけ使う（同じ ID の明細を 2 つ作らない）
  final oldBySource = <String, Payment>{};
  final oldByKey = <String, List<Payment>>{};
  for (final p in replaced) {
    if (p.sourceId.isNotEmpty) oldBySource.putIfAbsent(p.sourceId, () => p);
    (oldByKey[paymentDupKey(p.cardName, p.amount, p.paymentDate, p.source)] ??= []).add(p);
  }
  final oldOf = <MailPayment, Payment>{}, reused = Set<Payment>.identity();
  void reuse(MailPayment it, Iterable<Payment> olds) {
    final old = olds.where((p) => !reused.contains(p)).firstOrNull;
    if (old != null && reused.add(old)) oldOf[it] = old;
  }

  for (final it in desired) {
    reuse(it, [?oldBySource[it.sourceId]]);
  }
  for (final it in desired) {
    if (!oldOf.containsKey(it)) reuse(it, oldByKey[contentKey(it)] ?? const []);
  }
  final lost = [for (final p in replaced) if (!reused.contains(p)) p];
  rememberLostRows(s, before, [for (final p in lost) if (isMailGone(p)) p]);
  // 同じ内容の別のメールの方に替わった明細は、記録も引き継ぐ
  for (final MapEntry(key: it, value: old) in oldOf.entries) {
    moveRowRecords(s, old, old.copyWith(sourceId: it.sourceId));
  }

  // 💡 手動追加と「同じカード・同じ年月日・同じ金額」の正式取り込み(メール確認)が来たら、
  //   重複しないよう手動の方を削除し、正式の明細に置き換える（メール受信が遅いカード対策）。
  //   ⚠️ 消すのは、メールで分かった買い物が増えた件数だけ。以前は同じ内容の手動を全部、更新のたびに消していて、同じ日に同じ額の
  //     買い物が 2 件あると 1 件消え、もう取り込んであるメールと同じ内容を手で足しても、次の更新で消えた（2026-12-24。F1）
  //   ⚠️ 数えるのは利用のメールだけ。引落確定・請求予定は買い物ではない（引き落とし日にした、請求と同じ額の買い物が消えていた。
  //     2026-12-26。GPT 第 4 回レビュー B）
  String dayAmountKey(String card, int amount, DateTime d) => '$card|${dayKey(d)}|$amount';
  final known = _MailPurchases(), found = _MailPurchases();
  for (final p in payments) {
    if (p.source == PaymentSource.usage) {
      known.add(dayAmountKey(p.cardName, p.amount, p.paymentDate), p.sourceId);
    }
  }
  for (final p in retained.where((p) => p.source == PaymentSource.usage)) {
    found.add(dayAmountKey(p.cardName, p.amount, p.paymentDate), p.sourceId);
  }
  for (final it in desired.where((it) => it.source == PaymentSource.usage)) {
    found.add(dayAmountKey(s.amazonCardOverrides[it.sourceId] ?? it.cardName, it.amount, it.date), it.sourceId);
  }
  payments.removeWhere((p) {
    if (p.source != PaymentSource.manual) return false;
    final key = dayAmountKey(p.cardName, p.amount, p.paymentDate);
    if (found.count(key) <= known.count(key)) return false;
    // ⚠️ 前にもこの手入力と一緒にあったメールが戻ってきたのなら、別の買い物（2026-12-26。R6）。どちらも残高から引いてあるときも
    //   （以前の版でなくなった明細には、覚え書きが無い。置き換えると、使ったお金が残高に戻る）
    final mail = known.addNext(key, found, isOther: (id) =>
        (parseRowTrace(s.rowTraces[mailRef(id)])?.beside.contains(p.id) ?? false) ||
        s.foldedDebitKeys.contains(debitKeyOf(p)) && desired.any((it) => it.sourceId == id && isGoneInDebitLedger(s.foldedDebitKeys, contentKey(it))));
    if (mail == null) return false;
    // 処理済みの請求に入っていた手動の行き先は、置き換わった明細が引き継ぐ（次の請求でもう一度引かない）。
    // 💡 本人が入れた買い物なので、メールがなくなっても残す
    if (mail.isNotEmpty) {
      movePaymentRef(s, paymentRef(p), mailRef(mail));
      s.keptRows.add(mailRef(mail));
    }
    return true;
  });

  // 既存の自動データ: paid を引き継ぐ
  final paidByKey = <String, bool>{};
  final infoOnlyBySource = <String, bool>{};
  final receivedBySource = <String, DateTime?>{};
  final beforeKeys = <String>{};
  for (final p in payments.where((p) => p.source != PaymentSource.manual)) {
    final k = paymentDupKey(p.cardName, p.amount, p.paymentDate, p.source);
    paidByKey[k] = p.paid;
    if (p.sourceId.isNotEmpty) {
      infoOnlyBySource[p.sourceId] = p.infoOnly;
      receivedBySource[p.sourceId] = p.mailReceivedAt;
    }
    beforeKeys.add(k);
  }

  final rebuilt = Map<Payment, Payment>.identity(); // 前の明細 → 作り直した明細
  final added = <Payment>[];
  for (final it in desired) {
    final k = contentKey(it), old = oldOf[it];
    final card = s.amazonCardOverrides[it.sourceId] ?? it.cardName;
    final p = Payment(
      id: old?.id ?? newId(),
      cardName: card,
      amount: it.amount,
      paymentDate: it.date,
      source: it.source,
      paid: old != null && rowKey(old) == k ? old.paid : paidByKey[k] ?? false,
      sourceId: it.sourceId,
      mailReceivedAt: mailReceivedAt?[mailId(it.sourceId)] ?? receivedBySource[it.sourceId],
      // 手で書いたメモがあれば、メール由来の利用先より優先して残す
      note: s.paymentNotes[it.sourceId] ?? it.note,
      infoOnly: infoOnlyBySource[it.sourceId] ?? false,
    );
    old == null ? added.add(p) : rebuilt[old] = p;
  }
  final gone = Set<Payment>.identity()..addAll(replaced);
  final next = [
    for (final p in payments)
      if (!gone.contains(p)) p else ?rebuilt[p],
    ...added,
  ];
  payments
    ..clear()
    ..addAll(next);
  // もう残高から引いたデビットの利用は、メールがなくなっても戻さない（debit_ledger.dart）。その明細で数えていた支払いも、済んだまま
  final deducted = settleGoneInDebitLedger(s.foldedDebitKeys, gone: lost, left: payments);
  settleGoneRows(s, before.billing, lost, (p) => deducted.contains(p) || before.billing.isInHandledBill(p));
  _countOrdersAgain(s, lost, defaultCard: billing.resolveCardName(kAmazonDefaultCard));

  // 💡 期間外として保持したAmazon明細も、今回届いたカード通知と突き合わせる。
  //   付け替え時と同じ判定を使い、重複分は記録だけ残す。
  for (var i = 0; i < payments.length; i++) {
    final p = payments[i];
    if (!isAmazonPayment(p)) continue;
    final charge = realChargeLike(payments, p.cardName, p.paymentDate, p.amount, exceptId: p.id);
    if (charge == null) continue;
    s.amazonCardOverrides.remove(p.sourceId);
    if (!p.infoOnly) movePaymentRef(s, paymentRef(p), paymentRef(charge));
    payments[i] = p.copyWith(cardName: billing.resolveCardName(kAmazonDefaultCard), infoOnly: true);
  }
  repair.cleanupInstallmentDuplicates(payments, s.installments); // 分割へ移した決済が残っていれば取り除く
  repair.repairLoanBillingLinks(payments, s.loans, billing: billing);
  final desiredKeys = {
    for (final p in payments.where((p) => p.source != PaymentSource.manual))
      paymentDupKey(p.cardName, p.amount, p.paymentDate, p.source),
  };
  return (
    added: desiredKeys.difference(beforeKeys).length,
    removed: beforeKeys.difference(desiredKeys).length,
  );
}

// 💡 Amazon の注文を「記録のみ」にしたのは、カード会社の通知で数えていたから。その通知がなくなったら、注文の方で数える
void _countOrdersAgain(HouseholdState s, List<Payment> lost, {required String defaultCard}) {
  for (final p in lost) {
    if (!p.source.isPurchase || p.infoOnly || isAmazonSourceId(p.sourceId)) continue;
    if (realChargeLike(s.payments, p.cardName, p.paymentDate, p.amount) != null) continue;
    final i = s.payments.indexWhere((o) =>
        o.infoOnly && isAmazonSourceId(o.sourceId) && o.amount == p.amount && dayKey(o.paymentDate) == dayKey(p.paymentDate));
    if (i < 0) continue;
    final order = s.payments[i];
    s.payments[i] = order.copyWith(cardName: p.cardName, infoOnly: false);
    if (p.cardName != defaultCard) s.amazonCardOverrides[order.sourceId] = p.cardName;
    movePaymentRef(s, paymentRef(p), paymentRef(order));
  }
}

/// メールで分かった買い物（同じカード・同じ日・同じ額ごと）。
/// 💡 Amazon の注文メールとカード会社の通知は、同じ買い物に 1 通ずつ届くので、多い方の件数を買い物の件数とみなす
class _MailPurchases {
  final Map<String, (List<String> card, List<String> amazon)> _ids = {};

  (List<String>, List<String>) _of(String key) => _ids[key] ??= ([], []);

  void add(String key, String sourceId) {
    final (card, amazon) = _of(key);
    (isAmazonSourceId(sourceId) ? amazon : card).add(sourceId);
  }

  int count(String key) {
    final (card, amazon) = _of(key);
    return card.length > amazon.length ? card.length : amazon.length;
  }

  /// [found] にあって、まだここに無い買い物を 1 件足して、そのメールの ID を返す（カード会社の通知を先に）。
  /// 置き換える手入力とは別の買い物のメール（[isOther]）しか無ければ、足さずに null
  String? addNext(String key, _MailPurchases found, {required bool Function(String id) isOther}) {
    final (card, amazon) = _of(key);
    final (foundCard, foundAmazon) = found._of(key);
    final size = count(key) + 1;
    final left = [
      for (final (known, all) in [(card, foundCard), (amazon, foundAmazon)])
        (known: known, ids: known.length < size ? [for (final id in all) if (!known.contains(id)) id] : const <String>[]),
    ];
    if (left.any((l) => l.ids.isNotEmpty) && left.every((l) => l.ids.every(isOther))) return null;
    String next(List<String> known, List<String> ids) {
      final id = ids.where((id) => !isOther(id)).firstOrNull;
      if (id != null) known.add(id);
      return id ?? '';
    }

    final [c, a] = [for (final l in left) next(l.known, l.ids)];
    return c.isNotEmpty ? c : a;
  }
}
