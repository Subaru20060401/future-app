// 💡 性質のテスト: 定期・ローンの支払い方（口座振替・手動・デビット・カード）を変える・消す・カードの支払い方を変える・確認待ちを処理する・
//   明細が先に／あとから届く、をどの順にしても、
//   ・済んだ回（引いた・入っていると確かめた・明細が届いた）は、どの支払い方の下でも、もう一度出ない
//   ・いまの残高は「入力した額 − 引いた額 − デビットの明細（確認待ちで処理した支払いのものを除く）」のまま
//   （2026-12-24。GPT 最終レビューの対応のあとの独立レビューで、支払い方を変えると済んだ回がもう一度引かれると分かった）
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
  _Run(this.seed) : r = Random(seed);
  final int seed;
  final Random r;
  late HouseholdHarness a;
  DateTime now = DateTime(2026, 10, 1, 9);
  int applied = 0;
  final mails = <_Mail>[];
  final log = <String>[];
  final done = <String>{}; // 済んだ回（定期は 's:ID:利用月'、ローンは 'l:ID:返済の月'）
  final waiting = <String, ({int amount, DateTime date})>{}; // デビットで処理して、明細がまだのもの（確認待ちの ID）
  final settledMails = <String>{}; // もう引いてある明細（処理した支払いのもの・処理した請求に入っていたもの）

  bool get xIsDebit => a.session.calc.billing.isDebitCard('X');

  static String _ym(DateTime m) => '${m.year}-${'${m.month}'.padLeft(2, '0')}';

  /// まだ引かれていない回と、まだ引かれていない明細（予想・確認待ちに出るもの）
  Set<String> openUses() {
    final c = a.session.calc, out = <String>{};
    for (var i = -6; i <= 1; i++) {
      final m = DateTime(now.year, now.month + i);
      for (final e in c.billing.subscriptionsFromAccountIn(m)) {
        if (!a.handledDrawIds.contains(subDrawId(e.subscription.id, m))) out.add('s:${e.subscription.id}:${_ym(m)}');
      }
      for (final e in c.forecast.accountLoanDrawsIn(m)) {
        if (!a.handledDrawIds.contains(loanDrawId(e.loan.id, m))) out.add('l:${e.loan.id}:${_ym(m)}');
      }
      for (final b in c.bills.of(m)) {
        if (c.bills.isHandled(b)) continue;
        for (final x in [...b.charges, ...b.subscriptions]) {
          out.add(x.ref.startsWith('l:') ? '${x.ref.substring(0, x.ref.lastIndexOf(':'))}:${_ym(m)}' : x.ref);
        }
      }
    }
    return out;
  }

  int get expected =>
      100000 - applied - (xIsDebit ? mails.where((m) => !settledMails.contains(m.sourceId)).fold(0, (s, m) => s + m.amount) : 0);

  void mail(int amount, DateTime date) {
    mails.add((cardName: 'X', amount: amount, date: date.add(const Duration(hours: 12)), source: PaymentSource.usage, sourceId: 'mail${mails.length}', note: ''));
    a.reconcilePayments(mails);
  }

  String anyMethod() => ['', kManualPayMethod, 'X', 'A', 'B'][r.nextInt(5)];

  void step() {
    now = now.add(Duration(days: 1 + r.nextInt(5)));
    a.store.debugBumpRevision();
    final subs = a.subscriptions.toList(), loan = a.loans.firstOrNull;
    switch (r.nextInt(10)) {
      case 0 || 1 || 2:
        final pending = a.pendingDraws;
        if (pending.isEmpty) return;
        final d = pending[r.nextInt(pending.length)];
        final c = a.session.calc, due = c.billing.debitDueOf(d.id);
        final uses = <String>{
          if (d.id.startsWith('sub:')) 's:${d.id.substring(4)}',
          if (d.id.startsWith('loan:')) 'l:${d.id.substring(5)}',
        };
        for (var i = -7; i <= 1; i++) {
          final m = DateTime(now.year, now.month + i);
          for (final b in c.bills.of(m).where((b) => b.id == d.id)) {
            for (final x in b.subscriptions) {
              uses.add(x.ref);
            }
            for (final x in b.charges) {
              if (x.ref.startsWith('l:')) uses.add('${x.ref.substring(0, x.ref.lastIndexOf(':'))}:${_ym(m)}');
              if (x.ref.startsWith('m:')) settledMails.add(x.ref.substring(2));
            }
          }
        }
        done.addAll(uses);
        final skip = r.nextInt(4) == 0, actual = d.amount + (r.nextInt(3) == 0 ? 100 : 0);
        skip ? a.skipDraw(d.id) : a.applyDraw(d.id, actual);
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
        for (final s in subs.where((s) => s.method == 'X')) {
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
          if (a.cardRepository.setCardType('X', type)) log.add('${now.month}/${now.day} X → ${type.name}');
        } else {
          final method = ['', 'A', 'B', 'X'][r.nextInt(xIsDebit ? 4 : 3)];
          a.updateLoan(loan.id, (l) => l.copyWith(method: method));
          log.add('${now.month}/${now.day} ローン → "$method"');
        }
      case 9:
        if (r.nextInt(4) > 0 || subs.isEmpty) return;
        final s = subs[r.nextInt(subs.length)];
        a.removeSubscription(s.id);
        log.add('定期 ${s.amount} を削除');
    }
  }

  @override
  String toString() => '種 $seed: ${log.join(' → ')}';
}

void main() {
  for (var from = 0; from < 200; from += 20) {
    test('支払い方を変えても・消しても、済んだ回をもう一度引かない（種 $from〜${from + 19}）', () async {
      for (var seed = from; seed < from + 20; seed++) {
        final x = _Run(seed);
        final a = x.a = await clockApp(() => x.now);
        a.updateBalance(100000);
        a.cardRepository.saveCard('X', closingDay: 31, paymentDay: 10, type: CardType.debit);
        a.setCardPaymentDay('A', 10);
        a.setCardPaymentDay('B', 26);
        a.setCardClosingDay('B', 15);
        for (final (amount, day) in [(980, 15), (1500, 1), (700, 27)]) {
          a.addSubscription(title: '定期$amount', amount: amount, payDay: day, method: x.anyMethod(), startMonth: DateTime(2026, 10));
        }
        a.addLoan(name: 'ローン', principal: 30000, totalCount: 6, startMonth: DateTime(2026, 10), payDay: 20, method: x.r.nextBool() ? '' : 'X');
        for (var i = 0; i < 40; i++) {
          x.step();
          a.store.debugBumpRevision();
          expect(x.done.intersection(x.openUses()), isEmpty, reason: '$x');
          expect(x.openUses().intersection({for (final id in x.settledMails) 'm:$id'}), isEmpty, reason: '$x');
          expect(a.effectiveBalance, x.expected, reason: '$x');
        }
      }
    });
  }
}
