// 💡 以前の版のアプリが保存した家計データを、いまの版の記録とそろえる（docs/bill-and-debit-design.md §10）。
//   更新する前のデータ・更新したあとで、以前の版が動いている別の端末や開いたままのタブが書き戻したデータの両方。以前の版（公開中＝形式 1）は:
//   ・カードの名前を変える・まとめるときに、明細だけを張り替えて、処理済みの印・履歴は前の名前のまま残す（引いた請求がもう一度出るか、
//     まだの請求が引かれないまま消える）
//   ・メールのなくなった明細を、もう引いたものまで消す。同じ日・同じ額の手入力を、銀行の確定が届いただけで消す。Amazon の注文を、
//     銀行の確定と同じ買い物とみなして「記録のみ」にする
//   ・知らない記録（どこで数えたか・確定の何円分を引いたか・請求の 2 件目など）を捨てる
//   決まり:
//   ① いまの版が書いたときの控え（kept_records.dart）があれば、それで戻す。推測しない
//   ② 控えが無ければ、残っている記録（履歴の額・名前のまとめ）から決める。決められない分は、済みにしないで確認待ちに出し、前に引いた
//     記録があると知らせる（unsureDraws）。⚠️ 額だけで済みにすると、引かれていない請求が黙って消える
//   ③ 残高（currentBalance）・基準日・履歴の額は変えない。何度走らせても同じ
//   ⚠️ いまの版が書いたデータには使わない（呼ぶ側が、書いた版を確かめる）
import 'dart:convert';

import '../expense/card_bills.dart';
import '../gmail/reconcile.dart';
import '../models/models.dart';
import '../pending/draw_ids.dart';
import '../rules/bill_link.dart';
import '../rules/billing_rules.dart';
import '../rules/card_type.dart';
import '../rules/date_keys.dart';
import '../rules/row_records.dart';
import 'backup_format.dart';
import 'bill_links.dart' show returnFoldedToBills;
import 'debit_ledger.dart';
import 'commitment_changes.dart' show confirmedMarks;
import 'difference_notes.dart';
import 'history_rows.dart';
import 'household_calc.dart';
import 'household_codec.dart';
import 'household_data.dart';
import 'household_state.dart';
import 'kept_records.dart';
import 'keys.dart';
import 'older_card_bills.dart';
import 'older_card_names.dart';
import 'older_card_replay.dart';
import 'row_changes.dart';
import 'settled_marks.dart';

/// 以前の版が書いた [backup] と照らす控え（[kept]）: ファイルに入っていたもの。無ければ [local]（ドライブの同期なら、この端末のいまの
/// 中身）の控え。ただし、[backup] がその続きと言えるときだけ（record_lineage.dart）。言えなければ [setAside]
({KeptRecords? kept, KeptRecords? setAside}) keptRecordsFor(HouseholdBackup backup, HouseholdData? local) {
  if (backup.version >= kBackupVersion) return (kept: null, setAside: null);
  if (backup.kept != null || local == null) return (kept: backup.kept, setAside: null);
  final records = KeptRecords.of(local, HouseholdCodec.toExport(local));
  return records.ids.isContinuedBy(backup.ids) ? (kept: records, setAside: null) : (kept: null, setAside: records);
}

/// [s]（以前の版が保存した中身。項目の控えは、もう戻してある）を直す。変えたら true。
/// [lostLinks]: 請求の中身の行き先（chargeLinks）の記録が、控えも無く、なくなっている
bool settleOlderRecords(HouseholdState s, DateTime now,
    {required KeptRecords? kept, required bool lostLinks, required String Function() newId}) {
  String text() => jsonEncode(HouseholdCodec.toExport(s.view()));
  final before = text();
  if (kept != null) restoreTrimmedHistory(s, kept);
  noteKnownConfirmations(s, kept?.seen ?? const {});
  undoGoneReturns(s, now, kept: kept?.entries ?? const []);
  _dropStaleMarks(s);
  _renameRestored(s);
  final renames = kept == null ? null : RenamesSince(s, kept);
  final shown = s.payments, mails = renames == null ? null : _restoreRows(s, renames);
  if (renames == null) _settleLedger(s, now, null, null);
  renames == null ? joinOlderNames(s, now, lostLinks: lostLinks) : renames.redo(now, mails ?? const [], shown);
  if (renames != null) _settleLedger(s, now, kept, renames);
  if (mails != null) _readMailsAgain(s, now, mails, newId);
  _releaseUndone(s, now);
  _countPartly(s, now);
  _countHiddenOrders(s, now);
  linkGoneDraws(s, now);
  _noteSameAmount(s, now);
  return text() != before;
}

