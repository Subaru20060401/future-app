// 💡 口座のお金の出入りの Repository（Phase 4-6e）を AppState を通さずに試す。
//   画面の流れ・予想への効き方は test/double_draw_test.dart・deposit_test.dart・withdrawal_wallet_test.dart・
//   planned_expense_paid_test.dart・due_items_test.dart などが AppState を通して確かめている。
//   ここは取引の決まりと、移したときに壊しやすい所を見る:
//   ・確認待ちは二重に引かない（同じ ID は一度だけ。判定は取引の中）
//   ・残高を増減で動かす前にデビットを畳み込む／手で書いた残高では畳み込まない
//   ・以前は保存するメソッドを入れ子で呼んでいた操作（入金 → 実給料、取り消し）が 1 回の保存になる
//   ・取り込み中はどの変更も始める前に断り、何も変えない
//   金額は手計算（コメントの式から期待値を書く）。
import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/data/repositories/balance_repository_local.dart';
import 'package:my_counter_app/data/stores/household_store.dart';
import 'package:my_counter_app/domain/household/household_calc.dart';
import 'package:my_counter_app/domain/household/keys.dart';
import 'package:my_counter_app/domain/models/models.dart';
import 'package:my_counter_app/domain/pending/draw_ids.dart';
import 'package:my_counter_app/domain/repositories/balance_repository.dart';

import '../support/failing_prefs.dart';

final now = DateTime(2026, 12, 18, 10);

