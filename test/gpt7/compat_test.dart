// GPT 第 7 回レビュー（2026-12-31。対象 2552369）の独自テスト。入力・期待値は元のまま（読むファイルの場所だけ直した）
import 'dart:convert';
import '../support/old_app.dart';
import 'package:flutter/material.dart';
import 'package:my_counter_app/ui/components.dart';
import 'package:my_counter_app/ui/form_parts.dart';
import 'package:flutter/foundation.dart' show debugPrintSynchronously;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../support/household_harness.dart';
import '../support/test_app.dart';

// GPT 自身が、成り立たない仮定として外した 2 件: 形式 7 の差額の充当を残したまま、形式 5・6 とみなしたデータ（その版は、こういう記録を書かない。
// 前の版が書いた本物のデータは actual_test）
const _invalid = 'GPT のレビュー本文で、不具合に数えないとされた仮定';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late DateTime now;
  late HouseholdHarness a;
  final billDate = DateTime(2027, 1, 12), cut = DateTime(2026, 12, 29);
  Future<void> start({bool skip = false, int amount = 10000}) async {
    now = DateTime(2026, 12, 3);
    a = await clockApp(() => now);
    a.updateBalance(100000);
    now = DateTime(2027, 1, 18, 12);
    a.setCardPaymentDay('A', 12);
    a.addPayment(cardName: 'A', amount: 10000, date: DateTime(2026, 12, 7));
    final seen = a.pendingDraws.single;
    if (skip) {
      a.skipDraw(seen.id);
    } else {
      expect(a.applyDraw(seen.id, amount), isTrue);
    }
    now = now.add(const Duration(hours: 1));
  }

  void bank(Map<String, int> rows, {String card = 'A', DateTime? received}) {
    a.reconcilePayments(
      [
        for (final e in rows.entries)
          (
            cardName: card,
            amount: e.value,
            date: billDate,
            source: PaymentSource.bank,
            sourceId: e.key,
            note: '',
          ),
      ],
      since: DateTime(2026, 12),
      mailReceivedAt: {for (final id in rows.keys) id: received ?? now},
    );
  }

  Future<void> reload() async {
    await a.store.drain();
    SharedPreferences.resetStatic();
    a = await reloadApp(now);
  }

  void pay(int n) {
    expect(
      a.applyDraw(a.pendingDraws.firstWhere((p) => p.amount == n).id, n),
      isTrue,
    );
  }

  void undo(int n) {
    a.undoBalanceEntry(a.balanceHistory.firstWhere((e) => e.amount == n).id);
  }

  int getDue() => a.pendingDraws.fold(0, (v, e) => v + e.amount);
  int getBack() =>
      a.session.calc.pending.overpaidDraws.fold(0, (v, e) => v + e.amount);
  void give() {
    expect(
      a.balanceRepository.returnOverpaid(
        a.session.calc.pending.overpaidDraws.first,
      ),
      isTrue,
    );
  }

  void check(String k, int bal, int end, int due, int back) {
    final got = [a.effectiveBalance, a.thisMonthBalance, getDue(), getBack()];
    debugPrintSynchronously('$k $got');
    expect(got, [bal, end, due, back], reason: k);
  }

  for (int v = 1; v <= 6; v++) {
    for (final has in [false, true]) {
      test('旧形式 $v 既知=$has', () async {
        await start();
        if (has) bank({'x': 14000});
        final m = jsonDecode(a.exportJson()) as Map<String, dynamic>;
        final data = asOnlyVersion(v, v == 1 ? toVersion1(m) : m);
        await a.store.drain();
        a = await fixedApp(now);
        await a.importJson(jsonEncode(data));
        await reload();
        check('直後', 90000, 90000, 0, 0);
        bank({'x': 14000});
        await reload();
        check('取得後', 90000, has ? 90000 : 86000, has ? 0 : 4000, 0);
      }, skip: has && (v == 5 || v == 6) ? _invalid : null);
    }
  }
  for (final form in [false, true]) {
    testWidgets('見出しと削除・編集 $form', (t) async {
      final h = t.ensureSemantics();
      int edit = 0, del = 0;
      final row = ItemRow(
        title: '編集対象',
        onTap: () => edit++,
        action: IconButton(
          tooltip: '削除',
          icon: const Icon(Icons.delete),
          onPressed: () => del++,
        ),
      );
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: form
                ? FormCard(
                    title: 'カード設定',
                    caption: '補足',
                    children: [
                      row,
                      const TextField(
                        decoration: InputDecoration(labelText: '金額'),
                      ),
                    ],
                  )
                : SectionCard(title: 'カード設定', subtitle: '補足', child: row),
          ),
        ),
      );
      expect(
        t.getSemantics(find.text('カード設定')),
        isSemantics(label: 'カード設定', isHeader: true, hasTapAction: false),
      );
      expect(
        t.getSemantics(find.text('補足')),
        isSemantics(label: '補足', hasTapAction: false),
      );
      expect(
        t.getSemantics(find.text('編集対象')).id,
        isNot(t.getSemantics(find.byIcon(Icons.delete)).id),
      );
      t.semantics.tap(find.semantics.byLabel(RegExp('編集対象')));
      await t.pump();
      expect([edit, del], [1, 0]);
      await t.tap(find.byIcon(Icons.delete));
      await t.pump();
      expect([edit, del], [1, 1]);
      if (form) {
        await t.enterText(find.byType(TextField), '1000');
        expect(find.text('1000'), findsOneWidget);
      }
      h.dispose();
    });
  }
}
