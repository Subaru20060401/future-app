import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:my_counter_app/app/providers.dart';
import 'package:my_counter_app/ui/features/planned/view_models/planned_incomes_view_model.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:my_counter_app/app/household_session.dart';
import 'save_paths_test.dart' show install;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final day = DateTime(2026, 12, 20);
  Future<HouseholdSession> boot() async {
    SharedPreferences.resetStatic();
    final s = HouseholdSession(clock: () => day);
    await s.load();
    return s;
  }
  setUp(() => SharedPreferences.setMockInitialValues({}));
  test('unrelated JSON must not erase planned income', () async {
    final s = await boot();
    s.balanceRepository.addPlannedIncome(title:'test', amount:500, date:day);
    await s.store.drain();
    try { await s.importJson('{}'); } catch (_) {}
    expect((await boot()).store.state.plannedIncomes, hasLength(1));
  });
  test('repeating the same receipt must credit only once', () async {
    final s = await boot();
    s.balanceRepository.addPlannedIncome(title:'test', amount:500, date:day);
    final id = s.store.state.plannedIncomes.single.id;
    for(var i=0;i<2;i++) {
      s.balanceRepository.receivePlannedIncome(id,500,day);
    }
    await s.store.drain();
    expect((await boot()).store.state.currentBalance,500);
  });
  test('broken local JSON must not release startup gate', () async {
    SharedPreferences.setMockInitialValues({'saved_payments':'['});
    final s = HouseholdSession(clock: () => day); // 時計を渡す（architecture_test の決まり。元は時計なし）
    await expectLater(s.load(),throwsA(anything));
    expect(s.isLoaded && !s.uploadsBlocked, isFalse);
  });
  test('failed save then retry must persist modification timestamp', () async {
    final s = await boot();
    final disk = await install();
    disk.crashed = true;
    s.balanceRepository.updateBalance(9000);
    await s.store.drain();
    expect(s.store.storageIssue,isNotNull);
    disk.heal();
    expect(await s.retryStorage(),true);
    final b = await boot();
    expect(b.store.state.currentBalance,9000);
    expect(b.store.state.dataUpdatedAt,s.store.state.dataUpdatedAt);
  });

  test('failure inside transaction must not leak to next save', () async {
    final s = await boot();
    expect(() => s.store.transact<void>('test', (tx) {
      tx.data.currentBalance = 12345;
      throw StateError('failed');
    }), throwsStateError);
    s.balanceRepository.updateWalletCash(10);
    await s.store.drain();
    expect((await boot()).store.state.currentBalance,0);
  });
  test('read model must not allow mutation behind ViewModel', () async {
    final s = await boot();
    s.balanceRepository.addPlannedIncome(title:'test', amount:500, date:day);
    await s.store.drain();
    final c = ProviderContainer(overrides:[householdSessionProvider.overrideWithValue(s)]);
    addTearDown(c.dispose);
    c.listen(plannedIncomesViewModelProvider, (_,__) {});
    expect(c.read(plannedIncomesViewModelProvider).lines.single.amount,500);
    // 💡 この書き換えの行だけを変えた（期待値は同じ）。予定入金を不変にしたので、元の
    //     try { c.read(householdCalcProvider).plannedIncomes.single.amount = 900; } on UnsupportedError { return; }
    //   はコンパイルできない（書き換えられないことが型で決まる）。型を外して実行時に試し、断られることを確かめて先へ進む
    final dynamic planned = c.read(householdCalcProvider).plannedIncomes.single;
    expect(() => planned.amount = 900, throwsNoSuchMethodError);
    expect(c.read(plannedIncomesViewModelProvider).lines.single.amount,500);
    s.balanceRepository.updateWalletCash(10);
    await s.store.drain();
    expect((await boot()).store.state.plannedIncomes.single.amount,500);
  });
}

