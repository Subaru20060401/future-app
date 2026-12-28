// ホームの並びと表示（Phase 7f）: 変えた並びでホームが出ること・たたむ／開く・警告は隠せないこと・端末だけに保存すること。
// データは架空（rich_fixture。今日は 2026-11-19）
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:my_counter_app/app/home_layout.dart';
import 'package:my_counter_app/domain/pending/pending.dart';
import 'package:my_counter_app/ui/features/home/widgets/home_layout_screen.dart';
import 'package:my_counter_app/ui/features/home/widgets/home_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/household_harness.dart';
import '../../support/rich_fixture.dart';
import '../../support/test_app.dart';

void main() {
  Future<HouseholdHarness> pump(WidgetTester t, Widget screen,
      {HomeLayout layout = HomeLayout.initial, Size size = const Size(390, 6000), double scale = 1, void Function(HouseholdHarness)? prepare}) async {
    await initializeDateFormatting('ja_JP');
    final app = (await t.runAsync(() => richApp(DateTime(2026, 11, 19, 10))))!;
    prepare?.call(app);
    app.deviceSettings.debugReplace(app.deviceSettings.value.copyWith(homeLayout: layout));
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(hostApp(
      app,
      MaterialApp(
        locale: const Locale('ja'),
        supportedLocales: const [Locale('ja')],
        localizationsDelegates: const [
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        builder: (c, child) =>
            MediaQuery(data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(scale)), child: child!),
        home: screen,
      ),
    ));
    await t.pump(const Duration(seconds: 2));
    return app;
  }

  double top(WidgetTester t, String text) => t.getTopLeft(find.text(text)).dy;
  HomeLayout stored(HouseholdHarness a) => a.deviceSettings.value.homeLayout;

  group('ホーム', () {
    testWidgets('既定: 目安はたたんであり、「詳しく見る」で開く', (t) async {
      await pump(t, const HomeScreen());
      expect(find.text('次の引き落とし'), findsOneWidget);
      expect(find.textContaining('収支の内訳・扶養・社保の壁・目標貯金'), findsOneWidget);
      expect(find.text('年間サマリー'), findsNothing);
      await t.tap(find.text('詳しく見る'));
      await t.pump();
      expect(find.text('年間サマリー'), findsOneWidget);
      await t.tap(find.text('詳しい内容をたたむ'));
      await t.pump();
      expect(find.text('年間サマリー'), findsNothing);
    });

    // ⚠️ 以前は、入力欄にデビットを引く前の額が入っていて、そのまま保存を押すと引いたデビットが戻っていた（2026-12-24）
    testWidgets('残高の書き直し: 欄には画面に出ている額が入り、そのまま保存しても残高は変わらない', (t) async {
      late int shown;
      final app = await pump(t, const HomeScreen(), prepare: (a) {
        a.updateBalance(200000);
        a.payments.add(usage('テストデビット', 1500, DateTime(2026, 11, 19, 10, 30)));
        shown = a.effectiveBalance;
      });
      expect(shown, 198500);
      expect(find.text('入力した ¥200,000 から、その後のデビット −¥1,500 を引いています'), findsOneWidget);
      await t.tap(find.byTooltip('口座の残高を書き直す'));
      await t.pump(const Duration(seconds: 1));
      expect(t.widget<TextField>(find.byType(TextField)).controller!.text, '198500');
      await t.tap(find.text('保存'));
      await t.pump(const Duration(seconds: 1));
      expect(app.effectiveBalance, isNot(200000));
      expect(app.currentBalance, 198500);
    });

    testWidgets('残高から引いたあとで消えたデビットは、戻していることを言う', (t) async {
      await pump(t, const HomeScreen(), prepare: (a) {
        a.updateBalance(200000);
        a.addPayment(cardName: 'テストデビット', amount: 1500, date: DateTime(2026, 11, 20));
        a.addWithdrawal(date: DateTime(2026, 11, 19), amount: 1000);
        a.removePayment(a.payments.last.id);
        expect((a.currentBalance, a.effectiveBalance), (197500, 199000));
      });
      expect(find.text('残高から引いたあとで消えた・減ったデビット ¥1,500 を戻しています'), findsOneWidget);
    });

    testWidgets('選んだ並び・置き場所で出る。「開いておく」ならはじめから開く', (t) async {
      final layout = HomeLayout.initial
          .move(HomeSection.draws, HomePlace.shown, 0)
          .move(HomeSection.years, HomePlace.shown, 1)
          .move(HomeSection.actions, HomePlace.hidden)
          .withMoreOpen(true);
      await pump(t, const HomeScreen(), layout: layout);
      expect(top(t, '次の引き落とし'), lessThan(top(t, '年間サマリー')));
      expect(top(t, '年間サマリー'), lessThan(top(t, 'いまの残高')));
      expect(find.text('口座に入金'), findsNothing);
      expect(find.text('詳しい内容をたたむ'), findsOneWidget);
    });

    testWidgets('たたむ項目が無ければ「詳しく見る」を出さない。全部隠しても並びを変えるボタンは残る', (t) async {
      var layout = HomeLayout.initial;
      for (final s in HomeSection.values) {
        layout = layout.move(s, HomePlace.hidden);
      }
      await pump(t, const HomeScreen(), layout: layout);
      expect(find.text('詳しく見る'), findsNothing);
      expect(find.text('いまの残高'), findsNothing);
      expect(find.text('ホームの並びと表示を変える'), findsOneWidget);
    });

    testWidgets('残高不足の見込みは、並びに関わらずいちばん上に出る', (t) async {
      await pump(t, const HomeScreen(),
          layout: HomeLayout.initial.move(HomeSection.forecast, HomePlace.hidden).move(HomeSection.draws, HomePlace.hidden),
          prepare: (a) => a.currentBalance = 1000);
      expect(top(t, '引き落としに足りない日'), lessThan(top(t, 'いまの残高')));
    });

    // 引落日の設定（27 日）から離れた日の銀行確定は、どちらの月の請求か決められない
    void unknownBill(HouseholdHarness a) {
      a.cardPaymentDays['架空カード'] = 27;
      a.payments.add(bank('架空カード', 5000, DateTime(2026, 11, 12)));
    }

    testWidgets('確認待ちを隠していても、見込みに関わるもの（請求の月が決まらない確定）は上に出る', (t) async {
      final a = await pump(t, const HomeScreen(),
          prepare: unknownBill, layout: HomeLayout.initial.move(HomeSection.notices, HomePlace.more));
      final n = a.homeNotices.where((n) => n.kind.changesForecast).length;
      expect(a.homeNotices.where((n) => n.kind == HomeNoticeKind.bankBillMonthUnknown), hasLength(1));
      expect(find.text('見込みの金額に関わる確認待ちが$n件あります'), findsOneWidget);
      await t.tap(find.text('見る'));
      await t.pumpAndSettle();
      expect(find.textContaining('架空カード'), findsWidgets);
    });

    test('隠していても知らせるのは、答えるまで見込みが正しくならないかもしれないものだけ', () {
      expect({for (final k in HomeNoticeKind.values) if (k.changesForecast) k}, {
        HomeNoticeKind.unsureDifference,
        HomeNoticeKind.salaryRecord,
        HomeNoticeKind.straySalary,
        HomeNoticeKind.unlinkedShifts,
        HomeNoticeKind.installmentWithoutCard,
        HomeNoticeKind.bankBillMonthUnknown,
      });
    });

    testWidgets('確認待ちがいつもの場所に出ていれば、上には重ねて出さない', (t) async {
      await pump(t, const HomeScreen(), prepare: unknownBill);
      expect(find.textContaining('見込みの金額に関わる確認待ち'), findsNothing);
      expect(find.textContaining('確認待ち（'), findsOneWidget);
    });

    for (final (name, layout) in [
      ('既定', HomeLayout.initial),
      ('右の列に置く項目が無い', [HomeSection.notices, HomeSection.draws, HomeSection.actions, HomeSection.schedule]
          .fold(HomeLayout.initial, (l, s) => l.move(s, HomePlace.hidden))),
    ]) {
      testWidgets('広い画面（$name）で、はみ出さない', (t) async {
        await pump(t, const HomeScreen(), layout: layout.withMoreOpen(true), size: const Size(1280, 6000));
        expect(t.takeException(), isNull);
        final side = find.text('次の引き落とし');
        expect(side, name == '既定' ? findsOneWidget : findsNothing);
        if (name == '既定') expect(t.getTopLeft(side).dx, greaterThan(640));
      });
    }
  });

  group('並びを変える画面', () {
    testWidgets('置き場所をメニューで変え、初期に戻せる', (t) async {
      final a = await pump(t, const HomeLayoutScreen(), size: const Size(390, 1600));
      final reset = find.widgetWithText(TextButton, '初期に戻す');
      expect(t.widget<TextButton>(reset).onPressed, isNull);
      await t.tap(find.byTooltip('目標貯金の置き場所'));
      await t.pumpAndSettle();
      await t.tap(find.text('いつも出す').last);
      await t.pumpAndSettle();
      expect(stored(a).at(HomePlace.shown).last, HomeSection.goal);
      await t.tap(find.byType(Switch));
      await t.pumpAndSettle();
      expect(stored(a).moreOpen, isTrue);
      await t.tap(reset);
      await t.pumpAndSettle();
      expect(stored(a), HomeLayout.initial);
    });

    Future<void> drag(WidgetTester t, String label, double dy) async {
      final handle = find.descendant(
          of: find.ancestor(of: find.text(label), matching: find.byType(Card)), matching: find.byIcon(Icons.drag_handle));
      final g = await t.startGesture(t.getCenter(handle));
      await t.pump(const Duration(milliseconds: 100));
      for (var i = 0; i < 20; i++) {
        await g.moveBy(Offset(0, dy / 20));
        await t.pump(const Duration(milliseconds: 20));
      }
      await g.up();
      await t.pumpAndSettle();
    }

    testWidgets('つまみで動かす: 同じ所の中・見出しをまたぐ・いちばん上の見出しより上', (t) async {
      final a = await pump(t, const HomeLayoutScreen(), size: const Size(390, 1600));
      // 「次の引き落とし」を「いまの残高」の上へ
      await drag(t, '次の引き落とし', top(t, 'いまの残高') - top(t, '次の引き落とし') - 10);
      expect(stored(a).at(HomePlace.shown).take(2), [HomeSection.draws, HomeSection.balance]);
      // 「年間サマリー」をいちばん上の見出しよりも上へ → いちばん上の項目になる
      await drag(t, '年間サマリー', -t.getTopLeft(find.text('年間サマリー')).dy);
      expect(stored(a).at(HomePlace.shown).first, HomeSection.years);
      expect(stored(a).at(HomePlace.more), isNot(contains(HomeSection.years)));
      // 「いまの残高」をいちばん下へ → 出さない
      await drag(t, 'いまの残高', 1500 - top(t, 'いまの残高'));
      expect(stored(a).at(HomePlace.hidden), [HomeSection.balance]);
    });

    testWidgets('この端末だけに保存する（家計データ・書き出し・変更の番号は変わらない）。開き直しても同じ', (t) async {
      final a = await pump(t, const HomeLayoutScreen(), size: const Size(390, 1600));
      final before = (exportWithoutStamp(a), a.session.store.revision, a.session.contentHash);
      await t.runAsync(() => a.deviceSettings.setHomeLayout(HomeLayout.initial.move(HomeSection.wall, HomePlace.shown, 0)));
      expect((exportWithoutStamp(a), a.session.store.revision, a.session.contentHash), before);
      expect(a.exportJson(), isNot(contains('home_layout')));
      final prefs = (await t.runAsync(SharedPreferences.getInstance))!;
      expect(prefs.getString('local_home_layout'), stored(a).encode());
      final again = (await t.runAsync(() => reloadApp(DateTime(2026, 11, 19, 10))))!;
      expect(stored(again).at(HomePlace.shown).first, HomeSection.wall);
    });

    for (final (w, scale) in [(320.0, 1.0), (320.0, 2.0)]) {
      testWidgets('幅 ${w.toInt()}・文字 $scale 倍で、はみ出さない', (t) async {
        await pump(t, const HomeLayoutScreen(), size: Size(w, 2400), scale: scale);
        expect(t.takeException(), isNull);
      });
    }
  });
}
