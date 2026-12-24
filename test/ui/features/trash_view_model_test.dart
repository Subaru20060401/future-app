// 💡 ゴミ箱の ViewModel（Phase 5-2）。⚠️ 戻す・完全に削除・空にするで、墓石（削除した記録）の扱いが違う:
//   戻す＝墓石も外す（また取り込みの対象）／完全に削除・空にする＝墓石は残す（次の取り込みでも復活しない）
import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/app/providers.dart';
import '../../support/household_harness.dart';
import 'package:my_counter_app/ui/features/trash/view_models/trash_view_model.dart';

import '../../support/test_app.dart';

void main() {
  Future<HouseholdHarness> build() async {
    final app = await fixedApp(kTestNow);
    app.cardPaymentDays['A'] = 26;
    app.payments.addAll([
      usage('A', 3000, DateTime(2026, 12, 5, 12), id: 'p1', note: 'お店'),
      usage('A', 2000, DateTime(2026, 12, 10, 12), id: 'p2'),
      usage('A', 1500, DateTime(2026, 12, 11, 12), id: 'p3'),
    ]);
    return app;
  }

  test('削除した明細が新しい削除の順に並ぶ', () async {
    final app = await build();
    final c = containerFor(app);
    addTearDown(c.dispose);
    expect(c.read(trashViewModelProvider).rows, isEmpty);
    c.read(cardRepositoryProvider).removePayment('p1');
    c.read(cardRepositoryProvider).removePayment('p2');
    final rows = c.read(trashViewModelProvider).rows;
    expect([for (final r in rows) r.id], ['p2', 'p1']);
    expect((rows[1].cardName, rows[1].amount, rows[1].date, rows[1].note),
        ('A', 3000, DateTime(2026, 12, 5, 12), 'お店'));
    await settle();
  });

  test('戻すと支払い管理に戻り、墓石も外れる', () async {
    final app = await build();
    final c = containerFor(app);
    addTearDown(c.dispose);
    c.read(cardRepositoryProvider).removePayment('p1');
    expect(app.deletedSourceIds, contains('p1'));
    c.read(trashViewModelProvider.notifier).restore('p1');
    expect(c.read(trashViewModelProvider).rows, isEmpty);
    expect(app.payments.map((p) => p.id), contains('p1'));
    expect(app.deletedSourceIds, isNot(contains('p1')));
    await settle();
  });

  test('完全に削除・空にするは墓石を残す（取り込みで復活しない）', () async {
    final app = await build();
    final c = containerFor(app);
    addTearDown(c.dispose);
    for (final id in ['p1', 'p2', 'p3']) {
      c.read(cardRepositoryProvider).removePayment(id);
    }
    c.read(trashViewModelProvider.notifier).deleteForever('p2');
    expect([for (final r in c.read(trashViewModelProvider).rows) r.id], ['p3', 'p1']);
    c.read(trashViewModelProvider.notifier).emptyTrash();
    expect(c.read(trashViewModelProvider).rows, isEmpty);
    expect(app.payments, isEmpty);
    expect(app.deletedSourceIds, containsAll(['p1', 'p2', 'p3']));
    await settle();
  });
}