void main() {
  late HouseholdStore store;
  late BalanceRepositoryLocal repo;
  var n = 0;
  setUp(() async {
    await useCountingStore({});
    store = HouseholdStore(clock: () => now, onChanged: () {})..markLoaded();
    repo = BalanceRepositoryLocal(store, () => 'id${n++}');
    store.debugMutableState
      ..currentBalance = 100000
      ..balanceUpdatedAt = DateTime(2026, 12, 10, 9)
      ..balanceEnteredAt = DateTime(2026, 12, 10, 9);
  });

  HouseholdState s() => store.debugMutableState;

  // 画面が見せる確認待ち（2026-12-23 から、操作には見せた内容をそのまま渡す。いまの確認待ちに無いものは断る。GPT 再レビュー R2）
  List<PendingDraw> pending() => HouseholdCalc(store.state, now).pending.pendingDraws;
  PendingDraw draw(String label) => pending().singleWhere((d) => d.label.startsWith(label));
  const included = DrawReflection.maybeIncluded, notIncluded = DrawReflection.likelyNotIncluded;
  // 予定支出を 1 件置く。残高を入力したのは 12/10 なので、12/5 は「含まれている可能性」・12/12 は「まだ入っていない見込み」
  void plan(String id, String title, int amount, int day) =>
      s().plannedExpenses.add(PlannedExpense(id: id, title: title, amount: amount, date: DateTime(2026, 12, day)));

  group('確認待ちの引き落とし', () {
    test('引く: 同じ ID は一度だけ（2 回目は何もせず保存もしない）。予定支出なら払い済みにもする', () {
      plan('e1', '車検', 30000, 5);
      final id = plannedDrawId('e1', DateTime(2026, 12, 5));
      final seen = draw('車検');
      expect(seen.id, id);
      expect(repo.applyDraw(seen, reflection: included), isTrue);
      expect(repo.applyDraw(seen, reflection: included), isFalse);
      expect(s().currentBalance, 70000); // 100,000 − 30,000（1 回だけ）
      expect(s().balanceUpdatedAt, now);
      expect(s().balanceHistory.single.sourceKey, id);
      expect(s().balanceHistory.single.balanceAfter, 70000);
      expect(s().paidPlannedExpenseKeys, {plannedExpenseKey('e1', DateTime(2026, 12))});
      expect(store.revision, 1);
    });

    test('確認した: 残高は変えない。2 回目は false で保存しない。実際は 0 円だった引き落としは履歴に残さず処理済みにだけする', () {
      s().subscriptions.add(Subscription(id: 's1', title: '水道', amount: 990, payDay: 4, startMonth: DateTime(2026, 12)));
      plan('e1', '車検', 30000, 5);
      final sub = draw('水道');
      expect(sub.id, 'sub:s1:2026-12');
      expect(repo.skipDraw(sub), isTrue);
      expect(repo.skipDraw(sub), isFalse);
      expect(s().currentBalance, 100000);
      expect(store.revision, 1);
      expect(repo.applyDraw(sub, reflection: included), isFalse); // 確認済みは後から引けない
      final zero = draw('車検');
      expect(repo.applyDraw(zero, reflection: included, actual: 0), isTrue);
      expect(s().currentBalance, 100000);
      expect(s().balanceHistory, isEmpty);
      expect(s().handledDrawIds, contains(zero.id));
    });

    test('まとめて引く: 処理済みは飛ばし、引いた件数と金額を返す（1 回の保存）。1 件も無ければ保存しない', () {
      plan('a', 'A', 10000, 11);
      plan('b', 'B', 5000, 12);
      plan('c', 'C', 2500, 14);
      final seen = pending();
      expect(seen, hasLength(3));
      s().handledDrawIds.add(draw('A').id);
      final r = repo.applyDraws(seen, reflection: notIncluded);
      expect((r.count, r.amount), (2, 7500));
      expect(s().currentBalance, 92500); // 100,000 − 5,000 − 2,500
      expect(store.revision, 1);
      final again = repo.applyDraws(seen, reflection: notIncluded);
      expect((again.count, again.amount), (0, 0));
      expect(store.revision, 1);
    });

    test('予定支出の「払った」: 引くのは一度だけ。取り消すと残高・払い済み・処理済みが戻る', () {
      s().plannedExpenses.add(PlannedExpense(id: 'e1', title: '車検', amount: 80000, date: DateTime(2026, 12, 5)));
      final d = DateTime(2026, 12, 5);
      expect(repo.payPlannedExpense('e1', 80000, d, subtract: true), isTrue);
      expect(repo.payPlannedExpense('e1', 80000, d, subtract: true), isFalse);
      expect(s().currentBalance, 20000); // 100,000 − 80,000
      expect(s().balanceHistory.single.label, '車検（予定支出）');

      repo.unmarkPlannedExpensePaid('e1', d);
      expect(s().currentBalance, 100000);
      expect(s().balanceHistory, isEmpty);
      expect(s().paidPlannedExpenseKeys, isEmpty);
      expect(s().handledDrawIds, isEmpty);
      expect(repo.payPlannedExpense('無い', 80000, d, subtract: true), isFalse);
    });

    test('予定支出の「もう残高に入っている」: 残高は変えずに払い済みと処理済みにする。2 回目は false で保存しない', () {
      s().plannedExpenses.add(PlannedExpense(id: 'e1', title: '車検', amount: 80000, date: DateTime(2026, 12, 5)));
      final d = DateTime(2026, 12, 5);
      expect(repo.payPlannedExpense('e1', 80000, d, subtract: false), isTrue);
      expect(repo.payPlannedExpense('e1', 80000, d, subtract: false), isFalse);
      expect(s().currentBalance, 100000);
      expect(s().handledDrawIds, {plannedDrawId('e1', d)});
      expect(s().paidPlannedExpenseKeys, {plannedExpenseKey('e1', d)});
      expect(store.revision, 1);
      // 取り消し（引いていないので履歴は無い）→ 印だけ外す
      repo.unmarkPlannedExpensePaid('e1', d);
      expect(s().handledDrawIds, isEmpty);
      expect(s().paidPlannedExpenseKeys, isEmpty);
    });

    test('まとめて確認: 1 件ずつの「確認した」と同じ（予定支出は払い済みにもする）。何も変わらなければ保存しない', () {
      s().subscriptions.add(Subscription(id: 's1', title: '水道', amount: 990, payDay: 4, startMonth: DateTime(2026, 12)));
      plan('e1', '車検', 30000, 5);
      final seen = pending();
      expect(repo.skipDraws(seen), 2);
      expect(s().handledDrawIds, {'sub:s1:2026-12', plannedDrawId('e1', DateTime(2026, 12, 5))});
      expect(s().paidPlannedExpenseKeys, {plannedExpenseKey('e1', DateTime(2026, 12))});
      expect(s().currentBalance, 100000);
      expect(repo.skipDraws([]), 0);
      expect(repo.skipDraws(seen), 0);
      expect(store.revision, 1);
    });
  });

  group('デビットの畳み込み', () {
    Payment debit(String id, DateTime at, int amount) =>
        Payment(id: id, cardName: '三井住友デビット', amount: amount, paymentDate: at, source: PaymentSource.usage);

    test('残高を増減で動かす前に、基準日より後のデビットを一度だけ引く', () {
      s().payments.addAll([
        // 💡 基準日（12/10）より前の日は残高に入っている扱い。⚠️ 基準日の当日は「後」に数える（日の始まりと比べる）
        debit('before', DateTime(2026, 12, 9, 20), 7000),
        debit('after', DateTime(2026, 12, 12, 12), 3000),
      ]);
      repo.subtractFromBalance(1000);
      // 100,000 − 3,000（12/12 のデビット）− 1,000 ＝ 96,000
      expect(s().currentBalance, 96000);
      repo.subtractFromBalance(500);
      expect(s().currentBalance, 95500); // 同じデビットは二度と引かない
      repo.subtractFromBalance(0); // 0 円は何もしない
      expect(store.revision, 2);
    });

    test('手で書いた残高は畳み込まず「済み」とだけ記録する（これから使うぶんは対象外）', () {
      s().payments.addAll([
        debit('past', DateTime(2026, 12, 12, 12), 3000),
        debit('future', DateTime(2026, 12, 20, 12), 4000),
      ]);
      repo.updateBalance(50000);
      expect(s().currentBalance, 50000);
      expect((s().balanceUpdatedAt, s().balanceEnteredAt), (now, now));
      expect(s().foldedDebitKeys, {paymentDupKey('三井住友デビット', 3000, DateTime(2026, 12, 12, 12), PaymentSource.usage)});
      // 後で増減しても、済みにしたデビットは引かない
      s().payments.removeWhere((p) => p.id == 'future');
      repo.subtractFromBalance(1000);
      expect(s().currentBalance, 49000);
    });
  });

  group('ATM の引き出し・入出金の履歴', () {
    test('引き出し: 口座から引いて財布へ。履歴から取り消すと口座・財布・引き出しの記録が戻る', () {
      s().walletCash = 2000;
      repo.addWithdrawal(date: DateTime(2026, 12, 18), amount: 20000);
      expect((s().currentBalance, s().walletCash), (80000, 22000));
      final entry = s().balanceHistory.single;
      expect(entry.sourceKey, startsWith('atm:'));
      repo.undoBalanceEntry(entry.id);
      expect((s().currentBalance, s().walletCash), (100000, 2000));
      expect(s().withdrawals, isEmpty);
    });

    test('引き出しを消しても口座・財布・履歴が戻る。0 円の引き出しは動かさない', () {
      repo.addWithdrawal(date: DateTime(2026, 12, 18), amount: 20000);
      repo.removeWithdrawal(s().withdrawals.single.id);
      expect((s().currentBalance, s().walletCash), (100000, 0));
      expect(s().balanceHistory, isEmpty);
      repo.addWithdrawal(date: DateTime(2026, 12, 18), amount: 0);
      expect(s().withdrawals.single.movedToWallet, isFalse);
      repo.removeWithdrawal(s().withdrawals.single.id);
      expect((s().currentBalance, s().walletCash), (100000, 0));
      final rev = store.revision;
      repo.removeWithdrawal('無い');
      expect(store.revision, rev);
    });

    test('過去の記録: 残高は変えずに新しい順に差し込む。0 円以下は何もしない', () {
      repo.subtractFromBalance(1000); // 12/18 の記録
      repo.addPastBalanceEntry(kind: BalanceEntryKind.deposit, label: '給料', amount: 90000, at: DateTime(2026, 11, 25));
      repo.addPastBalanceEntry(kind: BalanceEntryKind.deposit, label: 'x', amount: 0, at: DateTime(2026, 11, 1));
      expect(s().balanceHistory.map((e) => e.label), ['手入力', '給料']);
      expect(s().currentBalance, 99000);
      expect(store.revision, 2);
    });

    test('過去の記録を取り消しても残高は動かない（記録だけ消す）', () {
      // 💡 2026-12-18 に見つけた不具合: 記録だけの行を取り消すと、反映していない額を打ち消して残高が動いていた
      //   （引き落とし 8,000 の記録を消すと 100,000 → 108,000）
      repo.addPastBalanceEntry(kind: BalanceEntryKind.draw, label: '家賃', amount: 8000, at: DateTime(2026, 11, 27));
      final e = s().balanceHistory.single;
      expect(e.recordOnly, isTrue);
      repo.undoBalanceEntry(e.id);
      expect(s().balanceHistory, isEmpty);
      expect(s().currentBalance, 100000);
      // 基準日も動かさない（残高を書き直していないので、二重計上のゲートを進めない）
      expect(s().balanceUpdatedAt, DateTime(2026, 12, 10, 9));
    });

    test('記録だけの印は書き出し・読み込みで保たれ、以前の行（印なし）は残高を動かす行のまま', () {
      repo.addPastBalanceEntry(kind: BalanceEntryKind.deposit, label: '給料', amount: 90000, at: DateTime(2026, 11, 25));
      final json = s().balanceHistory.single.toJson();
      expect(json['recordOnly'], isTrue);
      expect(BalanceEntry.fromJson(json).recordOnly, isTrue);
      // 以前の版の行には印が無い。推測で記録だけとは扱わない（どの操作で作ったか分からない）
      json.remove('recordOnly');
      expect(BalanceEntry.fromJson(json).recordOnly, isFalse);
      // 残高を動かした行は印を書かない（書き出しの形を変えない）
      repo.subtractFromBalance(1000);
      expect(s().balanceHistory.first.toJson().containsKey('recordOnly'), isFalse);
    });
  });

  group('入金・給料', () {
    setUp(() => store.debugMutableState.workplaces.add(Workplace(id: 'wp1', name: 'カフェ'))); // 翌月 25 日払い
    // シフトを入れていないので見込みは 0 円。受け取った額は actual（利用者の入力）で渡す
    SeenSalary salary(DateTime payDate) =>
        (workplaceId: 'wp1', payMonth: DateTime(payDate.year, payDate.month), payDate: payDate, amount: 0);

    test('給料の入金: 残高・労働月の実給料・受け取り済み・履歴を 1 回の保存で', () {
      repo.receiveSalary(salary(DateTime(2026, 12, 25)), actual: 150000);
      expect(s().currentBalance, 250000); // 100,000 ＋ 150,000
      expect(s().actualSalariesByWp, {workplaceSalaryKey(DateTime(2026, 11), 'wp1'): 150000}); // 12/25 払い＝11 月の労働
      expect(s().paidSalaryKeys, {salaryPaidKey('wp1', DateTime(2026, 12))});
      expect((s().balanceHistory.single.label, s().balanceHistory.single.workplaceId), ('カフェ', 'wp1'));
      expect(store.revision, 1);
    });

    test('給料 0 円は受け取り済みにだけする。履歴から取り消すと、その月の受け取り済みだけを外す', () {
      repo.receiveSalary(salary(DateTime(2026, 11, 25)));
      expect(s().currentBalance, 100000);
      repo.receiveSalary(salary(DateTime(2026, 12, 25)), actual: 150000);
      expect(s().paidSalaryKeys, hasLength(2));
      repo.undoBalanceEntry(s().balanceHistory.single.id);
      expect(s().currentBalance, 100000);
      // 💡 期待値を変えた（2026-12-23）: 以前はその勤務先の全部の月が外れ、受け取った 11 月の給料が確認待ちと予想に戻っていた
      expect(s().paidSalaryKeys, {salaryPaidKey('wp1', DateTime(2026, 11))});
    });

    test('入金通知: PayPay の出金の着金なら受け取り済みにする。取り消すと戻る', () {
      s().pendingDeposits.add(DepositNotice(sourceId: 'mail#1', date: DateTime(2026, 12, 17, 15)));
      // 💡 出金そのものも置く（2026-12-23 から、もう無い出金の着金としては受け取れない）
      s().paypayTransfers.add(PayPayTransfer(
          id: 'T1', amount: 12000, acceptedAt: DateTime(2026, 12, 15), scheduledDate: DateTime(2026, 12, 17), bank: '三井住友銀行'));
      repo.applyDepositNotice('mail#1', 12000, transferId: 'T1');
      expect(s().pendingDeposits, isEmpty);
      expect(s().handledDepositIds, {'mail#1'});
      expect(s().receivedTransfers, {'T1': 'mail#1'});
      expect(s().currentBalance, 112000);
      expect(s().balanceHistory.single.label, 'PayPayからの入金');
      expect(store.revision, 1);

      repo.undoBalanceEntry(s().balanceHistory.single.id);
      expect(s().currentBalance, 100000);
      expect(s().handledDepositIds, isEmpty);
      expect(s().receivedTransfers, isEmpty);
    });

    test('入金通知を足す: 空・処理済み・既にあるものは足さず、日付順に並べる。0 件なら保存しない', () {
      s().handledDepositIds.add('done');
      s().pendingDeposits.add(DepositNotice(sourceId: 'have', date: DateTime(2026, 12, 15)));
      final added = repo.addDepositNotices([
        (sourceId: '', date: DateTime(2026, 12, 1)),
        (sourceId: 'done', date: DateTime(2026, 12, 1)),
        (sourceId: 'have', date: DateTime(2026, 12, 1)),
        (sourceId: 'new', date: DateTime(2026, 12, 3)),
      ]);
      expect(added, 1);
      expect(s().pendingDeposits.map((d) => d.sourceId), ['new', 'have']);
      expect(repo.addDepositNotices([(sourceId: 'new', date: DateTime(2026, 12, 3))]), 0);
      expect(store.revision, 1);
    });

    test('PayPay の出金: 三井住友銀行だけ・同じ取引番号は 1 件・120 日より古いものは掃除。何も変わらなければ保存しない', () {
      PayPayTransfer t(String id, String bank, DateTime scheduled) =>
          PayPayTransfer(id: id, amount: 5000, acceptedAt: scheduled, scheduledDate: scheduled, bank: bank);
      s().paypayTransfers.add(t('old', '三井住友銀行', DateTime(2026, 8, 19))); // 12/18 の 120 日前＝8/20 より前
      s().receivedTransfers['old'] = 'mail#0';
      repo.addPayPayTransfers([
        t('A', '三井住友銀行', DateTime(2026, 12, 20)),
        t('A', '三井住友銀行', DateTime(2026, 12, 20)),
        t('B', 'ゆうちょ銀行', DateTime(2026, 12, 20)),
      ]);
      expect(s().paypayTransfers.map((e) => e.id), ['A']);
      expect(s().receivedTransfers, isEmpty);
      expect(store.revision, 1);
      repo.addPayPayTransfers([t('A', '三井住友銀行', DateTime(2026, 12, 20))]);
      expect(store.revision, 1);
    });

    test('予定入金: 受け取ったら残高に足して題名で履歴に残す。0 円は受け取り済みにだけする。消すと記録も消える', () {
      // 💡 毎月の入金にする（一度きりの予定に、別の月の回は無い。2026-12-23 から、無い回は受け取れない）
      repo.addPlannedIncome(title: '返金', amount: 3000, date: DateTime(2026, 12, 20), monthly: true);
      final id = s().plannedIncomes.single.id;
      // 💡 期待値を変えた（2026-12-23・GPT 再レビュー R2）: 以前は予定 3,000 円に 3,200 円を渡すと、そのまま 3,200 円を足していた。
      //   画面には実際の額を入れる欄が無く、違う額が渡るのは「変える前の額」だけなので、断る
      expect(repo.receivePlannedIncome(id, 3200, DateTime(2026, 12, 20)), isFalse);
      expect(s().currentBalance, 100000);
      expect(repo.receivePlannedIncome(id, 3000, DateTime(2026, 12, 20)), isTrue);
      expect(s().currentBalance, 103000); // 100,000 + 3,000
      expect(s().balanceHistory.single.label, '返金');
      repo.skipPlannedIncome(id, 3000, DateTime(2027, 1, 20));
      expect(s().receivedPlannedKeys, {plannedIncomeKey(id, DateTime(2026, 12)), plannedIncomeKey(id, DateTime(2027, 1))});
      repo.removePlannedIncome(id);
      expect(s().plannedIncomes, isEmpty);
      expect(s().receivedPlannedKeys, isEmpty);
    });
  });

  test('取り込み中はどの変更も始める前に断る（何も変えない）', () {
    s().plannedExpenses.add(PlannedExpense(id: 'e1', title: '車検', amount: 1, date: DateTime(2026, 12, 5)));
    s().plannedIncomes.add(PlannedIncome(id: 'i1', title: '返金', amount: 1, date: DateTime(2026, 12, 20)));
    s().withdrawals.add(Withdrawal(id: 'w1', date: now, amount: 1, movedToWallet: true));
    s().balanceHistory.add(BalanceEntry(id: 'h1', kind: BalanceEntryKind.draw, label: 'x', amount: 1, at: now, balanceAfter: 0));
    s().pendingDeposits.add(DepositNotice(sourceId: 'mail#1', date: now));
    final before = store.persistedValues();
    final d = pending().first;
    store.gate.acquire('取り込み');
    final calls = <String, Object? Function()>{
      'updateBalance': () => repo.updateBalance(1),
      'updateWalletCash': () => repo.updateWalletCash(1),
      'subtractFromBalance': () => repo.subtractFromBalance(1),
      'addWithdrawal': () => repo.addWithdrawal(date: now, amount: 1),
      'removeWithdrawal': () => repo.removeWithdrawal('w1'),
      'addPastBalanceEntry': () =>
          repo.addPastBalanceEntry(kind: BalanceEntryKind.deposit, label: 'x', amount: 1, at: now),
      'undoBalanceEntry': () => repo.undoBalanceEntry('h1'),
      'addDeposit': () => repo.addDeposit(1),
      'addDepositNotices': () => repo.addDepositNotices([(sourceId: 'n', date: now)]),
      'applyDepositNotice': () => repo.applyDepositNotice('mail#1', 1),
      'skipDepositNotice': () => repo.skipDepositNotice('mail#1'),
      'addPayPayTransfers': () => repo.addPayPayTransfers(const []),
      'applyDraw': () => repo.applyDraw(d, reflection: included),
      'skipDraw': () => repo.skipDraw(d),
      'applyDraws': () => repo.applyDraws([d], reflection: included),
      'skipDraws': () => repo.skipDraws([d]),
      'payPlannedExpense': () => repo.payPlannedExpense('e1', 1, DateTime(2026, 12, 5), subtract: true),
      'unmarkPlannedExpensePaid': () => repo.unmarkPlannedExpensePaid('e1', DateTime(2026, 12, 5)),
      'receiveSalary': () => repo.receiveSalary((workplaceId: 'wp1', payMonth: now, payDate: now, amount: 1)),
      'markSalaryIncluded': () => repo.markSalaryIncluded((workplaceId: 'wp1', payMonth: now, payDate: now, amount: 1)),
      'setActualSalaryOfWorkplace': () => repo.setActualSalaryOfWorkplace(now, 'wp1', 1),
      'addPlannedIncome': () => repo.addPlannedIncome(title: 'x', amount: 1, date: now),
      'updatePlannedIncome': () => repo.updatePlannedIncome('i1', amount: 2),
      'removePlannedIncome': () => repo.removePlannedIncome('i1'),
      'receivePlannedIncome': () => repo.receivePlannedIncome('i1', 1, now),
      'skipPlannedIncome': () => repo.skipPlannedIncome('i1', 1, now),
    };
    for (final c in calls.entries) {
      expect(c.value, throwsA(isA<DataLockedException>()), reason: c.key);
    }
    expect(store.persistedValues(), before);
    expect(store.revision, 0);
  });
}
