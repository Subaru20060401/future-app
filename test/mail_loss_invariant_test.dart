// 💡 性質のテスト: メールは、いつ・どれが・どの順になくなっても、戻っても、取得し直しても、
//   ① 取得し直すだけでは（並び順が変わっても）何も変わらない
//   ② なくなって、そのまま戻れば、なくなる前と同じ
//   ③ メールがなくなっても、いまの残高は変わらない（使ったお金・引いたお金は、メールを捨てても戻らない）
//   ④ もう残高に反映した明細のメールがなくなっても、見込み・確認待ちも変わらない
//   ⑤ 引いて取り消せば、引く前と同じ。引いても、月末の見込みは変わらない
//   ⑥ 明細を消して、ゴミ箱から戻せば、消す前と同じ。消した明細は、取得し直しても戻らない
//   ⑦ なくなっている間に引いて、戻ってから取り消しても、なくなる前と同じ
//   ⑧ なくなっている間に、前に引いたものを取り消しても、戻れば、なくさずに取り消したのと同じ
//   ⑨ なくなっている間に、支払い方・カードの設定・名前を変えても、戻れば、なくさずに変えたのと同じ
//   ⑩ 確定が、額の違う訂正の確定に替わるとき、1 回の取得で替わっても、なくなってから届いても、同じ
//   ⑪ 本人が明細を（引いたものも）消している間に変えても、ゴミ箱から戻せば、消さずに変えたのと同じ
//   これを、同じ日・同じ額の利用や確定・一部だけの反映・カードのまとめ・支払い方の変更・削除と復元を混ぜて、1 手ごとに確かめる
//   （2026-12-26。GPT 再レビュー R1〜R8 は、どれもこの性質のどれかを破っていた）
//   同じ種を、確定との差額（bill_differences.dart）を全期間で聞くようにして、確定は出ていた額と違う額を打って引くときもある形でも流す
//   （2027-01-01。なくなっている間に引いた別の請求を、戻ってきた確定に充てていた。種 80088）
@Timeout(Duration(minutes: 5)) // 乱数の家計をたくさん計算する。遅い端末（Windows で並列など）では既定の 30 秒に収まらない
library;

import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/domain/household/household_calc.dart';
import 'package:my_counter_app/domain/household/row_changes.dart' show keepsWithoutMail;
import 'package:my_counter_app/domain/pending/draw_ids.dart';
import 'package:my_counter_app/domain/pending/pending.dart' show PendingDraw;
import 'package:my_counter_app/domain/rules/card_type.dart';
import 'package:my_counter_app/domain/rules/difference_records.dart';

import 'support/household_harness.dart';
import 'support/test_app.dart';

typedef _Mail = ({String cardName, int amount, DateTime date, PaymentSource source, String sourceId, String note});

const _olive = '三井OLIVE', _amazon = 'Amazonマスター';

class _Run {
  _Run(this.seed, {this.isTyped = false}) : r = Random(seed), r2 = Random(seed + 1), r3 = Random(seed + 2);
  final int seed;
  final bool isTyped; // 確定は、出ていた額と違う額を打って引くことがある
  final Random r, r2, r3; // [r2]・[r3]: あとから足した性質の分（[r] を使うと、前に見つけた種の中身が変わる）
  late HouseholdHarness a;
  DateTime now = DateTime(2026, 11, 1, 9);
  final mails = <_Mail>[]; // 受信箱にあるメール
  final gone = <_Mail>[];
  final log = <String>[];
  int _count = 0;
  bool reload = false;
  DateTime entered = DateTime(2026, 11, 1); // 残高を書いた日

  /// [d] を引くときに打つ額（出ていた額か、600 円まで違う額。「実際は 0 円だった」種も）
  int typed(PendingDraw d) => switch (d) {
        _ when !isTyped => d.amount,
        _ when seed % 5 == 4 && d.amount % 3 == 0 && isBillDrawId(d.id) => 0,
        _ when d.id.startsWith('bank:') && d.amount > 700 => d.amount + (d.amount % 7 - 3) * 200,
        _ => d.amount,
      };

