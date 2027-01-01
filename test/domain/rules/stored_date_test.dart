// 💡 保存してある日付の確認（isStoredDate）。いつもの書き方は速い方で見るので、詳しく見たときと答えが同じことを確かめる
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/domain/rules/date_keys.dart';

// 詳しく見る方（速い方を足す前の実装そのまま）
final RegExp _dateTime =
    RegExp(r'^(\d{4})-(\d{2})-(\d{2})(?:[T ](\d{2}):(\d{2})(?::(\d{2})(?:\.\d+)?)?(?:Z|[+-]\d{2}:?\d{2})?)?$');
bool _reference(String s) {
  final m = _dateTime.firstMatch(s);
  if (m == null) return false;
  int at(int i) => int.parse(m.group(i) ?? '0');
  final month = at(2), day = at(3);
  if (month < 1 || month > 12 || day < 1 || day > DateTime(at(1), month + 1, 0).day) return false;
  return at(4) < 24 && at(5) < 60 && at(6) < 60 && DateTime.tryParse(s) != null;
}

void main() {
  test('実在する日時だけを受け付ける', () {
    for (final ok in [
      '2026-12-23', '2024-02-29', '2026-12-23T09:30:00.000', '2026-12-23T23:59:59.999999',
      '2026-12-23T09:30:00.000Z', '2026-12-23T09:30:00', '2026-12-23 09:30', '2026-12-23T09:30:00+09:00', //
    ]) {
      expect(isStoredDate(ok), isTrue, reason: ok);
    }
    for (final bad in [
      '', '2026-02-29', '2026-02-30T00:00:00.000', '2026-13-01', '2026-00-10', '2026-04-31', '2026-12-00', '2026-1-01', '2026/12/23',
      '2026-12-23T24:00:00.000', '2026-12-23T09:60:00.000', '2026-12-23T09:30:60.000', '2026-12-23T09:30:00.00x', '2026-12-23x09:30:00.000',
      '２０２６-12-23', '-026-12-23', '2026-12-2 ', '12026-12-23T09:30:00.00', //
    ]) {
      expect(isStoredDate(bad), isFalse, reason: bad);
    }
  });

  test('正しい日時を 1〜3 文字だけ壊した 60,000 件で、詳しく見たときと同じ答え', () {
    final r = Random(20261223);
    const letters = '0123456789-:.T Z+x';
    var accepted = 0;
    for (var i = 0; i < 60000; i++) {
      final d = DateTime(r.nextInt(10000), 1 + r.nextInt(12), 1 + r.nextInt(31), r.nextInt(24), r.nextInt(60), r.nextInt(60), r.nextInt(1000), r.nextInt(1000) * r.nextInt(2));
      final whole = d.toIso8601String();
      final chars = whole.substring(0, const [10, 19, 23, 26][r.nextInt(4)].clamp(0, whole.length)).split('');
      for (var n = r.nextInt(4); n > 0; n--) {
        chars[r.nextInt(chars.length)] = letters[r.nextInt(letters.length)];
      }
      final s = chars.join();
      final want = _reference(s);
      if (want) accepted++;
      expect(isStoredDate(s), want, reason: s);
    }
    expect(accepted, inExclusiveRange(10000, 50000), reason: '受け付ける場合・断る場合の両方を確かめている');
  });
}
