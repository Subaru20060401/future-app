// 💡 入出金の履歴の ViewModel（Phase 5-3b）。期待値は手で計算した額。今日＝2026-12-18 10:00
//   ・残高 100,000 を入力 → 入金 30,000（残高 130,000）→ 過去の引き落とし 8,000 を記録だけ追加（残高はそのまま）
//   ・デビットの利用 1,200（12/2。残高を入力する前なので、残高に含まれている）は明細から作る行
import 'package:flutter_test/flutter_test.dart';
import '../../support/household_harness.dart';
import 'package:my_counter_app/ui/features/balance_history/view_models/balance_history_view_model.dart';

import '../../support/test_app.dart';

void main() {
  Future<HouseholdHarness> build() async {
    final app = await fixedApp(kTestNow);
    app.payments.add(usage('Aデビット', 1200, DateTime(2026, 12, 2, 12), note: 'パン'));
    app.updateBalance(100000);
    app.balanceRepository.addDeposit(30000, label: 'お祝い');
    app.balanceRepository.addPastBalanceEntry(
        kind: BalanceEntryKind.draw, label: 'カードB', amount: 8000, at: DateTime(2026, 12, 1));
    return app;
  }

  test('新しい順に並べ、合計は入金・引き落としごと', () async {
    final app = await build();
    final c = containerFor(app);
    addTearDown(c.dispose);
    final s = c.read(balanceHistoryViewModelProvider);
    expect([for (final r in s.rows) r.label], ['お祝い', 'Aデビット（パン）', 'カードB']);
    expect(s.depositTotal, 30000);
    expect(s.drawTotal, 9200); // 1,200 ＋ 8,000
    expect(s.currentBalance, 130000); // 100,000 ＋ 30,000（記録だけの 8,000 は動かさない）
    final (deposit, debit, record) = (s.rows[0], s.rows[1], s.rows[2]);
    expect((deposit.isDeposit, deposit.balanceAfter, deposit.recordOnly, deposit.isDebit), (true, 130000, false, false));
    expect((debit.isDebit, debit.balanceAfter), (true, null)); // 明細から作った行（取り消せない）
    expect((record.isDeposit, record.recordOnly, record.signedAmount), (false, true, -8000));
    await settle();
  });

  test('絞り込みは行だけを変え、合計は全部の行のまま', () async {
    final app = await build();
    final c = containerFor(app);
    addTearDown(c.dispose);
    final vm = c.read(balanceHistoryViewModelProvider.notifier);
    vm.setFilter(LedgerFilter.deposits);
    var s = c.read(balanceHistoryViewModelProvider);
    expect([for (final r in s.rows) r.label], ['お祝い']);
    expect((s.depositTotal, s.drawTotal), (30000, 9200));
    vm.setFilter(LedgerFilter.draws);
    s = c.read(balanceHistoryViewModelProvider);
    expect([for (final r in s.rows) r.label], ['Aデビット（パン）', 'カードB']);
    // 💡 家計データが変わっても絞り込みはそのまま
    app.store.debugBumpRevision();
    expect(c.read(balanceHistoryViewModelProvider).filter, LedgerFilter.draws);
    await settle();
  });

  test('取り消し: 反映した行は残高を戻し、記録だけの行は消すだけ。デビットの行は何もしない', () async {
    final app = await build();
    final c = containerFor(app);
    addTearDown(c.dispose);
    final vm = c.read(balanceHistoryViewModelProvider.notifier);
    LedgerItem row(String label) => c.read(balanceHistoryViewModelProvider).rows.singleWhere((r) => r.label == label);

    // 確認の案内に出す、取り消したあとの残高
    expect(vm.balanceAfterUndo(row('お祝い')), 100000); // 130,000 − 30,000
    expect(vm.balanceAfterUndo(row('カードB')), 130000); // 記録だけ: 変わらない

    final rev = app.store.revision;
    vm.undo(row('Aデビット（パン）'));
    expect(app.store.revision, rev); // デビットは明細が正本。保存もしない

    vm.undo(row('カードB'));
    expect(app.currentBalance, 130000);
    expect([for (final r in c.read(balanceHistoryViewModelProvider).rows) r.label], ['お祝い', 'Aデビット（パン）']);

    vm.undo(row('お祝い'));
    expect(app.currentBalance, 100000);
    expect(c.read(balanceHistoryViewModelProvider).depositTotal, 0);
    await settle();
  });

  test('記録を追加: 内容と金額が無ければ理由を返して何もしない。金額のカンマは読む', () async {
    final app = await build();
    final c = containerFor(app);
    addTearDown(c.dispose);
    final vm = c.read(balanceHistoryViewModelProvider.notifier);
    final at = DateTime(2026, 11, 25);
    final rev = app.store.revision;
    expect(vm.addPastEntry(kind: BalanceEntryKind.deposit, label: '  ', amountText: '5000', at: at), '内容と金額を入力してください');
    expect(vm.addPastEntry(kind: BalanceEntryKind.deposit, label: '給料', amountText: '0', at: at), '内容と金額を入力してください');
    expect(vm.addPastEntry(kind: BalanceEntryKind.deposit, label: '給料', amountText: 'abc', at: at), '内容と金額を入力してください');
    expect(app.store.revision, rev);

    expect(vm.addPastEntry(kind: BalanceEntryKind.deposit, label: ' 給料 ', amountText: '81,500', at: at), isNull);
    final added = c.read(balanceHistoryViewModelProvider).rows.singleWhere((r) => r.label == '給料');
    expect((added.amount, added.at, added.recordOnly), (81500, at, true));
    expect(app.currentBalance, 130000); // 記録だけ。残高は変えない
    expect(vm.now(), kTestNow);
    await settle();
  });
}