  T pick<T>(List<T> list, [Random? by]) => list[(by ?? r).nextInt(list.length)];
  Set<String> get cards => {'A', 'B', _olive, _amazon, 'X'};
  String nameOf(String c) => a.session.calc.billing.resolveCardName(c);

  void fetch(List<_Mail> list) {
    a.reconcilePayments(list, since: DateTime(2026, 10), mailReceivedAt: {for (final m in list) m.sourceId: m.date});
    a.store.debugBumpRevision();
  }

  /// 金額・確認待ち・明細（明細の ID は、まだの明細がなくなって戻ると変わる）
  List<String> view() => [
        '残高 ${a.effectiveBalance}',
        '月末 ${[for (final m in a.forecastMonths(count: 4)) m.end]}',
        ...[
          for (final d in a.pendingDraws) '確認待ち ${_named(d.id)} ${d.label} ${d.amount} ${d.date.month}/${d.date.day}',
          for (final p in a.payments)
            '明細 ${p.cardName} ${p.amount} ${p.paymentDate.month}/${p.paymentDate.day} ${_named(p.sourceId)}${p.infoOnly ? ' 記録のみ' : ''}',
        ]..sort(),
      ];

  // 中身がまったく同じメールは、どちらが残っても同じ
  String _named(String text) => text.replaceAllMapped(RegExp(r'\bm\d+'), (m) {
        final it = [...mails, ...gone].firstWhere((x) => x.sourceId == m[0]);
        return '[${nameOf(it.cardName)} ${it.amount} ${it.date} ${it.source.name}]';
      });

  /// 同じカード・同じ月の見込みの請求は、合わせて 1 件にする（いくつに分けて聞くかは、変えた順番で変わってもよい）
  static List<String> _byBill(List<String> view) {
    final sums = <String, int>{}, out = <String>[];
    for (final x in view) {
      final m = RegExp(r'^確認待ち (card:.*?:\d{4}-\d\d)(#\d+)? .* (\d+) \d+/\d+$').firstMatch(x);
      m == null ? out.add(x) : sums.update(m[1]!, (v) => v + int.parse(m[3]!), ifAbsent: () => int.parse(m[3]!));
    }
    return [...out, for (final e in sums.entries) '確認待ち ${e.key} ${e.value}'];
  }

  /// 同じカード・同じ日の確定が 2 通あるときは、合わせて 1 件にする（見込みで先に引いた分を、どちらの 1 通に充てるかは推定）
  static List<String> _byDraw(List<String> view) {
    final sums = <String, int>{}, out = <String>[];
    for (final x in view) {
      final m = RegExp(r'^確認待ち bank:\[(.*) \d+ (\S+ \S+) bank\](?:\+\d+)? .* (\d+) \d+/\d+$').firstMatch(x);
      m == null ? out.add(x) : sums.update('${m[1]} ${m[2]}', (v) => v + int.parse(m[3]!), ifAbsent: () => int.parse(m[3]!));
    }
    return [...out, for (final e in sums.entries) '確認待ち 確定 ${e.key} ${e.value}'];
  }

  void same(List<String> was, String what, {bool rows = true, List<String>? now}) {
    final all = view();
    now = _byDraw(now ?? (rows ? all : _money(all)));
    was = _byDraw(was);
    final extra = [...now], missing = [...rows ? was : was = _money(was)];
    was.forEach(extra.remove);
    now.forEach(missing.remove);
    expect((missing.join(' / '), extra.join(' / ')), ('', ''),
        reason: '$what\n前: ${was.where((x) => !x.startsWith('明細')).join(' / ')}\n後: ${now.where((x) => !x.startsWith('明細')).join(' / ')}\n$this');
  }

  static List<String> _money(List<String> view) => [for (final x in view) if (!x.startsWith('明細')) x];

