// 💡 性質のテスト: 以前の版（公開中＝形式 1）で「1 枚のカードだけを処理してから、2 枚をまとめた」データを、いまの版で開く。
//   済んだと言えるのは、残っている記録（引いた額・控え）で説明できる支払いだけ。説明できない支払いを、何も言わずに済みにしない
//   （2026-12-28。GPT 第 5 回レビュー R2・R3）。中身の種類 × 処理のしかた × 処理したあとで消したか × まとめる向き × 控えの有無の総当たり。
//   ・期待値は、まとめずに、2 枚のまま同じ処理をしたときの見込み（引いていない支払いは、1 回だけ引く）
//   ・見込みが期待値より多い（＝まだの支払いが消えた）のは、1 件でも不合格。少ない（もう一度聞く）のは、「前に処理した記録があります」と
//     知らせているときだけ
@Timeout(Duration(minutes: 3))
library;

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/domain/household/keys.dart';
import 'package:my_counter_app/domain/pending/pending.dart';

import 'support/household_harness.dart';
import 'support/old_app.dart';
import 'support/test_app.dart';

final _now = DateTime(2026, 12, 29, 10), _use = DateTime(2026, 11, 5), _draw = DateTime(2026, 12, 10);
const _mine = 30000, _others = 10000, _extra = 5000;

enum _Kind {
  purchase('買い物'),
  installment('分割'),
  loan('ローン'),
  downPayment('頭金'),
  amazon('Amazon'),
  confirmed('確定'),
  subscription('定期');

  const _Kind(this.label);
  final String label;
}

/// 額どおりに引いた・実際の額（120 円少ない）で引いた・「残高はそのまま」
enum _Way { exact, actual, skip }

/// 処理したカード X の中身 [mine]（と、[withSubscription] なら X の定期も）・まだのカード Y の中身 [other]
typedef _Case = ({_Kind mine, bool withSubscription, _Kind other, _Way way, bool removed, bool toOther, bool noted});

String _nameOf(_Case c) => '${c.mine.label}${c.withSubscription ? '＋定期' : ''}を${switch (c.way) { _Way.exact => '引いた', _Way.actual => '実際の額で引いた', _Way.skip => 'そのままにした' }}'
    ' X${c.removed ? '（あとで消した）' : ''}と、${c.other.label}の Y を、${c.toOther ? 'X→Y' : 'Y→X'}、控え${c.noted ? 'あり' : 'なし'}';

void _add(HouseholdHarness a, _Kind kind, String card, int amount) {
  void mail(String id, PaymentSource source, DateTime date) => a.reconcilePayments(
      [(cardName: card, amount: amount, date: date, source: source, sourceId: id, note: '')], since: DateTime(2027), mailReceivedAt: {id: date});
  switch (kind) {
    case _Kind.purchase:
      a.addPayment(cardName: card, amount: amount, date: _use);
    case _Kind.confirmed:
      mail('k-$card', PaymentSource.bank, _draw);
    case _Kind.amazon:
      mail('${amazonSourcePrefix}o-$card', PaymentSource.usage, _use);
      a.moveAmazonPaymentTo(a.payments.singleWhere((p) => p.amount == amount).id, card);
    case _Kind.installment:
      a.addInstallment(name: '家具', totalAmount: amount, count: 1, cardName: card, startDate: _use);
    case _Kind.loan:
      a.addLoan(name: '車', principal: amount, totalCount: 1, startMonth: DateTime(2026, 11), method: card);
    case _Kind.downPayment:
      a.addLoan(name: '家', principal: 0, totalCount: 1, startMonth: DateTime(2026, 11), downPayment: amount, downPaymentDate: _use, downPaymentMethod: card);
    case _Kind.subscription:
      a.addSubscription(title: '動画', amount: amount, payDay: 5, method: card, startMonth: DateTime(2026, 11));
  }
}

