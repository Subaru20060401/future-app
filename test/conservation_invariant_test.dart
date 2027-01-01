// 💡 乱数: 操作をどの順番でしても、最後に全部の確定がそろって、確認待ちを全部引いて、多い分を全部残高に戻せば、**残高から引いた合計は、確定の合計と
//   1 円まで同じ**（2027-01-01。GPT 第 7 回レビューのあとの、独立した見直しで作ったもの）。どの額をどの確定に充てたかは見ず、お金の合計だけを見る。
//   少なければ、確定がどこからも引かれずに消えている。多ければ、同じ支払いを 2 回引いて、そのことも知らせていない。
//   操作: 引く（違う額・0 円も）・取り消す・確定が届く／訂正される／なくなる／戻る・確定を消す／戻す・多い分を戻す・定期のカードを直す・名前や支払い方を
//   変えて戻す・まとめる・公開中の版で保存し直す・履歴を 301 件増やす
//   種を変えて流す: FROM=1000 COUNT=500 MODE=pair,pairsubs flutter test test/conservation_invariant_test.dart
//   見つかる残りは docs/bill-difference-proposal.md §7（消した確定の額が、消えている間に変わるなど。どれも 1,000 回に 2〜3 回）
@Timeout(Duration(minutes: 8))
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/domain/pending/draw_ids.dart' show bankRowId;
import 'package:my_counter_app/domain/pending/pending.dart' show PendingQueue;
import 'package:my_counter_app/domain/rules/card_type.dart';
import 'package:my_counter_app/domain/rules/difference_records.dart';

import 'support/bill_story.dart';
import 'support/old_app.dart';

const _sub = 980; // 動画（定期）

/// [mode] に入っている言葉で、操作を足す: zero 0 円と打つ・typed 確定の残りも違う額で・subs 定期を動かす・pair 三井住友と Amazonマスター・
/// pub 公開中の版をはさむ・merge カードをまとめる
class _Story {
  _Story(this.seed, this.mode) : r = Random(seed);
  final int seed;
  final String mode;
  final Random r;
  final x = BillStory();
  final log = <String>[], bad = <String>[];
  final usage = <String, int>{}; // カード → 利用の額
  final bills = <String, ({String card, int amount})>{}; // 届いた確定
  final lost = <String>{}, trashed = <String>{}; // メールがなくなった・本人が消した確定
  var n = 0, ones = 0;
  String? saved, was; // 公開中の版で保存し直した中身と、その前の表示

  bool has(String word) => mode.contains(word);
  HouseholdHarness get a => x.a;
  PendingQueue get pending => a.session.calc.pending;
  T pick<T>(List<T> list) => list[r.nextInt(list.length)];
  bool noted(String id) => parseDifferenceNote(a.store.state.billDifferences['bank:$id']) != null;
  String get subCard => a.subscriptions.single.method;
  String view() => '残高 ${a.effectiveBalance} 月末 ${a.thisMonthBalance} 待ち ${[for (final d in a.pendingDraws) d.amount]..sort()} '
      '多い ${[for (final d in pending.overpaidDraws) d.amount]..sort()}';

  Future<void> start() async {
    final cards = has('pair') ? [olive, amazon, 'A'] : ['A', 'B', if (has('merge')) 'C'];
    await x.start(cards: [for (final c in cards) if (c != 'A' && c != 'B') c]);
    for (final c in cards) {
      x.usage('u$c', c, usage[c] = 2000 + r.nextInt(9000), nov(12));
    }
    if (has('subs')) x.sub('動画', _sub, has('pair') ? pick([olive, 'A']) : 'A');
  }

  /// カード [c] の確定に入る中身の合計（三井住友には Amazonマスターの分も）
  int contents(String c) =>
      usage[c]! + (has('subs') && subCard == c ? _sub : 0) + (has('pair') && c == olive ? contents(amazon) : 0);

  void arrive(String c, int amount) {
    final id = 'k${n++}';
    bills[id] = (card: c, amount: max(200, amount));
    x.bank(id, c, bills[id]!.amount);
    log.add('$c 確定 $id=${bills[id]!.amount}');
  }

  void correct(String id, int amount) {
    bills[id] = (card: bills[id]!.card, amount: max(200, amount));
    x.bank(id, bills[id]!.card, bills[id]!.amount);
    log.add('$id が ${bills[id]!.amount} に直る');
  }

