// 💡 終わりのある支払いだけの家計なら、1 年先の残高の見込みは「残高 − 使った額の合計」で決まる。処理・設定・支払い方の変更を何度しても、
//   変わらないこと（二重に数えても・数え忘れても、差が出る。どこで・いつ引くかには左右されない）。
//   2026-12-24 の独立レビューが使った見方。1 回ずつを追いかける commitment_change_invariant_test とは、別の向きから同じことを確かめる
@Timeout(Duration(minutes: 5))
library;

import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/domain/expense/card_bills.dart';
import 'package:my_counter_app/domain/rules/bill_link.dart';
import 'package:my_counter_app/domain/rules/billing_rules.dart';
import 'package:my_counter_app/domain/rules/card_type.dart';

import 'support/household_harness.dart';
import 'support/test_app.dart';

typedef _Mail = ({String cardName, int amount, DateTime date, PaymentSource source, String sourceId, String note});

const _changes = ['定期', 'ローン', '頭金', '分割', '改名'];

/// 1 つの家計に、操作を続けて行う
class _Run {
  _Run(this.seed, this.ops) : r = Random(seed);

  final int seed;
  final List<String> ops;
  final Random r;
  final List<String> log = [], cards = ['A', 'B', 'C'];
  final List<_Mail> mails = [];
  late final HouseholdHarness a;
  DateTime now = DateTime(2026, 10, 1, 9);
  var _names = 0, _mailIds = 0;
  final List<void Function()> backs = []; // なくした明細を戻す
  bool reload = false;

  int get far => a.forecastMonths(count: 14).last.end;
  T pick<T>(List<T> list) => list[r.nextInt(list.length)];
  BillingRules get rules => a.session.calc.billing;

  void _fetch() => a.reconcilePayments(mails);

  void _receive(String card, int amount, DateTime date, PaymentSource source) {
    mails.add((cardName: card, amount: amount, date: date, source: source, sourceId: 'm${_mailIds++}', note: ''));
    _fetch();
  }

  // 請求のあるカードの、確定の来ている・来ていない請求（前の月から次の月まで）
  List<CardBill> _bills({required bool confirmed}) => [
        for (final k in [-1, 0, 1])
          for (final b in a.session.calc.bills.of(DateTime(now.year, now.month + k)))
            if (b.isConfirmed == confirmed && b.part == 1 && rules.typeOf(b.card).hasBill) b,
      ];

  // その月の締めを過ぎていて、まだ確定の来ていない請求
  bool _isClosed(CardBill b) => !b.isConfirmed && now.isAfter(rules.cardClosingPeriodOf(b.card, b.month).end.add(const Duration(days: 1)));