  /// ③ の例外: デビットに直したカードに、まだ引いていない確定がある。その確定で数えていた利用は、確定がなくなると、デビットの利用として
  /// 残高から引く（見込みから残高に移るだけ）
  bool movesToBalance(_Mail m) => m.source == PaymentSource.bank && a.session.calc.billing.isDebitCard(nameOf(m.cardName));

  /// 確定の額が、どの請求も、中身とぴったり合っているか
  bool isClear() {
    final bills = a.session.calc.bills;
    return a.payments.every((p) {
      final bill = p.source == PaymentSource.bank ? null : bills.billOf(p);
      return bill == null || !bill.isConfirmed || bills.isExplained(bill);
    });
  }

  /// なくなっている間に変えたときと、なくさずに変えたときで、推定が違ってもしかたのないものではないか（⑧⑨ では除く）
  /// ・確定の額が合わない請求があるときの利用: どの利用が確定に入っているかが、なくなった利用の有る無しで変わりうる
  /// ・送り直しで 2 通ある、同じ確定: 一度なくなった方の覚え書きは、その方が戻ったときにだけ使う
  /// ・1 つの請求に 2 通の確定が来ていて、合計は合わないもの: 1 通がなくなって、残りの 1 通でちょうど合えば、中身はその 1 通で払ったとみなす
  bool isUnambiguous(_Mail m, {required bool clear}) {
    if (m.source != PaymentSource.bank) return clear;
    final c = a.session.calc, row = a.payments.where((p) => p.sourceId == m.sourceId).firstOrNull;
    final bill = row == null ? null : c.bills.of(c.billing.billMonthOf(row).month).where((b) => b.rows.any((p) => p.id == row.id)).firstOrNull;
    if (bill != null && bill.rows.length > 1 && !c.bills.isExplained(bill)) return false;
    return !mails.any((o) =>
        o.sourceId != m.sourceId && o.source == m.source && o.amount == m.amount && o.date == m.date && nameOf(o.cardName) == nameOf(m.cardName));
  }

  /// 試して、元に戻す
  void probe(void Function() body) {
    final was = a.store.copyState();
    body();
    a.store.replaceState(was);
    a.store.debugBumpRevision();
  }

