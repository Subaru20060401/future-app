// 💡 性質のテスト: デビットの利用がある間に、ATM・入金・カードの改名・2 枚の統合・メールとの置き換え・削除・復元・取り消し・再起動を
//   どの順にしても、いまの残高は「最後に入力した額 ＋ そのあとの出し入れ − そのあとのデビット」のまま。
//   残高にいつ反映したかで 1 円でも変わったら、二重に引いたか、引き忘れている（2026-12-24。GPT 最終レビューの F1・F5・F6・F7）。
//   💡 メールを捨てる・戻すでは、明細も残高も変わらない（使ったお金は、メールを捨てても戻らない）。
//     2026-12-26 までは「残高を動かしたあとなら引いたまま・動かす前なら残高に戻る」で、同じ利用の扱いが、間に ATM があったかで変わっていた。
//     手入力から置き換わったあとでメールを捨てると残高に戻り（再レビュー R1）、戻ってくると別の買い物が消えた（同 R6）
@Timeout(Duration(minutes: 5)) // 乱数の家計をたくさん計算する。遅い端末（Windows で並列など）では既定の 30 秒に収まらない
library;

import 'dart:math';

import 'package:flutter_test/flutter_test.dart';

import 'support/household_harness.dart';
import 'support/test_app.dart';

typedef _Mail = ({String cardName, int amount, DateTime date, PaymentSource source, String sourceId, String note});

class _Run {
  _Run(this.seed) : r = Random(seed);
  final int seed;
  final Random r;
  late HouseholdHarness a;
  DateTime now = DateTime(2026, 12, 1, 9);
  DateTime entered = DateTime(2026, 12, 1, 9);
  int entry = 100000, moved = 0;
  final mails = <_Mail>[];
  final log = <String>[];
  final gone = <_Mail>[]; // Gmail から捨てたメール

  bool _counted(DateTime d) {
    final day = DateTime(d.year, d.month, d.day);
    return d == day ? day.isAfter(DateTime(entered.year, entered.month, entered.day)) : !d.isBefore(entered);
  }

  /// 答え（実装の台帳を見ずに、明細だけから数える）
  int get expected {
    var debits = 0;
    for (final p in a.payments) {
      if (!p.cardName.contains('デビット') || p.infoOnly) continue;
      if (_counted(p.paymentDate)) debits += p.amount;
    }
    return entry + moved - debits;
  }

  // 明細の中身（作り直しても変わらないはずのもの）
  List<String> get rows => [for (final p in a.payments) '${p.id}|${p.cardName}|${p.amount}|${p.paymentDate}|${p.sourceId}|${p.infoOnly}']..sort();

  // 💡 変える前の名前は、使い回さない（同じ名前のメールは、前にまとめた先に入る決まり）
  int _names = 0;
  String newName() => '${_names++}番のデビット';
  Set<String> get cards => {for (final p in a.payments) p.cardName};

