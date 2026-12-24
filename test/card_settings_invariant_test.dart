// 💡 性質のテスト: カードの設定（締め日・引落日・支払い方・一覧から外す）と名前を変えても・2 枚をまとめても、
//   ・残高は動かない。処理済みの請求は処理済みのまま（もう引いた利用を、もう一度引かない）
//   ・まだの利用・分割・ローンは、どれかのまだの請求に入ったまま（引かれないまま消えない）
//   ・そのあとで確認待ちを全部処理しても、月末の見込みは変わらない（予想と確認待ちが同じ請求を見ている）
//   ・カレンダー・確認待ち・予想の額が、請求 1 件ずつで一致する
//   乱数で作った架空の家計データで、続けて何度も変える（2026-12-24。GPT 最終レビューの F2・F3・F6・F8・F9）。
@Timeout(Duration(minutes: 5)) // 乱数の家計をたくさん計算する。遅い端末（Windows で並列など）では既定の 30 秒に収まらない
library;

import 'dart:convert';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/domain/expense/card_bills.dart';
import 'package:my_counter_app/domain/forecast/forecast_engine.dart';
import 'package:my_counter_app/domain/rules/bill_link.dart';
import 'package:my_counter_app/domain/rules/card_type.dart';

import 'support/household_harness.dart';
import 'support/random_household.dart';
import 'support/test_app.dart';

DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);

/// 種 [seed] の家計データを「しばらく前に残高を書いた」状態にして、確認待ちの半分を処理する
Future<HouseholdHarness> _start(int seed) async {
  final src = await randomHousehold(seed), now = src.clockNow();
  final m = jsonDecode(src.exportJson()) as Map<String, dynamic>;
  final wrote = now.subtract(Duration(days: 20 + seed * 37 % 100));
  m['balanceUpdatedAt'] = m['balanceEnteredAt'] = wrote.toIso8601String();
  for (final k in ['handledDrawIds', 'paidPlannedExpenseKeys', 'balanceHistory']) {
    m[k] = <dynamic>[];
  }
  final a = await fixedApp(now);
  await a.importJson(jsonEncode(m));
  final r = Random(seed);
  for (final d in [...a.pendingDraws]) {
    if (r.nextBool()) continue;
    _day(d.date).isAfter(_day(wrote)) ? a.applyDraw(d.id, d.amount) : a.skipDraw(d.id);
  }
  return a;
}

// 💡 変える前は 3 か月先まで、変えたあとはその先まで見る（締め日を変えると、分割の残りの回が 1 か月動く）
Iterable<CardBill> _bills(HouseholdHarness a, int months) sync* {
  final now = a.clockNow();
  for (var i = -13; i <= months; i++) {
    yield* a.session.calc.bills.of(DateTime(now.year, now.month + i));
  }
}

enum _State { settled, confirmed, open }

/// 請求の中身 1 つずつ（銀行の確定は 1 通ずつ）の、処理の状態と額
Map<String, (_State, int)> _charges(HouseholdHarness a, {int months = 3}) {
  final bills = a.session.calc.bills;
  return {
    for (final b in _bills(a, months)) ...{
      if (b.kind == ExpenseKind.card)
        for (final c in [...b.charges, ...b.subscriptions])
          c.ref: (bills.isHandled(b) ? _State.settled : (b.isConfirmed ? _State.confirmed : _State.open), c.amount),
      for (final p in b.rows)
        '確定 ${p.id}': (bills.settledPartOf(p) >= p.amount || a.handledDrawIds.contains('bank:${p.id}') ? _State.settled : _State.open, p.amount),
    },
  };
}

/// 見比べる中身（請求・残高・見込み・確認待ち）
String _snapshot(HouseholdHarness a) => [
      _charges(a), a.effectiveBalance,
      for (final m in a.forecastMonths(count: 4)) m.end,
      for (final d in a.pendingDraws) '${d.id} ${d.amount} ${d.date}',
    ].join('\n');

