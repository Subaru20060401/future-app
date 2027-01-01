// 💡 以前の版（公開中＝形式 1）で「1 枚のカード X だけを処理してから、カード Y とまとめた」データを作って、いまの版で開く部品
//   （older_unproven_test.dart・older_unproven_amounts_test.dart）
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/domain/household/keys.dart';
import 'package:my_counter_app/domain/pending/pending.dart';

import 'household_harness.dart';
import 'old_app.dart';
import 'test_app.dart';

final unprovenNow = DateTime(2026, 12, 29, 10), _use = DateTime(2026, 11, 5), _draw = DateTime(2026, 12, 10);
const kMine = 30000, kOthers = 10000, kExtra = 5000;

enum UnprovenKind {
  purchase('買い物'),
  installment('分割'),
  loan('ローン'),
  downPayment('頭金'),
  amazon('Amazon'),
  confirmed('確定'),
  subscription('定期');

  const UnprovenKind(this.label);
  final String label;
}

/// 額どおりに引いた・実際の額（120 円少ない）で引いた・「残高はそのまま」
enum UnprovenWay { exact, actual, skip }

/// 総当たりの 1 件: 処理したカード X の中身 [mine]（と、[withSubscription] なら X の定期も）・まだのカード Y の中身 [other]（[others] 円）。
/// [emptied]: 消したあとで、ゴミ箱も空にした
typedef UnprovenCase = ({UnprovenKind mine, bool withSubscription, UnprovenKind other, UnprovenWay way, bool removed, bool toOther, bool noted, int others, bool emptied});

String nameOfCase(UnprovenCase c) => '${c.mine.label}${c.withSubscription ? '＋定期' : ''}を${switch (c.way) { UnprovenWay.exact => '引いた', UnprovenWay.actual => '実際の額で引いた', UnprovenWay.skip => 'そのままにした' }}'
    ' X${c.removed ? '（あとで消した${c.emptied ? '。ゴミ箱も空' : ''}）' : ''}と、${c.other.label} ${c.others} 円の Y を、${c.toOther ? 'X→Y' : 'Y→X'}、控え${c.noted ? 'あり' : 'なし'}';

void addUnproven(HouseholdHarness a, UnprovenKind kind, String card, int amount) {
  void mail(String id, PaymentSource source, DateTime date) => a.reconcilePayments(
      [(cardName: card, amount: amount, date: date, source: source, sourceId: id, note: '')], since: DateTime(2027), mailReceivedAt: {id: date});
  switch (kind) {
    case UnprovenKind.purchase:
      a.addPayment(cardName: card, amount: amount, date: _use);
    case UnprovenKind.confirmed:
      mail('k-$card', PaymentSource.bank, _draw);
    case UnprovenKind.amazon:
      mail('${amazonSourcePrefix}o-$card', PaymentSource.usage, _use);
      a.moveAmazonPaymentTo(a.payments.singleWhere((p) => p.sourceId == '${amazonSourcePrefix}o-$card').id, card);
    case UnprovenKind.installment:
      a.addInstallment(name: '家具', totalAmount: amount, count: 1, cardName: card, startDate: _use);
    case UnprovenKind.loan:
      a.addLoan(name: '車', principal: amount, totalCount: 1, startMonth: DateTime(2026, 11), method: card);
    case UnprovenKind.downPayment:
      a.addLoan(name: '家', principal: 0, totalCount: 1, startMonth: DateTime(2026, 11), downPayment: amount, downPaymentDate: _use, downPaymentMethod: card);
    case UnprovenKind.subscription:
      a.addSubscription(title: '動画', amount: amount, payDay: 5, method: card, startMonth: DateTime(2026, 11));
  }
}

/// 公開中の版で X の中身を消した形（明細はゴミ箱に入る。ローン・分割は、跡が残らない）
void _removeMine(Map<String, dynamic> m, UnprovenKind kind) {
  final (list, key) = switch (kind) {
    UnprovenKind.installment => ('installments', 'cardName'),
    UnprovenKind.loan => ('loans', 'method'),
    UnprovenKind.downPayment => ('loans', 'downPaymentMethod'),
    _ => ('payments', 'cardName'),
  };
  final rows = m[list] as List, row = rows.cast<Map<String, dynamic>>().singleWhere((r) => r[key] == 'X');
  rows.remove(row);
  if (list != 'payments') return;
  final p = Payment.fromJson(row);
  (m['trashedPayments'] as List).insert(0, row);
  if (p.sourceId.isNotEmpty) (m['deletedSourceIds'] as List).add(p.sourceId);
  (m['deletedDupKeys'] as List).add(paymentDupKey(p.cardName, p.amount, p.paymentDate, p.source));
}

/// まとめる前の家計（公開中の版で X だけを処理した形）
Future<Map<String, dynamic>> _before(UnprovenCase c) async {
  final a = await clockApp(() => DateTime(2026, 12, 1, 9));
  a.updateBalance(200000);
  for (final card in ['X', 'Y']) {
    a.setCardPaymentDay(card, 10);
  }
  addUnproven(a, c.mine, 'X', kMine);
  if (c.withSubscription) addUnproven(a, UnprovenKind.subscription, 'X', kExtra);
  addUnproven(a, c.other, 'Y', c.others);
  final m = toVersion1(jsonDecode(a.exportJson()) as Map<String, dynamic>);
  if (!c.noted) asOnlyVersion(1, m);
  handleInVersion1(m, c.mine == UnprovenKind.confirmed ? 'bank:k-X' : 'card:X:2026-12',
      switch (c.way) { UnprovenWay.exact => kMine, UnprovenWay.actual => kMine - 120, UnprovenWay.skip => null });
  if (c.removed) _removeMine(m, c.mine);
  if (c.emptied) (m['trashedPayments'] as List).clear();
  return m;
}

/// 何も言わずに間違えたら、その説明。[asked]: もう一度聞いた
Future<({String? wrong, bool asked})> checkUnproven(UnprovenCase c) async {
  final m = await _before(c), text = jsonEncode(m);
  final apart = await fixedApp(unprovenNow);
  await apart.importJson(text);
  final right = apart.forecastMonths(count: 3).last.end, balance = m['currentBalance'] as int;
  renameInVersion1(m, c.toOther ? 'X' : 'Y', c.toOther ? 'Y' : 'X');
  final a = await fixedApp(unprovenNow);
  await a.importJson(jsonEncode(m));
  final got = a.forecastMonths(count: 3).last.end;
  if (a.effectiveBalance != balance) return (wrong: '残高が $balance から ${a.effectiveBalance} に変わった', asked: false);
  if (got > right) return (wrong: '${got - right} 円が、引かれないまま消えた', asked: false);
  if (got == right) return (wrong: null, asked: false);
  final asks = a.pendingDraws.any((d) => a.session.calc.pending.reflectionOf(d) == DrawReflection.maybeDrawn);
  return (wrong: asks ? null : '${right - got} 円を、何も言わずにもう一度聞く', asked: true);
}