  /// 1 つ進める。見込みが変わるはずの額（使った額）を返す
  int step() {
    now = now.add(Duration(days: 1 + r.nextInt(9)));
    a.store.debugBumpRevision();
    final op = pick(ops), card = pick(cards), pending = a.pendingDraws.toList();
    // 明細がなくなっている間は、見込みの額が本当の額と違うので、見込みでは引かない・確定も届かない
    if (backs.isNotEmpty) {
      if (const {'確定', '合わせた確定', '入っている', '分割にする', '送り直し', 'まとめる'}.contains(op)) return 0;
      pending.removeWhere((d) => d.id.startsWith('card:'));
    }
    void note(String text) => log.add('${now.month}/${now.day} $text');
    switch (op) {
      case '引く' when pending.isNotEmpty:
        final d = pick(pending);
        a.applyDraw(d.id, d.amount);
        note('引く ${d.label} ${d.amount}');
      case '入っている' when pending.isNotEmpty:
        final d = pick(pending);
        a.skipDraw(d.id);
        note('入っている ${d.label} ${d.amount}');
        return -d.amount;
      case '取り消し' when a.balanceHistory.isNotEmpty:
        final e = pick(a.balanceHistory.toList()); // 前に引いたものも
        a.undoBalanceEntry(e.id);
        note('取り消す ${e.label} ${e.amount}');
      case 'メール':
        // 確定が来たあとに、その請求の月の利用が届くことは無い（締め日を間違えて直したときだけ起きる。確定の方が正しい）
        final month = rules.payMonthOf(card, now);
        if (a.session.calc.bills.confirmingRowsOf(card, month, 1) != null || rules.typeOf(card) == CardType.amazon && a.session.calc.bills.isAccounted(card, month, 1)) return 0;
        final amount = 100 * (1 + r.nextInt(80)) + 7;
        _receive(card, amount, DateTime(now.year, now.month, now.day, 8), PaymentSource.usage);
        note('$card の利用 $amount');
        return amount;
      case '定期':
        final s = pick(a.subscriptions.toList()), to = pick(['', kManualPayMethod, ...cards]);
        a.setSubscriptionMethod(s.id, to);
        note('${s.title} → "$to"');
      case 'ローン' || '頭金':
        final to = r.nextInt(3) == 0 ? '' : card;
        if (to.isNotEmpty && !rules.typeOf(to).hasBill) return 0;
        a.updateLoan(a.loans.single.id, (l) => op == 'ローン' ? l.copyWith(method: to) : l.copyWith(downPaymentMethod: to));
        note('$op → "$to"');
      case '分割' when rules.typeOf(card).hasBill:
        a.commitmentRepository.editInstallment(a.installments.single.id, count: 3, cardName: card, interestFree: true);
        note('分割 → $card');
      case '改名':
        final to = '名${_names++}';
        if (a.renameOrMergeCard(card, to) == null) cards[cards.indexOf(card)] = to;
        note('$card の名前 → $to');
      case 'まとめる' when cards.length > 1:
        final to = pick(cards.where((c) => c != card).toList());
        if (!rules.canMerge(card, to) || a.renameOrMergeCard(card, to) != null) return 0;
        cards.remove(card);
        note('$card を $to にまとめる');
      case '締め日':
        final day = pick([5, 15, 20, 31]);
        // 三井住友と Amazonマスターは同じ請求なので、いっしょに変える
        final family = [for (final c in cards) if (const {CardType.smbc, CardType.amazon}.contains(rules.typeOf(c))) c];
        for (final c in family.contains(card) ? family : [card]) {
          a.setCardClosingDay(c, day);
        }
        note('$card の締め日 $day');
      case '引落日':
        final day = pick([4, 10, 26, 31]); // 31 日は、休みで次の月に落ちることがある
        a.setCardPaymentDay(card, day);
        note('$card の引落日 $day');
      case '支払い方':
        // 三井住友のカードがあれば、ほんとうは Amazonマスターだったカードも（三井住友が 2 枚になる直し方はしない。1 通に 2 枚分は届かない）
        final hasSmbc = cards.any((c) => c != card && rules.typeOf(c) == CardType.smbc);
        final to = pick([CardType.credit, CardType.debit, if (hasSmbc) CardType.amazon]);
        a.cardRepository.setCardType(card, to);
        note('$card → ${to.name}');
      case '確定':
        final bills = [
          for (final k in [0, 1])
            for (final b in a.session.calc.bills.of(DateTime(now.year, now.month + k)))
              if (_isClosed(b) && b.total > 0 && b.part == 1 && a.cardPaymentDays.containsKey(b.card)) b,
        ];
        if (bills.isEmpty) return 0;
        final b = pick(bills);
        if (mails.any((m) => m.cardName == b.card && m.source == PaymentSource.bank && m.date == b.date)) return 0;
        _receive(b.card, b.total, b.date, PaymentSource.bank);
        note('${b.card} の確定 ${b.total}@${b.date.month}/${b.date.day}');
      case '合わせた確定':
        // 三井住友のカードの 1 通に、Amazonマスターの分も入っている
        final smbc = cards.where((c) => rules.typeOf(c) == CardType.smbc).firstOrNull;
        if (smbc == null) return 0;
        for (final k in [0, 1]) {
          final month = DateTime(now.year, now.month + k), date = rules.cardDrawDateOf(smbc, month);
          final bills = [
            for (final b in a.session.calc.bills.of(month))
              if (const {CardType.smbc, CardType.amazon}.contains(rules.typeOf(b.card))) b,
          ];
          final total = bills.fold(0, (sum, b) => sum + b.total);
          if (total <= 0 || !bills.every(_isClosed)) continue;
          if (mails.any((m) => m.source == PaymentSource.bank && m.date == date)) continue;
          _receive(smbc, total, date, PaymentSource.bank);
          note('合わせた確定 $total@${date.month}/${date.day}');
          break;
        }
      case 'あとから':
        // 確定の来ている請求の月の利用を、手で足す（確定の額が正しいので、使った額は変わらない）
        final bills = _bills(confirmed: true);
        if (bills.isEmpty) return 0;
        final b = pick(bills), day = rules.cardClosingPeriodOf(b.card, b.month).start.add(Duration(days: r.nextInt(20)));
        final amount = 300 * (1 + r.nextInt(30)) + 21;
        a.addPayment(cardName: b.card, amount: amount, date: day);
        note('あとから ${b.card} $amount@${day.month}/${day.day}');
      case '分割にする':
        final bills = _bills(confirmed: false);
        final list = [
          for (final p in a.payments)
            if (p.source != PaymentSource.bank && p.amount % 3 == 0 && bills.any((b) => b.charges.any((c) => c.ref == paymentRef(p)))) p,
        ]..removeWhere((p) => a.session.calc.bills.isPaid(a.session.calc.bills.billOf(p)!));
        // 💡 次の月からもう確定の来ているカードでは、残りの回が、その確定に入っていたことになる
        if (list.isEmpty || a.payments.any((p) => p.source == PaymentSource.bank && p.paymentDate.isAfter(now))) return 0;
        final p = pick(list);
        a.setInterestRate(p.cardName, 0);
        a.convertPaymentToInstallment(p.id, 3);
        note('${p.cardName} ${p.amount} を 3 回に');
      case '送り直し':
        // まだ引いていない確定のメールが、同じ内容の別のメールに替わる（1 回の取得で・新しい方が先に届いて）
        final list = [
          for (final m in mails)
            if (m.source == PaymentSource.bank)
              if (a.payments.where((p) => p.sourceId == m.sourceId).firstOrNull case final p? when a.session.calc.bills.paymentsOf(p).isEmpty) (m, p),
        ]..removeWhere((x) => a.store.state.keptRows.contains(paymentRef(x.$2))); // 本人がゴミ箱から戻した明細は、メールがなくても残る
        if (list.isEmpty) return 0;
        final (m, p) = pick(list);
        final atOnce = r.nextBool();
        mails.add((cardName: m.cardName, amount: m.amount, date: m.date, source: m.source, sourceId: 'm${_mailIds++}', note: ''));
        if (!atOnce) _fetch();
        mails.remove(m);
        _fetch();
        expect(a.payments.any((o) => o.id == p.id), isTrue, reason: '同じ明細のまま $this');
        note('${m.cardName} ${m.amount} の送り直し${atOnce ? '（1 回の取得で）' : ''}');
      case 'なくす':
        final list = [
          for (final m in mails)
            if (a.payments.where((p) => p.sourceId == m.sourceId).firstOrNull case final p?) (m, p),
        ];
        if (list.isEmpty || backs.length > 1) return 0;
        final (m, p) = pick(list);
        final byHand = r.nextBool();
        if (byHand) {
          a.removePayment(p.id);
          backs.add(() => a.trashedPayments.any((t) => t.id == p.id) ? a.restorePayment(p.id) : null);
        } else {
          mails.remove(m);
          _fetch();
          backs.add(() {
            mails.add(m);
            _fetch();
          });
        }
        note('${m.cardName} ${m.amount} ${m.source.name} ${byHand ? 'を消す' : 'のメールを捨てる'}');
      case '戻す' when backs.isNotEmpty:
        final i = r.nextInt(backs.length);
        backs.removeAt(i)();
        note('${i + 1} 件目を戻す');
      case '読み直す':
        reload = true;
        note('書き出して読む');
    }
    return 0;
  }