extension on ForecastEngine {
  /// [card] をデビットにしたら残高から引くもの（まだの利用）の合計。
  /// 💡 まだの確定は、クレジットの頃の請求なので、請求のまま（確認待ち・見込みに残る）。残高からも引くと 2 回引く
  ///   （2026-12-24 の独立レビュー。それまでは、ここの期待値も、残高から引くとしていて、見込みにも残ることを見ていなかった）
  int openAsDebit(String card, Map<String, (_State, int)> charges) => payments
      .where((p) => p.cardName == card && p.source != PaymentSource.bank && !p.infoOnly && afterSnapshot(p.paymentDate))
      .where((p) => (charges[paymentRef(p)]?.$1 ?? _State.open) == _State.open)
      .fold(0, (s, p) => s + p.amount);
}

String _change(HouseholdHarness a, Random r) {
  final cards = [...a.cardPaymentDays.keys];
  if (cards.isEmpty) return '';
  final card = cards[r.nextInt(cards.length)];
  switch (r.nextInt(6)) {
    case 0:
      final day = [5, 10, 15, 20, 25, 31][r.nextInt(6)];
      a.setCardClosingDay(card, day);
      return '$card の締め日 $day';
    case 1:
      final day = [4, 10, 26, 27, 31][r.nextInt(5)];
      a.setCardPaymentDay(card, day);
      return '$card の引落日 $day';
    case 2:
      a.removeCard(card);
      return '$card を外す';
    case 3:
      final to = '$cardの新しい名前'.replaceAll(r'$card', card);
      return '$card → $to ${a.renameOrMergeCard(card, to) == null}';
    case 4:
      final type = [CardType.credit, CardType.smbc, CardType.amazon][r.nextInt(3)];
      a.cardRepository.setCardType(card, type);
      return '$card の支払い方 ${type.name}';
    default:
      final to = cards[r.nextInt(cards.length)];
      return '$card を $to にまとめる ${a.renameOrMergeCard(card, to) == null}';
  }
}