  void check() {
    final was = view();
    probe(() {
      fetch([...mails]..shuffle(r));
      same(was, '① 取得し直した');
    });
    // もう残高に反映した明細
    final c = a.session.calc;
    final settled = {
      for (final p in a.payments)
        if (p.source == PaymentSource.bank
            // 0 円の確定は、何も処理していなければ、まだ（なくなれば、見込みを聞く）
            ? (p.amount != 0 || c.bills.recordedOf(p).isNotEmpty) && c.bills.settledPartOf(p) >= p.amount && !_mayCoverAmazon(c, p) && !_mayCoverDebits(c, p) && !_isMatchedAgain(c, p)
            : c.billing.isDebitUse(p) || (c.bills.billOf(p) != null && c.bills.isPaid(c.bills.billOf(p)!)))
          p.sourceId,
    };
    for (var i = 0; i < 2 && mails.isNotEmpty; i++) {
      final lost = {for (final m in mails) if (r.nextInt(3) == 0) m.sourceId};
      probe(() {
        fetch([for (final m in mails) if (!lost.contains(m.sourceId)) m]);
        if (!mails.any((m) => lost.contains(m.sourceId) && movesToBalance(m))) expect('残高 ${a.effectiveBalance}', was.first, reason: '③ $lost $this');
        fetch([...mails]..shuffle(r));
        same(was, '② $lost がなくなって戻った');
      });
      probe(() {
        fetch([for (final m in mails) if (!lost.contains(m.sourceId) || !settled.contains(m.sourceId)) m]);
        same(was, '④ ${lost.intersection(settled)} がなくなった', rows: false); // 見込みの方で処理した確定の明細は、残さない
      });
    }
    if (mails.isNotEmpty) {
      final lost = {for (final m in mails) if (r.nextInt(3) == 0) m.sourceId}, clear = isClear();
      probe(() {
        fetch([for (final m in mails) if (!lost.contains(m.sourceId)) m]);
        if (a.pendingDraws.isEmpty) return;
        final d = pick(a.pendingDraws);
        a.applyDraw(d.id, typed(d));
        fetch(mails);
        a.undoBalanceEntry(a.balanceHistory.first.id);
        same(was, '⑦ $lost がなくなっている間に ${d.id} を引いて、戻ってから取り消した');
      });
      final draws = [for (final e in a.balanceHistory) if (e.kind == BalanceEntryKind.draw && !e.recordOnly) e];
      if (draws.isNotEmpty) {
        lost.removeWhere((id) => !isUnambiguous(mails.firstWhere((m) => m.sourceId == id), clear: clear));
        final e = pick(draws);
        late List<String> undone;
        probe(() {
          a.undoBalanceEntry(e.id);
          fetch(mails);
          undone = view();
        });
        probe(() {
          fetch([for (final m in mails) if (!lost.contains(m.sourceId)) m]);
          a.undoBalanceEntry(e.id);
          fetch(mails);
          same(undone, '⑧ $lost がなくなっている間に ${e.label} ${e.amount}（${e.sourceKey}）を取り消した');
        });
      }
    }
    if (mails.isNotEmpty) {
      final clear = isClear();
      final lost = {for (final m in mails) if (r.nextInt(3) == 0 && isUnambiguous(m, clear: clear)) m.sourceId};
      final (what, change) = _change();
      late List<String> changed;
      late bool ok;
      probe(() {
        ok = change();
        fetch(mails);
        changed = view();
      });
      probe(() {
        fetch([for (final m in mails) if (!lost.contains(m.sourceId)) m]);
        if (change() != ok) return; // 先に処理してもらう請求があって、まとめられない
        fetch(mails);
        same(_byBill(changed), '⑨ $lost がなくなっている間に $what', now: _byBill(view()));
      });
    }
    final banks = [for (final m in mails) if (m.source == PaymentSource.bank) m];
    if (banks.isNotEmpty) {
      final clear = isClear(), m = banks[r2.nextInt(banks.length)];
      // 💡 ほかの確定はなくさない。その確定で数えた支払いが、額の合わない訂正の確定の月に戻ると、入っているかは分からない（§9-7）
      final lost = {m.sourceId, for (final o in mails) if (o.source != PaymentSource.bank && r2.nextInt(4) == 0) o.sourceId}
        ..removeWhere((id) => id != m.sourceId && !isUnambiguous(mails.firstWhere((o) => o.sourceId == id), clear: clear));
      final amount = m.amount + [-1000, -980, 500, 980, 1000, 1500][r2.nextInt(6)];
      // 💡 1 つの請求に 2 通来ていて、片方だけが額の違うものに替わると、どちらの額とも合わない。先になくなれば残りの 1 通の額で、替われば
      //   新しい合計で推定するので、順番で変わりうる。同じ月に請求が 2 件あるときも、どちらの確定になるかが変わりうる（§9-7）
      final row = a.payments.where((p) => p.sourceId == m.sourceId).firstOrNull;
      final isAlone = row == null ||
          !a.payments.any((p) => p.id != row.id && p.source == PaymentSource.bank && p.cardName == row.cardName && p.paymentDate == row.paymentDate) &&
              a.session.calc.bills.ofCard(row.cardName, a.session.calc.billing.billMonthOf(row).month).length == 1;
      if (isUnambiguous(m, clear: clear) && isAlone && amount > 0) {
        final left = [for (final o in mails) if (!lost.contains(o.sourceId)) o];
        final fixed = (cardName: m.cardName, amount: amount, date: m.date, source: m.source, sourceId: 'n1', note: '');
        late List<String> twice;
        probe(() {
          fetch(left);
          fetch([...left, fixed]);
          twice = view();
        });
        probe(() {
          fetch([...left, fixed]);
          same(_byBill(twice), '⑩ $lost がなくなって、${m.sourceId} の代わりに $amount が届いた', now: _byBill(view()));
        });
      }
    }
    if (a.payments.isNotEmpty) {
      final p = pick(a.payments);
      probe(() {
        a.removePayment(p.id);
        a.store.debugBumpRevision();
        final less = view();
        fetch([...mails]..shuffle(r));
        same(less, '⑥ ${p.cardName} ${p.amount} ${p.sourceId} を消して、取得し直した');
        a.restorePayment(p.id);
        same(was, '⑥ ${p.cardName} ${p.amount} ${p.sourceId} を消して、戻した');
      });
    }
    if (a.payments.isNotEmpty) {
      final p = pick(a.payments, r3), m = mails.where((m) => m.sourceId == p.sourceId).firstOrNull;
      if (m == null || isUnambiguous(m, clear: isClear())) {
        final (what, change) = _change(r3);
        late List<String> changed;
        late bool ok;
        probe(() {
          ok = change();
          changed = view();
        });
        final at = p.source == PaymentSource.bank ? null : a.session.calc.bills.billOf(p);
        probe(() {
          a.removePayment(p.id);
          // 💡 消しても、残りで確定の額とちょうど合う（同じ額の別の買い物がある）なら、そちらが入っていたとみなす（§9-7）
          final bills = a.session.calc.bills;
          if (at != null && bills.ofCard(at.card, at.month).any((b) => b.id == at.id && bills.isExplained(b))) return;
          if (change() != ok) return;
          a.restorePayment(a.trashedPayments.first.id);
          same(_byBill(changed), '⑪ ${p.cardName} ${p.amount} ${p.sourceId} を消している間に $what', now: _byBill(view()));
        });
      }
    }
    if (a.pendingDraws.isNotEmpty) {
      final d = pick(a.pendingDraws), isUnsure = a.session.calc.pending.isUnsureDifference(d);
      probe(() {
        a.applyDraw(d.id, d.amount);
        // 💡 残高を書いた日までの引き落とし・残高に入っているか分からない差額は、見込みに入れていない（確認待ちでは聞く）
        if (d.date.isAfter(entered) && !isUnsure) {
          expect('月末 ${[for (final m in a.forecastMonths(count: 4)) m.end]}', was[1], reason: '⑤ ${d.id} を引いた $this');
        }
        a.undoBalanceEntry(a.balanceHistory.first.id);
        same(was, '⑤ ${d.id} を引いて取り消した');
      });
    }
  }

