// 💡 確定との差額を、乱数の操作で確かめる（docs/bill-difference-proposal.md）。
//   見込みで引く（打った額が違うことも）・確定が届く・直る・なくなる・戻る・消して別の確定が届く・差額を引く・多く引いた分を戻す・取り消す・
//   名前を変える・まとめる、をばらばらの順に行い、1 回ごとに次のことを見る:
//   ① 月末の見込み ＝ 見せている残高 − 確認待ち（残高に入っているか分からない差額を除く）
//   ② 最後に、確認待ちを全部引いて、多く引いた分を全部戻すと、残高 ＝ 最初の残高 − 実際に引かれる額（確定。無ければ引いた額か見込み）
//      … どの順番でも、二重に引かない・引き忘れない・戻しすぎない
//   ③ 書き出して読み直しても、同じ
//   ④ 画面に出す式は、差額の金額と一致する
//   ⑤ 引いたのを取り消しても、見込みは増えない
//   「残高に入っている」「そのまま」「残高の入力」を混ぜる種では、② は言えないので、① と ③ だけを見る
@Timeout(Duration(minutes: 4))
library;

import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/domain/pending/pending.dart' show PendingQueue;
import 'package:my_counter_app/domain/repositories/balance_repository.dart' show UndoOutcome;
import 'package:my_counter_app/domain/rules/difference_records.dart';

import 'support/bill_story.dart';

class _Story {
  _Story(this.seed, {required this.answers}) : r = Random(seed);

  final int seed;
  final bool answers; // 「残高に入っている」などの答えも混ぜる
  final Random r;
  final BillStory x = BillStory();
  final List<String> log = [];
  final Map<String, int> estimates = {}; // カード → 中身の合計
  final Map<String, List<String>> rows = {}; // カード → 届いた確定
  final Map<String, int> confirmed = {}; // 確定 → 額
  final Set<String> lost = {}; // いまはなくなっている確定
  final Set<String> replaced = {}; // 消した確定の代わりに届いた確定
  final Set<int> deleted = {}; // 消した確定の額（同じ日・同じ額のメールは、消したものとして取り込まない。別の確定も、同じ額なら送り直しとみる）
  final Set<String> merged = {}; // ほかのカードをまとめたカード（2 通に分かれて届くと、どの請求の分か決められない）
  var _next = 0;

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
    final amount = Iterable.generate(99, (i) => to + i).firstWhere((v) => !deleted.contains(v) && !confirmed.entries.any((e) => e.key != id && e.value == v));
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
        final d = pick(due), actual = d.id.startsWith('card:') && r.nextInt(3) == 0 ? d.amount + r.nextInt(500) - 250 : d.amount;
        expect(a.applyDraw(d.id, actual), isTrue);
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
        final d = pick(over);
        expect(a.balanceRepository.returnOverpaid(d), isTrue);
        log.add('戻す ${d.amount}');
      case 7 || 8 when a.balanceHistory.isNotEmpty:
        final e = pick(a.balanceHistory.toList()), end = a.thisMonthBalance, d = pending.differences;
        final extra = [for (final p in a.payments) if (d.noteOf(p) != null) max(0, d.paidOf(p) - p.amount)].fold(0, (s, v) => s + v);
        log.add('取り消す ${e.label} ${e.amount} ${a.balanceRepository.undoBalanceEntry(e.id) == UndoOutcome.returnedFirst ? '（断る）' : ''}');
        // ⑤ 引いたのを取り消した分は、また引かれるので見込みは増えない（増えてよいのは、多く引いていた分と、打った額の違い 250 円まで）
        if (_isCounted && (e.sourceKey?.startsWith('card:') ?? false)) expect(a.thisMonthBalance - end, lessThanOrEqualTo(extra + 250), reason: '⑤ $_at');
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
          if (a.renameOrMergeCard(from, to) != null) return;
          estimates[to] = estimates[to]! + estimates.remove(from)!;
          rows[to]!.addAll(rows.remove(from)!);
          merged.add(to);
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
        expect(a.balanceRepository.returnOverpaid(pending.overpaidDraws.first), isTrue, reason: _at);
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
    expect(a.effectiveBalance, want, reason: '② $_at');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final since = differencesSince;
  setUp(() => differencesSince = dec(1));
  tearDown(() => differencesSince = since);
  final from = int.parse(Platform.environment['FROM'] ?? '0'), count = int.parse(Platform.environment['COUNT'] ?? '120');

  for (final answers in [false, true]) {
    test('確定との差額（${answers ? '答えも混ぜる' : '全部を片付けると、実際に引かれる額だけ減る'}。種 $from〜${from + count - 1}）', () async {
      final bad = <String>[];
      for (var seed = from; seed < from + count; seed++) {
        final story = _Story(seed, answers: answers);
        try {
          await story.start();
          for (var i = 0; i < 14; i++) {
            story.step();
            await story.check();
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
