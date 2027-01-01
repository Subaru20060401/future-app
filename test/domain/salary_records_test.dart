// 💡 以前の版の「受け取り済み」の記録（勤務先|入金日の月）を、支払月の記録へ移す規則（docs/salary-month-design.md §4）。
//   ・確かに分かるときだけ決める。分からなければ決めず、候補の全部を受け取り済みのままにする（未受け取りに戻さない）
//   ・残高・履歴・実給料は変えない。何度走らせても、記録の並び順が違っても、同じ結果
//   祝日・曜日は手で確かめた: 2027/9/30 木、10/31 日 → 11/1 月、11/30 火、12/25 土 → 12/24 金、2028/1/25 火、2027/1/31 日 → 2/1 月、2/28 日 → 3/1
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/domain/household/household_codec.dart';
import 'package:my_counter_app/domain/household/household_state.dart';
import 'package:my_counter_app/domain/income/paydays.dart';
import 'package:my_counter_app/domain/income/salary_records.dart';
import 'package:my_counter_app/domain/models/models.dart';

import '../support/old_app.dart';

// 月末締め・翌月末払い・翌営業日（同じ月に 2 回入ることがある）
final _monthEnd = Workplace(id: 'w', name: 'カフェ', closingDay: 31, paydayDay: 31, paydayMonthOffset: 1, paydayAdjust: PaydayAdjust.after);
// 25 日払い・前営業日（月をまたがない）
final _day25 = Workplace(id: 'w', name: 'カフェ', closingDay: 31, paydayDay: 25, paydayMonthOffset: 1, paydayAdjust: PaydayAdjust.before);

/// 公開中の版が書いた入金の行（どの給料かの印が無い）
BalanceEntry _row(DateTime at, {int amount = 5000, String? key, bool recordOnly = false}) => BalanceEntry(
    id: 'h${at.toIso8601String()}', kind: BalanceEntryKind.deposit, label: 'カフェ', amount: amount, at: at, balanceAfter: 0,
    workplaceId: 'w', paidSalaryKey: key, recordOnly: recordOnly);

HouseholdState _state(Workplace? w, List<String> keys, {List<BalanceEntry> rows = const [], Map<String, int> actual = const {}}) {
  final s = HouseholdState();
  if (w != null) s.workplaces.add(w);
  s.paidSalaryKeys.addAll(keys);
  s.balanceHistory = [...rows];
  s.actualSalariesByWp.addAll(actual);
  return s;
}

/// 記録を短く: 「10月払い(9月分) 11/1」「? 10・11 twoPaydays」
String _short(SalaryReceipt r) => switch (r) {
      SettledReceipt() => '${r.payMonth.year}/${r.payMonth.month}払い(${r.workMonth.month}月分) ${r.payDate.month}/${r.payDate.day}'
          '${r.stray == null ? '' : ' 別の月=${r.stray!.month.month}月 ${r.stray!.amount}'}',
      UnresolvedReceipt() => '? ${[for (final m in r.candidates) '${m.year}/${m.month}'].join('・')} ${r.reason.name}',
    };
List<String> _migrated(HouseholdState s, {DateTime? writtenBy}) {
  expect(migrateSalaryRecords(s, writtenBy: writtenBy), isTrue);
  return [for (final r in s.salaryReceipts) _short(r)];
}

bool _received(HouseholdState s, Workplace w, DateTime payMonth) =>
    s.salaryReceipts.any((r) => r.covers('w', payMonth, paydayOf(w, payMonth).date));

