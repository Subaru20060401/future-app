// 「買ったらどうなるか」を試す画面（Phase 7e）: 入力の読み取り・結論・表示・どこにも書かないこと。
// 計算そのものは test/domain/spending_simulation_test.dart（手計算と、本当に登録したときとの一致）。
// ここの期待値も下のデータから手で計算した。データは架空
//   今日は 2026-12-20（日）。口座 100,000円、確保額 20,000円、カード A（月末締め・翌月 27 日払い）
//   → 何も買わなければ、翌々月末まで 100,000円のまま。自由に使えるのは 80,000円
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/ui/features/home/view_models/spending_simulation_view_model.dart';
import 'package:my_counter_app/ui/features/home/widgets/free_to_spend_card.dart';
import 'package:my_counter_app/ui/features/home/widgets/spending_simulation_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/household_harness.dart';
import '../../support/test_app.dart';

void main() {
  Future<HouseholdHarness> data({bool card = true}) async {
    final a = await fixedApp(DateTime(2026, 12, 20, 10));
    a.currentBalance = 100000;
    a.balanceUpdatedAt = DateTime(2026, 12, 19, 9);
    a.session.store.transact('準備', (tx) => tx.data.reserveAmount = 20000);
    a.walletCash = 5000;
    a.showWalletCash = true;
    if (card) a.cardPaymentDays['A'] = 27;
    return a;
  }

  (SpendingSimulationState Function(), SpendingSimulationViewModel) open(HouseholdHarness a) {
    final c = containerFor(a);
    addTearDown(c.dispose);
    c.listen(spendingSimulationProvider, (_, _) {});
    return (() => c.read(spendingSimulationProvider), c.read(spendingSimulationProvider.notifier));
  }

  group('入力', () {
    test('はじめは、今日・カード・一括。金額が空のうちは何も言わない', () async {
      final (s, _) = open(await data());
      expect((s().date, s().way, s().card, s().count), (DateTime(2026, 12, 20), PayWay.card, 'A', 1));
      expect((s().firstDate, s().lastDate), (DateTime(2026, 12, 20), DateTime(2027, 2, 28)));
      expect((s().problem, s().impact), (null, null));
    });

    test('使う日は、今日から翌々月末まで（開いたまま日付が変わって過ぎた日・範囲の後は、端の日にする）', () async {
      final (s, vm) = open(await data());
      vm.setDate(DateTime(2026, 12, 19));
      expect(s().date, DateTime(2026, 12, 20));
      vm.setDate(DateTime(2027, 3, 1));
      expect(s().date, DateTime(2027, 2, 28));
    });

    test('読めない金額・0円・大きすぎる額は、計算せずに理由を出す', () async {
      final (s, vm) = open(await data());
      for (final (text, reason) in [
        ('abc', '金額は0以上の数字で入力してください'),
        ('-5', '金額は0以上の数字で入力してください'),
        ('0', '1円以上の金額を入力してください'),
        ('9999999999999', '金額が大きすぎます'),
      ]) {
        vm.setAmount(text);
        expect(s().problem, contains(reason), reason: text);
        expect(s().impact, isNull, reason: text);
      }
      vm.setAmount('30,000');
      expect((s().problem, s().impact!.months.last.after), (null, 70000));
    });

    test('分割できない額は理由を出す（A は 3,000円から）', () async {
      final (s, vm) = open(await data());
      vm
        ..setAmount('2999')
        ..setCount(3);
      expect(s().problem, 'Aで分割できるのは ¥3,000 からです');
      vm.setAmount('3000');
      expect(s().problem, isNull);
      // 口座からすぐ払うなら、回数は関係ない
      vm
        ..setAmount('2999')
        ..setWay(PayWay.account);
      expect((s().problem, s().impact!.months.first.after), (null, 97001));
    });

    test('カードが無ければ口座払いから始まる。デビット・その他は選べない', () async {
      final a = await data(card: false);
      a.cardPaymentDays['三井デビット'] = 26;
      final (s, vm) = open(a);
      expect((s().way, s().cards.length, s().card), (PayWay.account, 0, null));
      vm
        ..setAmount('1000')
        ..setWay(PayWay.card);
      expect(s().problem, contains('カードの締め日・引き落とし日'));
      expect(s().impact, isNull);
    });

    test('カードの規則で手数料がかからない回数では「手数料なし」を出さない', () async {
      final a = await data();
      a.cardPaymentDays['Amazonマスター'] = 26;
      final (s, vm) = open(a);
      vm
        ..setCard('Amazonマスター')
        ..setCount(3);
      expect(s().cardIsFree, isTrue);
      vm.setCount(6);
      expect(s().cardIsFree, isFalse);
    });

    test('開いている間に残高が変わったら、新しい残高で出し直す。入れたものは残る', () async {
      final a = await data();
      final (s, vm) = open(a);
      vm.setAmount('30000');
      expect(s().impact!.months.last.after, 70000);
      a.session.store.transact('残高', (tx) => tx.data.currentBalance = 50000);
      await settle();
      expect((s().impact!.months.last.before, s().impact!.months.last.after), (50000, 20000));
    });
  });

  test('結論: 足りる・確保額を下回る・足りない・財布より多い', () async {
    final (s, vm) = open(await data());
    void expectVerdict(String amount, SpendingVerdict v) {
      vm.setAmount(amount);
      expect(s().verdict, v, reason: amount);
    }

    // 100,000 − 80,000 = 20,000 はちょうど確保額。1 円増えると下回る
    expectVerdict('80000', SpendingVerdict.enough);
    expectVerdict('80001', SpendingVerdict.belowReserve);
    expectVerdict('100000', SpendingVerdict.belowReserve);
    expectVerdict('100001', SpendingVerdict.shortfall);
    // 口座からすぐ払って、残高がマイナスになる（このあと引き落としが 1 つも無くても「足りない」）
    vm.setWay(PayWay.account);
    expectVerdict('80000', SpendingVerdict.enough);
    expectVerdict('80001', SpendingVerdict.belowReserve);
    expectVerdict('100001', SpendingVerdict.shortfall);
    vm.setWay(PayWay.cash);
    expectVerdict('5000', SpendingVerdict.enough);
    expectVerdict('5001', SpendingVerdict.overWallet);
  });

  test('請求がもう銀行で確定している月に落ちるものは「足りる」と言わない', () async {
    final a = await data();
    a.payments.add(bank('A', 10000, DateTime(2027, 1, 27)));
    final (s, vm) = open(a);
    vm.setAmount('50000');
    expect((s().verdict, s().impact!.months.last.after), (SpendingVerdict.notCounted, 90000));
    // 1 月使うものは 2 月の請求（3/1。2/27 は土曜）なので、見込みの範囲より後
    vm.setDate(DateTime(2027, 1, 5));
    expect((s().verdict, s().impact!.later), (SpendingVerdict.enough, 50000));
  });

  Future<void> pump(WidgetTester t, HouseholdHarness a, {double width = 390, double scale = 1}) async {
    t.view.physicalSize = Size(width, 2400);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(hostApp(
      a,
      MaterialApp(
        builder: (c, child) =>
            MediaQuery(data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(scale)), child: child!),
        home: Scaffold(body: SingleChildScrollView(child: FreeToSpendCard(onShowLowPoint: () {}))),
      ),
    ));
    await t.tap(find.text('買ったらどうなるか試す'));
    await t.pumpAndSettle();
    expect(find.byType(SpendingSimulationScreen), findsOneWidget);
  }

  Future<void> choose(WidgetTester t, Type dropdown, String item) async {
    await t.tap(find.byType(dropdown).last);
    await t.pumpAndSettle();
    await t.tap(find.text(item).last);
    await t.pumpAndSettle();
  }

  testWidgets('ホームのカードから開いて、金額を入れると、落ちる日と前後が出る', (t) async {
    final a = (await t.runAsync(data))!;
    await pump(t, a);
    expect(find.textContaining('金額を入れると'), findsOneWidget);
    await t.enterText(find.byType(TextField), '30000');
    await t.pump();
    expect(find.text('翌々月末まで、残高は足りる見込みです'), findsOneWidget);
    expect(find.text('1月27日（水）'), findsOneWidget);
    expect(find.text('−¥30,000'), findsOneWidget);
    expect(find.text('12月末の残高'), findsOneWidget);
    // 12月末 100,000→100,000、1月末・2月末・いちばん少ない残高 100,000→70,000、自由に使える 80,000→50,000
    expect(find.text('¥70,000'), findsNWidgets(3));
    expect(find.text('¥80,000'), findsOneWidget);
    expect(find.text('¥50,000'), findsOneWidget);
  });

  testWidgets('分割: 月額・合計・手数料と、見込みより後の分', (t) async {
    final a = (await t.runAsync(data))!;
    await pump(t, a);
    await t.enterText(find.byType(TextField), '30000');
    await choose(t, DropdownButtonFormField<int>, '3回の分割');
    // 手数料 30,000 × 15% × 3/12 = 1,125 → 合計 31,125、毎月 10,375。2/27 は土曜なので 2 回目は 3/1（範囲の後）
    expect(find.text('1月27日（水）'), findsOneWidget);
    expect(find.text('−¥10,375'), findsOneWidget);
    expect(find.text('−¥20,750'), findsOneWidget);
    expect(find.text('¥10,375'), findsOneWidget);
    expect(find.text('¥31,125'), findsOneWidget);
    expect(find.textContaining('手数料は ¥1,125（年率 15.0%）'), findsOneWidget);
    await t.tap(find.text('手数料なし'));
    await t.pumpAndSettle();
    expect(find.text('手数料はかかりません'), findsOneWidget);
    expect(find.text('−¥10,000'), findsOneWidget);
  });

  testWidgets('現金: 口座は変わらず、財布だけが減る', (t) async {
    final a = (await t.runAsync(data))!;
    await pump(t, a);
    await t.enterText(find.byType(TextField), '2000');
    await t.tap(find.text('現金'));
    await t.pump();
    expect(find.text('口座の見込みは変わりません'), findsOneWidget);
    expect(find.text('¥5,000'), findsOneWidget);
    expect(find.text('¥3,000'), findsOneWidget);
    expect(find.text('残高の見込み'), findsNothing);
  });

  testWidgets('財布の現金を設定で隠しているときは、記録していない額と比べない', (t) async {
    final a = (await t.runAsync(data))!;
    a.showWalletCash = false;
    await pump(t, a);
    await t.enterText(find.byType(TextField), '9000');
    await t.tap(find.text('現金'));
    await t.pump();
    expect(find.text('口座の見込みは変わりません'), findsOneWidget);
    expect(find.text('財布の現金'), findsNothing);
  });

  testWidgets('足りなくなるときは、いつ・いくらかを出す。もともと足りないなら、それも書く', (t) async {
    final a = (await t.runAsync(data))!;
    a.plannedExpenses.add(PlannedExpense(id: 'x', title: '旅行', amount: 110000, date: DateTime(2027, 2, 5)));
    await pump(t, a);
    await t.enterText(find.byType(TextField), '120000');
    await t.pump();
    expect(find.text('1月27日に、残高が ¥20,000 足りなくなる見込みです'), findsOneWidget);
    expect(find.text('この支払いがなくても、2月5日に ¥10,000 足りない見込みです'), findsOneWidget);
  });

  testWidgets('どこにも書かない（家計データ・変更の番号・端末の保存・中身のハッシュ・カレンダー）', (t) async {
    final a = (await t.runAsync(data))!;
    await t.runAsync(() async {
      a.session.saveData();
      await settle();
    });
    final prefs = (await t.runAsync(SharedPreferences.getInstance))!;
    Map<String, Object?> stored() => {for (final k in prefs.getKeys()) k: prefs.get(k)};
    final before = (exportWithoutStamp(a), a.session.store.revision, a.session.contentHash, stored(), a.session.store.state.dataUpdatedAt);
    expect(before.$4, isNotEmpty);
    await pump(t, a);
    await t.enterText(find.byType(TextField), '30000');
    await choose(t, DropdownButtonFormField<int>, '3回の分割');
    for (final way in ['口座からすぐ', '現金', 'カード']) {
      await t.tap(find.widgetWithText(ChoiceChip, way));
      await t.pump();
    }
    await t.pageBack();
    await t.pumpAndSettle();
    await t.runAsync(settle);
    await t.runAsync(prefs.reload);
    expect(exportWithoutStamp(a), before.$1);
    expect((a.session.store.revision, a.session.contentHash), (before.$2, before.$3));
    expect(stored(), before.$4);
    expect(a.session.store.state.dataUpdatedAt, before.$5);
  });

  for (final (width, scale) in [(320.0, 1.0), (320.0, 2.0), (1200.0, 1.0)]) {
    testWidgets('幅 ${width.toInt()}・文字 $scale 倍で、はみ出さない', (t) async {
      final a = (await t.runAsync(data))!;
      await pump(t, a, width: width, scale: scale);
      await t.enterText(find.byType(TextField), '99999999');
      await choose(t, DropdownButtonFormField<int>, '36回の分割');
      expect(find.textContaining('足りなくなる見込みです'), findsOneWidget);
      expect(t.takeException(), isNull);
    });
  }
}
