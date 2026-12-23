// 💡 同じお金を二度足さない・二度引かない（GPT 第 2 回レビュー S2）。
//   以前は receivePlannedIncome が「もう受け取ったか」を確かめず、呼ばれた回数だけ残高に足していた。
//   受け取り・反映の操作（予定入金・給料・入金通知・PayPay の着金・引き落とし・予定支出）を、
//   連打・再起動・古い画面・消した予定・スキップ済み・保存に失敗した後のやり直しで、横に並べて確かめる。
//   ⚠️ 同じ金額の、別の入金はどちらも足す（金額で重複を決めない）。
//   期待する残高は、コメントの式の手計算。
import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/app/household_session.dart';
import 'package:my_counter_app/domain/household/keys.dart';
import 'package:my_counter_app/domain/income/salary_records.dart';
import 'package:my_counter_app/domain/models/models.dart';
import 'package:my_counter_app/domain/pending/draw_ids.dart';
import 'package:my_counter_app/domain/repositories/balance_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'save_paths_test.dart' show install;

final _now = DateTime(2026, 12, 23, 10);
final _payday = DateTime(2026, 12, 25);

Future<HouseholdSession> _boot() async {
  SharedPreferences.resetStatic();
  final s = HouseholdSession(clock: () => _now);
  await s.load();
  return s;
}

/// 残高 100,000 円・予定入金 5,000 円・勤務先（毎月 25 日払い）・入金通知 2 件・PayPay の出金 3,000 円
Future<HouseholdSession> _start() async {
  SharedPreferences.setMockInitialValues({});
  final s = await _boot();
  s.balanceRepository
    ..updateBalance(100000)
    ..addPlannedIncome(title: '返金', amount: 5000, date: DateTime(2026, 12, 20))
    ..addDepositNotices([(sourceId: 'mail1', date: _payday), (sourceId: 'mail2', date: _payday)])
    ..addPayPayTransfers([
      PayPayTransfer(id: 'pp1', amount: 3000, acceptedAt: DateTime(2026, 12, 20), scheduledDate: DateTime(2026, 12, 22), bank: '三井住友銀行')
    ]);
  s.shiftRepository.addWorkplace(Workplace(id: 'w1', name: 'カフェ', closingDay: 31, paydayMonthOffset: 1, paydayDay: 25));
  s.commitmentRepository.addPlannedExpense(title: '車検', amount: 30000, date: DateTime(2026, 12, 21));
  // カード A: 11 月に 12,000 円使い、12/10 に落ちる見込み（確認待ちの card:A:2026-12）
  s.cardRepository
    ..setCardPaymentDay('A', 10)
    ..addPayment(cardName: 'A', amount: 12000, date: DateTime(2026, 11, 5));
  await s.store.drain();
  return s;
}

// 画面が見せていた内容（2026-12-23 から、操作には見せた内容をそのまま渡す。GPT 再レビュー R2）
final PendingDraw _cardA = (id: 'card:A:2026-12', label: 'A（予定）', amount: 12000, date: DateTime(2026, 12, 10));
const _included = DrawReflection.maybeIncluded; // 残高を入力したのは 12/23。12/10 の引き落としは含まれている可能性
final _oct = DateTime(2026, 10, 23); // 10 月の給料日（25 日が日曜なので前の営業日）
// シフトを入れていないので見込みは 0 円。受け取った額は actual（利用者の入力）で渡す
SeenSalary _salary(DateTime payDate, {String wp = 'w1'}) =>
    (workplaceId: wp, payMonth: DateTime(payDate.year, payDate.month), payDate: payDate, amount: 0);