  // 見込みの方で処理した三井住友の確定で、Amazonマスターの分も入っているか分からないもの。なくなったら、Amazonマスターの分は聞く
  static bool _mayCoverAmazon(HouseholdCalc c, Payment p) =>
      !keepsWithoutMail(c, p) &&
      c.bills.of(c.billing.billMonthOf(p).month).any((b) => c.billing.typeOf(b.card) == CardType.amazon && b.covered && !c.bills.isExplained(b));

  // 見込みで引いた額を充ててある、同じ請求の 2 通のうちの 1 通。差額を聞く確定なら、なくなると、引いた額を残りの 1 通に充て直す
  // （docs/bill-difference-proposal.md §4・§7。訂正の通知が、別のメールで届いたのかもしれない）
  bool _isMatchedAgain(HouseholdCalc c, Payment p) =>
      isTyped &&
      c.bills.recordedOf(p).keys.any((by) => parseCardBillId(by) != null) &&
      c.bills.of(c.billing.billMonthOf(p).month).any((b) => b.rows.length > 1 && b.rows.any((o) => o.id == p.id));

  // デビットに直したカードの、額の合わない確定で、見込みの方で処理したもの。入っているとみなしていた利用は、なくなると、デビットの利用として
  // 数える（§9-7）
  bool _mayCoverDebits(HouseholdCalc c, Payment p) =>
      !keepsWithoutMail(c, p) && c.billing.isDebitCard(p.cardName) && a.store.state.settledAt.containsValue(bankDrawId(p));