  void comeBack(String id) {
    lost.remove(id);
    x.bank(id, bills[id]!.card, bills[id]!.amount);
    log.add('$id が戻る');
  }

  void restore(String id) {
    trashed.remove(id);
    a.restorePayment(a.trashedPayments.firstWhere((t) => t.sourceId == id).id);
    log.add('$id を戻す');
  }

  void rename(String from, String to) {
    bills.updateAll((_, b) => b.card == from ? (card: to, amount: b.amount) : b);
    log.add('$from → $to');
  }

  // 支払い方を間違えて、すぐ戻す。違う額を打っていなければ、見込みも確認待ちも変わらない
  void slip(String c, CardType wrong) {
    final type = a.session.calc.billing.typeOf(c);
    x.type(c, wrong);
    x.type(c, type);
    log.add('$c を ${wrong.name} にして戻す');
  }

  void step() {
    final due = a.pendingDraws, over = pending.overpaidDraws;
    final here = [for (final id in bills.keys) if (!lost.contains(id) && !trashed.contains(id)) id];
    switch (r.nextInt(has('pub') || has('merge') ? 22 : 18)) {
      case 18 || 19 when has('pub'):
        _saveInPublished();
      case 20 when has('pub'):
        for (var i = 0; i < 301; i++) {
          a.subtractFromBalance(1);
        }
        ones += 301;
        log.add('1 円を 301 件');
      case 21 when has('merge') && usage.length > 1:
        final [from, to, ...] = usage.keys.toList()..shuffle(r);
        bool hasBill(String c) => bills.values.any((b) => b.card == c);
        if (hasBill(from) != hasBill(to) || lost.isNotEmpty || trashed.isNotEmpty || a.renameOrMergeCard(from, to) != null) return;
        usage[to] = usage[to]! + usage.remove(from)!;
        rename(from, to);
      case 0 || 1 || 2 || 3 when due.isNotEmpty:
        final d = pick(due), row = bankRowId(d.id)?.substring('bank:'.length);
        var v = d.amount;
        if (d.id.startsWith('card:')) {
          v = pick([v, v, if (has('zero')) 0, max(1, v + r.nextInt(400) - 200)]);
        } else if (has('typed') && row != null && noted(row)) {
          v = pick([v, max(0, v + r.nextInt(3000) - 1500)]);
        }
        a.applyDraw(d.id, v);
        log.add('引く ${d.id} ${d.amount}→$v');
      case 4 || 5:
        final c = pick([for (final c in usage.keys) if (c != amazon) c]), count = bills.values.where((b) => b.card == c).length;
        final int total = contents(c) + (has('pair') ? r.nextInt(300) - 150 : pick<int>([0, 0, r.nextInt(300) - 150, r.nextInt(5000) - 1500]));
        if (count == 0 && r.nextInt(4) == 0) {
          arrive(c, total * 6 ~/ 10);
          arrive(c, total - total * 6 ~/ 10);
        } else if (count == 0) {
          arrive(c, total);
        } else if (count == 1 && r.nextInt(3) == 0) {
          arrive(c, 300 + r.nextInt(3000));
        }
      case 6 when here.isNotEmpty:
        final id = pick(here);
        if (noted(id)) correct(id, bills[id]!.amount + pick<int>([-1500, -300, 300, 1500]));
      case 7 || 8 when here.isNotEmpty:
        final id = pick(here);
        x.lose(id);
        if (a.payments.any((p) => p.sourceId == id)) return x.bank(id, bills[id]!.card, bills[id]!.amount); // 引いた確定は残る
        lost.add(id);
        log.add('$id がなくなる');
      case 9 || 10 when lost.isNotEmpty:
        comeBack(pick(lost.toList()));
      case 11 when here.isNotEmpty:
        final id = pick(here);
        x.delete(id);
        trashed.add(id);
        log.add('$id を消す');
      case 12 when trashed.isNotEmpty:
        restore(pick(trashed.toList()));
      case 13 when over.isNotEmpty:
        final d = pick(over);
        a.balanceRepository.returnOverpaid(d);
        log.add('多い ${d.amount} を戻す');
      case 14 || 15:
        final entries = [for (final e in a.balanceHistory) if (e.sourceKey != null) e];
        if (entries.isEmpty) return;
        final e = pick(entries);
        a.undoBalanceEntry(e.id);
        log.add('取り消す ${e.sourceKey} ${e.amount}');
      case 16 when has('subs'):
        final to = pick([for (final c in usage.keys) if (c != subCard) c]);
        x.method('動画', to);
        log.add('動画 → $to');
      case 17 when has('pair'):
        slip(pick([olive, amazon]), CardType.credit);
      case 17 when r.nextBool():
        final c = pick(usage.keys.toList()), to = 'N${n++}';
        a.renameOrMergeCard(c, to);
        usage[to] = usage.remove(c)!;
        rename(c, to);
      case 17:
        slip(pick(usage.keys.toList()), CardType.debit);
    }
    x.now = x.now.add(const Duration(minutes: 1));
  }

