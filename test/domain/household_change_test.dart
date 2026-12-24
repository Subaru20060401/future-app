// 💡 「元に戻す」の計算（lib/domain/household/household_change.dart。Phase 7d）。
//   ・どの項目を変えても、戻すと元と同じになる（HouseholdState に項目を足して、戻し方を足し忘れると落ちる）
//   ・そのあとの関係ない変更は残す。変えた所がそのあとで変わっていれば、何も戻さない
@Timeout(Duration(minutes: 5)) // 乱数の家計をたくさん計算する。遅い端末（Windows で並列など）では既定の 30 秒に収まらない
library;

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/domain/household/household_change.dart';
import 'package:my_counter_app/domain/household/household_codec.dart';
import 'package:my_counter_app/domain/household/household_state.dart';
import 'package:my_counter_app/domain/models/models.dart';

import '../support/household_harness.dart';
import '../support/random_household.dart';
import 'household_codec_test.dart' show fullState;

/// 中身（保存する全項目）。変更時刻は戻さないので除く
Map<String, Object> contents(HouseholdState s) =>
    HouseholdCodec.toStorage(s.view())..remove('saved_data_updated_at');

final _d = DateTime(2026, 12, 10);
Payment pay(String id, {int amount = 100}) => Payment(id: id, cardName: 'A', amount: amount, paymentDate: _d);
ShiftData shift(String id, {int wage = 1000, String? calendarId}) => ShiftData(
    id: id, workplace: 'カフェ', workplaceId: 'w1', hourlyWage: wage, start: _d, end: _d.add(const Duration(hours: 5)), calendarEventId: calendarId);

HouseholdState edited(HouseholdState s, void Function(HouseholdState s) edit) {
  final next = s.copy();
  edit(next);
  return next;
}

List<String> ids(HouseholdState s) => [for (final p in s.payments) p.id];

