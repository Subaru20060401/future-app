// 💡 Gmail の取得結果を正本として、確認できた範囲の自動明細を作り直す（Phase 4-6f で AppState.reconcilePayments から移した。
//   中身は以前のまま。反映はカードの Repository の取引の中で呼ぶ＝lib/data/repositories/card_repository_local.dart）。
//   ・重複は「カード＋金額＋利用日時」で1件に統合
//   ・銀行確定(bank)が同カード・同じ請求の月の請求予定(billing)を上書き
//   ・同日・同額で付け替え先のカード通知と重複したAmazon明細は記録のみ残す
//   ・支払済み(paid)は引き継ぎ、手動追加(manual)・変換済みは保持
//   ・同じメールの明細は、ID と並び順も引き継ぐ。同じメールをもう一度取り込んでも何も変わらない（Phase 6c。phase6-risks.md P2）
//   ⚠️ 1 件でも取得に失敗したら呼ばない（決めるのは呼び出し側の lib/app/sync/gmail_sync.dart）。ここは渡された結果を正本として作り直す。
//   ⚠️ 渡された家計データをその場で作り直す（repair.dart と同じ。渡すのは取引の写しだけ）。
//   時計を読まない（明細の ID は呼び出し側から受け取る）。
import '../household/commitment_changes.dart';
import '../household/debit_ledger.dart';
import '../household/household_state.dart';
import '../household/keys.dart';
import '../household/repair.dart' as repair;
import '../models/models.dart';
import '../rules/bill_link.dart';
import '../rules/billing_rules.dart';
import '../rules/date_keys.dart';

/// メールから読んだ明細 1 件（lib/app/sync/gmail_sync.dart がメールの解析結果から作る）
typedef MailPayment = ({String cardName, int amount, DateTime date, PaymentSource source, String sourceId, String note});

/// Amazon の明細を付け替えないときのカード（既定で Amazonマスター として計上する）
const String kAmazonDefaultCard = 'Amazonマスター';