  /// 支払い方・カードの設定・名前を変える操作を 1 つ選ぶ。戻り値の bool: 変えられたか
  (String, bool Function()) _change([Random? by]) {
    final cards = {nameOf('A'), nameOf('B')}.toList(), card = pick(cards, by), type = a.session.calc.billing.typeOf(card);
    final method = pick(['', ...cards, _olive, _amazon, 'X'], by), sub = pick(a.subscriptions.toList(), by);
    final closing = pick([31, 15], by), pay = pick([10, 15], by), loan = a.loans.single;
    if (by != null && by.nextInt(4) == 0) {
      final one = nameOf(pick(['A', 'X'], by)), to = a.session.calc.billing.isDebitCard(one) ? CardType.credit : CardType.debit;
      return ('$one を ${to.name} に', () => a.cardRepository.setCardType(one, to));
    }
    return switch ((by ?? r).nextInt(6)) {
      0 || 1 => ('定期 ${sub.amount} を "$method" に', () => _done(() => a.setSubscriptionMethod(sub.id, method))),
      2 => ('$card の締め日 $closing・引落日 $pay', () => a.cardRepository.saveCard(card, closingDay: closing, paymentDay: pay, type: type)),
      3 when cards.length > 1 && a.session.calc.billing.typeOf(cards.first) == a.session.calc.billing.typeOf(cards.last) => ('${cards.first} を ${cards.last} にまとめる', () => a.renameOrMergeCard(cards.first, cards.last) == null),
      3 || 4 => ('$card を改名', () => a.renameOrMergeCard(card, '$card*') == null),
      _ => ('ローンを "$method" に', () => method == 'X' || _done(() => a.updateLoan(loan.id, (l) => l.copyWith(method: method)))),
    };
  }

  static bool _done(void Function() f) {
    f();
    return true;
  }

