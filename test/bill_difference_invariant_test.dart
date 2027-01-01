// 💡 確定との差額を、乱数の操作で確かめる（docs/bill-difference-proposal.md）。
//   見込みで引く（打った額が違うことも）・確定が届く・直る・なくなる・戻る・消して別の確定が届く・差額を引く・多く引いた分を戻す・取り消す・
//   名前を変える・まとめる、をばらばらの順に行い、1 回ごとに次のことを見る:
//   ① 月末の見込み ＝ 見せている残高 − 確認待ち（残高に入っているか分からない差額を除く）
//   ② 最後に、確認待ちを全部引いて、多く引いた分を全部戻すと、残高 ＝ 最初の残高 − 実際に引かれる額（確定。無ければ引いた額か見込み）
//      … どの順番でも、二重に引かない・引き忘れない・戻しすぎない
//   ③ 書き出して読み直しても、同じ
//   ④ 画面に出す式は、差額の金額と一致する
//   ⑤ 引いたのを取り消しても、見込みは増えない
//   ⑥ 履歴が 300 件を超えても、公開中の版で開いて保存し直しても（300 件より古い行は、公開中の版が消す）、変わらない（GPT 第 7 回レビュー G1）
//   「残高に入っている」「そのまま」「残高の入力」を混ぜる種では、② は言えないので、① と ③ だけを見る
//   差額を、出ていた額と違う額で引く種（[_Story.typed]）では、② は「済んだと確かめた額との差」だけずれる。確かめたことが効いているのは、
//   そのときの確定のままの間だけ（確定が直った・もう 1 通が届いたら、引いた額で数え直す）
@Timeout(Duration(minutes: 4))
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/domain/pending/draw_ids.dart' show bankRowId;
import 'package:my_counter_app/domain/pending/pending.dart' show OverpaidDraw, PendingQueue;
import 'package:my_counter_app/domain/repositories/balance_repository.dart' show UndoOutcome;
import 'package:my_counter_app/domain/rules/difference_records.dart';

import 'support/bill_story.dart';
import 'support/old_app.dart';

class _Story {
  _Story(this.seed, {this.answers = false, this.typed = false}) : r = Random(seed), zero = Random(seed + 1);

  final int seed;
  final bool answers; // 「残高に入っている」などの答えも混ぜる
  final bool typed; // 差額も、出ていた額と違う額で引く。「実際は 0 円だった」も
  final Random r, zero;
  final BillStory x = BillStory();
  final List<String> log = [];
  final Map<String, int> estimates = {}; // カード → 中身の合計
  final Map<String, List<String>> rows = {}; // カード → 届いた確定
  final Map<String, int> confirmed = {}; // 確定 → 額
  final Set<String> lost = {}; // いまはなくなっている確定
  final Set<String> replaced = {}; // 消した確定の代わりに届いた確定
  final Set<int> deleted = {}; // 消した確定の額（同じ日・同じ額のメールは、消したものとして取り込まない。別の確定も、同じ額なら送り直しとみる）
  final Set<String> merged = {}; // ほかのカードをまとめたカード（2 通に分かれて届くと、どの請求の分か決められない）
  final List<_Typed> typings = []; // 差額を、出ていた額と違う額で引いた
  var _next = 0;

  // いま同じ請求に来ている確定（ID → 額）
  Map<String, int> _billOf(String id) {
    final bills = a.session.calc.bills, at = bills.idOfRow(x.row(id));
    return {for (final o in _here(_cardOf(id))) if (bills.idOfRow(x.row(o)) == at) o: confirmed[o]!};
  }

  // 打って引いたときに「済んだ」と確かめたことは、いまも言えるか: そのときに無かった確定が無く、額も同じ。取り消していない。あとで、引いた額で
  // 数え直した残りを引いていない・戻していない
  bool _isHeld(_Typed t) {
    final s = a.store.state;
    if (!confirmed.containsKey(t.row) || !s.balanceHistory.any((e) => e.id == t.entry)) return false;
    if (s.balanceHistory.any((e) => t.later.contains(e.id))) return false;
    return _billOf(t.row).entries.every((e) => t.rows[e.key] == e.value);
  }