  @override
  String toString() => '種 $seed: ${log.join(' → ')}';
}

/// [small]: ローン・分割の無い家計（1 件の利用の行き先が、はっきり出る）
Future<void> _check(int seed, List<String> ops, {bool smbc = false, bool small = false}) async {
  final x = _Run(seed, ops);
  final a = x.a = await clockApp(() => x.now);
  a.updateBalance(1000000);
  a.setCardPaymentDay('A', smbc ? 26 : 10);
  a.setCardPaymentDay('B', 26);
  a.setCardPaymentDay('C', 27);
  if (smbc) {
    a.cardRepository.setCardType('A', CardType.smbc);
    a.cardRepository.setCardType('B', CardType.amazon);
  } else {
    a.setCardClosingDay('B', 15);
  }
  String method() => x.pick(['', kManualPayMethod, ...x.cards]);
  a.addSubscription(title: '動画', amount: 1001, payDay: 15, method: method(), startMonth: DateTime(2026, 10), endMonth: DateTime(2026, 12));
  a.addSubscription(title: '音楽', amount: 2002, payDay: 28, method: method(), startMonth: DateTime(2026, 11), endMonth: DateTime(2027, 1));
  // 1,000,000 − 動画 3 回 − 音楽 3 回 −（ローン 4 回 − 頭金 − 分割）
  var expected = 1000000 - 3003 - 6006;
  if (!small) {
    _addLoans(a, x);
    expected -= 20020 + 30030 + 60060;
  }
  expect(x.far, expected, reason: '$x');
  for (var i = 0; i < 14; i++) {
    expected -= x.step();
    a.store.debugBumpRevision();
    if (x.reload) await a.importJson(a.exportJson());
    x.reload = false;
    if (x.backs.isEmpty) expect(x.far, expected, reason: '$x');
  }
  while (x.backs.isNotEmpty) {
    x.backs.removeLast()();
  }
  expect(x.far, expected, reason: '$x');
}