// デビットの台帳（debit_ledger.dart）の行の名前をいまの名前にそろえ、もう明細の無い行に印を付ける。
// ⚠️ 控えの前に変えた名前（控えのまとめ）は、その名前を使い回していなければたどる。たどらないと、もとの明細がなくなった行とみなして、
//   開くだけで残高が減る（2026-12-26。独立レビュー 1）
void _settleLedger(HouseholdState s, DateTime now, KeptRecords? kept, RenamesSince? renames) {
  bool isBilled(Payment p) => BillingRules(s.view()).isCountedInBill(p);
  if (kept == null || renames == null) {
    final rules = BillingRules((s.copy()..payments.clear()).view());
    settleOldLedger(s.foldedDebitKeys, s.payments, isBilled: isBilled, namesOf: (card) {
      final now = s.cardAliases[card];
      return {if (now != null && !rules.isCardInUse(card)) now, card, ?now}.toList();
    });
    return;
  }
  final known = unexplainedInLedger(kept.ledger, kept.rows, namesOf: (card) => {card, ?kept.aliases[card]}.toList());
  // 控えのあとで足した行の名前は、足したときのもの（変える前か・途中か・変えたあとかは、残っていない）
  settleOldLedger(s.foldedDebitKeys, [...s.payments, ...renames.movedOrders], isBilled: isBilled, except: known, namesOf: (card) {
    final was = kept.aliases[card], names = {renames.nameNow(card), if (was != null) renames.nameNow(was), ?s.cardAliases[card], card};
    return {...names, for (final name in names) ...renames.togetherWith(name)}.toList();
  });
  // クレジットのカードの利用も、デビットのカードにまとめてある間に、以前の版は残高から引いた。ここでは別のカードのままなので、請求で引く
  for (final card in renames.apart) {
    returnFoldedToBills(s, now, card);
  }
}

// 以前の版は、ゴミ箱の明細の名前を変えない。名前を変えた・まとめたあとで戻すと、もう無いカードの請求としてもう一度出る（引いた請求の
// 中身だったなら、二重になる）。前の名前を、いまほかのカードに使っていなければ、いまの名前のカードのもの（2026-12-26。乱数のテスト）
void _renameRestored(HouseholdState s) {
  if (!s.payments.any((p) => s.cardAliases.containsKey(p.cardName))) return;
  final rules = BillingRules((s.copy()..payments.clear()).view());
  String cardOf(String card) => rules.isCardInUse(card) ? card : s.cardAliases[card] ?? card;
  s.payments = [for (final p in s.payments) p.copyWith(cardName: cardOf(p.cardName))];
}

// 引いた記録のある請求に、中身が無い。以前の版で名前を何度も変えると、どのカードだったかの記録が上書きされる（A →「前の A」のあと、新しい
// A を B に変えると、「A は B になった」としか残らない）。同じ月の、ほかのカードのまだの請求が 1 つだけ同じ額なら、前に引いた記録があると
// 知らせる（⚠️ 済みにはしない。2026-12-26。独立レビュー 9）
void _noteSameAmount(HouseholdState s, DateTime now) {
  if (s.cardAliases.isEmpty) return;
  CardBills? bills;
  for (final id in s.handledDrawIds) {
    final bill = parseCardBillId(id), drawn = bill == null ? null : drawnFor(s, id);
    if (drawn == null) continue;
    final month = (bills ??= HouseholdCalc(s.view(), now).bills).of(bill!.month);
    if (month.any((b) => b.id == id && (b.hasContents || b.rows.isNotEmpty))) continue;
    final same = [
      for (final b in month)
        if (b.card != bill.card && b.hasContents && !b.isConfirmed && !bills.isPaid(b))
          if (b.total == drawn || b.charges.fold(0, (sum, c) => sum + c.amount) == drawn) b.id,
    ];
    if (same.length == 1) s.unsureDraws.putIfAbsent(same.single, () => id);
  }
}

// 以前の版で処理を取り消すと、印（handledDrawIds）だけが外れて、どこで数えたか・確定の何円分を引いたかの記録が残る
void _dropStaleMarks(HouseholdState s) {
  if (s.balanceEnteredAt != null) s.balanceStartedAt = null;
  s.settledAt.removeWhere((key, _) => !s.handledDrawIds.contains(key));
  for (final MapEntry(key: row, value: text) in s.rowPayments.entries.toList()) {
    final paid = parseRowPayments(text) ?? const <String, int>{};
    final stale = [for (final by in paid.keys) if (!s.handledDrawIds.contains(by)) by];
    if (stale.isEmpty) continue;
    // 以前の版は、確定をいつも全額で聞く。全額を引いてあれば、ほかの処理の分はもう要らない
    if (s.handledDrawIds.contains(row) && !paid.containsKey(row) && drawnFor(s, row) == rowOfDrawId(s.view(), row)?.amount) {
      s.rowPayments.remove(row);
      continue;
    }
    for (final by in stale) {
      removePayer(s, by);
    }
  }
}

