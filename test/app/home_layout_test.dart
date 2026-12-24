// ホームの並び・表示（Phase 7f）の値: 既定・動かす・保存した形・壊れた値や別の版の値の読み方。
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/app/home_layout.dart';

void main() {
  const initial = HomeLayout.initial;

  void expectComplete(HomeLayout l) =>
      expect({for (final (s, _) in l.order) s}, HomeSection.values.toSet(), reason: '項目が全部ちょうど 1 回ずつ');

  test('既定: 全部の項目がどこかに 1 回ずつある。下の目安はたたむ（Q7）', () {
    expect(initial.order.length, HomeSection.values.length);
    expectComplete(initial);
    expect(initial.at(HomePlace.more),
        [HomeSection.monthFlow, HomeSection.wall, HomeSection.goal, HomeSection.fixedCosts, HomeSection.years]);
    expect(initial.at(HomePlace.hidden), isEmpty);
    expect(initial.moreOpen, isFalse);
  });

  test('動かす: 同じ置き場所の中・別の置き場所・範囲の外の番号', () {
    final a = initial.move(HomeSection.draws, HomePlace.shown, 0);
    expect(a.at(HomePlace.shown).take(3), [HomeSection.draws, HomeSection.balance, HomeSection.forecast]);
    final b = a.move(HomeSection.goal, HomePlace.shown, 1);
    expect(b.at(HomePlace.shown).take(3), [HomeSection.draws, HomeSection.goal, HomeSection.balance]);
    expect(b.at(HomePlace.more), isNot(contains(HomeSection.goal)));
    final c = b.move(HomeSection.balance, HomePlace.hidden).move(HomeSection.wall, HomePlace.hidden, 99);
    expect(c.at(HomePlace.hidden), [HomeSection.balance, HomeSection.wall]);
    expect(c.placeOf(HomeSection.balance), HomePlace.hidden);
    for (final l in [a, b, c]) {
      expect(l.order.length, HomeSection.values.length);
      expectComplete(l);
    }
  });

  test('保存した形から同じ並びに戻る', () {
    final l = initial.move(HomeSection.goal, HomePlace.shown, 1).move(HomeSection.actions, HomePlace.hidden).withMoreOpen(true);
    final back = HomeLayout.decode(l.encode());
    expect(back, l);
    expect(back.moreOpen, isTrue);
    expect(HomeLayout.decode(initial.encode()), initial);
  });

  test('無い・読めない値は既定', () {
    for (final v in [null, '', 'x', '[]', '{}', '{"shown":3}', '{"shown":["？"]}']) {
      expect(HomeLayout.decode(v), initial, reason: '$v');
    }
  });

  test('知らない名前・重なりは飛ばし、書いていない項目（新しい版で増えた）は既定で前にある項目の後ろに入れる', () {
    final j = jsonDecode(initial.move(HomeSection.balance, HomePlace.shown, 3).encode()) as Map<String, dynamic>;
    (j['shown'] as List)
      ..remove('freeToSpend')
      ..add('forecast')
      ..insert(0, 'someFutureCard');
    (j['more'] as List).remove('monthFlow');
    final l = HomeLayout.decode(jsonEncode(j));
    expectComplete(l);
    expect(l.order.length, HomeSection.values.length);
    // freeToSpend は forecast のすぐ後ろ。monthFlow の前の項目（monthly）は「いつも出す」にあるので、「詳しく見る」の最後
    expect(l.at(HomePlace.shown).take(4),
        [HomeSection.forecast, HomeSection.freeToSpend, HomeSection.notices, HomeSection.balance]);
    expect(l.at(HomePlace.more).last, HomeSection.monthFlow);
  });

  test('前の項目を隠していても、増えた項目は既定の置き場所に出る', () {
    final j = jsonDecode(initial.move(HomeSection.forecast, HomePlace.hidden).encode()) as Map<String, dynamic>;
    (j['shown'] as List).remove('freeToSpend');
    final l = HomeLayout.decode(jsonEncode(j));
    expect(l.placeOf(HomeSection.freeToSpend), HomePlace.shown);
    expect(l.placeOf(HomeSection.forecast), HomePlace.hidden);
  });
}
