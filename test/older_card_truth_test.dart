// 💡 性質のテスト: 買い物 1 件ごとに「本当に引いたか」を数えておき、公開中の版（形式 1）で、処理しながらカードの名前を変えた・まとめた・
//   入れ替えた・使い回した・新しく作ったデータを、いまの版で開いたとき、見込みの最後が「200,000 円 − 買い物の全部」になるかを見る
//   （2026-12-27）。どちらかの版と比べるのではないので、両方が同じように間違えても気付く。
//   ・合わないなら、「前に処理した記録があります」と知らせて聞いていること。⚠️ 何も言わずに消す・もう一度引くのは、1 件でも不合格
//   ・残高は、どの場合も公開中の版の残高のまま。開き直しても同じ
//   ⚠️ 公開中の版が順番を残さない形（入れ替えと締め日の変更を何度も組み合わせる）は入れていない。docs/bill-and-debit-design.md §10-7
@Timeout(Duration(minutes: 3)) // 乱数の家計をたくさん計算する
library;

import 'dart:convert';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/domain/pending/draw_ids.dart';

import 'support/household_harness.dart';
import 'support/old_app.dart';
import 'support/test_app.dart';

final _now = DateTime(2026, 12, 29, 10);
const _start = 200000;

/// 1 つの物語。買い物の行の ID ごとに、引いたか・「残高はそのまま」で済ませたかを覚える
class _Story {
  _Story(this.seed) : r = Random(seed);
  final int seed;
  final Random r;
  final Map<String, int> amounts = {};
  final Set<String> drawn = {}, skipped = {};
  final List<String> log = [];
  late HouseholdHarness a;
  late Map<String, dynamic> m;
  var _names = 0, _rows = 0, asked = 0;

  int get paidTotal => drawn.fold(0, (sum, id) => sum + amounts[id]!);
  int get end => _start - amounts.entries.fold(0, (sum, e) => skipped.contains(e.key) ? sum : sum + e.value);
  T pick<T>(List<T> of) => of[r.nextInt(of.length)];

  // 10〜12 月の買い物（月末締め。翌月の 10 日か 27 日に落ちる）。額は、足し合わせても重ならないように 1 件ごとに変える
  DateTime _day() => DateTime(2026, 10 + r.nextInt(3), 1 + r.nextInt(28));
  int _amount() => 300 + r.nextInt(120) * 100 + ++_rows;

  Future<void> begin() async {
    a = await clockApp(() => DateTime(2026, 10, 1, 9));
    a.updateBalance(_start);
    final json = a.exportJson();
    a = await fixedApp(_now);
    await a.importJson(json);
    for (final card in ['A', 'B', 'C'].take(2 + r.nextInt(2))) {
      a.setCardPaymentDay(card, pick([10, 10, 27]));
    }
    for (var i = 2 + r.nextInt(5); i > 0; i--) {
      final card = pick(a.cardPaymentDays.keys.toList()), amount = _amount(), day = _day();
      a.addPayment(cardName: card, amount: amount, date: day);
      amounts[a.payments.firstWhere((p) => p.amount == amount).id] = amount;
      log.add('$card に $amount（$day）');
    }
    for (final d in [...a.pendingDraws]) {
      if (r.nextInt(3) > 0) continue;
      final of = parseCardBillId(d.id)!;
      drawn.addAll([for (final p in a.payments) if (p.cardName == of.card && p.paymentDate.month == of.month.month - 1) p.id]);
      expect(a.applyDraw(d.id, d.amount), isTrue);
      log.add('${d.id} ${d.amount} を引いた');
    }
  }

  // ── 公開中の版の中 ──
  List<Map> get rows => (m['payments'] as List).cast<Map>();
  List<String> get cards => (m['cardPaymentDays'] as Map).keys.cast<String>().toList();
  Iterable<Map> _rowsOf(String card, int month) => rows.where((p) => p['cardName'] == card && DateTime.parse(p['paymentDate'] as String).month == month - 1);

  void buy([String? on]) {
    final String card = on ?? pick(cards);
    var day = _day();
    // 💡 もう処理した請求の月にあとから足した買い物は、その請求に入っていたとみなす（いまの版だけで使うときと同じ決まり）ので、足さない
    while (_rowsOf(card, day.month + 1).any((p) => drawn.contains(p['id']) || skipped.contains(p['id']))) {
      day = DateTime(2026, day.month + 1, day.day);
    }
    final amount = _amount(), row = {...rowOfVersion1(card, amount, day), 'id': 'v1-${amounts.length}'};
    (m['payments'] as List).add(row);
    amounts[row['id'] as String] = amount;
    log.add('[以前] $card に $amount（$day）');
  }

  /// 確認待ちを処理する。💡 公開中の版は、名前を変えると、引いた請求をもう一度出す。本人は、まだの分だけを引くか、「残高はそのまま」にする
  void handle({required bool canSkip}) {
    for (final card in [...cards]..shuffle(r)) {
      for (final month in [11, 12]) {
        final id = 'card:$card:2026-$month';
        if ((m['handledDrawIds'] as List).contains(id) || r.nextInt(5) < 2) continue;
        final ids = [for (final p in _rowsOf(card, month)) p['id'] as String], left = ids.where((id) => !drawn.contains(id) && !skipped.contains(id)).toList();
        if (ids.isEmpty) continue;
        if (left.isEmpty || canSkip && r.nextInt(4) == 0) {
          skipped.addAll(left);
          handleInVersion1(m, id, null);
        } else {
          drawn.addAll(left);
          handleInVersion1(m, id, left.fold<int>(0, (sum, id) => sum + amounts[id]!));
        }
        log.add('[以前] $id を${left.isEmpty || skipped.containsAll(left) ? 'そのまま' : '引いた'}（まだの分 ${[for (final id in left) amounts[id]]}）');
      }
    }
  }

