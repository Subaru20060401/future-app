// 💡 まだの支払いを、その月の請求のどの 1 件に入れてあったか（lib/domain/rules/bill_link.dart の enteredRef）の、書き方と読み方。
//   使われ方は test/put_back_test.dart・round_trip_invariant_test.dart
import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/domain/rules/bill_link.dart';

void main() {
  final dec = DateTime(2026, 12), jan = DateTime(2027);

  test('カードごとに 1 つずつ覚える。同じカードは、あとの方だけ', () {
    final links = <String, String>{};
    putEnteredPlace(links, 's:1:2026-11', dec, 'card:A:2026-12');
    putEnteredPlace(links, 's:1:2026-11', dec, 'card:B:2026-12#2');
    putEnteredPlace(links, 's:1:2026-11', dec, 'card:A:2026-12#3');
    putEnteredPlace(links, 's:1:2026-12', jan, 'card:A:2027-01');
    int? part(String card, [DateTime? month]) => enteredPlaceOf(links, 's:1:2026-11', month ?? dec, card)?.part;
    expect([part('A'), part('B'), part('C'), part('A', jan)], [3, 2, null, null]);
    expect(links.length, 2);
    expect(links.entries.every((e) => isBillLinkRecord(e.key, e.value)), isTrue);
  });

  test('いまの行き先（設定より先に見る）とは混ざらない', () {
    final links = {'m:1': 'card:A:2026-12@2026-12-10'};
    putEnteredPlace(links, 'm:1', dec, 'card:B:2026-12');
    expect(placedLinks(links), ['card:A:2026-12@2026-12-10']);
    expect([for (final key in links.keys) refOfEntered(key)], [null, 'm:1']);
    expect(monthOfEntered(links.keys.last), dec);
  });

  test('カードの名前に : や # や @ が入っていても、読み戻せる', () {
    for (final card in ['A:B', 'A#2', 'A@home', 'A|B']) {
      final links = <String, String>{};
      putEnteredPlace(links, 'p:1', dec, 'card:$card:2026-12#2');
      expect(enteredPlaceOf(links, 'p:1', dec, card), (card: card, month: dec, part: 2, date: null), reason: card);
    }
  });

  test('名前に改行の入ったカードは、書かない（区切りと混ざって、読めない記録になる）', () {
    final links = <String, String>{};
    putEnteredPlace(links, 'p:1', dec, 'card:A\nB:2026-12');
    expect(links, isEmpty);
  });

  test('読めないキー・値は、記録として受け付けない', () {
    const at = 'card:A:2026-12';
    for (final (key, text, ok) in [
      ('m:1', at, true), ('m:1', 'card:A', false), ('m:1', '', false), //
      ('e:2026-12:m:1', '$at\ncard:B:2026-12#2', true), ('e:2026-12:m:1', '$at\n', false), ('e:2026-12:m:1', '', false),
      ('e:', at, false), ('e:2026-12', at, false), ('e:2026-12:', at, false), ('e:2026-13:m:1', at, false), ('e:2026-1:m:1x', at, false),
    ]) {
      expect(isBillLinkRecord(key, text), ok, reason: '$key → $text');
    }
  });
}