  Future<void> step() async {
    now = now.add(Duration(hours: r.nextInt(30), minutes: r.nextInt(60)));
    a.store.debugBumpRevision();
    final today = DateTime(now.year, now.month, now.day);
    final card = cards.isEmpty ? newName() : (cards.toList()..sort())[r.nextInt(cards.length)];
    final amount = [500, 500, 1000, 3000][r.nextInt(4)]; // 同じ額が重なるように
    switch (r.nextInt(14)) {
      case 0 || 1:
        a.addPayment(cardName: card, amount: amount, date: today, source: PaymentSource.manual);
        log.add('手入力 $card $amount');
      case 2 || 3:
        // 手で足してある利用のメールが届く（無ければ新しい利用）
        final manual = a.payments.where((p) => p.source == PaymentSource.manual).toList();
        final p = manual.isEmpty ? null : manual[r.nextInt(manual.length)];
        final day = p?.paymentDate ?? today;
        mails.add((
          cardName: p?.cardName ?? card, amount: p?.amount ?? amount,
          date: DateTime(day.year, day.month, day.day, r.nextInt(24), r.nextInt(3)),
          source: PaymentSource.usage, sourceId: 'mail-${mails.length + gone.length}', note: '',
        ));
        final before = [...a.payments];
        a.reconcilePayments(mails);
        final lost = [for (final p in before) if (!a.payments.any((x) => x.id == p.id)) p];
        final added = [for (final p in a.payments) if (!before.any((x) => x.id == p.id)) p];
        expect(lost.every((p) => p.source == PaymentSource.manual), isTrue, reason: '$this: 前からあるメールの明細は消えない');
        expect((lost.length <= 1, added.length <= 1), (true, true), reason: '$this: 1 通で入れ替わるのは 1 件まで');
        expect(lost.every((p) => added.single.amount == p.amount), isTrue, reason: '$this: 消えた手入力の代わりに、同じ額の明細が入る');
        log.add('メール ${mails.last.cardName} ${mails.last.amount}');
      case 4 || 5:
        a.addWithdrawal(date: now, amount: 2000);
        moved -= 2000;
        log.add('ATM');
      case 6:
        a.addDeposit(1500);
        moved += 1500;
        log.add('入金');
      case 7:
        final others = [...cards]..remove(card);
        final to = others.isEmpty || r.nextBool() ? newName() : others[r.nextInt(others.length)];
        expect(a.renameOrMergeCard(card, to), isNull);
        log.add('$card → $to');
      case 8:
        if (a.payments.isEmpty) return;
        final p = a.payments[r.nextInt(a.payments.length)];
        a.removePayment(p.id);
        log.add('削除 ${p.cardName} ${p.amount}');
      case 9:
        if (a.trashedPayments.isEmpty) return;
        a.restorePayment(a.trashedPayments.last.id);
        log.add('復元');
      case 10:
        final e = a.balanceHistory.firstOrNull;
        if (e == null) return;
        a.undoBalanceEntry(e.id);
        moved -= e.kind == BalanceEntryKind.deposit ? e.amount : -e.amount;
        log.add('取り消し ${e.label}');
      case 11:
        if (r.nextInt(3) > 0) return;
        entry = 50000 + r.nextInt(50000);
        a.updateBalance(entry);
        moved = 0;
        entered = now;
        log.add('残高を入力 $entry');
      case 12:
        // メールを捨てる。⚠️ カード・額・時刻が同じ利用がほかにあるものは、どちらが残ったのか見分けられないので選ばない
        final rows = {for (final p in a.payments) p.sourceId};
        String key(_Mail m) => '${m.amount} ${m.date}';
        final all = [...mails, ...gone].map(key).toList();
        final some = [
          for (final m in mails)
            if (rows.contains(m.sourceId) && m.date.hour > 0 && all.where((k) => k == key(m)).length == 1) m,
        ];
        if (some.isEmpty) return;
        final m = some[r.nextInt(some.length)];
        mails.remove(m);
        gone.add(m);
        final before = rows;
        a.reconcilePayments(mails);
        log.add('メールを捨てる ${m.cardName} ${m.amount}');
        expect(rows, before, reason: '$this');
      case 13:
        if (gone.isEmpty) return;
        final m = gone.removeAt(r.nextInt(gone.length));
        mails.add(m);
        final before = rows;
        a.reconcilePayments(mails);
        log.add('メールを戻す ${m.cardName} ${m.amount}');
        expect(rows, before, reason: '$this');
    }
  }

  @override
  String toString() => '種 $seed: ${log.join(' → ')}';
}

void main() {
  for (var from = 0; from < 200; from += 20) {
    test('デビットの反映は、どの順に操作しても残高を変えない（種 $from〜${from + 19}）', () async {
      for (var seed = from; seed < from + 20; seed++) {
        final x = _Run(seed);
        x.a = await clockApp(() => x.now);
        x.a.updateBalance(x.entry);
        for (var i = 0; i < 40; i++) {
          await x.step();
          x.a.store.debugBumpRevision();
          expect(x.a.effectiveBalance, x.expected, reason: '$x');
        }
        final again = await fixedApp(x.now);
        await again.importJson(x.a.exportJson());
        expect(again.effectiveBalance, x.expected, reason: '$x → 別の端末');
      }
    });
  }
}
