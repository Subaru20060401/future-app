// 💡 ホームの並び・表示（Phase 7f。設計 §9.6）。端末ごとの設定（書き出し・ドライブ同期に入れない）。
//   ⚠️ 警告（保存の失敗・同期の競合・残高不足の見込み・選ばないと金額が決まらない請求）は、この並びに入れない。
//     隠せないように、画面がいつもいちばん上に出す
import 'dart:convert';

import 'package:flutter/foundation.dart' show immutable, listEquals;

/// ホームに並べる項目。⚠️ 名前（name）を端末に保存しているので変えない
enum HomeSection {
  balance('いまの残高'),
  forecast('月末の見込み'),
  freeToSpend('自由に使える金額'),
  notices('確認待ち'),
  draws('次の引き落とし'),
  actions('お金の操作'),
  schedule('今日・直近の予定'),
  monthly('月ごとの収入・支出'),
  monthFlow('収支の内訳'),
  wall('扶養・社保の壁'),
  goal('目標貯金'),
  fixedCosts('固定費の見直し'),
  years('年間サマリー');

  const HomeSection(this.label);
  final String label;
}

/// 項目の置き場所
enum HomePlace {
  shown('いつも出す'),
  more('「詳しく見る」に入れる'),
  hidden('出さない');

  const HomePlace(this.label);
  final String label;
}

@immutable
class HomeLayout {
  const HomeLayout._(this.order, this.moreOpen);

  /// 全部の項目を、置き場所と並びの順で
  final List<(HomeSection, HomePlace)> order;

  /// 「詳しく見る」を、はじめから開いておく
  final bool moreOpen;

  static const initial = HomeLayout._([
    (HomeSection.balance, HomePlace.shown),
    (HomeSection.forecast, HomePlace.shown),
    (HomeSection.freeToSpend, HomePlace.shown),
    (HomeSection.notices, HomePlace.shown),
    (HomeSection.draws, HomePlace.shown),
    (HomeSection.actions, HomePlace.shown),
    (HomeSection.schedule, HomePlace.shown),
    (HomeSection.monthly, HomePlace.shown),
    (HomeSection.monthFlow, HomePlace.more),
    (HomeSection.wall, HomePlace.more),
    (HomeSection.goal, HomePlace.more),
    (HomeSection.fixedCosts, HomePlace.more),
    (HomeSection.years, HomePlace.more),
  ], false);

  List<HomeSection> at(HomePlace place) => [
        for (final (s, p) in order)
          if (p == place) s,
      ];

  HomePlace placeOf(HomeSection section) => order.firstWhere((e) => e.$1 == section).$2;

  /// [section] を [place] の [index] 番目に置く（[index] は、その項目を抜いたあとの並びで数える。省くと最後）
  HomeLayout move(HomeSection section, HomePlace place, [int? index]) {
    final groups = {
      for (final p in HomePlace.values)
        p: [
          for (final s in at(p))
            if (s != section) s,
        ],
    };
    final to = groups[place]!;
    to.insert((index ?? to.length).clamp(0, to.length), section);
    return HomeLayout._([
      for (final p in HomePlace.values)
        for (final s in groups[p]!) (s, p),
    ], moreOpen);
  }

  HomeLayout withMoreOpen(bool open) => HomeLayout._(order, open);

  String encode() => jsonEncode({
        for (final p in HomePlace.values) p.name: [for (final s in at(p)) s.name],
        'open': moreOpen,
      });

  /// 端末の値を読む。読めなければ既定の並び（見た目の設定なので、起動は止めない）。
  /// 💡 知らない名前は飛ばし、書いていない項目（新しい版で増えたもの）は、既定の並びで 1 つ前にある項目のすぐ後ろに置く
  static HomeLayout decode(String? stored) {
    if (stored == null) return initial;
    try {
      final j = jsonDecode(stored) as Map<String, dynamic>;
      final out = <(HomeSection, HomePlace)>[];
      for (final p in HomePlace.values) {
        for (final name in (j[p.name] as List? ?? const [])) {
          final s = HomeSection.values.where((e) => e.name == name).firstOrNull;
          if (s != null && !out.any((e) => e.$1 == s)) out.add((s, p));
        }
      }
      if (out.isEmpty) return initial;
      for (final (i, (s, place)) in initial.order.indexed) {
        if (out.any((e) => e.$1 == s)) continue;
        final before = i == 0 ? -1 : out.indexWhere((e) => e.$1 == initial.order[i - 1].$1);
        // 前の項目が別の置き場所にあるときは、自分の置き場所の最後に入れる
        final at = before >= 0 && out[before].$2 == place
            ? before + 1
            : out.where((e) => e.$2.index <= place.index).length;
        out.insert(at, (s, place));
      }
      return HomeLayout._(List.unmodifiable(out), j['open'] == true);
    } catch (_) {
      return initial;
    }
  }

  @override
  bool operator ==(Object other) =>
      other is HomeLayout && other.moreOpen == moreOpen && listEquals(other.order, order);

  @override
  int get hashCode => Object.hash(moreOpen, Object.hashAll(order));
}
