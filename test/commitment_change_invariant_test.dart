// 💡 性質のテスト: 定期・ローン・分割の支払い方（口座振替・手動・デビット・カード）を変える・消す・確認待ちを処理する・取り消す・
//   カードの設定（支払い方・締め日・引落日・名前）を変える・2 枚をまとめる・残高を入れ直す・明細や確定が届く、をどの順にしても、
//   ・済んだ回（引いた・入っていると確かめた・明細が届いた）は、もう一度出ない
//   ・まだの利用は、引かれないまま消えない
//   ・取り消して戻るのは、そのとき引いた中身だけ
//   ・いまの残高は「入力した額 − 引いた額 − デビットの明細（処理した支払い・請求のものを除く）」のまま
//   （2026-12-24。GPT 最終レビューの対応のあとの独立レビューで、支払い方を変えると済んだ回がもう一度引かれると分かった。
//     そのあと全部の操作を混ぜて流し、カードの設定と組み合わせたときの 5 件を見つけた）
@Timeout(Duration(minutes: 5)) // 乱数の家計をたくさん計算する。遅い端末（Windows で並列など）では既定の 30 秒に収まらない
library;

import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/domain/models/models.dart';
import 'package:my_counter_app/domain/pending/draw_ids.dart';
import 'package:my_counter_app/domain/rules/card_type.dart';

import 'support/household_harness.dart';
import 'support/test_app.dart';

typedef _Mail = ({String cardName, int amount, DateTime date, PaymentSource source, String sourceId, String note});

class _Run {
  _Run(this.seed, {required this.kinds}) : r = Random(seed);
  final int seed, kinds; // kinds: 混ぜる操作の種類の数（前から）
  final Random r;
  late HouseholdHarness a;
  DateTime now = DateTime(2026, 10, 1, 9);
  int applied = 0;
  bool reload = false;
  final mails = <_Mail>[];
  final log = <String>[];
  final done = <String>{}; // 済んだ回（定期は 's:ID:利用月'、ローンは 'l:ID:返済の月'）
  final waiting = <String, ({int amount, DateTime date})>{}; // デビットで処理して、明細がまだのもの（確認待ちの ID）
  final settledMails = <String>{}; // もう引いてある明細（処理した支払いのもの・処理した請求に入っていたもの）

  final cur = {'X': 'X', 'A': 'A', 'B': 'B'}; // いまの名前（メールには、もとの名前で書いてある）
  int base = 100000, renamed = 0;
  DateTime entered = DateTime(2026, 10, 1, 9);
  bool get xIsDebit => a.session.calc.billing.isDebitCard(cur['X']!);
  final drawn = <String, Set<String>>{}; // 引いた履歴の行 → 中身
  final viaDebit = <String>{}; // そのうち、デビットで払う支払いとして処理したもの

  static String _ym(DateTime m) => '${m.year}-${'${m.month}'.padLeft(2, '0')}';

  static String _use(String ref, DateTime m) => ref.startsWith('l:') ? '${ref.substring(0, ref.lastIndexOf(':'))}:${_ym(m)}' : ref;

  /// 確定の額だけを引く月の中身
  Set<String> confirmedUses() {
    final c = a.session.calc;
    return {
      for (var i = -8; i <= 6; i++)
        for (final b in c.bills.of(DateTime(now.year, now.month + i)))
          if (b.isConfirmed) for (final x in [...b.charges, ...b.subscriptions]) _use(x.ref, b.month),
    };
  }

  /// まだ引かれていない回と、まだ引かれていない明細（予想・確認待ちに出るもの）
  Set<String> openUses() {
    final c = a.session.calc, out = <String>{};
    for (var i = -8; i <= 6; i++) {
      final m = DateTime(now.year, now.month + i);
      for (final l in a.loans) {
        final d = c.forecast.accountDownPaymentDateOf(l);
        if (d != null && d.year == m.year && d.month == m.month && !a.handledDrawIds.contains(downPaymentDrawId(l.id))) out.add('d:${l.id}');
      }
      for (final e in c.billing.subscriptionsFromAccountIn(m)) {
        if (!a.handledDrawIds.contains(subDrawId(e.subscription.id, m))) out.add('s:${e.subscription.id}:${_ym(m)}');
      }
      for (final e in c.forecast.accountLoanDrawsIn(m)) {
        if (!a.handledDrawIds.contains(loanDrawId(e.loan.id, m))) out.add('l:${e.loan.id}:${_ym(m)}');
      }
      for (final b in c.bills.of(m)) {
        if (c.bills.isHandled(b) || b.isConfirmed) continue;
        for (final x in [...b.charges, ...b.subscriptions]) {
          out.add(_use(x.ref, m));
        }
      }
    }
    return out;
  }

