// 💡 取引は全部成功するか、何も変わらないか（GPT 第 2 回レビュー A1）。
//   以前は正本をその場で書き換えていて、途中の例外で「半分だけ変わった中身」がメモリに残り、次の別の操作の保存で
//   端末・ドライブに入った。今は写しを変えて、保存する値まで作れたら差し替える。
//   ここで確かめること: 例外の場所（本文の途中・終わった後の書き出し）によらず、中身・リビジョン・変更時刻・通知・
//   保存・同期の印が動かない／次の取引に紛れない／実際に例外が出る操作でも同じ
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/app/household_session.dart';
import 'package:my_counter_app/data/stores/household_store.dart';
import 'package:my_counter_app/domain/household/household_codec.dart';
import 'package:my_counter_app/domain/models/models.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

final _now = DateTime(2026, 12, 23, 10);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<HouseholdSession> boot() async {
    SharedPreferences.resetStatic();
    final s = HouseholdSession(clock: () => _now);
    await s.load();
    return s;
  }

  Future<HouseholdSession> withData() async {
    final s = await boot();
    s.balanceRepository
      ..updateBalance(100000)
      ..addPlannedIncome(title: '返金', amount: 500, date: _now);
    s.shiftRepository.addWorkplace(Workplace(id: 'w1', name: 'カフェ'));
    s.cardRepository.addPayment(cardName: 'A', amount: 1200, date: _now);
    s.commitmentRepository
      ..addInstallment(name: 'PC', cardName: 'A', totalAmount: 60000, count: 6, interestRate: 15, startDate: _now)
      ..addPlannedExpense(title: '車検', amount: 30000, date: _now);
    s.shiftRepository.addShift(_now,
        ShiftData(workplace: 'カフェ', workplaceId: 'w1', hourlyWage: 1000, start: _now, end: _now.add(const Duration(hours: 3))));
    s.calendarItemRepository.upsertEvent(EventData(id: 'e1', title: '歯医者', start: _now));
    s.calendarItemRepository.addTodo(TodoData(id: 'td1', title: '振込', deadline: _now));
    await s.store.drain();
    return s;
  }

  String contents(HouseholdSession s) => jsonEncode(HouseholdCodec.toStorage(s.store.state));

  /// [run] が例外で終わり、そのあとメモリ・リビジョン・通知・端末が元のまま。次の操作にも紛れない
  Future<void> expectAtomic(HouseholdSession s, void Function() run, String name, {Matcher? error}) async {
    final before = contents(s), revision = s.store.revision, view = s.store.state;
    final disk = await SharedPreferencesStorePlatform.instance.getAll();
    var notified = 0;
    void count() => notified++;
    s.addListener(count);
    expect(run, error ?? throwsA(anything), reason: name);
    s.removeListener(count);
    expect(contents(s), before, reason: '$name: 中身・変更時刻');
    expect(s.store.revision, revision, reason: '$name: リビジョン');
    expect(notified, 0, reason: '$name: 通知');
    await s.store.drain();
    expect(await SharedPreferencesStorePlatform.instance.getAll(), disk, reason: '$name: 保存');
    expect(jsonEncode(HouseholdCodec.toStorage(view)), before, reason: '$name: 先に受け取った見え方');
    // 次の、関係のない操作の保存に紛れない
    s.balanceRepository.updateWalletCash(s.store.state.walletCash + 1);
    await s.store.drain();
    Map<String, dynamic> without(String json) =>
        (jsonDecode(json) as Map<String, dynamic>)..remove('saved_wallet_cash')..remove('saved_data_updated_at');
    expect(without(contents(await boot())), without(before), reason: '$name: 次の保存のあと再起動');
  }

  test('本文の途中の例外: 全部の種類の項目を変えてから投げても、何も残らない', () async {
    final s = await withData();
    await expectAtomic(s, () {
      s.store.transact<void>('テスト', (tx) {
        final d = tx.data;
        d.currentBalance = 1;
        d.payments.clear();
        d.payments = [];
        d.plannedIncomes[0] = d.plannedIncomes[0].copyWith(amount: 1);
        d.todos.values.first.clear(); // 日ごとの箱の中のリストも写し
        d.shifts['2026-12-23'] = [];
        d.workplaces.removeLast();
        d.budgets['食費'] = 1;
        d.handledDrawIds.add('x');
        throw StateError('失敗');
      });
    }, '本文の途中', error: throwsStateError);
  });

  test('入れ子の取引・非同期の本文は断り、外側の変更も残さない。そのあとの取引は使える', () async {
    final s = await withData();
    await expectAtomic(
        s,
        () => s.store.transact<void>('外', (tx) {
              tx.data.currentBalance = 1;
              s.balanceRepository.updateBalance(2);
            }),
        '入れ子',
        error: throwsStateError);
    await expectAtomic(
        s,
        () => s.store.transact('非同期', (tx) async {
              tx.data.currentBalance = 1;
            }),
        '非同期',
        error: throwsStateError);
  });

  test('保存する値にできない中身（NaN の金利）: 書き出しで例外になり、正本に入らない', () async {
    // 💡 以前はメモリに NaN が残り、そのあとの保存・書き出しが全部失敗した
    final s = await withData();
    await expectAtomic(s, () => s.cardRepository.setInterestRate('A', double.nan), 'NaN の金利');
    expect(() => s.exportJson(), returnsNormally);
  });

  test('変えなかった取引は、書き換えも捨てる', () async {
    final s = await withData();
    final before = contents(s);
    s.store.transact<void>('変えない', (tx) {
      tx.data.currentBalance = 1;
      tx.unchanged();
    });
    expect(contents(s), before);
  });

  test('終わった取引の入れ物は、あとから書き換えられない', () async {
    final s = await withData();
    late HouseholdTx leaked;
    s.store.transact<void>('持ち出し', (tx) {
      leaked = tx;
      tx.data.walletCash = 5;
    });
    expect(() => leaked.data.walletCash = 9, throwsStateError);
    expect(s.store.state.walletCash, 5);
  });

  // 💡 実際に例外が出る操作（画面が開いている間に、ほかで消された・一覧が変わった）
  test('実際に例外が出る操作でも、何も変わらない', () async {
    final s = await withData();
    final throwing = <String, void Function()>{
      '無い分割の変更': () => s.commitmentRepository.editInstallment('none', count: 3),
      '無い予定支出の変更': () => s.commitmentRepository.updatePlannedExpense('none',
          title: 'x', amount: 1, date: _now, monthly: false),
      '無い明細の支払い済み': () => s.cardRepository.togglePaid('none'),
      '一覧から外れた番号のシフトの削除': () => s.shiftRepository.removeShift('2026-12-23', 3),
      '一覧から外れた番号の予定の削除': () => s.calendarItemRepository.removeEvent('2026-12-23', 3),
      'やることの編集の途中の例外': () =>
          s.calendarItemRepository.updateTodo('2026-12-23', 'td1', (_) => throw StateError('画面の側の例外')),
    };
    final threw = <String>[];
    for (final e in throwing.entries) {
      final before = contents(s);
      var failed = false;
      try {
        e.value();
      } catch (_) {
        failed = true;
      }
      if (failed) {
        threw.add(e.key);
        await expectAtomic(s, e.value, e.key);
      } else {
        expect(contents(s), before, reason: '${e.key}: 例外にせず、何もしない');
      }
    }
    expect(threw, ['無い分割の変更', '無い予定支出の変更', 'やることの編集の途中の例外'], reason: '例外の出る経路を実際に通っている');
  });
}