// ════════════ 明細 ════════════

// 控えにあって、以前の版が消した明細を戻し、控えのあとで以前の版が取り込んだメールの明細を外す。
// 戻り値: 読み直すメールの明細（_readMailsAgain）。以前の版が明細を変えていなければ null
List<Payment>? _restoreRows(HouseholdState s, RenamesSince renames) {
  // 控えに明細が 1 件も無ければ、いまあるメールの明細は、どれも控えのあとで届いた（⚠️ 前は見ていなくて、ローンだけの家計に以前の版で確定が
  // 届くと、まとめたあとで、どのカードの確定か分からなくなっていた。2026-12-27）
  final kept = renames.kept, cardOf = renames.nameNow, from = kept.rowsFrom ?? DateTime(1);
  final all = s.payments, mails = [for (final p in all) if (p.source != PaymentSource.manual && p.sourceId.isNotEmpty) p];
  final base = {for (final p in kept.rows) paymentRef(p): p.copyWith(cardName: cardOf(p.cardName))};
  final known = {for (final p in s.payments) paymentRef(p)}, ids = {for (final p in s.payments) p.id};
  bool isTwin(Payment p, Payment o) => o.cardName == p.cardName && o.amount == p.amount && o.paymentDate == p.paymentDate && o.source == p.source;
  // 💡 以前の版は、控えのあとで届いた通知を、確定・手入力と取り違えることがある。控えの明細から、いまの規則で取り込み直す。
  //   ⚠️ 中身が同じ明細が 2 件あるなら、2 枚をまとめたあとの、別々の 2 件（取り込み直すと 1 件になる）
  s.payments = [
    for (final p in all)
      if (p.source == PaymentSource.manual || p.paymentDate.isBefore(from) || base.containsKey(paymentRef(p)) ||
          mails.any((o) => !identical(o, p) && isTwin(o, p)))
        _orderAsKept(s, p, base[paymentRef(p)]),
  ];
  // ⚠️ 以前の版は、メールの明細と同じ内容の手入力を、取り込みのたびに消す。並んで残っているなら、そのあとで足した別の買い物なので、
  //   取り込み直しても置き換えない（2026-12-26。乱数のテスト）
  final left = {for (final p in s.payments) paymentRef(p)};
  for (final p in all) {
    if (!left.contains(paymentRef(p))) keepManualsBeside(s, p, all);
  }
  var changed = s.payments.length != all.length || s.payments.indexed.any((e) => !identical(e.$2, all[e.$1]));

  final removed = {for (final p in s.trashedPayments) ...[p.id, paymentRef(p)]}; // 本人が消した
  bool isRemoved(Payment p) {
    if (removed.contains(p.id) || removed.contains(paymentRef(p))) return true;
    if (p.sourceId.isNotEmpty) return s.deletedSourceIds.contains(p.sourceId) || s.convertedSourceIds.contains(p.sourceId);
    final key = paymentDupKey(p.cardName, p.amount, p.paymentDate, p.source);
    return s.deletedDupKeys.contains(key) || s.convertedPaymentKeys.contains(key);
  }

  // 手入力は、同じ日・同じ額の正式な明細があるもの（以前の版が置き換えた）だけ。ほかは、本人が消したのかもしれない
  bool isReplaced(Payment p) => all.followedBy(kept.rows).any((o) =>
      o.source != PaymentSource.manual && cardOf(o.cardName) == p.cardName && o.amount == p.amount && dayKey(o.paymentDate) == dayKey(p.paymentDate));
  for (final MapEntry(key: ref, value: p) in base.entries) {
    if (known.contains(ref) || isRemoved(p) || p.source == PaymentSource.manual && !isReplaced(p)) continue;
    s.payments.add(ids.add(p.id) ? p : p.copyWith(id: '${p.id}-kept'));
    changed = true;
    // 以前の版は、中身が同じ別のメールを 1 件にまとめる。メールがなくなったわけではない
    if (mails.any((o) => isTwin(o, p))) mails.add(p);
  }
  return changed ? mails : null;
}

// Amazon の注文 [p] を、控え [was] では数えていたのに、以前の版が「記録のみ」にした → 数えていたときに戻す（いまの規則でもう一度決める）
Payment _orderAsKept(HouseholdState s, Payment p, Payment? was) {
  if (was == null || !p.infoOnly || was.infoOnly || !isAmazonSourceId(p.sourceId)) return p;
  if (was.cardName != (s.cardAliases[kAmazonDefaultCard] ?? kAmazonDefaultCard)) s.amazonCardOverrides[p.sourceId] = was.cardName;
  return p.copyWith(cardName: was.cardName, infoOnly: false);
}