  HouseholdHarness get a => x.a;
  PendingQueue get pending => a.session.calc.pending;
  T pick<T>(List<T> from) => from[r.nextInt(from.length)];
  bool get _isPair => estimates.containsKey(olive);

  Future<void> start() async {
    final pair = seed % 4 == 3; // 三井住友と Amazonマスター（1 通の確定にまとまる）
    await x.start(cards: pair ? [olive, amazon] : ['C']);
    for (final card in pair ? [olive, amazon] : ['A', 'B', 'C']) {
      final amount = 1000 * (3 + r.nextInt(20)) + r.nextInt(900);
      x.buy(card, amount, nov(12));
      estimates[card] = amount;
      rows[card] = [];
    }
  }

  List<String> _here(String card) => [for (final id in rows[card]!) if (!lost.contains(id)) id];
  String _cardOf(String id) => rows.keys.firstWhere((c) => rows[c]!.contains(id));

  void _put(String id, String card, int to) {
    // もう受け付けてある確定なら、消した確定と同じ額に直ってもよい（GPT 第 7 回レビュー G3）
    final isKnown = confirmed.containsKey(id) && a.payments.any((p) => p.sourceId == id);
    if (isKnown && deleted.isNotEmpty && r.nextInt(3) == 0) to = pick(deleted.toList());
    final amount = Iterable.generate(99, (i) => to + i)
        .firstWhere((v) => (isKnown || !deleted.contains(v)) && !confirmed.entries.any((e) => e.key != id && e.value == v));
    confirmed[id] = amount;
    x.bank(id, card, amount);
    log.add('$card の確定 $id=$amount');
  }

  // [card] の請求に来る、本当の額
  int _real(String card) {
    final sum = _isPair ? estimates.values.fold(0, (s, v) => s + v) : estimates[card]!;
    return sum + (_isPair ? r.nextInt(sum ~/ 25) - sum ~/ 50 : pick([0, 0, r.nextInt(300) - 150, r.nextInt(6000) - 2500]));
  }