void main() {
  test('どの項目を変えても、戻すと元と同じになる（全項目）', () {
    final empty = HouseholdState(), full = fullState();
    // すべての項目に、既定と違う値が入っている（入っていない項目は、戻し忘れても見つけられない）
    final a = contents(empty), b = contents(full);
    expect({for (final k in b.keys) if (jsonEncode(a[k]) == jsonEncode(b[k])) k}, isEmpty);

    // 空 → 全項目（足す・値を入れる）を取り消す
    final added = full.copy();
    // 勤務先を足した操作そのものを取り消すので、勤務先が無くなるのは正しい
    expect(HouseholdChange(empty, full).revertIn(added), isNotNull);
    expect(contents(added), a);
    // 全項目 → 空（消す・値を消す）を取り消す
    final removed = empty.copy();
    expect(HouseholdChange(full, empty).revertIn(removed), isNotNull);
    expect(contents(removed), b);
  });

  test('1 項目ずつ変えても、変えた後に別の値へ変わっていれば戻さない（全項目）', () {
    final full = fullState(), empty = HouseholdState();
    // 後の版の項目の控えは、ほかの項目から作るもの
    final keys = contents(full).keys.toList()..remove(HouseholdCodec.kNewerFieldsKey);
    for (final key in keys) {
      // その項目だけを空にする（保存の形で 1 項目だけ差し替えて読む）
      HouseholdState withOnly(Object? value) {
        final values = {...HouseholdCodec.toStorage(full.view())};
        value == null ? values.remove(key) : values[key] = value;
        return HouseholdState()..let((s) => HouseholdCodec.readStorage(s, _Values(values), newId: () => 'x'));
      }

      final without = withOnly(contents(empty)[key]);
      final change = HouseholdChange(full, without);
      final now = without.copy();
      expect(change.revertIn(now), isNotNull, reason: key);
      expect(contents(now)[key], contents(full)[key], reason: key);
      // もう戻した（＝変えた後の値ではない）所へは、もう一度当てない
      expect(change.revertIn(full.copy()), isNull, reason: '$key: 2 回目');
    }
  });

  test('乱数の家計データ: 操作のあとに関係ない変更があっても、変えた所だけが戻る', () async {
    for (var seed = 0; seed < 12; seed++) {
      final before = (await randomHousehold(seed)).session.store.copyState();
      if (before.payments.length < 3) continue;
      final i = seed % before.payments.length;
      final after = edited(before, (s) {
        s.payments.removeAt(i);
        s.currentBalance += 777;
        s.handledDrawIds.add('card:テスト:2026-11');
      });
      final now = edited(after, (s) {
        s.payments.insert(0, pay('new'));
        s.budgets['食費'] = 12345;
        s.handledDrawIds.add('card:別:2026-11');
      });
      expect(HouseholdChange(before, after).revertIn(now), isNotNull);
      expect(ids(now), ['new', ...ids(before)], reason: '順番も元どおり');
      expect(now.currentBalance, before.currentBalance);
      expect(now.budgets['食費'], 12345);
      expect(now.handledDrawIds, {...before.handledDrawIds, 'card:別:2026-11'});
    }
  });

  group('そのあとで変わっていれば、何も戻さない', () {
    final before = HouseholdState()
      ..payments = [pay('p1'), pay('p2')]
      ..currentBalance = 1000
      ..walletCash = 50;
    before.budgets['食費'] = 300;
    before.workplaces.add(Workplace(id: 'w1', name: 'カフェ'));

    void refuses(String name, void Function(HouseholdState s) op, void Function(HouseholdState s) later) => test(name, () {
          final after = edited(before, op);
          expect(HouseholdChange(before, after).revertIn(edited(after, later)), isNull);
          expect(HouseholdChange(before, after).revertIn(after.copy()), isNotNull, reason: '変わっていなければ戻せる');
        });

    refuses('値', (s) => s.currentBalance = 900, (s) => s.currentBalance = 800);
    refuses('変えた行をまた変えた', (s) => s.payments[0] = pay('p1', amount: 200), (s) => s.payments[0] = pay('p1', amount: 300));
    refuses('変えた行を消した', (s) => s.payments[0] = pay('p1', amount: 200), (s) => s.payments.removeAt(0));
    refuses('消した行が、別の経路で戻っている', (s) => s.payments.removeAt(0), (s) => s.payments.add(pay('p1')));
    refuses('足した行をまた変えた', (s) => s.payments.add(pay('p3')), (s) => s.payments[2] = pay('p3', amount: 5));
    refuses('足した印が消えている', (s) => s.deletedSourceIds.add('m1'), (s) => s.deletedSourceIds.clear());
    refuses('外した印がまた付いている', (s) => s.budgets.remove('食費'), (s) => s.budgets['食費'] = 300);
    refuses('消したシフトの勤務先が、そのあとで消えた', (s) => s.payments.removeAt(0), (s) => s.workplaces.clear());
    refuses('カードの名前がまとめられた', (s) => s.payments.removeAt(0), (s) => s.cardAliases['A'] = 'B');
  });

  test('変えていない一覧に同じ ID の行が 2 つあっても、ほかの操作は戻せる。変えた一覧にあれば戻さない', () {
    final before = HouseholdState()
      ..payments = [pay('p1'), pay('p1', amount: 5)]
      ..walletCash = 50;
    expect(HouseholdChange(before, edited(before, (s) => s.walletCash = 0)).revertIn(edited(before, (s) => s.walletCash = 0)), isNotNull);
    final after = edited(before, (s) => s.payments.removeAt(1));
    expect(HouseholdChange(before, after).revertIn(after.copy()), isNull);
  });

  group('シフト・予定', () {
    final before = HouseholdState();
    before.shifts['2026-12-10'] = [shift('s1', calendarId: 'c1'), shift('s2'), shift('s3')];
    before.events['2026-12-10'] = [EventData(id: 'e1', title: '歯医者', start: _d, calendarEventId: 'c9')];

    test('消したシフトは、元の日の元の順番に戻り、書き出すものとして返る', () {
      final after = edited(before, (s) => s.shifts['2026-12-10']!.removeAt(1));
      final now = after.copy();
      final r = HouseholdChange(before, after).revertIn(now)!;
      expect([for (final s in now.shifts['2026-12-10']!) s.id], ['s1', 's2', 's3']);
      expect([for (final s in r.shifts) (s.dateKey, s.shift.id)], [('2026-12-10', 's2')]);
      expect([...r.events, ...r.removedCalendarIds], isEmpty);
    });

    test('その日の最後の 1 件を消して戻す（日ごと無くなっていても戻る）', () {
      final after = edited(before, (s) => s.events.remove('2026-12-10'));
      final now = after.copy();
      final r = HouseholdChange(before, after).revertIn(now)!;
      expect(now.events['2026-12-10']!.single.calendarEventId, 'c9');
      expect(r.events.single.id, 'e1');
    });

    test('書き出しで付いたカレンダーの予定の ID は「変わった」とみなさず、引き継ぐ', () {
      final after = edited(before, (s) => s.shifts['2026-12-10']![1] = shift('s2', wage: 1500));
      final now = edited(after, (s) => s.shifts['2026-12-10']![1] = shift('s2', wage: 1500, calendarId: 'c2'));
      HouseholdChange(before, after).revertIn(now);
      final back = now.shifts['2026-12-10']![1];
      expect((back.hourlyWage, back.calendarEventId), (1000, 'c2'));
    });

    test('日を移した予定は、元の日に戻る。移した先の空の日は残さない', () {
      final after = edited(before, (s) {
        final e = s.events.remove('2026-12-10')!.single;
        s.events['2026-12-12'] = [e.copyWith(start: DateTime(2026, 12, 12))];
      });
      final now = after.copy();
      HouseholdChange(before, after).revertIn(now);
      expect(now.events.keys, ['2026-12-10']);
      expect(now.events['2026-12-10']!.single.start, _d);
    });

    test('足したシフトを取り消すと、カレンダーに置いてあった予定の ID が返る', () {
      final after = edited(before, (s) => s.shifts['2026-12-11'] = [shift('s4')]);
      final now = edited(after, (s) => s.shifts['2026-12-11'] = [shift('s4', calendarId: 'c4')]);
      final r = HouseholdChange(before, after).revertIn(now)!;
      expect(now.shifts.keys, ['2026-12-10']);
      expect(r.shifts, isEmpty);
      expect(r.removedCalendarIds, ['c4']);
    });
  });
}

class _Values implements StoredValues {
  _Values(this.values);
  final Map<String, Object> values;
  @override
  String? getString(String key) => values[key] as String?;
  @override
  int? getInt(String key) => values[key] as int?;
  @override
  bool? getBool(String key) => values[key] as bool?;
  @override
  List<String>? getStringList(String key) => (values[key] as List?)?.cast<String>();
}

extension<T> on T {
  void let(void Function(T it) f) => f(this);
}