void _addLoans(HouseholdHarness a, _Run x) {
  a.addLoan(
      name: 'ローン',
      principal: 20020,
      totalCount: 4,
      startMonth: DateTime(2026, 10),
      payDay: 20,
      monthlyOverride: 5005,
      method: x.r.nextBool() ? '' : x.pick(x.cards),
      downPayment: 30030,
      downPaymentDate: DateTime(2026, 11, 18),
      downPaymentMethod: x.r.nextBool() ? '' : x.pick(x.cards));
  a.addInstallment(name: '机', totalAmount: 60060, count: 3, startDate: DateTime(2026, 10, 22), cardName: x.pick(x.cards));
}

void main() {
  void check(String title, List<String> ops, {bool smbc = false, bool small = false}) {
    for (var from = 0; from < 60; from += 20) {
      test('$title（種 $from〜${from + 19}）', () async {
        for (var seed = from; seed < from + 20; seed++) {
          await _check(seed, ops, smbc: smbc, small: small);
        }
      });
    }
  }

  check('確定が届いても、カードを変えても・まとめても、1 年先の見込みは変わらない',
      ['引く', '入っている', '取り消し', 'メール', '確定', 'まとめる', '締め日', '引落日', ..._changes]);
  check('三井住友と Amazonマスターを合わせた確定でも同じ', ['引く', '取り消し', 'メール', '合わせた確定', 'まとめる', '締め日', '支払い方', ..._changes], smbc: true);
  check('クレジットとデビットを行き来しても・取り消しても同じ', ['引く', '入っている', '取り消し', 'メール', '引落日', '支払い方', ..._changes]);

  // 3 回目の独立レビューが使った操作（2026-12-26）。確定が来たあとで、中身が増える・明細がなくなって戻る・送り直しの確定が届く
  const often = ['引く', '取り消し', 'メール', 'メール', '定期', '定期', 'あとから', '送り直し', 'なくす', '戻す', '分割にする', '改名', 'まとめる', '読み直す'];
  check('確定のあとで中身が増えても・明細がなくなって戻っても同じ', ['確定', '確定', ...often], small: true);
  check('確定のあとで引落日・支払い方を直しても同じ', ['確定', '確定', '引落日', '引落日', '支払い方', 'メール', 'メール', '引く', '取り消し', '定期'], small: true);
  check('三井住友と Amazonマスターを合わせた確定のあとで支払い方を直しても同じ', ['合わせた確定', '合わせた確定', '支払い方', '支払い方', 'メール', 'メール', '引く', '取り消し', '定期'],
      smbc: true, small: true);
  check('三井住友と Amazonマスターを合わせた確定のあとでも同じ', ['引く', '合わせた確定', '合わせた確定', ...often], smbc: true, small: true);
}
