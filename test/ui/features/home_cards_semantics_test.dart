// 💡 読み上げ（セマンティクス）: ホームのカードの行が、見出しとまとまらず「ボタン」として独立して出ること。
//   ⚠️ Card は中身を 1 つのノードにまとめる。押せる行が 1 つだけだと、その行まで見出しに入り、Web ではボタンが無くなっていた
//     （2026-12-29。知らせが 1 件のときの「確認待ち」・いつもの「自由に使える金額」）。画面のタップは効くので、見た目では気づけない。
//   Web でボタン（role=button）・見出し（h2）になるのは子の無いノードなので、子が無いことも確かめる。
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:my_counter_app/ui/components.dart';
import 'package:my_counter_app/ui/features/home/widgets/free_to_spend_card.dart';
import 'package:my_counter_app/ui/features/home/widgets/home_cards.dart';
import 'package:my_counter_app/ui/form_parts.dart';

import '../../support/household_harness.dart';
import '../../support/test_app.dart';

void main() {
  setUpAll(() => initializeDateFormatting('ja_JP', null));

  Widget page(Widget child) => MaterialApp(home: Scaffold(body: SingleChildScrollView(child: child)));

  // 今日は 2026-12-18。12/10 から 1 日ずつ、日付の過ぎた引き落としを [count] 件入れる
  Future<HouseholdHarness> withDraws(WidgetTester t, int count) async {
    final app = (await t.runAsync(() => fixedApp(kTestNow)))!;
    for (var i = 0; i < count; i++) {
      app.payments.add(bank('テストカード$i', 10000 + i, DateTime(2026, 12, 10 + i)));
    }
    return app;
  }

  void expectHeading(WidgetTester t, String title) {
    final node = t.getSemantics(find.text(title));
    expect(node, isSemantics(label: title, isHeader: true, isButton: false, hasTapAction: false));
    expect(node.childrenCount, 0, reason: '見出しは題名だけ');
  }

  SemanticsNode expectButton(WidgetTester t, String text, {bool flagged = true}) {
    final node = t.getSemantics(find.text(text));
    expect(node, isSemantics(isHeader: false, hasTapAction: true));
    if (flagged) expect(node, isSemantics(isButton: true));
    expect(node.childrenCount, 0, reason: '行の中に、見出しやほかの行が入っていない');
    return node;
  }

  group('確認待ち', () {
    testWidgets('1 件だけでも、行は見出しと別の「ボタン」として出る。読み上げから押すと開く', (t) async {
      final semantics = t.ensureSemantics();
      final app = await withDraws(t, 1);
      await t.pumpWidget(hostApp(app, page(const HomeNoticesCard())));

      expectHeading(t, '確認待ち（1件）');
      final row = expectButton(t, 'テストカード0');
      expect(row.label, startsWith('テストカード0\n12/10 の引き落とし'));
      expect(row.label, endsWith('マイナス10,000円'));

      t.semantics.tap(find.semantics.byLabel(RegExp('^テストカード0')));
      await t.pump(const Duration(seconds: 1));
      expect(find.byType(AlertDialog), findsOneWidget);
      semantics.dispose();
    });

    testWidgets('2 件以上でも、行ごとに 1 つの「ボタン」', (t) async {
      final semantics = t.ensureSemantics();
      final app = await withDraws(t, 4);
      await t.pumpWidget(hostApp(app, page(const HomeNoticesCard())));

      expectHeading(t, '確認待ち（4件）');
      expectButton(t, 'すべて見る');
      expect({for (var i = 0; i < 3; i++) expectButton(t, 'テストカード$i').id}, hasLength(3));
      semantics.dispose();
    });

    testWidgets('「すべて見る」のシートでも、残りが 1 件のときの行は「ボタン」', (t) async {
      final semantics = t.ensureSemantics();
      final app = await withDraws(t, 1);
      await t.pumpWidget(hostApp(
        app,
        page(Builder(builder: (c) => TextButton(onPressed: () => showAllNotices(c), child: const Text('開く')))),
      ));
      await t.tap(find.text('開く'));
      await t.pump();
      await t.pump(const Duration(seconds: 1));

      expectHeading(t, '確認待ち（1件）');
      expectButton(t, 'テストカード0');
      semantics.dispose();
    });
  });

  testWidgets('自由に使える金額: 金額（根拠を開く）と「試す」は、見出しと別の 2 つの「ボタン」', (t) async {
    final semantics = t.ensureSemantics();
    final app = await withDraws(t, 0);
    app.updateBalance(50000);
    await t.pumpWidget(hostApp(app, page(FreeToSpendCard(onShowLowPoint: () {}))));

    expectHeading(t, '自由に使える金額');
    expect(expectButton(t, '¥50,000').label, contains('50,000円'));
    expectButton(t, '買ったらどうなるか試す');
    semantics.dispose();
  });

  group('共通の部品（押せるものが 1 つだけのカード）', () {
    testWidgets('SectionCard: 印の無い InkWell だけでも、見出し・補足と分かれる', (t) async {
      final semantics = t.ensureSemantics();
      await t.pumpWidget(page(SectionCard(
        title: '見出し',
        subtitle: '補足',
        child: InkWell(onTap: () {}, child: const Text('行')),
      )));
      expectHeading(t, '見出し');
      expect(t.getSemantics(find.text('補足')), isSemantics(label: '補足', isHeader: false, hasTapAction: false));
      expect(expectButton(t, '行', flagged: false).label, '行');
      semantics.dispose();
    });

    testWidgets('SectionCard: 説明の文と ItemRow 1 行でも、行だけが押せる', (t) async {
      final semantics = t.ensureSemantics();
      await t.pumpWidget(page(SectionCard(
        title: '見出し',
        child: Column(children: [const Text('説明'), ItemRow(title: '行', caption: '行の補足', onTap: () {})]),
      )));
      expectHeading(t, '見出し');
      expect(t.getSemantics(find.text('説明')), isSemantics(label: '説明', isHeader: false, hasTapAction: false));
      expect(expectButton(t, '行', flagged: false).label, '行\n行の補足');
      semantics.dispose();
    });

    testWidgets('FormCard: 選ぶ欄が 1 つだけでも、見出し・補足と分かれる', (t) async {
      final semantics = t.ensureSemantics();
      await t.pumpWidget(page(FormCard(
        title: '見出し',
        caption: '補足',
        children: [PickField(label: '欄', value: '値', onTap: () {})],
      )));
      expectHeading(t, '見出し');
      expect(expectButton(t, '値').label, isNot(contains('補足')));
      semantics.dispose();
    });
  });
}
