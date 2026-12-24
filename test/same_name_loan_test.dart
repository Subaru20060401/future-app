// 💡 口座払いのローンは、名前ではなく 1 本ずつ（ID）で見分ける（最終レビュー 4 番。2026-12-24）。
//   名前で引き当てていたので、同じ名前のローンが 2 本あると、2 本目が 1 本目の日に落ちることになり、
//   1 本目を処理しただけで 2 本目が予想から消えた（月末が 20,000 円多く見える）。カードと同じ名前のローンも混ざっていた。
import 'package:flutter_test/flutter_test.dart';

import 'support/household_harness.dart';
import 'support/test_app.dart';

List<String> _lines(HouseholdHarness a, [int month = 0]) =>
    [for (final l in a.forecastMonths()[month].lines) '${l.label} ${l.amount} ${l.date.month}/${l.date.day}'];
List<String> _pending(HouseholdHarness a) => [for (final d in a.pendingDraws) '${d.label} ${d.amount} ${d.date.month}/${d.date.day}'];

void main() {
  late DateTime now;
  setUp(() => now = DateTime(2026, 12, 1, 10));

  // 奨学金 240,000 円 24 回（毎月 10 日に 10,000）と、奨学金 480,000 円 24 回（毎月 25 日に 20,000）。11 月の利用ぶんから。
  // 残高 100,000 は 12/1 に入力 → 12 月末 100,000 − 10,000 − 20,000 ＝ 70,000
  Future<HouseholdHarness> two({String second = '奨学金'}) async {
    final a = await clockApp(() => now);
    a.commitmentRepository
      ..addLoan(name: '奨学金', principal: 240000, totalCount: 24, startMonth: DateTime(2026, 11), payDay: 10)
      ..addLoan(name: second, principal: 480000, totalCount: 24, startMonth: DateTime(2026, 11), payDay: 25);
    a.balanceRepository.updateBalance(100000);
    return a;
  }

  for (final second in ['奨学金', '奨学金2']) {
    test('口座払いのローンが 2 本（2 本目の名前は $second）: それぞれの日に、別々に処理できる', () async {
      final a = await two(second: second);
      expect(_lines(a), ['$second -20000 12/25', '奨学金 -10000 12/10']); // 金額の大きい順
      expect(a.thisMonthBalance, 70000);

      now = DateTime(2026, 12, 12, 10);
      a.store.debugBumpRevision();
      expect(_pending(a), ['奨学金（返済） 10000 12/10']); // 12/25 の分はまだ来ていない
      expect(a.applyDraw(a.pendingDraws.single.id, 10000), isTrue);
      expect((a.currentBalance, a.thisMonthBalance), (90000, 70000)); // 2 本目はこれから落ちる
      expect(_lines(a), ['$second -20000 12/25']);

      now = DateTime(2026, 12, 28, 10);
      a.store.debugBumpRevision();
      expect(_pending(a), ['$second（返済） 20000 12/25']);
      expect(a.applyDraw(a.pendingDraws.single.id, 20000), isTrue);
      expect((a.currentBalance, a.thisMonthBalance), (70000, 70000));
    });
  }

  test('見込みが変わった理由: 名前を変えただけでは、消えた・増えたにならない（行のキーがローンの ID）', () async {
    final a = await two();
    final before = a.session.calc.forecast.record();
    a.commitmentRepository.updateLoan(a.loans.first.id, (l) => l.copyWith(name: '奨学金（学部）'));
    final after = a.session.calc.forecast.record();
    expect({for (final e in after.entries) e.key}, {for (final e in before.entries) e.key});
    expect({for (final e in before.entries) e.key}, hasLength(before.entries.length)); // 2 本は別の行
  });

  // オリコ（カード。毎月 27 日・11/5 に 5,000 円）と、オリコ（口座払いのローン。毎月 10 日に 10,000 円）
  // 残高 100,000 → 12/10 に 90,000 → 12/28（27 日は日曜）に 85,000
  for (final closing in [31, 20]) {
    test('カードと同じ名前の口座払いのローン（締め日 $closing）: 額も日付も混ざらない', () async {
      final a = await clockApp(() => now);
      a.cardRepository
        ..setCardPaymentDay('オリコ', 27)
        ..setCardClosingDay('オリコ', closing);
      a.payments.add(usage('オリコ', 5000, DateTime(2026, 11, 5)));
      a.commitmentRepository.addLoan(name: 'オリコ', principal: 240000, totalCount: 24, startMonth: DateTime(2026, 11), payDay: 10);
      a.balanceRepository.updateBalance(100000);
      expect({for (final l in _lines(a)) l.replaceFirst(RegExp(r'（.*）'), '')}, {'オリコ -10000 12/10', 'オリコ -5000 12/28'});
      expect(a.thisMonthBalance, 85000);

      now = DateTime(2026, 12, 29, 10);
      a.store.debugBumpRevision();
      expect(_pending(a), ['オリコ（返済） 10000 12/10', 'オリコ（予定） 5000 12/28']);
      expect(a.cardPaymentSummaryOnDay(DateTime(2026, 12, 28)).single.amount, 5000);
      expect(a.session.calc.forecast.cardBillDetailOnDay('オリコ', DateTime(2026, 12, 28)).single.amount, 5000);
      a.applyDraw(a.pendingDraws.first.id, 10000);
      a.applyDraw(a.pendingDraws.single.id, 5000);
      expect((a.currentBalance, a.thisMonthBalance), (85000, 85000));
    });
  }
}