void main() {
  group('給料日が 1 回の月', () {
    test('月をまたがない勤務先: そのまま、その月の支払い', () {
      expect(_migrated(_state(_day25, ['w|2027-10', 'w|2027-12'])), ['2027/10払い(9月分) 10/25', '2027/12払い(11月分) 12/24']);
    });

    test('前の月の給料がずれて入った月: 支払月は前の月（2027/2 は 2/1 の 1 回だけ。2/28 は 3/1 にずれる）', () {
      final s = _state(_monthEnd, ['w|2027-02']);
      expect(_migrated(s), ['2027/1払い(12月分) 2/1']);
      expect(_received(s, _monthEnd, DateTime(2027, 2)), isFalse, reason: '3/1 の給料まで受け取り済みにしない');
    });

    test('給料日よりずっと前に入れた行があり、前の給料の記録が無い（12/24 の分を 1/4 に入れた）: 決めない', () {
      final s = _state(_day25, ['w|2028-01'], rows: [_row(DateTime(2028, 1, 4, 10))]);
      expect(_migrated(s), ['? 2027/12・2028/1 beforePayday']);
      expect((_received(s, _day25, DateTime(2027, 12)), _received(s, _day25, DateTime(2028))), (true, true));
    });

    test('1/4 に入れた行のほかに 1/25 に入れた行もあり、12/24 の記録もある: 1/25 の分は受け取っている', () {
      final december = _row(DateTime(2027, 12, 24, 10)), early = _row(DateTime(2028, 1, 4, 10)), onDay = _row(DateTime(2028, 1, 25, 10));
      expect(_migrated(_state(_day25, ['w|2027-12', 'w|2028-01'], rows: [onDay, early, december])),
          ['2027/12払い(11月分) 12/24', '2028/1払い(12月分) 1/25']);
      // 1/25 の行が無い（1/4 の入金は賞与などで、1/25 はこれからかもしれない）・12/24 の記録が無い（1/4 がその分かもしれない）なら聞く
      expect(_migrated(_state(_day25, ['w|2027-12', 'w|2028-01'], rows: [early, december])),
          ['2027/12払い(11月分) 12/24', '? 2027/12・2028/1 beforePayday']);
      expect(_migrated(_state(_day25, ['w|2028-01'], rows: [onDay, early])), ['? 2027/12・2028/1 beforePayday']);
      // 給料日より前の行しか無ければ、いくつあっても 1/25 の分とは言えない
      expect(_migrated(_state(_day25, ['w|2027-12', 'w|2028-01'], rows: [_row(DateTime(2028, 1, 5, 10)), early, december])),
          ['2027/12払い(11月分) 12/24', '? 2027/12・2028/1 beforePayday']);
    });

    test('給料日の 3 日前までに入れた行は、同じ給料日とみなす', () {
      expect(_migrated(_state(_day25, ['w|2028-01'], rows: [_row(DateTime(2028, 1, 22, 10))])), ['2028/1払い(12月分) 1/25']);
      expect(_migrated(_state(_day25, ['w|2028-01'], rows: [_row(DateTime(2028, 1, 21, 10))])), ['? 2027/12・2028/1 beforePayday']);
    });

    test('ファイルを書き出した日時より 4 日以上先の給料日は、受け取っていたはずがない', () {
      expect(_migrated(_state(_day25, ['w|2028-01']), writtenBy: DateTime(2028, 1, 5)), ['? 2027/12・2028/1 beforePayday']);
      expect(_migrated(_state(_day25, ['w|2028-01']), writtenBy: DateTime(2028, 1, 26)), ['2028/1払い(12月分) 1/25']);
    });
  });

  group('給料日が 2 回ある月（2027/11 は 11/1 と 11/30）', () {
    test('証拠が無い: 決めない。両方とも受け取り済みのまま', () {
      final s = _state(_monthEnd, ['w|2027-11']);
      expect(_migrated(s), ['? 2027/10・2027/11 twoPaydays']);
      expect((_received(s, _monthEnd, DateTime(2027, 10)), _received(s, _monthEnd, DateTime(2027, 11))), (true, true));
    });

    test('11/3 に記録した行がある: 11/30 はまだ先だったので 11/1 の分。11/30 は受け取っていない', () {
      final s = _state(_monthEnd, ['w|2027-11'], rows: [_row(DateTime(2027, 11, 3, 10))]);
      expect(_migrated(s), ['2027/10払い(9月分) 11/1']);
      expect(_received(s, _monthEnd, DateTime(2027, 11)), isFalse);
    });

    test('印のある行（2026-12-23 の作業中の版）なら、ほかの月の行がそろっていなくても証拠にする', () {
      final s = _state(_monthEnd, ['w|2027-11'],
          rows: [_row(DateTime(2027, 11, 3, 10), key: 'w|2027-11'), _row(DateTime(2027, 9, 30, 10))]);
      expect(_migrated(s), ['2027/10払い(9月分) 11/1']);
    });

    test('11/27 に記録した行（11/30 の 3 日前）・12/2 に書き出したファイル: どちらもありうるので決めない', () {
      expect(_migrated(_state(_monthEnd, ['w|2027-11'], rows: [_row(DateTime(2027, 11, 27, 10))])), ['? 2027/10・2027/11 twoPaydays']);
      expect(_migrated(_state(_monthEnd, ['w|2027-11']), writtenBy: DateTime(2027, 12, 2)), ['? 2027/10・2027/11 twoPaydays']);
    });

    test('11/20 に書き出したファイル: 11/1 の分だけ', () {
      expect(_migrated(_state(_monthEnd, ['w|2027-11']), writtenBy: DateTime(2027, 11, 20)), ['2027/10払い(9月分) 11/1']);
    });

    test('11 月に 2 回受け取っている（11/3 と 11/30）: 両方', () {
      final s = _state(_monthEnd, ['w|2027-11'], rows: [_row(DateTime(2027, 11, 30, 10)), _row(DateTime(2027, 11, 3, 10))]);
      expect(_migrated(s), ['2027/10払い(9月分) 11/1', '2027/11払い(10月分) 11/30']);
      expect(s.paidSalaryKeys, {'w|2027-11'});
    });

    test('印の無い行と記録が前後 2 か月でそろっていない（取り消しや書き足しがあった）: 行を証拠にしない', () {
      // 9 月に入れた行があるのに、9 月の記録が無い（公開中の版で取り消すと、その勤務先の全部の月の記録が消える）
      final s = _state(_monthEnd, ['w|2027-11'], rows: [_row(DateTime(2027, 11, 3, 10)), _row(DateTime(2027, 9, 30, 10))]);
      expect(_migrated(s), ['? 2027/10・2027/11 twoPaydays']);
      // 履歴だけに書き足した行（残高を動かしていない）は数えない
      final past = _state(_monthEnd, ['w|2027-11'], rows: [_row(DateTime(2027, 11, 3, 10), recordOnly: true)]);
      expect(_migrated(past), ['? 2027/10・2027/11 twoPaydays']);
    });

    test('月初払い・前営業日（1 日払い。2027/7 は 7/1 と 7/30）も同じ', () {
      final w = _monthEnd.copyWith(paydayDay: 1, paydayAdjust: PaydayAdjust.before);
      expect(_migrated(_state(w, ['w|2027-07'])), ['? 2027/7・2027/8 twoPaydays']);
      expect(_migrated(_state(w, ['w|2027-07'], rows: [_row(DateTime(2027, 7, 2, 10))])), ['2027/7払い(6月分) 7/1']);
    });
  });

  test('給料日が 1 回も無い月（2027/10 は 9/30 と 11/1 の間）: 決めない。直前の給料日を候補にする', () {
    final s = _state(_monthEnd, ['w|2027-10'], rows: [_row(DateTime(2027, 10, 2, 10))]);
    expect(_migrated(s), ['? 2027/9 noPayday']);
    expect(_received(s, _monthEnd, DateTime(2027, 9)), isTrue);
    expect(_received(s, _monthEnd, DateTime(2027, 10)), isFalse, reason: '11/1 の給料は、以前の版でも受け取り済みではなかった');
  });

  test('勤務先がもう無い・形の読めない記録: 捨てずに残し、候補は出さない', () {
    final s = _state(_day25, ['gone|2027-11', 'こわれた記録', 'w|なし']);
    expect(_migrated(s), ['?  noWorkplace', '?  noWorkplace', '?  noWorkplace']);
    expect(s.paidSalaryKeys, {'gone|2027-11', 'こわれた記録', 'w|なし'});
  });

  group('以前の版が別の月に書いた実給料', () {
    final row = [_row(DateTime(2027, 11, 3, 10))];
    test('受け取った行と同じ額が隣の月にある: 覚えておく（直さない）', () {
      final s = _state(_monthEnd, ['w|2027-11'], rows: row, actual: {'2027-10|w': 5000});
      expect(_migrated(s), ['2027/10払い(9月分) 11/1 別の月=10月 5000']);
      expect(s.actualSalariesByWp, {'2027-10|w': 5000});
    });
    test('額が違う（本人が直した）・実給料が無い・両方受け取っている・月をまたがない: 聞かない', () {
      expect(_migrated(_state(_monthEnd, ['w|2027-11'], rows: row, actual: {'2027-10|w': 6000})), ['2027/10払い(9月分) 11/1']);
      expect(_migrated(_state(_monthEnd, ['w|2027-11'], rows: row)), ['2027/10払い(9月分) 11/1']);
      expect(
          _migrated(_state(_monthEnd, ['w|2027-11'],
              rows: [...row, _row(DateTime(2027, 11, 30, 10))], actual: {'2027-10|w': 5000})),
          ['2027/10払い(9月分) 11/1', '2027/11払い(10月分) 11/30']);
      expect(_migrated(_state(_day25, ['w|2027-11'], rows: [_row(DateTime(2027, 11, 25, 10))], actual: {'2027-10|w': 5000})),
          ['2027/11払い(10月分) 11/25']);
    });
  });

  group('以前の版と行き来したとき', () {
    HouseholdState current() {
      final s = _state(_monthEnd, []);
      addSalaryReceipt(s, paydayOf(_monthEnd, DateTime(2027, 9)), SalaryReceiptKind.received);
      addSalaryReceipt(s, paydayOf(_monthEnd, DateTime(2027, 10)), SalaryReceiptKind.included);
      return s;
    }

    test('写しは入金日の月（9/30 と 11/1）。正本と合っていれば何もしない', () {
      final s = current();
      expect(s.paidSalaryKeys, {'w|2027-09', 'w|2027-11'});
      expect(migrateSalaryRecords(s), isFalse);
      expect([for (final r in s.salaryReceipts) _short(r)], ['2027/9払い(8月分) 9/30', '2027/10払い(9月分) 11/1']);
    });

    test('以前の版で受け取った記録が増えた: 増えた分だけ移す', () {
      final s = current()..paidSalaryKeys.add('w|2027-12');
      s.workplaces[0] = _monthEnd; // 2027/12/31 は休み → 2028/1/4。12 月に給料日は無い
      expect(_migrated(s), ['2027/9払い(8月分) 9/30', '2027/10払い(9月分) 11/1', '? 2027/11 noPayday']);
    });

    test('以前の版で取り消されて写しだけ消えた: 未受け取りに戻さず、本人に確かめる', () {
      final s = current()..paidSalaryKeys.remove('w|2027-11');
      expect(_migrated(s), ['2027/9払い(8月分) 9/30', '? 2027/10 undoneElsewhere']);
      expect(_received(s, _monthEnd, DateTime(2027, 10)), isTrue);
      expect(s.paidSalaryKeys, {'w|2027-09', 'w|2027-11'}, reason: '写しも戻す（次に開いたとき、同じ記録をもう一度疑わない）');
      expect(migrateSalaryRecords(s), isFalse);
    });

    test('以前の版で勤務先を消していたら、その記録も消す', () {
      final s = current()
        ..paidSalaryKeys.clear()
        ..workplaces.clear();
      expect(migrateSalaryRecords(s), isTrue);
      expect(s.salaryReceipts, isEmpty);
    });
  });

  test('2 回目は何もしない。記録の並び順を変えても同じ結果。変えるのは給料の記録だけ', () {
    const keys = ['w|2027-07', 'w|2027-09', 'w|2027-11', 'w|2027-12', 'gone|2027-11'];
    final rows = [_row(DateTime(2027, 11, 3, 10)), _row(DateTime(2027, 9, 30, 10)), _row(DateTime(2027, 12, 1, 10))];
    HouseholdState build(List<String> order) => _state(_monthEnd, order, rows: rows, actual: {'2027-10|w': 5000})
      ..currentBalance = 12345
      ..balanceUpdatedAt = DateTime(2027, 11, 3, 10)
      ..dataUpdatedAt = DateTime(2027, 12, 1);
    String rest(HouseholdState s) => jsonEncode(withoutCopies(HouseholdCodec.toStorage(s.view()))
      ..remove('saved_salary_receipts')
      ..remove('saved_paid_salary_keys'));

    final s = build(keys);
    final before = rest(s);
    final first = _migrated(s);
    expect(first, hasLength(5));
    expect(s.paidSalaryKeys, keys.toSet());
    expect(rest(s), before, reason: '残高・基準日・履歴・実給料・変更時刻は変えない');
    expect(migrateSalaryRecords(s), isFalse);
    expect([for (final r in s.salaryReceipts) _short(r)], first);
    expect(_migrated(build(keys.reversed.toList())), unorderedEquals(first));
    // 保存して読み直しても、もう移すものが無い
    final again = HouseholdState();
    HouseholdCodec.readExport(again, jsonDecode(jsonEncode(HouseholdCodec.toExport(s.view()))) as Map<String, dynamic>);
    expect(migrateSalaryRecords(again), isFalse);
    expect([for (final r in again.salaryReceipts) _short(r)], first);
  });

  test('記録の並び順: 同じ回に移した「分からない記録」を、ほかの記録の証拠に使わない', () {
    // 30 日払い・翌営業日。2027/1/30 は土曜 → 2/1、2/28 は日曜 → 3/1。1 月に給料日は無く、2 月は 2/1 だけ
    final w = _monthEnd.copyWith(paydayDay: 30);
    final rows = [for (final d in [DateTime(2027, 2, 1, 10), DateTime(2027, 1, 20, 10)]) _row(d, key: 'w|2027-02')];
    const jan = '? 2026/12 noPayday', feb = '? 2026/12・2027/1 beforePayday';
    expect(_migrated(_state(w, ['w|2027-01', 'w|2027-02'], rows: rows)), [jan, feb]);
    expect(_migrated(_state(w, ['w|2027-02', 'w|2027-01'], rows: rows)), [feb, jan]);
  });

  test('本人が決めた記録: 選んだ支払月だけになる。もう決まった記録がある支払月は重ねない', () {
    final s = _state(_monthEnd, ['w|2027-11'], rows: [_row(DateTime(2027, 11, 28, 10))], actual: {'2027-10|w': 5000});
    _migrated(s);
    final asked = s.salaryReceipts.single as UnresolvedReceipt;
    List<String> choose(List<DateTime> months) => [for (final r in settledByUser(s, asked, _monthEnd, months)) _short(r)];
    expect(choose([DateTime(2027, 10)]), ['2027/10払い(9月分) 11/1 別の月=10月 5000']);
    expect(choose([DateTime(2027, 11)]), ['2027/11払い(10月分) 11/30'], reason: '10 月分の実給料は正しい月');
    expect(choose([DateTime(2027, 10), DateTime(2027, 11)]), ['2027/10払い(9月分) 11/1', '2027/11払い(10月分) 11/30']);
    expect(choose([]), isEmpty);
    addSalaryReceipt(s, paydayOf(_monthEnd, DateTime(2027, 11)), SalaryReceiptKind.received);
    expect(choose([DateTime(2027, 11)]), isEmpty);
  });
}
