// 💡 明細・確認待ちの見分け方が変わったとき、記録を 1 つも残さず引き継ぐこと（settled_marks.dart）。
//   ・送り直しのメールの方が残った（同じ内容・別の ID）　・カードの名前を変えた（確認待ちの ID が変わる）
//   家計データの記録は 10 種類以上あり、1 つ忘れると、その 1 つだけ「初めての明細」に戻る（引いた分をもう一度引く・メモが消える・
//   付け替えが戻る）。保存する形の全部を文字にして、前の ID が残っていない・ほかは 1 文字も変わらないことを見る。
//   項目を足しても、このテストは直さなくてよい（下の「前」のデータに、足した項目の値を入れる）
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/domain/household/household_codec.dart';
import 'package:my_counter_app/domain/household/household_state.dart';
import 'package:my_counter_app/domain/household/settled_marks.dart';
import 'package:my_counter_app/domain/models/models.dart';
import 'package:my_counter_app/domain/rules/row_records.dart';

import '../support/old_app.dart';

void main() {
  final day = DateTime(2026, 12, 10);

  /// 順番に関係なく比べられる形（Map のキー・Set の中身は並べ替える）
  Object? sorted(Object? v) => switch (v) {
        final Map m => {for (final k in m.keys.toList()..sort()) k: sorted(m[k])},
        final String s when s.startsWith('{') || s.startsWith('[') => sorted(jsonDecode(s)),
        final List l when l.every((e) => e is String) => [...l]..sort(),
        final List l => [for (final e in l) sorted(e)],
        _ => v,
      };
  String text(HouseholdState s) => jsonEncode(sorted(withoutCopies(HouseholdCodec.toStorage(s.view()))));
  String renamed(String before, String from, String to) => jsonEncode(sorted(jsonDecode(before.replaceAll(from, to))));

  RowTrace trace(Map<String, String> counted, String bill) =>
      (beside: const [], separate: false, counted: counted, bill: bill, total: 3000, row: null);

  HouseholdState household() {
    final s = HouseholdState()
      ..cardPaymentDays = {'A': 10}
      ..installments = [
        Installment(id: 'i1', name: '机', cardName: 'A', totalAmount: 3000, installmentCount: 3, remainingMonths: 3, monthlyAmount: 1000,
            startDate: day, sourceIds: const ['other:OLD', 'other:zz'])
      ]
      ..balanceHistory = [
        for (final (i, key) in ['bank:OLD', 'bank:OLD+2', 'card:A:2026-12', 'card:B:2026-12'].indexed)
          BalanceEntry(id: 'h$i', kind: BalanceEntryKind.draw, label: 'A', amount: 1000, at: day, balanceAfter: 0, sourceKey: key),
      ];
    s.handledDrawIds.addAll(['m:OLD', 'bank:OLD', 'bank:OLD+2', 'card:A:2026-12', 'card:A:2026-12#2', 'card:B:2026-12', 'sub:s1:2026-11']);
    s.settledAt.addAll({'m:OLD': 'card:A:2026-12', 'sub:s1:2026-11': 'm:OLD', 'sub:s2:2026-11': 'bank:OLD', 'loan:l1:2026-12': 'card:A:2026-12#2'});
    s.rowPayments.addAll({
      'bank:OLD': rowPaymentsText({'card:A:2026-12': 1000, 'card:B:2026-12': 500, 'bank:OLD': 1500}),
      'bank:zz': rowPaymentsText({'card:A:2026-12': 700}),
    });
    s.rowTraces.addAll({
      'm:zz': rowTraceText(trace({'m:OLD': 'card:A:2026-12', 'sub:s3:2026-11': 'bank:OLD'}, 'card:A:2026-12')),
    });
    s.chargeLinks['m:OLD'] = 'card:B:2026-12';
    s.chargeLinks['e:2026-12:m:OLD'] = 'card:B:2026-12\ncard:A:2026-12#2';
    s.chargeLinks['n:m:OLD'] = 'card:B:2026-12#2\ncard:B:2026-12#3'; // この確定に入っていないと決めた、Amazonマスターの請求
    s.keptRows.addAll(['m:OLD', 'm:zz']);
    s.unsureDraws.addAll({'bank:OLD+2': 'bank:OLD', 'card:A:2026-12': 'card:A:2026-12#2'});
    s.paymentNotes['OLD'] = 'メモ';
    s.amazonCardOverrides['OLD'] = 'B';
    s.bankBillMonths['OLD'] = '2026-12';
    return s;
  }

  test('送り直しのメールの方が残ったら、前のメールの ID の記録を全部引き継ぐ', () {
    final s = household(), before = text(s);
    expect('OLD'.allMatches(before).length, greaterThan(18)); // 前の ID が、いろいろな所にある
    final row = Payment(id: 'p1', cardName: 'A', amount: 3000, paymentDate: day, source: PaymentSource.bank, sourceId: 'OLD');
    moveRowRecords(s, row, row.copyWith(sourceId: 'NEW'));
    expect(text(s), renamed(before, 'OLD', 'NEW'));
  });

  test('前になくなったときの記録が、新しい ID に残っていても、いまある明細の記録の方を使う', () {
    final s = household();
    s.chargeLinks
      ..remove('n:m:OLD')
      ..['n:m:NEW'] = 'card:B:2026-12#9';
    final row = Payment(id: 'p1', cardName: 'A', amount: 3000, paymentDate: day, source: PaymentSource.bank, sourceId: 'OLD');
    moveRowRecords(s, row, row.copyWith(sourceId: 'NEW'));
    expect(s.chargeLinks.keys.where((k) => k.startsWith('n:')), isEmpty);
  });

  test('カードの名前を変えたら、確認待ちの ID を、残さず張り替える', () {
    final s = household();
    s.chargeLinks.clear(); // 行き先は、名前を変える側（bill_links.dart）で張り替える
    final before = text(s);
    expect('card:A:'.allMatches(before).length, greaterThan(8));
    moveDrawIds(s, (id) => id.startsWith('card:A:') ? id.replaceFirst('card:A:', 'card:M:') : id);
    expect(text(s), renamed(before, 'card:A:', 'card:M:'));
  });
}