  void _saveInPublished() {
    final m = toVersion1(jsonDecode(a.exportJson()) as Map<String, dynamic>), rows = m['balanceHistory'] as List;
    var what = '公開中の版で保存し直す';
    was = view();
    if (rows.length > 300 && r.nextBool()) {
      rows.length = 300;
      what += '・古い行を消す';
    }
    final draws = [for (final e in rows) if (((e as Map)['sourceKey'] as String? ?? '').contains(':')) e];
    if (draws.isNotEmpty && r.nextInt(3) == 0) {
      final e = pick(draws);
      rows.remove(e);
      (m['handledDrawIds'] as List).remove(e['sourceKey']);
      m['currentBalance'] = (m['currentBalance'] as int) + (e['amount'] as int);
      what += '・取り消す ${e['sourceKey']} ${e['amount']}';
      was = null;
    }
    saved = jsonEncode(m);
    log.add(what);
  }

  Future<void> reopen() async {
    if (saved == null) return;
    await a.importJson(saved!);
    saved = null;
    x.fetch();
    if (was != null && view() != was) bad.add('保存し直しただけで変わった: $was → ${view()}');
  }

  void finish() {
    lost.toList().forEach(comeBack);
    trashed.toList().forEach(restore);
    for (final c in usage.keys) {
      if (c != amazon && !bills.values.any((b) => b.card == c)) arrive(c, contents(c));
    }
    // 違う額を打った残りは、出ていた額が済んだことになる。確定が変われば、引いた額で数え直す
    if (has('typed')) bills.keys.toList().where(noted).forEach((id) => correct(id, bills[id]!.amount + 7));
    log.add('〔${view()}〕');
    for (var i = 0; i < 20 && (a.pendingDraws.isNotEmpty || pending.overpaidDraws.isNotEmpty); i++) {
      final d = a.pendingDraws.firstOrNull;
      d == null ? a.balanceRepository.returnOverpaid(pending.overpaidDraws.first) : a.applyDraw(d.id, d.amount);
    }
    final total = bills.values.fold(0, (sum, b) => sum + b.amount), paid = 100000 - ones - a.effectiveBalance;
    // 動画は、確定に入っていない 1 件として別に引くことがある（打った額は 200 円まで違う）
    final beside = has('subs') ? _sub + 200 : 0;
    if (paid < total) bad.add('消えた ${total - paid}（確定の合計 $total、引いた $paid）');
    if (paid > total + beside) bad.add('多い ${paid - total}（確定の合計 $total、引いた $paid）');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final since = differencesSince;
  setUp(() => differencesSince = dec(1));
  tearDown(() => differencesSince = since);

  final env = Platform.environment, from = int.parse(env['FROM'] ?? '0'), count = int.parse(env['COUNT'] ?? '60');
  final modes = env['MODE']?.split(',') ??
      ['plain', 'zero', 'typed', 'subs', 'subszero', 'pair', 'pairsubs', 'pairtypedzero', 'pub', 'pubzero', 'mergezero'];
  for (final mode in modes) {
    test('引いた合計は、確定の合計と同じ（$mode・種 $from〜${from + count - 1}）', () async {
      final failed = <String>[];
      for (var seed = from; seed < from + count; seed++) {
        final s = _Story(seed, mode);
        await s.start();
        for (var i = 0; i < 10; i++) {
          s.step();
          await s.reopen();
        }
        s.finish();
        if (s.bad.isNotEmpty) failed.add('種 $seed ${s.usage}: ${s.bad.join(' / ')}\n    ${s.log.join(' → ')}');
      }
      expect(failed, isEmpty, reason: failed.join('\n'));
    });
  }
}