  void step() {
    final due = a.pendingDraws, over = pending.overpaidDraws, all = [for (final id in confirmed.keys) if (!lost.contains(id)) id];
    switch (r.nextInt(answers ? 16 : 13)) {
      case 0 || 1 || 2 when due.isNotEmpty:
        final d = pick(due), row = bankRowId(d.id)?.substring('bank:'.length);
        final isTyped = typed && row != null && a.store.state.billDifferences.containsKey('bank:$row') && r.nextInt(3) > 0;
        final actual = typed && (isTyped || d.id.startsWith('card:')) && zero.nextInt(6) == 0
            ? 0
            : isTyped
            ? max(1, d.amount + r.nextInt(3000) - 1500)
            : d.id.startsWith('card:') && r.nextInt(3) == 0
                ? d.amount + r.nextInt(500) - 250
                : d.amount;
        final recounted = [for (final t in typings) if (t.row == row && !_isHeld(t)) t], rows = row == null ? null : _billOf(row);
        expect(a.applyDraw(d.id, actual), isTrue);
        final entry = a.balanceHistory.first.id; // 💡 取り消して引き直すと、確認待ちの ID は同じになる
        for (final t in recounted) {
          t.later.add(entry);
        }
        if (isTyped && actual != d.amount) typings.add(_Typed(row, entry, d.amount, actual, rows!));
        log.add('引く ${d.id} ${d.amount} → $actual');
      case 3 || 4:
        final card = _isPair ? olive : pick(estimates.keys.toList());
        if (_here(card).isNotEmpty) return;
        // まとめたカードに、引いた請求とまだの別の請求の両方があると、どちらの確定か決まらず、両方を聞く（設計 §7 の限界。もとからの決まり）
        final isMixed = a.store.state.handledDrawIds.any((id) => id.startsWith('card:$card:')) && due.any((d) => d.id.startsWith('card:$card:'));
        if (merged.contains(card) && isMixed) return;
        final real = _real(card), parts = !_isPair && !merged.contains(card) && r.nextInt(4) == 0 ? [real * 6 ~/ 10, real - real * 6 ~/ 10] : [real];
        for (final amount in parts) {
          final id = 'k${_next++}';
          rows[card]!.add(id);
          _put(id, card, amount);
        }
      case 5 when all.isNotEmpty && !_isPair:
        final id = pick(all), card = _cardOf(id);
        // 確定をそのまま引いたあとの訂正は、対象外（見込みで引いた分と対応させた確定だけ）
        if (a.store.state.handledDrawIds.contains('bank:$id') && !a.store.state.billDifferences.containsKey('bank:$id')) return;
        _put(id, card, max(100, confirmed[id]! + pick([-2000, -300, 300, 2000])));
      case 6 when over.isNotEmpty:
        _return(pick(over));
      case 7 || 8 when a.balanceHistory.any((e) => e.amount > 1):
        final e = pick([for (final e in a.balanceHistory) if (e.amount > 1) e]), end = a.thisMonthBalance, d = pending.differences;
        final extra = [for (final p in a.payments) if (d.noteOf(p) != null) max(0, d.paidOf(p) - p.amount)].fold(0, (s, v) => s + v);
        log.add('取り消す ${e.label} ${e.amount} ${a.balanceRepository.undoBalanceEntry(e.id) == UndoOutcome.returnedFirst ? '（断る）' : ''}');
        // ⑤ 引いたのを取り消した分は、また引かれるので見込みは増えない（増えてよいのは、多く引いていた分と、打った額の違い 250 円まで）
        final slack = 250 + typings.fold(0, (s, t) => s + (t.covers - t.drawn).abs());
        if (_isCounted && (e.sourceKey?.startsWith('card:') ?? false)) expect(a.thisMonthBalance - end, lessThanOrEqualTo(extra + slack), reason: '⑤ $_at');
      case 9 when all.isNotEmpty:
        // なくなって戻る（間に、確認待ちは処理しない）
        final id = pick(all), card = _cardOf(id), before = view();
        x.lose(id);
        x.bank(id, card, confirmed[id]!);
        log.add('$id がなくなって戻る');
        expect(view(), before, reason: _at);
      case 10 when !_isPair:
        final cards = estimates.keys.toList(), from = pick(cards);
        if (cards.length > 1 && r.nextBool()) {
          final to = pick(cards.where((c) => c != from).toList());
          if (_here(from).isEmpty != _here(to).isEmpty || rows[from]!.any(lost.contains) || rows[to]!.any(lost.contains)) return; // 片方だけ確定が来ていると、これから届く確定がどちらのものか決まらない
          final held = [for (final t in typings) if (_isHeld(t)) t];
          if (a.renameOrMergeCard(from, to) != null) return;
          estimates[to] = estimates[to]! + estimates.remove(from)!;
          rows[to]!.addAll(rows.remove(from)!);
          merged.add(to);
          // まとめただけで、確定が届いたわけではない
          for (final t in held) {
            t.rows.addAll(_billOf(t.row));
          }
          log.add('$from を $to にまとめる');
        } else {
          final to = 'N${_next++}';
          expect(a.renameOrMergeCard(from, to), isNull);
          estimates[to] = estimates.remove(from)!;
          rows[to] = rows.remove(from)!;
          if (merged.contains(from)) merged.add(to);
          log.add('$from を $to に変える');
        }
        // メールは前の名前のまま届く。取り込みが、いまの名前に読み替える
      case 11:
        // 確定がなくなる（引いてあれば、残る）・前になくなった確定が戻る。間に、ほかの操作が入る
        if (lost.isNotEmpty && r.nextBool()) {
          final id = pick(lost.toList());
          lost.remove(id);
          _put(id, _cardOf(id), confirmed[id]!);
        } else if (all.isNotEmpty) {
          final id = pick(all);
          if (merged.contains(_cardOf(id))) return; // どのカードの分の確定か、決められない
          x.lose(id);
          if (a.payments.any((p) => p.sourceId == id)) return x.bank(id, _cardOf(id), confirmed[id]!);
          lost.add(id);
          log.add('$id がなくなる');
        }
      case 12 when all.isNotEmpty:
        // 本人が消して、別の確定が届く
        final id = pick(all), card = _cardOf(id), next = 'k${_next++}';
        // 2 通のうち、見込みの分を引いていない 1 通をそのまま引いてあれば、対象外（引いた記録があると知らせるだけ。設計 §9）
        final paid = a.session.calc.bills.recordedOf(x.row(id)).keys, isDrawn = a.store.state.handledDrawIds.contains('bank:$id');
        if (merged.contains(card) || rows[card]!.length > 1 && isDrawn && !paid.any((by) => by.startsWith('card:'))) return;
        x.mails.remove(id);
        x.delete(id);
        rows[card]!.remove(id);
        deleted.add(confirmed.remove(id)!);
        log.add('$id を消す');
        rows[card]!.add(next);
        replaced.add(next);
        _put(next, card, max(100, _real(card)));
      case 13 when due.isNotEmpty:
        final d = pick(due);
        expect(a.balanceRepository.skipDraw(d), isTrue);
        log.add('残高に入っている ${d.id} ${d.amount}');
      case 14 when over.isNotEmpty:
        final d = pick(over);
        expect(a.balanceRepository.keepOverpaid(d), isTrue);
        log.add('そのまま ${d.amount}');
      case 15 when r.nextInt(3) == 0:
        x.now = x.now.add(const Duration(minutes: 1));
        final to = 1000 * (50 + r.nextInt(50));
        a.updateBalance(to);
        log.add('残高を入力 $to');
    }
    x.now = x.now.add(const Duration(minutes: 1));
  }