  void step() {
    now = now.add(Duration(days: r.nextInt(4), hours: r.nextInt(12)));
    a.store.debugBumpRevision();
    final today = DateTime(now.year, now.month, now.day), amount = pick([1000, 1000, 3000, 7000]);
    void arrive(String card, int amount, DateTime date, PaymentSource source) {
      mails.add((cardName: card, amount: amount, date: date, source: source, sourceId: 'm${_count++}', note: ''));
      fetch(mails);
      log.add('${now.month}/${now.day} メール $card $amount ${source.name}@${date.month}/${date.day}');
    }

    switch (r.nextInt(26)) {
      case 0 || 1 || 2:
        arrive(pick([...cards]), amount, today.add(Duration(hours: pick([12, 12, 13]))), PaymentSource.usage);
      case 3 || 4:
        final card = nameOf(pick([...cards]));
        a.addPayment(cardName: card, amount: amount, date: today);
        log.add('${now.month}/${now.day} 手入力 $card $amount');
      case 5 || 6 || 7:
        // 確定が届く（請求の額・少し違う額・同じ日の 2 通目。三井は、Amazon と合わせた額）
        final bills = [
          for (var i = -1; i <= 1; i++)
            for (final b in a.session.calc.bills.of(DateTime(now.year, now.month + i)))
              // 💡 Amazonマスターの引き落としは、三井住友の請求に含まれる（単独の確定は届かない）
              if (b.total > 0 && b.card != _amazon && (!b.isConfirmed || r.nextInt(6) == 0) && b.date.difference(now).inDays.abs() < 20) b,
        ];
        if (bills.isEmpty) return;
        final b = pick(bills);
        final both = b.card == _olive
            ? a.session.calc.bills.ofCard(_amazon, b.month).where((x) => !x.isConfirmed).fold(0, (s, x) => s + x.total)
            : 0;
        // もう見込みで引いた請求なら、引いた額のことも（引いたあとで別のカードに直した定期も入っている）
        final drawn = r.nextBool() ? a.session.calc.bills.drawnFor(b.id) : null;
        arrive(b.card, (drawn ?? b.total) + both + pick([0, 0, 0, 500]), b.date, PaymentSource.bank);
      case 8 || 9 || 10:
        if (a.pendingDraws.isEmpty) return;
        final d = pick(a.pendingDraws), skip = r.nextInt(4) == 0;
        skip ? a.skipDraw(d.id) : a.applyDraw(d.id, typed(d));
        log.add('${now.month}/${now.day} ${d.label} ${d.amount} ${skip ? '確認した' : '引いた'}');
      case 11:
        final list = [for (final e in a.balanceHistory) if (e.kind == BalanceEntryKind.draw) e];
        if (list.isEmpty) return;
        final e = pick(list);
        a.undoBalanceEntry(e.id);
        log.add('${now.month}/${now.day} ${e.label} ${e.amount} を取り消す');
      case 12:
        a.addWithdrawal(date: now, amount: 1000);
        log.add('ATM');
      case 13:
        if (mails.isEmpty) return;
        final m = pick(mails), was = a.effectiveBalance;
        mails.remove(m);
        gone.add(m);
        fetch(mails);
        log.add('${now.month}/${now.day} メール ${m.cardName} ${m.amount} ${m.sourceId} を捨てる');
        if (!movesToBalance(m)) expect(a.effectiveBalance, was, reason: '③ $this');
      case 14:
        if (gone.isEmpty) return;
        final m = gone.removeAt(r.nextInt(gone.length));
        mails.add(m);
        fetch(mails);
        log.add('${now.month}/${now.day} メール ${m.cardName} ${m.amount} ${m.sourceId} を戻す');
      case 15:
        if (r.nextInt(3) > 0) return;
        final from = nameOf('A'), to = nameOf('B');
        if (from == to) return;
        if (a.session.calc.billing.typeOf(from) != a.session.calc.billing.typeOf(to)) return; // 引かれ方の違うカードはまとめられない
        final e = a.renameOrMergeCard(from, to);
        log.add('${now.month}/${now.day} $from を $to にまとめる ${e == null}');
      case 16:
        if (r.nextInt(2) > 0) return;
        final card = nameOf(pick(['A', 'X'])), debit = a.session.calc.billing.isDebitCard(card), was = a.effectiveBalance;
        final ok = a.cardRepository.setCardType(card, debit ? CardType.credit : CardType.debit);
        log.add('${now.month}/${now.day} $card を ${debit ? 'クレジット' : 'デビット'}に $ok ${a.effectiveBalance - was}');
      case 17:
        final subs = a.subscriptions.toList();
        final s = pick(subs), method = pick(['', nameOf('A'), nameOf('B'), _olive, _amazon, 'X']);
        a.setSubscriptionMethod(s.id, method);
        log.add('${now.month}/${now.day} 定期 ${s.amount} → "$method"');
      case 18:
        if (a.payments.isEmpty) return;
        final p = pick(a.payments);
        a.removePayment(p.id);
        log.add('${now.month}/${now.day} ${p.cardName} ${p.amount} ${p.sourceId} を削除');
      case 19:
        if (a.trashedPayments.isEmpty) return;
        final p = pick(a.trashedPayments);
        a.restorePayment(p.id);
        log.add('${now.month}/${now.day} ${p.cardName} ${p.amount} ${p.sourceId} をゴミ箱から戻す');
      case 20:
        final loan = a.loans.single, day = DateTime(now.year, now.month, 26);
        if ((day.difference(now).inDays).abs() > 10 || mails.any((m) => m.cardName == 'ジャックス' && m.date == day)) return;
        arrive('ジャックス', loan.amountIn(DateTime(now.year, now.month - 1)) + pick([0, 0, 300]), day, PaymentSource.bank);
      case 21:
        reload = true;
        log.add('書き出して読み込む');
      case 22:
        if (r.nextInt(2) > 0) return;
        final from = nameOf(pick(['A', 'B', 'X'])), to = '$from+';
        a.renameOrMergeCard(from, to);
        log.add('${now.month}/${now.day} $from を $to に改名');
      case 23:
        if (r.nextInt(3) > 0) return;
        final card = nameOf(pick(['A', 'B'])), type = a.session.calc.billing.typeOf(card), closing = pick([31, 15]), pay = pick([10, 15]);
        a.cardRepository.saveCard(card, closingDay: closing, paymentDay: pay, type: type);
        log.add('${now.month}/${now.day} $card の締め日 $closing・引落日 $pay');
      case 24:
        final list = [for (final p in a.payments) if (p.source != PaymentSource.bank && !p.infoOnly && !a.session.calc.billing.isDebitUse(p)) p];
        if (list.isEmpty || r.nextInt(2) > 0) return;
        final p = pick(list);
        a.convertPaymentToInstallment(p.id, 3);
        log.add('${now.month}/${now.day} ${p.cardName} ${p.amount} ${p.sourceId} を 3 回払いに');
      case 25:
        if (r.nextInt(3) > 0) return;
        a.updateBalance(a.effectiveBalance);
        entered = today;
        log.add('${now.month}/${now.day} 残高を入力し直す');
    }
  }