void main() {
  for (var from = 0; from < 60; from += 5) {
    test('カードの設定・名前を続けて変えても、処理済みは戻らず、まだの分は消えない（種 $from〜${from + 4}）', () async {
      for (var seed = from; seed < from + 5; seed++) {
        final a = await _start(seed);
        final r = Random(seed * 31 + 7);
        final done = <String>[];
        for (var i = 0; i < 6; i++) {
          final before = _charges(a), balance = (a.currentBalance, a.effectiveBalance);
          done.add(_change(a, r));
          final reason = '種 $seed: ${done.join(' → ')}';
          expect((a.currentBalance, a.effectiveBalance), balance, reason: reason);
          final after = _charges(a, months: 9);
          final bad = [
            for (final MapEntry(key: ref, value: (was, amount)) in before.entries)
              if (after[ref] case final now)
                if (switch ((was, now?.$1)) {
                  (_State.settled, _State.settled) => now!.$2 != amount,
                  (_State.settled, _) => true, // もう一度引く
                  (_, null) => true, // 引かれないまま消えた
                  // 三井住友の確定には、もう処理した Amazonマスターの分が入っている（支払い方をそう直したときだけ）
                  (_State.open, _State.settled) => !(ref.startsWith('確定') && RegExp(r'支払い方 (amazon|smbc)$').hasMatch(done.last)),
                  _ => false,
                })
                  '$ref $amount: ${was.name} → ${now?.$1.name} ${now?.$2}',
          ];
          expect(bad, isEmpty, reason: reason);
        }

        // デビットに直しても、済んだ分（処理した請求・確定に入っている利用）はもう一度引かない。間に残高を動かしても、戻せば元どおり
        for (final card in [...a.cardPaymentDays.keys]) {
          final type = a.session.calc.billing.typeOf(card), was = _snapshot(a), charges = _charges(a), balance = a.effectiveBalance;
          final open = a.session.calc.forecast.openAsDebit(card, charges);
          if (!a.cardRepository.setCardType(card, CardType.debit)) continue;
          final reason = '種 $seed: ${done.join(' → ')} → $card を debit';
          expect(a.effectiveBalance, balance - open, reason: reason);
          Map<String, (_State, int)> rows(Map<String, (_State, int)> all) => {for (final e in all.entries) if (e.key.startsWith('確定')) e.key: e.value};
          expect(rows(_charges(a)), rows(charges), reason: '$reason: 確定は、処理の状態も額もそのまま');
          if (a.pendingTransfers.isEmpty) {
            a.addDeposit(100);
            a.undoBalanceEntry(a.balanceHistory.first.id);
          }
          expect(a.cardRepository.setCardType(card, type), isTrue);
          expect(_snapshot(a), was, reason: '$reason → 戻す');
        }

        // カレンダー・確認待ちは、請求 1 件ずつの額・日と同じ
        final reason = '種 $seed: ${done.join(' → ')}';
        final byId = {for (final b in _bills(a, 3)) b.id: b};
        final pending = {for (final d in a.pendingDraws) d.id: d};
        expect(pending, hasLength(a.pendingDraws.length), reason: '$reason: 同じ請求を 2 回聞かない');
        for (final d in pending.values.where((d) => d.id.startsWith('card:'))) {
          final b = byId[d.id];
          if (b == null) continue; // 1 年より前
          expect((d.amount, _day(d.date)), (b.total, b.date), reason: '$reason: ${d.id}');
        }
        for (final day in {for (final b in byId.values) b.date}) {
          final shown = a.session.calc.forecast.cardPaymentSummaryOnDay(day).fold(0, (s, v) => s + v.amount);
          final fromBills = byId.values.fold(0, (s, b) {
            if (b.rows.isEmpty) return b.date == day && !b.covered ? s + b.amount : s; // カレンダーは定期を出さない
            return s + b.rows.where((p) => _day(p.paymentDate) == day).fold(0, (s, p) => s + p.amount);
          });
          expect(shown, fromBills, reason: '$reason: カレンダー $day');
        }

        // 引いた請求を 1 件取り消すと、その 1 件だけ、同じ額で戻る。もう一度引けば元どおり
        for (final e in [...a.balanceHistory.where((e) => e.sourceKey?.startsWith('card:') ?? false)]) {
          final before = a.effectiveBalance, was = {for (final d in a.pendingDraws) d.id};
          a.undoBalanceEntry(e.id);
          expect(a.effectiveBalance, before + e.amount, reason: '$reason: ${e.sourceKey} を取り消す');
          expect(a.handledDrawIds, isNot(contains(e.sourceKey)));
          final back = a.pendingDraws.where((d) => !was.contains(d.id)).toList();
          final b = {for (final b in _bills(a, 3)) b.id: b}[e.sourceKey];
          if (b != null && b.rows.isEmpty && !b.covered) {
            expect([for (final d in back) (d.id, d.amount)], [(e.sourceKey, e.amount)], reason: '$reason: ${e.sourceKey} を取り消す');
          }
          for (final d in back) {
            a.applyDraw(d.id, d.amount);
          }
          if (back.isEmpty) a.store.transact('テスト', (tx) => tx.data.handledDrawIds.add(e.sourceKey!));
        }
        // 確認待ちを全部処理しても、月末の見込みは変わらない
        List<int> ends() => [for (final m in a.forecastMonths(count: 4)) m.end];
        final wrote = _day(a.balanceEnteredAt!), end = ends();
        for (final d in [...a.pendingDraws]) {
          if (!d.id.startsWith('card:') && !d.id.startsWith('bank:')) continue;
          if (!_day(d.date).isAfter(wrote)) continue;
          final waiting = a.pendingTransfers.isNotEmpty; // PayPay の出金は、残高が動くと外れる（別の決まり）
          a.applyDraw(d.id, d.amount);
          if (!waiting) expect(ends(), end, reason: '種 $seed: ${done.join(' → ')} のあと ${d.label} ${d.amount}');
        }
      }
    });
  }
}