  // 多く引いた分を残高に戻す。💡 戻したあとは、その請求を、確かめた範囲ではなく引いた額で数える（設計 §7）
  void _return(OverpaidDraw d) {
    final back = [for (final t in typings) if (confirmed.containsKey(t.row) && _billOf(t.row).keys.any((id) => 'bank:$id' == d.rowId)) t];
    expect(a.balanceRepository.returnOverpaid(d), isTrue, reason: _at);
    for (final t in back) {
      t.later.add(a.balanceHistory.first.id);
    }
    log.add('戻す ${d.amount}');
  }

  bool get _isCounted => a.store.state.balanceEnteredAt!.isBefore(dec(10));

  String get _at => '種 $seed: ${log.join(' → ')}';

  String view() => '残高 ${a.effectiveBalance} 月末 ${a.thisMonthBalance} 待ち ${[for (final d in a.pendingDraws) d.amount]..sort()} '
      '多い ${[for (final d in pending.overpaidDraws) d.amount]..sort()}';

  Future<void> check() async {
    // 残高を入力した日より前に落ちた分は、見込みに入れない（確認待ちには残る。前からの決まり）
    final sure = [for (final d in a.pendingDraws) if (_isCounted && !pending.isUnsureDifference(d)) d.amount].fold(0, (s, v) => s + v);
    expect(a.thisMonthBalance, a.effectiveBalance - sure, reason: '① $_at');
    // ④ 画面に出す式（確定 − 引いた、引いた − 確定 − そのまま）は、いつも金額と一致する
    for (final d in pending.billDifferenceList) {
      expect(d.draw == null ? d.drawn - d.confirmed - d.kept : d.confirmed - d.paid, d.draw?.amount ?? d.overpaid!.amount, reason: '④ $d $_at');
    }
    final before = view();
    await a.importJson(a.exportJson());
    expect(view(), before, reason: '③ $_at');
  }

  // ⑥ 履歴に、ほかの記録が 300 件並ぶ（「記録だけ」の行なので、残高は変わらない）
  Future<void> flood() async {
    final before = view(), m = jsonDecode(a.exportJson()) as Map<String, dynamic>, rows = m['balanceHistory'] as List;
    BalanceEntry record(int n) => BalanceEntry(id: 'f$n', kind: BalanceEntryKind.values.last, at: x.now, label: '記録', amount: 1, balanceAfter: 0, recordOnly: true);
    rows.insertAll(0, [for (var n = 0; n < 300; n++) record(n).toJson()]);
    await a.importJson(jsonEncode(m));
    a.addDeposit(1);
    a.subtractFromBalance(1); // 古い行を片付けるのは、履歴に足したとき
    log.add('履歴が増える');
    expect(view(), before, reason: '⑥ $_at');
  }

