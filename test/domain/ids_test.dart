// 💡 ID の採番（lib/domain/ids.dart）。時計を読まずに一意になること、形が以前と同じこと。
import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/domain/ids.dart';
import 'package:my_counter_app/domain/models/shift.dart';

void main() {
  test('同じ起動の中で重ならない（1 万件）', () {
    final ids = {for (var i = 0; i < 10000; i++) Ids.next('sh')};
    expect(ids, hasLength(10000));
  });

  test('形は「接頭辞-数字-連番」（以前の形と同じ。中身を読むコードは無い）', () {
    expect(Ids.next('ev'), matches(RegExp(r'^ev-\d+-\d+$')));
    expect(ShiftData.newShiftId(), matches(RegExp(r'^sh-\d+-\d+$')));
  });

  test('ID を渡さずに作ったシフトは、それぞれ別の ID', () {
    final a = ShiftData(workplace: 'カフェ', hourlyWage: 1000, start: DateTime(2026, 12, 1, 10), end: DateTime(2026, 12, 1, 15));
    final b = ShiftData(workplace: 'カフェ', hourlyWage: 1000, start: DateTime(2026, 12, 1, 10), end: DateTime(2026, 12, 1, 15));
    expect(a.id, isNot(b.id));
  });
}