  /// 見比べる中身（取り消す前と後・書き出して読み込む前と後）
  String view() => [
        openUses(), a.effectiveBalance,
        for (final d in a.pendingDraws) '${d.id} ${d.amount}',
        for (final m in a.forecastMonths(count: 4)) m.end,
      ].join('\n');

  int get expected =>
      base - applied - (xIsDebit ? mails.where((m) => m.cardName == 'X' && m.source == PaymentSource.usage && m.date.isAfter(entered) && !settledMails.contains(m.sourceId)).fold(0, (s, m) => s + m.amount) : 0);

  void mail(int amount, DateTime date, {String card = 'X'}) {
    mails.add((cardName: card, amount: amount, date: date.add(const Duration(hours: 12)), source: PaymentSource.usage, sourceId: 'mail${mails.length}', note: ''));
    a.reconcilePayments(mails);
  }

  String anyMethod() => ['', kManualPayMethod, cur['X']!, cur['A']!, cur['B']!][r.nextInt(5)];

  void step() {
    now = now.add(Duration(days: 1 + r.nextInt(5)));
    a.store.debugBumpRevision();
    final subs = a.subscriptions.toList(), loan = a.loans.firstOrNull;
    switch (r.nextInt(kinds)) {
      case 0 || 1 || 2:
        final pending = a.pendingDraws;
        if (pending.isEmpty) return;
        final d = pending[r.nextInt(pending.length)];
        final c = a.session.calc, due = c.billing.debitDueOf(d.id);
        final rows = <String>{};
        final uses = <String>{
          if (d.id.startsWith('sub:')) 's:${d.id.substring(4)}',
          if (d.id.startsWith('loan:')) 'l:${d.id.substring(5)}',
          if (d.id.startsWith('down:')) 'd:${d.id.substring(5)}',
        };
        for (var i = -7; i <= 1; i++) {
          final m = DateTime(now.year, now.month + i);
          for (final b in c.bills.of(m).where((b) => b.id == d.id || b.rows.any((p) => 'bank:${p.id}' == d.id))) {
            for (final x in b.subscriptions) {
              uses.add(x.ref);
            }
            for (final x in b.charges) {
              if (x.ref.startsWith('m:')) {
                rows.add(x.ref.substring(2));
              } else {
                uses.add(_use(x.ref, m));
              }
            }
          }
        }
        final skip = r.nextInt(4) == 0, actual = d.amount + (r.nextInt(3) == 0 ? 100 : 0);
        if (!skip && r.nextInt(3) == 0) {
          // 引いて、すぐ取り消す
          final was = view();
          a.applyDraw(d.id, actual);
          a.undoBalanceEntry(a.balanceHistory.first.id);
          log.add('${now.month}/${now.day} ${d.label} $actual を処理して取り消す');
          expect(view(), was, reason: '$this');
        }
        done.addAll(uses);
        settledMails.addAll(rows);
        skip ? a.skipDraw(d.id) : a.applyDraw(d.id, actual);
        if (!skip) drawn[a.balanceHistory.first.id] = {...uses, for (final m in rows) 'm:$m'};
        if (!skip && due != null) viaDebit.add(a.balanceHistory.first.id);
        if (!skip) applied += actual;
        if (due != null) waiting[d.id] = (amount: skip ? d.amount : actual, date: due.date);
        log.add('${now.month}/${now.day} ${d.label} ${skip ? '入っている' : actual} を処理');
      case 3 || 4:
        // 処理した支払いの明細が、あとから届く
        if (waiting.isEmpty) return;
        final id = waiting.keys.elementAt(r.nextInt(waiting.length)), w = waiting.remove(id)!;
        if (!xIsDebit) return; // 請求のあるカードに変えたあとの通知は、新しい利用と区別できない
        settledMails.add('mail${mails.length}');
        mail(w.amount, w.date.add(Duration(days: r.nextInt(3) - 1)));
        log.add('$id の明細 ${w.amount}');
      case 5:
        // 処理する前に、明細が届く
        if (!xIsDebit) return;
        for (final s in subs.where((s) => s.method == cur['X'])) {
          final m = DateTime(now.year, now.month), key = 's:${s.id}:${_ym(m)}';
          final due = a.session.calc.billing.debitDueOf(subDrawId(s.id, m));
          if (due == null || due.date.isAfter(now) || done.contains(key) || !openUses().contains(key)) continue;
          mail(s.amount, due.date);
          done.add(key);
          log.add('$key の明細が先に届く');
          return;
        }
      case 6 || 7:
        if (subs.isEmpty) return;
        final s = subs[r.nextInt(subs.length)], method = anyMethod();
        a.setSubscriptionMethod(s.id, method);
        log.add('${now.month}/${now.day} 定期 ${s.amount} → "$method"');
      case 8:
        if (r.nextInt(3) > 0 || loan == null) {
          final type = xIsDebit ? CardType.credit : CardType.debit;
          // 間にプリペイドを挟んでも、直した結果は同じ
          if (kinds > 10 && r.nextInt(3) == 0 && a.cardRepository.setCardType(cur['X']!, CardType.prepaid)) log.add('X → prepaid');
          if (a.cardRepository.setCardType(cur['X']!, type)) log.add('${now.month}/${now.day} X → ${type.name}');
        } else {
          final method = ['', cur['A']!, cur['B']!, cur['X']!][r.nextInt(xIsDebit ? 4 : 3)];
          a.updateLoan(loan.id, (l) => l.copyWith(method: method));
          log.add('${now.month}/${now.day} ローン → "$method"');
        }
      case 9:
        if (r.nextInt(4) > 0 || subs.isEmpty) return;
        final s = subs[r.nextInt(subs.length)];
        a.removeSubscription(s.id);
        log.add('定期 ${s.amount} を削除');
      case 10:
        final k = ['A', 'B', 'X'][r.nextInt(3)], day = [5, 15, 25, 31][r.nextInt(4)];
        a.setCardClosingDay(cur[k]!, day);
        log.add('${now.month}/${now.day} $k 締め日 $day');
      case 11:
        final k = ['A', 'B', 'X'][r.nextInt(3)], day = [4, 10, 26, 27][r.nextInt(4)];
        a.setCardPaymentDay(cur[k]!, day);
        log.add('${now.month}/${now.day} $k 引落日 $day');
      case 12:
        final k = ['A', 'B', 'X'][r.nextInt(3)], to = '$k${renamed++}';
        final old = cur[k]!, e = a.renameOrMergeCard(old, to);
        log.add('$k → $to ${e == null}');
        if (e == null) cur.updateAll((_, v) => v == old ? to : v); // まとめた 2 枚は同じ名前
      case 16 || 17:
        final k = ['A', 'B', 'X'][r.nextInt(3)], amount = 2000 + r.nextInt(50) * 10;
        mail(amount, DateTime(now.year, now.month, now.day), card: k);
        log.add('${now.month}/${now.day} $k で $amount');
      case 18:
        final k = ['A', 'B', 'X'][r.nextInt(3)], to = ['A', 'B', 'X'][r.nextInt(3)];
        if (r.nextInt(3) > 0 || cur[k] == cur[to] || k == 'X' || to == 'X') return;
        final old = cur[k]!, e = a.renameOrMergeCard(old, cur[to]!);
        log.add('$k を $to にまとめる ${e == null}');
        if (e == null) cur.updateAll((_, v) => v == old ? cur[to]! : v);
      case 19:
        final list = a.installments.toList();
        if (list.isEmpty) return;
        final i = list[r.nextInt(list.length)], to = cur[['A', 'B'][r.nextInt(2)]]!;
        a.editInstallment(i.id, count: i.installmentCount, cardName: to);
        log.add('${now.month}/${now.day} 分割 ${i.name} → "$to"');
      case 20:
        if (subs.isEmpty) return;
        final s = subs[r.nextInt(subs.length)], end = r.nextBool() ? null : DateTime(now.year, now.month + r.nextInt(3) - 1);
        final method = r.nextBool() ? s.method : anyMethod();
        if (end != null && end.isBefore(s.startMonth!)) return;
        a.editSubscription(s.id, method: method, startMonth: s.startMonth, endMonth: end);
        log.add('${now.month}/${now.day} 定期 ${s.amount} → "$method" 〜$end');
      case 22:
        // 前に引いた請求・定期・返済を取り消す。戻るのは、そのとき引いた中身だけ（デビットで処理したものは、届いた明細の方で数え直すので別）
        final rows = [for (final e in a.balanceHistory) if (drawn.containsKey(e.id) && !viaDebit.contains(e.id)) e];
        if (rows.isEmpty) return;
        final e = rows[r.nextInt(rows.length)], was = openUses();
        if (xIsDebit && e.sourceKey!.startsWith('card:${cur['X']}:')) return; // 残高だけが戻る（review-handoff.md の限界）
        a.undoBalanceEntry(e.id);
        log.add('${now.month}/${now.day} ${e.label} ${e.amount} を取り消す');
        final back = openUses().difference(was);
        final contents = drawn.remove(e.id)!;
        expect(back.difference(contents), isEmpty, reason: '別に済んだものまで戻った $this');
        // いまは無い回（終了月を手前にした・消した定期）も、取り消したので、もう済んでいない（終了月を延ばすと、まだの回として戻る）
        final months = {for (final s in subs) 's:${s.id}': s.endMonth};
        done.removeWhere((u) {
          if (!contents.contains(u) || !u.startsWith('s:')) return false;
          final at = u.lastIndexOf(':'), sub = u.substring(0, at), end = months[sub];
          return !months.containsKey(sub) || end != null && u.substring(at + 1).compareTo(_ym(end)) > 0;
        });
        applied -= e.amount; // 残高を入れ直したあとでも、取り消した額は戻る
        done.removeAll(back);
        settledMails.removeAll([for (final u in back) if (u.startsWith('m:')) u.substring(2)]);
      case 21:
        if (loan == null) return;
        final to = ['', cur['A']!, cur['B']!, cur['X']!][r.nextInt(xIsDebit ? 4 : 3)];
        a.updateLoan(loan.id, (l) => l.copyWith(downPaymentMethod: to));
        log.add('${now.month}/${now.day} 頭金 → "$to"');
      case 13:
        log.add('書き出して読み込む');
        reload = true;
      case 14:
        if (r.nextInt(3) > 0) return;
        // 口座の残高を入れ直す（通帳の額 ＝ いまの残高とは限らない）
        base = 90000 + r.nextInt(5) * 1000;
        applied = 0;
        entered = now;
        a.updateBalance(base);
        log.add('${now.month}/${now.day} 残高を $base と入力');
      case 15:
        // カードの確定が届く
        for (final k in ['A', 'B']) {
          for (final b in a.session.calc.bills.ofCard(cur[k]!, DateTime(now.year, now.month))) {
            if (b.rows.isNotEmpty || a.session.calc.bills.isHandled(b) || b.total <= 0) continue;
            mails.add((cardName: k, amount: b.total, date: b.date, source: PaymentSource.bank, sourceId: 'mail${mails.length}', note: ''));
            a.reconcilePayments(mails);
            log.add('${now.month}/${now.day} $k の確定 ${b.total}@${b.date.month}/${b.date.day}');
            return;
          }
        }
    }
  }

