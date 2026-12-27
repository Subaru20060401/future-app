// 💡 性質のテスト: 控えのあるデータのカードの名前・締め日・引落日を、以前の版（公開中＝形式 1）で変えても・まとめても・使い回しても、
//   いまの版で同じことをしたのと、残高・見込み・確認待ち・設定が同じになる（2026-12-26。独立レビュー F1〜F3・F6）。
//   乱数で作った架空の家計データで、続けて何度か変える。
//   ⚠️ 途中の姿が残らないもの（以前の版で新しく作ったカード・締め日を変えたカード・入れ替えたカードどうしを、そのあとでまとめた）は、同じにならないので入れない
@Timeout(Duration(minutes: 5)) // 乱数の家計をたくさん計算する
library;

import 'dart:convert';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';

import 'package:my_counter_app/domain/household/household_calc.dart';
import 'package:my_counter_app/domain/household/household_codec.dart';
import 'package:my_counter_app/domain/household/household_state.dart';
import 'package:my_counter_app/domain/pending/draw_ids.dart';

import 'support/household_harness.dart';
import 'support/old_app.dart';
import 'support/random_household.dart';
import 'support/test_app.dart';

/// 種 [seed] の家計データを「しばらく前に残高を書いた」状態にして、設定を足し、確認待ちの半分を処理する。
/// [sparse]: 明細の無い（カードの中身が、定期・ローン・分割だけの）家計にする
Future<HouseholdHarness> _start(int seed, {required bool sparse}) async {
  final src = await randomHousehold(seed), now = src.clockNow(), r = Random(seed);
  final m = jsonDecode(src.exportJson()) as Map<String, dynamic>;
  final wrote = now.subtract(Duration(days: 20 + seed * 37 % 100));
  m['balanceUpdatedAt'] = m['balanceEnteredAt'] = wrote.toIso8601String();
  // 💡 給料の受け取りは空にする（同じ月に 2 回入る勤務先の片方だけの記録は、以前の版を通すと本人に聞く。withRecordsFrom。名前とは別の話）
  for (final k in ['handledDrawIds', 'paidPlannedExpenseKeys', 'balanceHistory', 'salaryReceipts', 'paidSalaryKeys']) {
    m[k] = <dynamic>[];
  }
  if (sparse) m['payments'] = <dynamic>[];
  final a = await fixedApp(now);
  await a.importJson(jsonEncode(m));
  for (final d in [...a.pendingDraws]) {
    if (r.nextBool()) continue;
    d.date.isAfter(wrote) ? a.applyDraw(d.id, d.amount) : a.skipDraw(d.id);
  }
  return a;
}

/// 見比べる中身
Map<String, Object?> _view(HouseholdHarness a) {
  final m = jsonDecode(a.exportJson()) as Map<String, dynamic>;
  return {
    '残高': a.effectiveBalance,
    '見込み': [for (final f in a.forecastMonths(count: 4)) f.end],
    '確認待ち': [for (final d in a.pendingDraws) '${d.label} ${d.amount} ${d.date}']..sort(),
    '明細': {for (final p in m['payments'] as List) (p as Map)['id']: p['cardName']},
    for (final key in ['installments', 'subscriptions', 'loans']) key: {for (final e in m[key] as List) (e as Map)['id']: '${e['cardName']} ${e['method']} ${e['downPaymentMethod']}'},
    for (final key in [
      'budgets', 'cardInterestRates', 'cardPaymentDays', 'cardClosingDays', 'cardAliases', 'cardIcons', 'amazonCardOverrides', //
    ])
      key: m[key],
    for (final key in ['deletedDupKeys', 'convertedPaymentKeys']) key: [...m[key] as List]..sort(),
  };
}

/// いまの版の [a] と、以前の版の書き出し [m] に、同じ変更をする。いまの版が断ったら false
bool _rename(HouseholdHarness a, Map<String, dynamic> m, String from, String to) {
  if (!a.cardPaymentDays.containsKey(from)) return false;
  if (a.renameOrMergeCard(from, to) != null) return false; // 先に処理してもらう請求がある
  renameInVersion1(m, from, to);
  return true;
}