  void rename(String from, String to) {
    renameInVersion1(m, from, to);
    log.add('[以前] $from → $to');
  }

  void newCard([String? name]) {
    final card = name ?? 'Z${_names++}';
    (m['cardPaymentDays'] as Map)[card] = pick([10, 10, 27]);
    log.add('[以前] 新しい $card（${(m['cardPaymentDays'] as Map)[card]} 日）');
    for (var i = 1 + r.nextInt(2); i > 0; i--) {
      buy(card);
    }
  }

  void merge() {
    final two = cards..shuffle(r);
    if (two.length > 1) rename(two[0], two[1]);
  }

  void swap() {
    final two = cards..shuffle(r);
    if (two.length < 2) return;
    rename(two[0], '仮');
    rename(two[1], two[0]);
    rename('仮', two[1]);
  }

  void reuse() {
    final card = pick(cards);
    rename(card, 'O${_names++}');
    newCard(card);
  }

  /// 公開中の版で操作して、いまの版で開く。戻り値: 何も言わずに間違えたら、その説明
  Future<String?> trip(List<void Function()> operations, {required bool noted}) async {
    m = toVersion1(jsonDecode(a.exportJson()) as Map<String, dynamic>);
    if (!noted) asOnlyVersion(1, m);
    for (var i = 4 + r.nextInt(5); i > 0; i--) {
      pick(operations)();
    }
    final balance = m['currentBalance'] as int;
    expect(balance, _start - paidTotal, reason: '物語そのものの確かめ');
    a = await fixedApp(_now);
    await a.importJson(jsonEncode(m));
    final json = a.exportJson(), at = _view(json);
    log.add('いまの版: $at');
    final again = await fixedApp(_now);
    await again.importJson(json);
    if (a.effectiveBalance != balance) return '残高が $balance から ${a.effectiveBalance} に変わった';
    if ('${_viewOf(again)}' != '${_viewOf(a)}') return '開き直すと変わる';
    final got = a.forecastMonths(count: 4).last.end;
    if (got > end) return '${got - end} 円が、引かれないまま消えた';
    final open = (at['unsureDraws'] as Map).keys.where((id) => !(at['handledDrawIds'] as List).contains(id));
    final asks = a.pendingDraws.any((d) => a.session.calc.pending.reflectionOf(d) == DrawReflection.maybeDrawn) || open.isNotEmpty;
    if (got == end) return null;
    asked++;
    return asks ? null : '${end - got} 円を、何も言わずにもう一度引く';
  }

  Map<String, dynamic> _view(String json) {
    final e = jsonDecode(json) as Map<String, dynamic>;
    return {for (final key in ['handledDrawIds', 'chargeLinks', 'unsureDraws', 'cardAliases', 'cardPaymentDays']) key: e[key]};
  }

  static List<Object> _viewOf(HouseholdHarness a) =>
      [a.effectiveBalance, for (final f in a.forecastMonths(count: 4)) f.end, for (final d in a.pendingDraws) '${d.label} ${d.amount} ${d.date}'];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // 件数と、知らせて聞くことのある件数の上限
  for (final (name, count, asks, noted, trips, operationsOf) in <(String, int, int, bool, int, List<void Function()> Function(_Story))>[
    ('名前を変える・まとめる・新しく作る', 150, 0, true, 1, (s) => [s.buy, () => s.handle(canSkip: false), () => s.handle(canSkip: false), s.newCard, s.merge, s.merge, () => s.rename(s.pick(s.cards), 'N${s._names++}')]),
    ('「残高はそのまま」も', 120, 6, true, 1, (s) => [s.buy, () => s.handle(canSkip: true), () => s.handle(canSkip: true), s.newCard, s.merge, () => s.rename(s.pick(s.cards), 'N${s._names++}')]),
    ('入れ替える・前の名前を使い回す', 120, 0, true, 1, (s) => [s.buy, () => s.handle(canSkip: false), () => s.handle(canSkip: false), s.swap, s.reuse, s.merge]),
    ('2 回行き来する', 80, 0, true, 2, (s) => [s.buy, () => s.handle(canSkip: false), s.newCard, s.merge, () => s.rename(s.pick(s.cards), 'N${s._names++}')]),
    ('控えが無い（公開中の版だけで使ってきた）', 120, 0, false, 1, (s) => [s.buy, () => s.handle(canSkip: false), () => s.handle(canSkip: false), s.newCard, s.merge, () => s.rename(s.pick(s.cards), 'N${s._names++}')]),
  ]) {
    test('$name: 買い物は、消えない・何も言わずに 2 回引かない', () async {
      final bad = <String>[];
      var asked = 0;
      for (var seed = 0; seed < count; seed++) {
        final s = _Story(seed);
        await s.begin();
        for (var t = 0; t < trips; t++) {
          final wrong = await s.trip(operationsOf(s), noted: noted);
          if (wrong == null) continue;
          bad.add('種 $seed: $wrong\n  ${s.log.join('\n  ')}');
          break;
        }
        asked += s.asked;
      }
      expect(bad, isEmpty, reason: '${bad.length} 件\n${bad.take(2).join('\n')}');
      expect(asked, lessThanOrEqualTo(asks), reason: '何でも聞けば合格、にしない');
    });
  }
}