  @override
  String toString() => '種 $seed${isTyped ? '（違う額も打つ）' : ''}: ${log.join(' → ')}';
}

Future<void> _check(int seed, {required bool isTyped}) async {
  final x = _Run(seed, isTyped: isTyped);
  final a = x.a = await clockApp(() => x.now);
  a.updateBalance(100000);
  a.cardRepository.saveCard('X', closingDay: 31, paymentDay: 10, type: CardType.debit);
  for (final (card, day) in [('A', 10), ('B', 10), (_olive, 26), (_amazon, 26)]) {
    a.setCardPaymentDay(card, day);
  }
  for (final (amount, day, method) in [(980, 15, 'A'), (1500, 1, _olive), (3000, 20, 'X')]) {
    a.addSubscription(title: '定期$amount', amount: amount, payDay: day, method: method, startMonth: DateTime(2026, 11));
  }
  a.addLoan(name: 'ローン', principal: 24000, totalCount: 12, startMonth: DateTime(2026, 11), payDay: 26);
  a.updateLoan(a.loans.single.id, (l) => l.copyWith(bankBillingNames: ['ジャックス']));
  for (var i = 0; i < 40; i++) {
    x.step();
    a.store.debugBumpRevision();
    if (x.reload) {
      x.reload = false;
      final was = x.view();
      await a.importJson(a.exportJson());
      x.same(was, '書き出して読み込んだ');
    }
    x.check();
  }
}

// 前に見つかった不具合の種（めったに重ならない条件なので、20 件の乱数だけでは通り過ぎる。変えたあとは、--dart-define=FROM・N で何百件か流す）
const _found = '60114,71000,80088,82037,93046,101060,110071,112093,130033,151079,152082,163056,400008,400015,510012,600107,600367,600400,700305,740234';

void main() {
  final since = differencesSince;
  tearDown(() => differencesSince = since);
  const from = int.fromEnvironment('FROM'), count = int.fromEnvironment('N', defaultValue: 20);
  const list = String.fromEnvironment('SEEDS', defaultValue: from == 0 ? _found : '');
  final seeds = [
    for (final s in list.split(',')) ?int.tryParse(s),
    for (var i = from; i < from + count; i++) i,
  ];
  for (var i = 0; i < seeds.length; i += 10) {
    final some = seeds.skip(i).take(10);
    for (final isTyped in [false, true]) {
      test('メールがなくなっても・戻っても・取得し直しても、金額は変わらない（種 ${some.first}〜${some.last}${isTyped ? '。差額を聞く・違う額も打つ' : ''}）', () async {
        if (isTyped) differencesSince = DateTime(2000);
        for (final seed in some) {
          await _check(seed, isTyped: isTyped);
        }
      });
    }
  }
}