/// 名前を変えたあとで、同じ名前のカードを新しく作る（設定・予算・買い物）
void _addCard(HouseholdHarness a, Map<String, dynamic> m, String card, Random r) {
  final now = a.clockNow(), day = 1 + r.nextInt(28);
  a.setCardPaymentDay(card, day);
  a.addPayment(cardName: card, amount: 100 + r.nextInt(9000), date: DateTime(now.year, now.month, max(1, now.day - 1 - r.nextInt(20))));
  final e = jsonDecode(a.exportJson()) as Map<String, dynamic>;
  (m['cardPaymentDays'] as Map)[card] = day;
  (m['payments'] as List).add((e['payments'] as List).last);
}

/// 締め日・引落日を変える（以前の版は、値を書き換えるだけ）
void _setDays(HouseholdHarness a, Map<String, dynamic> m, String card, {required int day, required int closing}) {
  a.cardRepository.saveCard(card, closingDay: closing, paymentDay: day, type: a.session.calc.billing.typeOf(card));
  (m['cardPaymentDays'] as Map)[card] = day;
  (m['cardClosingDays'] as Map)[card] = closing;
}

/// 定期・ローンの支払い方か、Amazon の明細のカードを変える（以前の版は、値を書き換えるだけ）
String? _setMethod(HouseholdHarness a, Map<String, dynamic> m, Random r) {
  final methods = ['', ...a.cardPaymentDays.keys], method = methods[r.nextInt(methods.length)];
  final orders = [for (final p in a.payments) if (a.isAmazonPayment(p) && !p.infoOnly && p.cardName != method) p];
  if (orders.isNotEmpty && method.isNotEmpty && r.nextBool()) {
    final p = orders[r.nextInt(orders.length)];
    if (!a.moveAmazonPaymentTo(p.id, method)) return null; // 同じ買い物の通知が、もうある
    (m['amazonCardOverrides'] as Map)[p.sourceId] = method;
    (m['payments'] as List).cast<Map>().firstWhere((e) => e['id'] == p.id)['cardName'] = method;
    return 'Amazon の ${p.amount} 円を「$method」に';
  }
  final subs = a.subscriptions, loans = a.loans;
  if (subs.isNotEmpty && r.nextBool()) {
    final s = subs[r.nextInt(subs.length)];
    a.editSubscription(s.id, method: method, startMonth: s.startMonth, endMonth: s.endMonth);
    if (a.subscriptions.firstWhere((e) => e.id == s.id).method != method) return null;
    (m['subscriptions'] as List).cast<Map>().firstWhere((e) => e['id'] == s.id)['method'] = method;
    return '${s.title}（${s.method}）を「$method」に';
  }
  if (loans.isEmpty) return null;
  final l = loans[r.nextInt(loans.length)];
  a.updateLoan(l.id, (l) => l.copyWith(method: method));
  (m['loans'] as List).cast<Map>().firstWhere((e) => e['id'] == l.id)['method'] = method;
  return '${l.name}（${l.method}）を「$method」に';
}