final SeenPayday _decemberPay = (workplaceId: 'w1', payMonth: DateTime(2026, 12), payDate: _payday);
PendingDraw _draw(String id, int amount) => (id: id, label: '', amount: amount, date: DateTime(2026, 12, 21));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // ── 1 回だけ効くはずの操作 ──（行う操作・終わったあとの残高）
  final once = <String, ({bool Function(HouseholdSession s) run, int balance})>{
    '予定入金を受け取った': (
      run: (s) => s.balanceRepository.receivePlannedIncome(s.store.state.plannedIncomes.first.id, 5000, DateTime(2026, 12, 20)),
      balance: 105000, // 100,000 + 5,000
    ),
    '予定入金を受け取らなかった': (
      run: (s) => s.balanceRepository.skipPlannedIncome(s.store.state.plannedIncomes.first.id, 5000, DateTime(2026, 12, 20)),
      balance: 100000,
    ),
    '給料を受け取った': (
      run: (s) => s.balanceRepository.receiveSalary(_salary(_payday), actual: 80000),
      balance: 180000, // 100,000 + 80,000
    ),
    '給料は残高に入っている': (
      run: (s) => s.balanceRepository.markSalaryIncluded(_salary(_payday)),
      balance: 100000,
    ),
    '入金の手入力（給料として）': (
      run: (s) => s.balanceRepository.addDeposit(80000, salary: _decemberPay),
      balance: 180000,
    ),
    '入金通知（給料）': (
      run: (s) => s.balanceRepository.applyDepositNotice('mail1', 80000, salary: _decemberPay),
      balance: 180000,
    ),
    '入金通知（その他）': (
      run: (s) => s.balanceRepository.applyDepositNotice('mail1', 7000),
      balance: 107000, // 100,000 + 7,000
    ),
    '入金通知（PayPay の着金）': (
      run: (s) => s.balanceRepository.applyDepositNotice('mail1', 3000, transferId: 'pp1'),
      balance: 103000, // 100,000 + 3,000
    ),
    '引き落としを引く': (
      run: (s) => s.balanceRepository.applyDraw(_cardA, reflection: _included),
      balance: 88000, // 100,000 − 12,000
    ),
    '引き落としを確認した': (
      run: (s) => s.balanceRepository.skipDraw(_cardA),
      balance: 100000,
    ),
    '引き落としをまとめて引く': (
      run: (s) => s.balanceRepository.applyDraws([_cardA], reflection: _included).count == 1,
      balance: 88000,
    ),
    '予定支出を払った': (
      run: (s) => s.balanceRepository
          .payPlannedExpense(s.store.state.plannedExpenses.first.id, 30000, DateTime(2026, 12, 21), subtract: true),
      balance: 70000, // 100,000 − 30,000
    ),
  };

  for (final e in once.entries) {
    test('${e.key}: 連打・再実行・再起動のあとでも 1 回だけ（2 回目は false で、保存もしない）', () async {
      final s = await _start();
      final old = s.store.state; // 古い画面が持っている見え方
      expect(e.value.run(s), isTrue);
      final revision = s.store.revision;
      final history = s.store.state.balanceHistory.length;
      expect(e.value.run(s), isFalse, reason: '連打');
      expect((s.store.revision, s.store.state.balanceHistory.length), (revision, history));
      expect(s.store.state.currentBalance, e.value.balance);
      await s.store.drain();
      final again = await _boot();
      expect(e.value.run(again), isFalse, reason: '再起動のあと');
      expect(again.store.state.currentBalance, e.value.balance);
      expect(old.currentBalance, 100000, reason: '古い見え方の中身は動かない');
    });

    test('${e.key}: 保存に失敗したあと、もう一度押しても・保存をやり直しても 1 回だけ', () async {
      final s = await _start();
      final disk = await install();
      disk.crashed = true;
      expect(e.value.run(s), isTrue); // メモリには入った。端末には書けていない
      await s.store.drain();
      expect(s.store.storageIssue, isNotNull);
      expect(e.value.run(s), isFalse, reason: '失敗のあとの再操作');
      disk.heal();
      expect(await s.retryStorage(), isTrue);
      final again = await _boot();
      expect(again.store.state.currentBalance, e.value.balance);
      expect(e.value.run(again), isFalse);
    });

    test('${e.key}: 保存に失敗したまま終了したら、起動後は 1 回だけ行える（中途半端に残らない）', () async {
      final s = await _start();
      final disk = await install();
      disk.crashed = true;
      e.value.run(s);
      await s.store.drain();
      disk.heal();
      final again = await _boot(); // 失敗した操作は端末に無い
      expect(again.store.state.currentBalance, 100000);
      expect(e.value.run(again), isTrue);
      expect(again.store.state.currentBalance, e.value.balance);
    });
  }

  group('別の経路から、同じお金をもう一度足さない', () {
    test('スキップした予定入金は受け取れない。受け取った予定入金はスキップできない', () async {
      final s = await _start();
      final id = s.store.state.plannedIncomes.first.id, on = DateTime(2026, 12, 20);
      expect(s.balanceRepository.skipPlannedIncome(id, 5000, on), isTrue);
      expect(s.balanceRepository.receivePlannedIncome(id, 5000, on), isFalse);
      expect(s.store.state.currentBalance, 100000);
    });

    test('消した予定入金・日付を別の月に変えた予定入金は、開いたままの画面から受け取れない', () async {
      final s = await _start();
      final id = s.store.state.plannedIncomes.first.id, on = DateTime(2026, 12, 20);
      s.balanceRepository.updatePlannedIncome(id, date: DateTime(2027, 1, 20));
      expect(s.balanceRepository.receivePlannedIncome(id, 5000, on), isFalse, reason: '12 月には、もう無い');
      expect(s.balanceRepository.receivePlannedIncome(id, 5000, DateTime(2027, 1, 20)), isTrue);
      expect(s.store.state.currentBalance, 105000);
      s.balanceRepository.removePlannedIncome(id);
      expect(s.balanceRepository.receivePlannedIncome(id, 5000, DateTime(2027, 1, 20)), isFalse);
      expect(s.balanceRepository.skipPlannedIncome(id, 5000, DateTime(2027, 1, 20)), isFalse);
      expect(s.store.state.currentBalance, 105000);
    });

    test('同じ月の給料は、確認待ち・入金通知・手入力のどれから受け取っても 1 回だけ', () async {
      final ways = <String, bool Function(HouseholdSession)>{
        '確認待ち': (s) => s.balanceRepository.receiveSalary(_salary(_payday), actual: 80000),
        '入金通知': (s) => s.balanceRepository.applyDepositNotice('mail1', 80000, salary: _decemberPay),
        '手入力': (s) => s.balanceRepository.addDeposit(80000, salary: _decemberPay),
      };
      for (final first in ways.entries) {
        for (final second in ways.entries) {
          final s = await _start();
          expect(first.value(s), isTrue);
          expect(second.value(s), isFalse, reason: '${first.key} → ${second.key}');
          expect(s.store.state.currentBalance, 180000, reason: '${first.key} → ${second.key}'); // 100,000 + 80,000
        }
      }
    });

    test('断った入金通知は、確認待ちに残る（「その他」・スキップを選び直せる）', () async {
      final s = await _start();
      s.balanceRepository.receiveSalary(_salary(_payday), actual: 80000);
      expect(s.balanceRepository.applyDepositNotice('mail1', 80000, salary: _decemberPay), isFalse);
      expect(s.store.state.pendingDeposits.map((d) => d.sourceId), contains('mail1'));
      expect(s.store.state.handledDepositIds, isNot(contains('mail1')));
      s.balanceRepository.skipDepositNotice('mail1');
      expect(s.store.state.pendingDeposits.map((d) => d.sourceId), ['mail2']);
      expect(s.store.state.currentBalance, 180000);
    });

    test('PayPay の同じ出金を、別の入金通知で二度受け取らない', () async {
      final s = await _start();
      expect(s.balanceRepository.applyDepositNotice('mail1', 3000, transferId: 'pp1'), isTrue);
      expect(s.balanceRepository.applyDepositNotice('mail2', 3000, transferId: 'pp1'), isFalse);
      expect(s.store.state.currentBalance, 103000);
    });

    test('スキップした入金通知は、古い画面から反映できない', () async {
      final s = await _start();
      s.balanceRepository.skipDepositNotice('mail1');
      expect(s.balanceRepository.applyDepositNotice('mail1', 7000), isFalse);
      expect(s.store.state.currentBalance, 100000);
    });

    test('消した勤務先・予定支出・定期・ローンは、開いたままの画面から受け取れない・引けない', () async {
      final s = await _start();
      final expense = s.store.state.plannedExpenses.first.id;
      s.store.transact('取り込み', (tx) => tx.data.workplaces.clear()); // 勤務先が無い内容の取り込み（削除はできない）
      s.commitmentRepository.removePlannedExpense(expense);
      expect(s.balanceRepository.receiveSalary(_salary(_payday), actual: 80000), isFalse);
      expect(s.balanceRepository.markSalaryIncluded(_salary(_payday)), isFalse);
      expect(s.balanceRepository.payPlannedExpense(expense, 30000, DateTime(2026, 12, 21), subtract: true), isFalse);
      expect(s.balanceRepository.applyDraw(_draw(plannedDrawId(expense, DateTime(2026, 12, 21)), 30000), reflection: _included), isFalse);
      expect(s.balanceRepository.applyDraw(_draw('sub:none:2026-12', 990), reflection: _included), isFalse);
      expect(s.balanceRepository.applyDraw(_draw('loan:none:2026-12', 990), reflection: _included), isFalse);
      expect(s.store.state.currentBalance, 100000);
    });
  });

  group('同じ金額の、別の入金はどちらも足す', () {
    test('予定入金 2 件（同じ題名・金額・日付）', () async {
      final s = await _start();
      s.balanceRepository.addPlannedIncome(title: '返金', amount: 5000, date: DateTime(2026, 12, 20));
      for (final p in s.store.state.plannedIncomes) {
        expect(s.balanceRepository.receivePlannedIncome(p.id, 5000, p.date), isTrue);
      }
      expect(s.store.state.currentBalance, 110000); // 100,000 + 5,000 × 2
    });

    test('毎月の予定入金は、月ごとに受け取れる', () async {
      final s = await _start();
      final id = s.store.state.plannedIncomes.first.id;
      s.balanceRepository.updatePlannedIncome(id, monthly: true);
      expect(s.balanceRepository.receivePlannedIncome(id, 5000, DateTime(2026, 12, 20)), isTrue);
      expect(s.balanceRepository.receivePlannedIncome(id, 5000, DateTime(2027, 1, 20)), isTrue);
      expect(s.store.state.currentBalance, 110000);
    });

    test('入金通知 2 件・手入力 2 回（その他）・別の月と別の勤務先の給料', () async {
      final s = await _start();
      final r = s.balanceRepository;
      s.shiftRepository.addWorkplace(Workplace(id: 'w2', name: '書店', paydayDay: 25));
      expect(r.applyDepositNotice('mail1', 7000), isTrue);
      expect(r.applyDepositNotice('mail2', 7000), isTrue);
      expect(r.addDeposit(7000), isTrue);
      expect(r.addDeposit(7000), isTrue);
      expect(r.receiveSalary(_salary(_payday), actual: 7000), isTrue);
      expect(r.receiveSalary(_salary(DateTime(2027, 1, 25)), actual: 7000), isTrue);
      expect(r.receiveSalary(_salary(_payday, wp: 'w2'), actual: 7000), isTrue);
      expect(s.store.state.currentBalance, 149000); // 100,000 + 7,000 × 7
      expect(s.store.state.balanceHistory, hasLength(7));
    });
  });

  group('取り消し', () {
    test('予定入金を取り消すと残高が戻り、もう一度だけ受け取れる', () async {
      final s = await _start();
      final receive = once['予定入金を受け取った']!.run;
      receive(s);
      final id = s.store.state.balanceHistory.first.id;
      expect(s.balanceRepository.undoBalanceEntry(id), UndoOutcome.done);
      expect(s.store.state.currentBalance, 100000);
      expect(s.balanceRepository.undoBalanceEntry(id), UndoOutcome.notFound, reason: '取り消しも 1 回だけ');
      expect(s.store.state.currentBalance, 100000);
      expect(receive(s), isTrue);
      expect(receive(s), isFalse);
      expect(s.store.state.currentBalance, 105000);
    });

    // 💡 既知の問題 1（GPT 第 2 回レビュー）: 以前は同じ勤務先の全部の月の「受け取り済み」が外れ、前の月までの給料が
    //   確認待ちと予想にもう一度出た
    test('給料を取り消すと、その月だけが戻る。ほかの月・ほかの勤務先は受け取り済みのまま', () async {
      final s = await _start();
      final r = s.balanceRepository;
      s.shiftRepository.addWorkplace(Workplace(id: 'w2', name: '書店', paydayDay: 25));
      r.receiveSalary(_salary(_oct), actual: 60000);
      r.receiveSalary(_salary(DateTime(2026, 11, 25)), actual: 70000);
      final november = s.store.state.balanceHistory.first.id;
      r.receiveSalary(_salary(_payday), actual: 80000);
      r.receiveSalary(_salary(DateTime(2026, 11, 25), wp: 'w2'), actual: 70000);
      expect(s.store.state.currentBalance, 380000); // 100,000 + 60,000 + 70,000 + 80,000 + 70,000
      await s.store.drain();

      final b = await _boot(); // 再起動しても、どの月の給料かを覚えている
      expect(b.balanceRepository.undoBalanceEntry(november), UndoOutcome.done);
      expect(b.store.state.currentBalance, 310000); // 380,000 − 70,000
      expect(b.store.state.paidSalaryKeys, {
        salaryPaidKey('w1', DateTime(2026, 10)),
        salaryPaidKey('w1', DateTime(2026, 12)),
        salaryPaidKey('w2', DateTime(2026, 11)),
      });
      expect(b.balanceRepository.receiveSalary(_salary(DateTime(2026, 11, 25)), actual: 70000), isTrue);
      expect(b.balanceRepository.receiveSalary(_salary(_payday), actual: 80000), isFalse);
      expect(b.store.state.currentBalance, 380000);
    });

    test('以前の版の給料の行（どの月かの記録が無い）: 額から月が決まればその月だけ。決まらなければ、どの月も外さずに知らせる', () async {
      Future<HouseholdSession> withOldEntry({required int amount, required DateTime at}) async {
        final s = await _start();
        s.balanceRepository
          ..receiveSalary(_salary(_oct), actual: 60000)
          ..receiveSalary(_salary(DateTime(2026, 11, 25)), actual: 70000);
        // 💡 受け取りの記録も以前の版の形（paidSalaryKeys だけ）にしてから、読込と同じ移行を通す（2026-12-23）
        s.store.transact('以前の版の行', (tx) {
          tx.data.balanceHistory = [
            BalanceEntry(id: 'old', kind: BalanceEntryKind.deposit, label: 'カフェ', amount: amount, at: at, balanceAfter: 0, workplaceId: 'w1'),
          ];
          tx.data.salaryReceipts.clear();
          migrateSalaryRecords(tx.data);
        });
        return s;
      }

      final byAmount = await withOldEntry(amount: 60000, at: DateTime(2026, 12, 1)); // 額が 10 月の給料と同じ
      expect(byAmount.balanceRepository.undoBalanceEntry('old'), UndoOutcome.done);
      expect(byAmount.store.state.paidSalaryKeys, {salaryPaidKey('w1', DateTime(2026, 11))});

      final byMonth = await withOldEntry(amount: 1, at: DateTime(2026, 11, 26)); // 額では決まらない → 記録した月
      expect(byMonth.balanceRepository.undoBalanceEntry('old'), UndoOutcome.done);
      expect(byMonth.store.state.paidSalaryKeys, {salaryPaidKey('w1', DateTime(2026, 10))});

      final unknown = await withOldEntry(amount: 1, at: DateTime(2026, 12, 1)); // どちらでも決まらない
      expect(unknown.balanceRepository.undoBalanceEntry('old'), UndoOutcome.doneSalaryStillMarked);
      expect(unknown.store.state.paidSalaryKeys, hasLength(2));
    });
  });
}