/// [s] の自動明細を [rawItems] で作り直す。自動明細の (追加, 削除) の件数を返す（キーの差で数える）。
/// [since]: 既存の明細を消す範囲（受信日時の無い旧データは明細の日付で判定）。[mailReceivedAt]: 確認できたメールの ID → 受信日時。
/// [newId]: 新しく作る明細の ID の採番。
({int added, int removed}) reconcileMailPayments(
  HouseholdState s,
  Iterable<MailPayment> rawItems, {
  required String Function() newId,
  DateTime? since,
  Map<String, DateTime>? mailReceivedAt,
}) {
  // 💡 カード名のまとめ・請求の月の判定は、いまの家計データの見え方で行う（明細の増減には左右されない）
  final billing = BillingRules(s.view());
  final payments = s.payments;
  bool inWindow(DateTime d) => since == null || !d.isBefore(since);
  String mailId(String sourceId) => isAmazonSourceId(sourceId) ? sourceId : sourceId.split('#').first;
  bool isAmazonPayment(Payment p) => isAmazonSourceId(p.sourceId);

  // 💡 銀行表記などの別名を、自分が付けたカード名に寄せてから照合する
  final items = rawItems
      .map((it) => (
            cardName: billing.resolveCardName(it.cardName),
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
  bool replace(Payment p) {
    if (p.source == PaymentSource.manual) return false;
    if (checkedIds.contains(mailId(p.sourceId))) return true;
    if (mailReceivedAt == null) return inWindow(p.paymentDate);
    return p.mailReceivedAt != null && inWindow(p.mailReceivedAt!);
  }

  final retained = payments.where((p) => p.source != PaymentSource.manual && !replace(p)).toList();

  // 銀行確定があるカード月（請求予定を抑制）
  // 💡 「カード|請求の月」。日付の月ではなく請求の月で比べる（休みで翌月にずれた引落の
  //   銀行確定が、翌月の別の請求予定を消さないように）。
  String billKeyOf(String card, DateTime date, String sourceId) =>
      '$card|${ymNoPad(billing.billMonthOfLabel(card, date, key: sourceId.isEmpty ? null : sourceId).month)}';
  final bankKeys = <String>{
    for (final p in retained.where((p) => p.source == PaymentSource.bank))
      '${billing.resolveCardName(p.cardName)}|${ymNoPad(billing.billMonthOf(p).month)}',
  };
  for (final it in items.where((e) => e.source == PaymentSource.bank)) {
    bankKeys.add(billKeyOf(it.cardName, it.date, it.sourceId));
  }

  // 望ましい自動集合を構築（重複・変換済み・銀行に上書きされた予測を除外）
  final desired = <MailPayment>[];
  final seen = <String>{
    // ⚠️ Amazonは後でカード通知と照合する。ここで通知を落とすと正本が入らない。
    for (final p in retained.where((p) => !isAmazonPayment(p)))
      paymentDupKey(billing.resolveCardName(p.cardName), p.amount, p.paymentDate, p.source),
  };
  // 💡 同じ内容のメールが 2 通あるときは、前に取り込んだ方を選ぶ（あとから届いた方に替わると、手書きのメモや付け替えが外れる）
  final knownSources = {for (final p in payments) p.sourceId};
  bool isKnown(MailPayment it) => it.sourceId.isNotEmpty && knownSources.contains(it.sourceId);
  // 💡 分割へ移動済みは復活させない。dupKey（日時・金額が変われば外れる）に加え、
  //   sourceId と「既存の分割払いのもとの明細か」でも照合して取りこぼしを防ぐ。
  bool isConverted(MailPayment it) =>
      s.convertedPaymentKeys.contains(paymentDupKey(it.cardName, it.amount, it.date, it.source)) ||
      it.sourceId.isNotEmpty && s.convertedSourceIds.contains(it.sourceId);
  // ⚠️ 分割へ移したと分かっている明細を、先に分割と結び付ける（同じ日・同じ額の別の買い物を、その分割のものとみなさないため）
  final sources = repair.InstallmentSources(s.installments);
  for (final it in items.where(isConverted)) {
    sources.takes(s.amazonCardOverrides[it.sourceId] ?? it.cardName, it.amount, it.date,
        sourceId: it.sourceId, source: it.source);
  }
  for (final it in [...items.where(isKnown), ...items.where((it) => !isKnown(it))]) {
    // 💡 取得できた明細は日付にかかわらず追加する。since は既存明細を消す範囲だけ。
    final key = paymentDupKey(it.cardName, it.amount, it.date, it.source);
    if (isConverted(it)) continue;
    if (sources.takes(it.cardName, it.amount, it.date, sourceId: it.sourceId, source: it.source)) continue;
    // 💡 ユーザーが削除した明細は更新で復活させない（墓石照合）。
    if (s.deletedDupKeys.contains(key)) continue;
    if (it.sourceId.isNotEmpty && s.deletedSourceIds.contains(it.sourceId)) continue;
    if (it.source == PaymentSource.billing && bankKeys.contains(billKeyOf(it.cardName, it.date, it.sourceId))) {
      continue; // 銀行確定が優先
    }
    if (!seen.add(key)) continue; // 同内容（同時刻）は1件に統合
    desired.add(it);
  }

  // 💡 手動追加と「同じカード・同じ年月日・同じ金額」の正式取り込み(メール確認)が来たら、
  //   重複しないよう手動の方を削除し、正式の明細に置き換える（メール受信が遅いカード対策）。
  //   ⚠️ 消すのは、メールで分かった買い物が増えた件数だけ。以前は同じ内容の手動を全部、更新のたびに消していて、同じ日に同じ額の
  //     買い物が 2 件あると 1 件消え、もう取り込んであるメールと同じ内容を手で足しても、次の更新で消えた（2026-12-24。F1）
  String dayAmountKey(String card, int amount, DateTime d) => '$card|${dayKey(d)}|$amount';
  final known = _MailPurchases(), found = _MailPurchases();
  for (final p in payments) {
    if (p.source != PaymentSource.manual) {
      known.add(dayAmountKey(billing.resolveCardName(p.cardName), p.amount, p.paymentDate), p.sourceId);
    }
  }
  for (final p in retained) {
    found.add(dayAmountKey(billing.resolveCardName(p.cardName), p.amount, p.paymentDate), p.sourceId);
  }
  for (final it in desired) {
    found.add(dayAmountKey(s.amazonCardOverrides[it.sourceId] ?? it.cardName, it.amount, it.date), it.sourceId);
  }
  payments.removeWhere((p) {
    if (p.source != PaymentSource.manual) return false;
    final key = dayAmountKey(p.cardName, p.amount, p.paymentDate);
    if (found.count(key) <= known.count(key)) return false;
    final mail = known.addNext(key, found);
    // 処理済みの請求に入っていた手動の行き先は、置き換わった明細が引き継ぐ（次の請求でもう一度引かない）
    if (mail.isNotEmpty) movePaymentRef(s, paymentRef(p), mailRef(mail));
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

  // 💡 確認できる範囲だけ入れ替え、保持した請求予定も銀行確定があれば除く。
  final replaced = [
    for (final p in payments)
      if (replace(p) ||
          (p.source == PaymentSource.billing &&
              bankKeys.contains(billKeyOf(billing.resolveCardName(p.cardName), p.paymentDate, p.sourceId))))
        p,
  ];
  // 入れ替わる前の明細（同じメール、無ければ同じ内容）。⚠️ 1 件につき 1 回だけ使う（同じ ID の明細を 2 つ作らない）
  final oldBySource = <String, Payment>{};
  final oldByKey = <String, Payment>{};
  for (final p in replaced) {
    if (p.sourceId.isNotEmpty) oldBySource.putIfAbsent(p.sourceId, () => p);
    oldByKey.putIfAbsent(paymentDupKey(p.cardName, p.amount, p.paymentDate, p.source), () => p);
  }
  final rebuilt = Map<Payment, Payment>.identity(); // 前の明細 → 作り直した明細
  final added = <Payment>[];
  for (final it in desired) {
    final k = paymentDupKey(it.cardName, it.amount, it.date, it.source);
    final card = s.amazonCardOverrides[it.sourceId] ?? it.cardName;
    final old = [oldBySource[it.sourceId], oldByKey[k]].nonNulls.where((p) => !rebuilt.containsKey(p)).firstOrNull;
    final p = Payment(
      id: old?.id ?? newId(),
      cardName: card,
      amount: it.amount,
      paymentDate: it.date,
      source: it.source,
      paid: paidByKey[k] ?? false,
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
  final before = BillingRules(s.view())..spentDrawIds;
  final lost = [for (final p in replaced) if (!rebuilt.containsKey(p)) p];
  payments
    ..clear()
    ..addAll(next);
  // もう残高から引いたデビットの利用は、メールがなくなっても戻さない（debit_ledger.dart）。その明細で数えていた支払いも、済んだまま
  final deducted = settleGoneInDebitLedger(s.foldedDebitKeys, gone: lost, left: payments);
  settleGoneRows(s, before, lost, (p) => deducted.contains(p) || before.isInHandledBill(p));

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

  /// [found] にあって、まだここに無い買い物を 1 件足して、そのメールの ID を返す（カード会社の通知を先に）
  String addNext(String key, _MailPurchases found) {
    final (card, amazon) = _of(key);
    final (foundCard, foundAmazon) = found._of(key);
    final size = count(key) + 1;
    String next(List<String> known, List<String> all) {
      if (known.length >= size) return '';
      final id = all.where((id) => !known.contains(id)).firstOrNull;
      if (id != null) known.add(id);
      return id ?? '';
    }

    final c = next(card, foundCard), a = next(amazon, foundAmazon);
    return c.isNotEmpty ? c : a;
  }
}