  Future<void> throughPublished() async {
    final before = view(), m = toVersion1(jsonDecode(a.exportJson()) as Map<String, dynamic>), rows = m['balanceHistory'] as List;
    if (rows.length > 300) rows.length = 300;
    await a.importJson(jsonEncode(m));
    x.fetch();
    log.add('公開中の版で保存し直す');
    expect(view(), before, reason: '⑥ $_at');
  }

  // ② 全部を片付けたときの残高
  void settle() {
    // 消した確定で引いてあるカードは、代わりの確定が戻ったところで比べる（無いままだと、どのカードの分を引いたのか決められない）
    for (final id in {...lost}..retainAll(replaced)) {
      lost.remove(id);
      _put(id, _cardOf(id), confirmed[id]!);
    }
    for (var i = 0; i < 20 && (a.pendingDraws.isNotEmpty || pending.overpaidDraws.isNotEmpty); i++) {
      final end = a.thisMonthBalance;
      if (a.pendingDraws.firstOrNull case final d?) {
        expect(a.applyDraw(d.id, d.amount), isTrue, reason: _at);
        expect(a.thisMonthBalance, end, reason: '予想どおりに引いたのに、月末が変わった $_at');
      } else {
        _return(pending.overpaidDraws.first);
      }
    }
    var want = 100000;
    for (final card in estimates.keys) {
      if (_isPair && _here(olive).isNotEmpty && card == amazon) continue; // 三井の確定に入っている
      if (_here(card).isNotEmpty) {
        want -= _here(card).fold(0, (s, id) => s + confirmed[id]!);
      } else {
        final drawn = [for (final e in a.balanceHistory) if (e.sourceKey?.startsWith('card:$card:') ?? false) e.amount];
        final back = [
          for (final text in a.store.state.billDifferences.values)
            for (final by in parseDifferenceNote(text)?.returned.values ?? const <Map<String, int>>[])
              for (final e in by.entries) if (e.key.startsWith('card:$card:')) e.value,
        ];
        want -= drawn.isEmpty ? estimates[card]! : drawn.fold(0, (s, v) => s + v) - back.fold(0, (s, v) => s + v);
      }
    }
    want += typings.where(_isHeld).fold(0, (s, t) => s + t.covers - t.drawn);
    expect(a.effectiveBalance, want, reason: '② $_at');
  }
}

/// 差額（確定 [row] の残り [covers]）を、[drawn] 円と打って引いた。[rows]: そのときの、同じ請求の確定。[later]: あとで、引いた額で数え直した残りを引いた
class _Typed {
  _Typed(this.row, this.entry, this.covers, this.drawn, this.rows);
  final String row, entry; // entry: 履歴の行
  final int covers, drawn;
  final Map<String, int> rows;
  final Set<String> later = {};
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final since = differencesSince;
  setUp(() => differencesSince = dec(1));
  tearDown(() => differencesSince = since);
  final from = int.parse(Platform.environment['FROM'] ?? '0'), count = int.parse(Platform.environment['COUNT'] ?? '120');

  for (final (answers, typed) in [(false, false), (true, false), (false, true)]) {
    final what = answers ? '答えも混ぜる' : typed ? '違う額を打って引いても、確定が変わったら、引いた額で数え直す' : '全部を片付けると、実際に引かれる額だけ減る';
    test('確定との差額（$what。種 $from〜${from + count - 1}）', () async {
      final bad = <String>[];
      for (var seed = from; seed < from + count; seed++) {
        final story = _Story(seed, answers: answers, typed: typed);
        try {
          await story.start();
          for (var i = 0; i < 14; i++) {
            story.step();
            await story.check();
            if (seed % 5 == 1 && i == 5) await story.flood();
            if (seed % 3 == 1 && i == 8) await story.throughPublished();
          }
          if (!answers) story.settle();
        } on TestFailure catch (e) {
          bad.add('$e');
        }
      }
      expect(bad, isEmpty, reason: '${bad.length} 件\n${bad.take(4).join('\n')}');
    });
  }
}
