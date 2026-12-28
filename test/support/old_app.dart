// 💡 形式 1 の最後の公開版（58d564a）が書く形を作る。形式を上げて項目を足したら、ここが自動で落とす
//   （1 件ずつの行の項目は kRowFieldsAddedIn から。項目ごと新しいものは下の一覧に足す）。
import 'dart:convert';

import 'package:my_counter_app/domain/household/household_codec.dart';
import 'package:my_counter_app/domain/household/kept_records.dart';
import 'package:my_counter_app/domain/household/keys.dart';
import 'package:my_counter_app/domain/household/newer_fields.dart';
import 'package:my_counter_app/domain/models/models.dart';

/// 形式 2 以降で足した、項目ごと新しいもの
const keysAddedAfterVersion1 = [
  'salaryReceipts', 'reserveAmount', 'cardTypes', 'chargeLinks', 'settledAt', 'balanceStartedAt', //
  'rowPayments', 'rowTraces', 'keptRows', 'unsureDraws', 'billDifferences', //
];

/// 端末の保存の値から、ほかの項目から作るもの（以前の版のための控えと、書いた版の印）を除いた、家計データだけ
Map<String, Object> withoutCopies(Map<String, Object> storage) => {
      for (final MapEntry(:key, :value) in storage.entries)
        if (key != HouseholdCodec.kKeptRecordsKey && key != HouseholdCodec.kWrittenByKey)
          key: key == 'saved_payment_notes' ? jsonEncode((jsonDecode(value as String) as Map)..remove(kKeptRecordsNote)) : value,
    };

/// 書き出しの表 [m] を、形式 1 の版が読んで書き戻した形にする（知らない項目が無い）。⚠️ [m] を書き換える
/// 💡 利用先のメモ（paymentNotes）は、中を見ないでそのまま写すので、いまの版が入れた控え（kept_records.dart）は残る
Map<String, dynamic> toVersion1(Map<String, dynamic> m) {
  m['version'] = 1;
  keysAddedAfterVersion1.forEach(m.remove);
  for (final lists in kRowFieldsAddedIn.values) {
    for (final MapEntry(key: list, value: fields) in lists.entries) {
      for (final row in m[list] as List? ?? const []) {
        fields.forEach((row as Map).remove);
      }
    }
  }
  return m;
}

/// 書き出しの表 [m] を、形式 [version] の版だけで使ってきたデータの形にする（いまの版の控えも無い）。⚠️ [m] を書き換える
/// 💡 1 件ずつの行の項目は落とさない（形式 1 のときは [toVersion1] も使う）
Map<String, dynamic> asOnlyVersion(int version, Map<String, dynamic> m) {
  m['version'] = version;
  (m['paymentNotes'] as Map).remove(kKeptRecordsNote);
  for (final key in keysAddedAfterVersion1) {
    if (kItemsAddedIn[key]! > version) m.remove(key);
  }
  return m;
}

/// 公開中の版でカードの名前を変えた・まとめた（[to] がもうあるとき）形。⚠️ [m] を書き換える
/// 💡 公開中の版の renameOrMergeCard と同じ。処理済みの印（handledDrawIds）・履歴・ゴミ箱・デビットの台帳・請求の月は、前の名前のまま残す
void renameInVersion1(Map<String, dynamic> m, String from, String to) {
  final days = m['cardPaymentDays'] as Map, closing = m['cardClosingDays'] as Map;
  if (!days.containsKey(to) && days.containsKey(from)) {
    days[to] = days[from];
    if (closing[from] != null) closing[to] = closing[from];
  }
  final aliases = m['cardAliases'] as Map;
  aliases[from] = to;
  aliases.updateAll((_, name) => name == from ? to : name);
  for (final (list, keys) in [
    ('payments', ['cardName']),
    ('installments', ['cardName']),
    ('subscriptions', ['method']),
    ('loans', ['method', 'downPaymentMethod']),
  ]) {
    for (final row in (m[list] as List? ?? const []).cast<Map>()) {
      for (final key in keys) {
        if (row[key] == from) row[key] = to;
      }
    }
  }
  (m['amazonCardOverrides'] as Map?)?.updateAll((_, name) => name == from ? to : name);
  final budgets = m['budgets'] as Map? ?? {}, budget = budgets.remove(from);
  if (budget != null) budgets[to] = (budgets[to] as int? ?? 0) + (budget as int);
  for (final key in ['cardInterestRates', 'cardIcons']) {
    final values = m[key] as Map? ?? {}, value = values.remove(from);
    if (value != null) values.putIfAbsent(to, () => value);
  }
  for (final key in ['deletedDupKeys', 'convertedPaymentKeys']) {
    final keys = m[key] as List? ?? const [];
    for (final (i, k) in keys.indexed) {
      if ('$k'.startsWith('$from|')) keys[i] = '$to|${'$k'.substring(from.length + 1)}';
    }
  }
  days.remove(from);
  closing.remove(from);
}

/// 公開中の版の中で、確認待ちの [id] を引いた形（[amount] が null なら「残高はそのまま」）。⚠️ [m] を書き換える
/// 💡 「残高はそのまま」は、処理済みの印だけが付いて、額の記録が残らない
void handleInVersion1(Map<String, dynamic> m, String id, int? amount) {
  final handled = m['handledDrawIds'] as List;
  if (!handled.contains(id)) handled.add(id);
  if (amount == null) return;
  m['currentBalance'] = (m['currentBalance'] as int) - amount;
  (m['balanceHistory'] as List).insert(0, drawOfVersion1(id, amount, m['currentBalance'] as int));
}

/// 公開中の版の、引き落としの履歴の行
Map<String, dynamic> drawOfVersion1(String id, int amount, int after) => {
      'id': 'v1-$id', 'kind': BalanceEntryKind.draw.index, 'label': id, 'amount': amount, 'at': '2026-12-29T10:00:00.000', //
      'balanceAfter': after, 'workplaceId': null, 'sourceKey': id,
    };

/// 公開中の版で手入力した明細（[bankId] があれば、その ID のメールで届いた銀行の確定）
Map<String, dynamic> rowOfVersion1(String card, int amount, DateTime date, {String? bankId}) => {
      'id': 'row-$card-$amount', 'cardName': card, 'amount': amount, 'paymentDate': date.toIso8601String(), 'paid': false, //
      'source': (bankId == null ? PaymentSource.manual : PaymentSource.bank).index, 'sourceId': bankId ?? '', 'note': '', 'infoOnly': false,
    };

/// 公開中の版で、[card] の [amount] の明細を、手数料の無い [count] 回払いにした形（もとの明細は記録しない）。⚠️ [m] を書き換える
void convertInVersion1(Map<String, dynamic> m, String card, int amount, int count) {
  final rows = m['payments'] as List, p = rows.cast<Map>().singleWhere((p) => p['cardName'] == card && p['amount'] == amount);
  rows.remove(p);
  final date = DateTime.parse(p['paymentDate'] as String);
  (m['convertedPaymentKeys'] as List).add(paymentDupKey(card, amount, date, PaymentSource.values[p['source'] as int]));
  (m['installments'] as List).add({
    'id': 'inst-$card-$amount', 'name': '$card (分割)', 'cardName': card, 'totalAmount': amount, 'installmentCount': count, //
    'remainingMonths': count, 'monthlyAmount': amount ~/ count, 'interestRate': 0, 'startDate': date.toIso8601String(),
  });
}