  @override
  String toString() => '種 $seed: ${log.join(' → ')}';
}

Future<void> _check(int seed, {required int kinds}) async {
  final x = _Run(seed, kinds: kinds);
  final a = x.a = await clockApp(() => x.now);
  a.updateBalance(100000);
  a.cardRepository.saveCard('X', closingDay: 31, paymentDay: 10, type: CardType.debit);
  a.setCardPaymentDay('A', 10);
  a.setCardPaymentDay('B', 26);
  a.setCardClosingDay('B', 15);
  for (final (amount, day) in [(980, 15), (1500, 1), (700, 27)]) {
    a.addSubscription(title: '定期$amount', amount: amount, payDay: day, method: x.anyMethod(), startMonth: DateTime(2026, 10));
  }
  a.addLoan(
      name: 'ローン',
      principal: 30000,
      totalCount: 6,
      startMonth: DateTime(2026, 10),
      payDay: 20,
      method: x.r.nextBool() ? '' : 'X',
      downPayment: 3000,
      downPaymentDate: DateTime(2026, 10 + x.r.nextInt(3), 5 + x.r.nextInt(20)),
      downPaymentMethod: ['', 'X', 'A'][x.r.nextInt(3)]);
  a.addInstallment(name: '棚', totalAmount: 6300, count: 3, cardName: 'A', startDate: DateTime(2026, 10, 12));
  a.addInstallment(name: '机', totalAmount: 9300, count: 3, cardName: 'B', startDate: DateTime(2026, 11, 14));
  for (var i = 0; i < 40; i++) {
    x.step();
    a.store.debugBumpRevision();
    if (x.reload) {
      x.reload = false;
      final was = x.view();
      await a.importJson(a.exportJson());
      expect(x.view(), was, reason: '$x');
    }
    final open = x.openUses();
    expect(x.done.intersection(open), isEmpty, reason: 'もう一度出た $x');
    expect(open.intersection({for (final id in x.settledMails) 'm:$id'}), isEmpty, reason: 'もう一度出た $x');
    expect(a.effectiveBalance, x.expected, reason: '$x');
    final uses = {
      for (final m in x.mails)
        if (m.source == PaymentSource.usage && (m.cardName != 'X' || !x.xIsDebit) && !x.settledMails.contains(m.sourceId)) 'm:${m.sourceId}',
    };
    expect(uses.difference(open).difference(x.confirmedUses()), isEmpty, reason: '消えた $x');
  }
}

void main() {
  for (var from = 0; from < 200; from += 20) {
    test('支払い方を変えても・消しても、済んだ回をもう一度引かない（種 $from〜${from + 19}）', () async {
      for (var seed = from; seed < from + 20; seed++) {
        await _check(seed, kinds: 10);
      }
    });
  }

  for (var from = 0; from < 100; from += 10) {
    test('カードの設定・まとめ・取り消しなど、全部の操作を混ぜても同じ（種 $from〜${from + 9}）', () async {
      for (var seed = from; seed < from + 10; seed++) {
        await _check(seed, kinds: 23);
      }
    });
  }
}