/// 変えたあとで、以前の版の画面にも同じ額で出ている引き落とし・返済を引く（印・残高・履歴だけが書かれる）
void _draw(HouseholdHarness a, Map<String, dynamic> m, Random r, List<String> log) {
  final s = HouseholdState();
  HouseholdCodec.readExport(s, jsonDecode(jsonEncode(m)) as Map<String, dynamic>);
  final old = HouseholdCalc(s.view(), a.clockNow()).bills, handled = (m['handledDrawIds'] as List);
  for (final d in [...a.pendingDraws]) {
    if (r.nextBool() || handled.contains(d.id)) continue;
    if (parseCardBillId(d.id) case final bill?) {
      final there = old.ofCard(bill.card, bill.month), here = a.session.calc.bills.ofCard(bill.card, bill.month);
      // ⚠️ 以前の版の見込みには、カード払いの定期が入っていない
      if (there.length != 1 || here.length != 1 || there.single.rows.isNotEmpty || there.single.subscriptions.isNotEmpty) continue;
      if (there.single.estimate != d.amount || there.single.date != d.date) continue;
    } else if (bankRowId(d.id) != null) {
      if ((m['payments'] as List).every((p) => (p as Map)['amount'] != d.amount)) continue;
    }
    a.applyDraw(d.id, d.amount);
    final e = jsonDecode(a.exportJson()) as Map<String, dynamic>;
    handled.add(d.id);
    m['currentBalance'] = (m['currentBalance'] as int) - d.amount;
    // 💡 履歴は、引いた 1 行だけを足す（いまの版の履歴を写すと、以前の版では変わらない前の行の名前まで変わる）
    (m['balanceHistory'] as List).insert(0, (e['balanceHistory'] as List).first);
    m['balanceUpdatedAt'] = e['balanceUpdatedAt'];
    log.add('${d.id} の ${d.amount} 円を引いた');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final (part, sparse) in [for (final sparse in [false, true]) for (var part = 0; part < 4; part++) (part, sparse)]) {
    test('以前の版で変えたのと、いまの版で変えたのが、同じになる（${sparse ? 'カードの中身が定期・ローン・分割だけ・' : ''}$part）', () async {
      var changed = 0;
      for (var seed = part; seed < 120; seed += 4) {
        final a = await _start(seed, sparse: sparse), r = Random(seed * 7 + 1), now = a.clockNow();
        for (final card in [...a.cardPaymentDays.keys]) {
          if (r.nextBool()) a.setBudget(card, 1000 * (1 + r.nextInt(50)));
          if (r.nextBool()) a.cardInterestRates[card] = 10.0 + r.nextInt(8);
        }
        final m = toVersion1(jsonDecode(a.exportJson()) as Map<String, dynamic>), log = <String>[], touched = <String>{}, swapped = <String>{};
        for (var i = 0; i < 1 + r.nextInt(3); i++) {
          final cards = [...a.cardPaymentDays.keys];
          if (cards.isEmpty) break;
          final from = cards[r.nextInt(cards.length)], to = cards[r.nextInt(cards.length)];
          switch (r.nextInt(6)) {
            case 0:
              if (_rename(a, m, from, '新しい$from$i')) log.add('$from を新しい名前に');
            case 1:
              if (from != to && !touched.contains(from) && !touched.contains(to) && !swapped.containsAll([from, to]) && _rename(a, m, from, to)) log.add('$from を $to にまとめた');
            case 2:
              if (from == to || !_rename(a, m, from, '仮$i')) continue;
              _rename(a, m, to, from);
              _rename(a, m, '仮$i', to);
              swapped.addAll([from, to]);
              log.add('$from と $to を入れ替えた');
            case 3:
              _setDays(a, m, from, day: 1 + r.nextInt(31), closing: r.nextBool() ? 31 : 1 + r.nextInt(28));
              touched.add(from);
              log.add('$from の締め日・引落日を変えた');
            case 4:
              final done = _setMethod(a, m, r);
              if (done != null) log.add(done);
            case _:
              if (!_rename(a, m, from, '前の$from$i')) continue;
              _addCard(a, m, from, r);
              touched.addAll([from, '前の$from$i']);
              log.add('$from を変えて、同じ名前のカードを作った');
          }
        }
        if (log.isEmpty) continue;
        if (seed.isOdd) _draw(a, m, r, log);
        changed++;
        final b = await fixedApp(now);
        await b.importJson(jsonEncode(m));
        final got = _view(b), want = _view(a);
        for (final key in want.keys) {
          expect(got[key], want[key], reason: '種 $seed $key: $log');
        }
      }
      expect(changed, greaterThan(15));
    });
  }
}
