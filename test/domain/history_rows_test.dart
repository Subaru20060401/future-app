// 💡 入出金の履歴を、どこまで残すか・以前の版が消した行をどう戻すか（history_rows.dart）と、それでも同じ家計の続きと言えるか（record_lineage.dart）
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/domain/household/history_rows.dart';
import 'package:my_counter_app/domain/household/household_codec.dart';
import 'package:my_counter_app/domain/household/household_state.dart';
import 'package:my_counter_app/domain/household/kept_records.dart';
import 'package:my_counter_app/domain/household/record_lineage.dart';
import 'package:my_counter_app/domain/models/models.dart';
import 'package:my_counter_app/domain/rules/difference_records.dart';

void main() {
  final start = DateTime(2026, 11);
  // [n] 番目に反映した行（新しいものほど大きい）
  BalanceEntry entry(int n, {String? key, BalanceEntryKind kind = BalanceEntryKind.draw}) => BalanceEntry(
      id: 'e$n', kind: kind, label: '$n', amount: 100 + n, at: start.add(Duration(minutes: n)), balanceAfter: 0, sourceKey: key);

  // 古いものから: 1＝済んだ請求の引き落とし、2＝取り消してある請求、3＝残高に戻した行、4〜 ほかの記録
  HouseholdState household(int others) {
    final s = HouseholdState()
      ..balanceUpdatedAt = start.add(Duration(minutes: others + 3))
      ..balanceHistory = [
        for (var n = others + 3; n > 3; n--) entry(n),
        entry(3, kind: BalanceEntryKind.deposit),
        entry(2, key: 'card:B:2026-11'),
        entry(1, key: 'card:A:2026-11'),
      ];
    s.handledDrawIds.add('card:A:2026-11');
    s.billDifferences['bank:b1'] = differenceNoteText((drawnAt: start, included: {}, returned: {
      'e3': {'card:A:2026-11': 50},
    }, kept: 0, reopened: false));
    return s;
  }

  List<String> ids(HouseholdState s, [int from = 300]) => [for (final e in s.balanceHistory.skip(from)) e.id];
  KeptRecords keptOf(HouseholdState s) => KeptRecords.of(s.view(), HouseholdCodec.toExport(s.view()));
  RecordIds idsOf(HouseholdState s) => RecordIds.of(jsonDecode(jsonEncode(HouseholdCodec.toExport(s.view()))) as Map<String, Object?>);

  test('300 件までは全部。超えたら、済んだ支払いの額と、戻した額の行だけを残す', () {
    final few = household(297)..balanceHistory = [...household(297).balanceHistory];
    trimHistory(few);
    expect(few.balanceHistory.length, 300);
    final many = household(400);
    trimHistory(many);
    expect(ids(many), ['e3', 'e1']);
    expect(many.balanceHistory.first.id, 'e403');
    trimHistory(many);
    expect(many.balanceHistory.length, 302, reason: '何度でも同じ');
  });

  test('以前の版が消した行を戻す。何度でも同じ', () {
    final s = household(400);
    trimHistory(s);
    final kept = keptOf(s), all = ids(s, 0);
    s.balanceHistory = s.balanceHistory.sublist(0, 300);
    expect(kept.ids.isContinuedBy(idsOf(s)), isTrue, reason: '古い行がなくなっていても、同じ家計の続き');
    for (var i = 0; i < 2; i++) {
      restoreTrimmedHistory(s, kept);
      expect(ids(s, 0), all);
    }
  });

  test('本人が取り消した行は戻さない', () {
    final s = household(400);
    trimHistory(s);
    final kept = keptOf(s), newest = s.balanceHistory.sublist(0, 300);

    s.balanceHistory = newest;
    s.handledDrawIds.clear(); // 以前の版で取り消した
    restoreTrimmedHistory(s, kept);
    expect(ids(s), ['e3']);

    s.balanceHistory = [entry(500, key: 'card:A:2026-11'), ...newest.take(299)]; // 取り消してから、もう一度引いた
    s.handledDrawIds.add('card:A:2026-11');
    restoreTrimmedHistory(s, kept);
    expect(ids(s), ['e3']);

    // もっと古い行（e1）が残っているのに、戻した行（e3）が無い: 消されたのではなく、取り消した
    s.balanceHistory = [...newest, kept.entries.last];
    restoreTrimmedHistory(s, kept);
    expect(ids(s), ['e1']);

    // 53 件のときの控え: まだ 1 件も消されていない（引いたのを取り消して、「残高に入っている」にした）
    final few = household(50), keptFew = keptOf(few);
    few.balanceHistory = few.balanceHistory.sublist(0, 52);
    restoreTrimmedHistory(few, keptFew);
    expect(few.balanceHistory.length, 52);
  });

  // いまの件数・残っている行の日付では、消されたかは分からない
  test('消されたあとで、ほかの行を取り消した・古い日付の記録を足しても、消された行は戻す', () {
    final s = household(400);
    trimHistory(s);
    final kept = keptOf(s), newest = s.balanceHistory.sublist(0, 300);
    for (final left in [
      newest.sublist(0, 299),
      newest.sublist(0, 290),
      [entry(501), ...newest.take(290)],
      [...newest, entry(0)], // 11 月より前の日付の「記録を追加」
    ]) {
      s.balanceHistory = [...left];
      expect(kept.ids.isContinuedBy(idsOf(s)), isTrue);
      restoreTrimmedHistory(s, kept);
      expect(ids(s, left.length), ['e3', 'e1']);
    }
    // 控えたときは 298 件。2 件足して 1 件取り消した（300 件に届いていないので、消されていない）→ 3 件足すと、1 件消される
    for (final (added, want) in [(1, <String>[]), (3, ['e1'])]) {
      final few = household(295), keptFew = keptOf(few);
      few.balanceHistory = [for (var n = 0; n < added; n++) entry(600 - n), ...few.balanceHistory.take(297)];
      restoreTrimmedHistory(few, keptFew);
      expect(ids(few, added + 297), want, reason: '$added');
    }
  });

  test('新しい行までなくなっていれば、同じ家計の続きとは言わない', () {
    final s = household(400);
    trimHistory(s);
    final kept = keptOf(s);
    s.balanceHistory = s.balanceHistory.sublist(1, 301); // いちばん新しい行が無い
    expect(kept.ids.isContinuedBy(idsOf(s)), isFalse);
    final few = household(50), keptFew = keptOf(few);
    few.balanceHistory = few.balanceHistory.sublist(0, 52); // 300 件に届いていないのに、古い行（e1）が無い
    expect(keptFew.ids.isContinuedBy(idsOf(few)), isFalse);
  });
}
