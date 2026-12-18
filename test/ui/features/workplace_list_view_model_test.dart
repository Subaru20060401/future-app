// 💡 勤務先の一覧の ViewModel（Phase 5-2）。並びは登録した順。
import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/app/providers.dart';
import 'package:my_counter_app/app_state.dart';
import 'package:my_counter_app/ui/features/workplaces/view_models/workplace_list_view_model.dart';

import '../../support/test_app.dart';

void main() {
  test('登録した順に、名前・色・「ジャンル / 場所」（空は省く）を出す', () async {
    final app = await fixedApp(kTestNow);
    final c = containerFor(app);
    addTearDown(c.dispose);
    final repo = c.read(shiftRepositoryProvider);
    repo.addWorkplace(Workplace(id: 'w1', name: 'カフェ', colorValue: 0xFF112233, genre: '飲食', location: '駅前'));
    repo.addWorkplace(Workplace(id: 'w2', name: '塾', location: '本町'));
    repo.addWorkplace(Workplace(id: 'w3', name: '倉庫'));
    final rows = c.read(workplaceListViewModelProvider).rows;
    expect([for (final r in rows) (r.id, r.name, r.subtitle)],
        [('w1', 'カフェ', '飲食 / 駅前'), ('w2', '塾', '本町'), ('w3', '倉庫', null)]);
    expect(rows.first.colorValue, 0xFF112233);
    await settle();
  });

  test('編集画面に渡す勤務先（無い ID は null）', () async {
    final app = await fixedApp(kTestNow);
    final c = containerFor(app);
    addTearDown(c.dispose);
    c.read(shiftRepositoryProvider).addWorkplace(Workplace(id: 'w1', name: 'カフェ'));
    final vm = c.read(workplaceListViewModelProvider.notifier);
    expect(vm.workplaceForEdit('w1')?.name, 'カフェ');
    expect(vm.workplaceForEdit('nope'), isNull);
    await settle();
  });
}
