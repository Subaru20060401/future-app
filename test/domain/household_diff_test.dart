// 💡 どちらを残すか選ぶときに見せる「違うところ」（Phase 6b）
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/domain/household/household_codec.dart';
import 'package:my_counter_app/domain/household/household_diff.dart';
import 'package:my_counter_app/domain/models/models.dart';

import 'household_codec_test.dart' show fullState;

void main() {
  List<(String, int, int, bool)> rows(void Function(dynamic s) change) {
    final a = fullState(), b = fullState();
    change(b);
    return [for (final l in diffHouseholds(a.view(), b.view()).lines) (l.label, l.a, l.b, l.isMoney)];
  }

  test('違うところだけを出す。件数が同じで中身だけ違うものも出す', () {
    final a = fullState();
    final same = diffHouseholds(a.view(), fullState().view());
    expect((same.lines.length, same.otherDiffers), (0, false));
    expect(rows((s) => s.currentBalance += 500), [('口座の残高', a.currentBalance, a.currentBalance + 500, true)]);
    expect(rows((s) => s.walletCash = 0), [('財布の現金', a.walletCash, 0, true)]);
    final shifts = a.shifts.values.expand((l) => l).length;
    expect(rows((s) => s.shifts.clear()), [('シフト', shifts, 0, false)]);
    expect(rows((s) => s.payments[0] = (s.payments[0] as Payment).copyWith(amount: 1)),
        [('カードの明細', a.payments.length, a.payments.length, false)]);
    final both = a.installments.length + a.loans.length;
    expect(rows((s) => s.loans.clear()), [('分割払い・ローン', both, both - a.loans.length, false)]);
  });

  test('ドライブの中身との違い: 以前の版のアプリが捨てた項目は数えない。読めなければ null', () {
    final a = fullState();
    a.workplaces[0] = a.workplaces[0].withRetiredOn(DateTime(2026, 11, 30));
    final m = jsonDecode(jsonEncode({'version': 1, 'exportedAt': '2026-12-24T10:00:00.000', ...HouseholdCodec.toExport(a.view())})) as Map;
    for (final w in m['workplaces'] as List) {
      (w as Map).remove('retiredOn');
    }
    m['currentBalance'] = 5;
    final d = diffWithBackup(a.view(), jsonEncode(m), now: DateTime(2026, 12, 24))!;
    expect([for (final l in d.lines) (l.label, l.b)], [('口座の残高', 5)]);
    expect(diffWithBackup(a.view(), 'null', now: DateTime(2026, 12, 24)), isNull);
    expect(diffWithBackup(a.view(), '{', now: DateTime(2026, 12, 24)), isNull);
  });

  test('1 行にまとめていない違いは、あることだけ知らせる', () {
    final b = fullState()..goalAmount = 123456789;
    final d = diffHouseholds(fullState().view(), b.view());
    expect(d.lines, isEmpty);
    expect(d.otherDiffers, isTrue);
  });
}