// 以前の版が最後に取り込んだメールの明細 [mails] で、いまの規則で作り直す（⚠️ 通信はしない。次の取り込みと同じ結果になる）
void _readMailsAgain(HouseholdState s, DateTime now, List<Payment> mails, String Function() newId) {
  String mailId(String id) => isAmazonSourceId(id) ? id : id.split('#').first;
  final amazon = BillingRules(s.view()).resolveCardName(kAmazonDefaultCard);
  changeRows(
      s,
      now,
      () => reconcileMailPayments(s, [
            for (final p in mails)
              (
                cardName: isAmazonSourceId(p.sourceId) ? amazon : p.cardName,
                amount: p.amount,
                date: p.paymentDate,
                source: p.source,
                sourceId: p.sourceId,
                note: p.note,
              ),
          ], newId: newId, now: now, isResolved: true, since: DateTime(1970), mailReceivedAt: {for (final p in mails) mailId(p.sourceId): ?p.mailReceivedAt}));
  final paid = {for (final p in mails) if (p.paid) p.sourceId};
  s.payments = [for (final p in s.payments) !p.paid && paid.contains(p.sourceId) ? p.copyWith(paid: true) : p];
}

// ════════════ 印・確定 ════════════

// 支払いを数えた請求・確定が、もう処理済みでも確定済みでもない（以前の版で取り消した・確定の明細がなくなった）なら、まだに戻す
void _releaseUndone(HouseholdState s, DateTime now) {
  bool isPlace(String at) => parseCardBillId(at) != null || bankRowId(at) != null;
  final places = {for (final at in s.settledAt.values) if (isPlace(at) && !s.handledDrawIds.contains(at)) at};
  if (places.isNotEmpty) releaseMarks(s, places.difference({...confirmedMarks(s, now).keys}));
}

// 三井住友の確定を引いた額が、Amazonマスターの分だけ足りない（まだ処理していない）なら、残りは引いていない。
// ⚠️ 引いた額の記録（rowPayments）を以前の版が捨てると、全額を引いたことになって、残りが引かれないまま消える
void _countPartly(HouseholdState s, DateTime now) {
  final bills = HouseholdCalc(s.view(), now).bills, rules = bills.billing;
  for (final p in s.payments) {
    final id = bankDrawId(p);
    if (p.source != PaymentSource.bank || p.infoOnly || !s.handledDrawIds.contains(id) || s.rowPayments.containsKey(id)) continue;
    final drawn = drawnFor(s, id);
    if (drawn == null || drawn <= 0 || drawn >= p.amount || rules.typeOf(p.cardName) != CardType.smbc) continue;
    final billId = bills.idOfRow(p);
    final open = bills.of(rules.billMonthOf(p).month).where((b) =>
        b.covered && b.rows.isEmpty && rules.typeOf(b.card) == CardType.amazon && !bills.isHandled(b) && bills.confirmationOf(b)?.id == billId);
    if (open.isEmpty || open.fold(0, (sum, b) => sum + b.estimate) != p.amount - drawn) continue;
    s.rowPayments[id] = rowPaymentsText({id: drawn});
    s.unsureDraws[billId] = id;
  }
}

// 「記録のみ」にした Amazon の注文と同じ買い物の明細が、どこにも無く（カード会社の通知・手入力・ゴミ箱・分割）、同じ日・同じ額の銀行の
// 確定ならある: 以前の版が、確定を同じ買い物の通知とみなした → 注文の方で数える
void _countHiddenOrders(HouseholdState s, DateTime now) {
  bool isLike(Payment p, Payment o) => p.amount == o.amount && dayKey(p.paymentDate) == dayKey(o.paymentDate);
  String part(Payment o) => '|${o.amount}|${dayKey(o.paymentDate)}T';
  final hidden = <Payment, Payment>{
    for (final o in s.payments)
      if (o.infoOnly && isAmazonSourceId(o.sourceId))
        if (!s.payments.followedBy(s.trashedPayments).any((p) => p.source.isPurchase && !isAmazonSourceId(p.sourceId) && isLike(p, o)) &&
            !s.deletedDupKeys.followedBy(s.convertedPaymentKeys).any((key) => key.contains(part(o))))
          if (s.payments.where((p) => !p.source.isPurchase && isLike(p, o)).toList() case final rows when rows.isNotEmpty)
            o: rows.where((p) => p.cardName == o.cardName).firstOrNull ?? rows.first,
  };
  if (hidden.isEmpty) return;
  changeContents(s, now, () {
    hidden.forEach((o, row) {
      final i = s.payments.indexWhere((p) => p.id == o.id);
      if (row.cardName != o.cardName) s.amazonCardOverrides[o.sourceId] = row.cardName;
      s.payments[i] = o.copyWith(cardName: row.cardName, infoOnly: false);
    });
  });
}