/// 公開中の版で X の中身を消した形（明細はゴミ箱に入る。ローン・分割は、跡が残らない）
void _removeMine(Map<String, dynamic> m, _Kind kind) {
  final (list, key) = switch (kind) {
    _Kind.installment => ('installments', 'cardName'),
    _Kind.loan => ('loans', 'method'),
    _Kind.downPayment => ('loans', 'downPaymentMethod'),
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
Future<Map<String, dynamic>> _before(_Case c) async {
  final a = await clockApp(() => DateTime(2026, 12, 1, 9));
  a.updateBalance(200000);
  for (final card in ['X', 'Y']) {
    a.setCardPaymentDay(card, 10);
  }
  _add(a, c.mine, 'X', _mine);
  if (c.withSubscription) _add(a, _Kind.subscription, 'X', _extra);
  _add(a, c.other, 'Y', _others);
  final m = toVersion1(jsonDecode(a.exportJson()) as Map<String, dynamic>);
  if (!c.noted) asOnlyVersion(1, m);
  handleInVersion1(m, c.mine == _Kind.confirmed ? 'bank:k-X' : 'card:X:2026-12',
      switch (c.way) { _Way.exact => _mine, _Way.actual => _mine - 120, _Way.skip => null });
  if (c.removed) _removeMine(m, c.mine);
  return m;
}

/// 何も言わずに間違えたら、その説明。[asked]: もう一度聞いた
Future<({String? wrong, bool asked})> _check(_Case c) async {
  final m = await _before(c), text = jsonEncode(m);
  final apart = await fixedApp(_now);
  await apart.importJson(text);
  final right = apart.forecastMonths(count: 3).last.end, balance = m['currentBalance'] as int;
  renameInVersion1(m, c.toOther ? 'X' : 'Y', c.toOther ? 'Y' : 'X');
  final a = await fixedApp(_now);
  await a.importJson(jsonEncode(m));
  final got = a.forecastMonths(count: 3).last.end;
  if (a.effectiveBalance != balance) return (wrong: '残高が $balance から ${a.effectiveBalance} に変わった', asked: false);
  if (got > right) return (wrong: '${got - right} 円が、引かれないまま消えた', asked: false);
  if (got == right) return (wrong: null, asked: false);
  final asks = a.pendingDraws.any((d) => a.session.calc.pending.reflectionOf(d) == DrawReflection.maybeDrawn);
  return (wrong: asks ? null : '${right - got} 円を、何も言わずにもう一度聞く', asked: true);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final noted in [false, true]) {
    for (final way in _Way.values) {
      test('控え${noted ? 'あり' : 'なし'}・${way.name}: 証明できない支払いを、何も言わずに済みにしない', () async {
        final bad = <String>[];
        var asked = 0;
        for (final mine in _Kind.values.take(6)) {
          for (final other in _Kind.values) {
            for (final (withSubscription, removed, toOther) in [for (var i = 0; i < 8; i++) (i & 1 > 0, i & 2 > 0, i & 4 > 0)]) {
              final c = (mine: mine, withSubscription: withSubscription, other: other, way: way, removed: removed, toOther: toOther, noted: noted);
              final result = await _check(c);
              if (result.wrong != null) bad.add('${_nameOf(c)}: ${result.wrong}');
              if (result.asked) asked++;
            }
          }
        }
        expect(bad, isEmpty, reason: '${bad.length} 件\n${bad.join('\n')}');
        // 💡 全部を聞けば消えはしないが、済んだと分かる支払いまで聞かない（336 件中。2026-12-28 の値。減るのはよい）
        expect(asked, lessThanOrEqualTo(switch (way) { _Way.exact => noted ? 0 : 148, _Way.actual => noted ? 15 : 148, _Way.skip => noted ? 105 : 208 }));
      });
    }
  }

  // 💡 いまの版だけで同じことをしたときは、処理済みとまだを別の請求のまま持つので、聞き直しも要らない（分けられなければ、まとめる前に断る）
  test('いまの版だけで処理して、消して、まとめる: 残高・見込み・確認待ちの合計は変わらない', () async {
    final bad = <String>[];
    var refused = 0;
    for (final way in _Way.values) {
      for (final mine in _Kind.values.take(6)) {
        for (final other in _Kind.values) {
          for (final (withSubscription, removed, toOther) in [for (var i = 0; i < 8; i++) (i & 1 > 0, i & 2 > 0, i & 4 > 0)]) {
            final c = (mine: mine, withSubscription: withSubscription, other: other, way: way, removed: removed, toOther: toOther, noted: true);
            var now = DateTime(2026, 12, 1, 9);
            final a = await clockApp(() => now);
            a.updateBalance(200000);
            for (final card in ['X', 'Y']) {
              a.setCardPaymentDay(card, 10);
            }
            _add(a, mine, 'X', _mine);
            if (withSubscription) _add(a, _Kind.subscription, 'X', _extra);
            _add(a, other, 'Y', _others);
            now = _now;
            final d = a.pendingDraws.singleWhere((d) => d.amount >= _mine);
            expect(switch (way) { _Way.exact => a.applyDraw(d.id, d.amount), _Way.actual => a.applyDraw(d.id, d.amount - 120), _Way.skip => a.skipDraw(d.id) }, isTrue);
            if (removed) {
              switch (mine) {
                case _Kind.installment:
                  a.removeInstallment(a.installments.firstWhere((i) => i.totalAmount == _mine).id);
                case _Kind.loan || _Kind.downPayment:
                  a.removeLoan(a.loans.firstWhere((l) => (mine == _Kind.loan ? l.principal : l.downPayment) == _mine).id);
                default:
                  a.removePayment(a.payments.singleWhere((p) => p.amount == _mine).id);
              }
            }
            List<int> view() => [
                  a.effectiveBalance,
                  for (final m in a.forecastMonths(count: 3)) m.end,
                  a.pendingDraws.fold(0, (sum, d) => sum + d.amount),
                ];
            final before = view();
            if (a.renameOrMergeCard(toOther ? 'X' : 'Y', toOther ? 'Y' : 'X') != null) refused++;
            if ('${view()}' != '$before') bad.add('${_nameOf(c)}: $before → ${view()}');
          }
        }
      }
    }
    expect(bad, isEmpty, reason: '${bad.length} 件（断った $refused 件）\n${bad.join('\n')}');
  });
}
