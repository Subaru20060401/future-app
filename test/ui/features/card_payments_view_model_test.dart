// 支払い管理の「カード」タブの ViewModel のテスト（Phase 5-5a）。期待値は下のデータから手で数えた。
// 💡 時計は 2026-12-18。データは架空。
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:my_counter_app/app/providers.dart';
import '../../support/household_harness.dart';
import 'package:my_counter_app/ui/features/payments/view_models/card_payments_view_model.dart';
import 'package:my_counter_app/ui/features/payments/view_models/card_usage_form_view_model.dart';

import '../../support/test_app.dart' show containerFor, testClock;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  // 12 月の明細:
  //   a 楽天カード   5,000  12/3  利用  スーパー
  //   b 楽天カード   1,200  12/10 利用  コンビニ（支払済み＝合計には入る）
  //   c 三井OLIVE    3,000  12/5  利用  本屋
  //   d 楽天カード     800  12/7  利用  記録のみ（合計に入れない）
  //   e 三菱UFJカード 9,999 12/10 引落確定（既定では出さない）
  //   z Amazonマスター（Amazon の明細）は 11 月
  // 11 月: f 三井OLIVE 7,000 11/20 利用
  // 分割: 楽天カードで 12 月から月 3,000（12 回）
  Future<(HouseholdHarness, ProviderContainer)> setup() async {
    final app = HouseholdHarness(clock: testClock);
    await app.ready;
    app.payments.addAll([
      Payment(id: 'a', cardName: '楽天カード', amount: 5000, paymentDate: DateTime(2026, 12, 3), source: PaymentSource.usage, note: 'スーパー'),
      Payment(id: 'b', cardName: '楽天カード', amount: 1200, paymentDate: DateTime(2026, 12, 10), source: PaymentSource.usage, note: 'コンビニ', paid: true),
      Payment(id: 'c', cardName: '三井OLIVE', amount: 3000, paymentDate: DateTime(2026, 12, 5), source: PaymentSource.usage, note: '本屋'),
      Payment(id: 'd', cardName: '楽天カード', amount: 800, paymentDate: DateTime(2026, 12, 7), source: PaymentSource.usage, infoOnly: true),
      Payment(id: 'e', cardName: '三菱UFJカード', amount: 9999, paymentDate: DateTime(2026, 12, 10), source: PaymentSource.bank),
      Payment(id: 'f', cardName: '三井OLIVE', amount: 7000, paymentDate: DateTime(2026, 11, 20), source: PaymentSource.usage),
      Payment(id: 'z', cardName: 'Amazonマスター', amount: 2500, paymentDate: DateTime(2026, 11, 8), source: PaymentSource.usage, sourceId: 'amazon#test-1'),
    ]);
    app.installments.add(Installment(
      id: 'i', name: 'PC', cardName: '楽天カード', totalAmount: 36000,
      installmentCount: 12, remainingMonths: 12, monthlyAmount: 3000, interestRate: 0,
      startDate: DateTime(2026, 12),
    ));
    final c = containerFor(app);
    addTearDown(c.dispose);
    c.listen(cardPaymentsViewModelProvider, (_, _) {});
    return (app, c);
  }

  CardPaymentsViewModel vm(ProviderContainer c) => c.read(cardPaymentsViewModelProvider.notifier);
  CardPaymentsState st(ProviderContainer c) => c.read(cardPaymentsViewModelProvider);
  List<String> ids(ProviderContainer c) => [for (final r in st(c).rows) r.id];

  test('初期は時計の今月・すべてのカード・日付が新しい順。引落確定は出さない', () async {
    final (_, c) = await setup();
    final s = st(c);
    expect(s.month, DateTime(2026, 12));
    expect(ids(c), ['b', 'd', 'c', 'a']);
    expect(s.cards, ['三井OLIVE', '楽天カード']);
    // 明細 5,000＋1,200＋3,000＝9,200（記録のみの 800 は入れない）。分割は楽天の 3,000
    expect((s.shownTotal, s.installmentPart, s.total), (9200, 3000, 12200));
  });

  test('カードで絞ると、そのカードの明細と分割だけ', () async {
    final (_, c) = await setup();
    vm(c).setFilterCard('楽天カード');
    expect(ids(c), ['b', 'd', 'a']);
    expect((st(c).shownTotal, st(c).installmentPart, st(c).total), (6200, 3000, 9200));
    vm(c).setFilterCard('三井OLIVE');
    expect(ids(c), ['c']);
    expect((st(c).shownTotal, st(c).installmentPart), (3000, 0));
  });

  test('検索は利用先・カード名・金額の部分一致。検索中は分割を足さない', () async {
    final (_, c) = await setup();
    vm(c).setSearch('コンビニ');
    expect(ids(c), ['b']);
    expect((st(c).shownTotal, st(c).installmentPart), (1200, 0));
    vm(c).setSearch('三井');
    expect(ids(c), ['c']);
    // 数字だけなら金額の部分一致（3000 は「300」を含む。5000・1200・800 は含まない）
    vm(c).setSearch('300');
    expect(ids(c), ['c']);
    vm(c).setSearch(' ');
    expect(ids(c), ['b', 'd', 'c', 'a'], reason: '空白だけは検索しない');
    expect(st(c).installmentPart, 3000);
  });

  test('並べ替え', () async {
    final (_, c) = await setup();
    vm(c).setSort(PaymentSort.dateAsc);
    expect(ids(c), ['a', 'c', 'd', 'b']);
    vm(c).setSort(PaymentSort.amountAsc);
    expect(ids(c), ['d', 'b', 'c', 'a']);
    vm(c).setSort(PaymentSort.amountDesc);
    expect(ids(c), ['a', 'c', 'b', 'd']);
  });

  test('引落確定も出すと、確定の明細とカードが増える', () async {
    final (_, c) = await setup();
    vm(c).setShowBank(true);
    expect(ids(c), ['b', 'e', 'd', 'c', 'a']);
    expect(st(c).cards, ['三井OLIVE', '三菱UFJカード', '楽天カード']);
    // 9,200＋9,999＝19,199。楽天は確定していないので分割 3,000 はそのまま
    expect((st(c).shownTotal, st(c).installmentPart), (19199, 3000));
  });

  test('月を動かす。その月に無いカードで絞っていたら外し、戻っても元に戻さない（以前と同じ）', () async {
    final (_, c) = await setup();
    vm(c).setFilterCard('楽天カード');
    vm(c).previousMonth();
    expect(st(c).month, DateTime(2026, 11));
    expect(st(c).filterCard, isNull);
    expect(ids(c), ['f', 'z']);
    // 11 月は分割がまだ始まっていない
    expect((st(c).shownTotal, st(c).installmentPart), (9500, 0));
    vm(c).nextMonth();
    expect(st(c).filterCard, isNull);
    expect(ids(c), ['b', 'd', 'c', 'a']);
  });

  test('家計データが変わっても絞り込みは保つ', () async {
    final (_, c) = await setup();
    vm(c).setFilterCard('三井OLIVE');
    vm(c).setSort(PaymentSort.amountDesc);
    c.read(cardRepositoryProvider).addPayment(cardName: '三井OLIVE', amount: 4500, date: DateTime(2026, 12, 15), note: '靴');
    expect(st(c).filterCard, '三井OLIVE');
    expect([for (final r in st(c).rows) r.amount], [4500, 3000]);
  });

  test('行は値を写す（Amazon の明細だけ付け替えられる・分割できる金額か）', () async {
    final (_, c) = await setup();
    final rows = {for (final r in st(c).rows) r.id: r};
    // 楽天 5,000 は 3,000 以上で分割できる。1,200・800 はできない。三井 3,000 は 1,000 以上でできる
    expect([for (final id in ['a', 'b', 'c', 'd']) rows[id]!.canInstallment], [true, false, true, false]);
    expect(rows.values.any((r) => r.canMoveCard), isFalse);
    expect((rows['b']!.statusLabel, rows['d']!.statusLabel, rows['a']!.statusLabel), ('支払済み', '記録のみ', null));
    vm(c).previousMonth();
    final z = st(c).rows.firstWhere((r) => r.id == 'z');
    expect(z.canMoveCard, isTrue);
  });

  test('どの引き落としに入るか（引落確定・記録のみは出さない）', () async {
    final (_, c) = await setup();
    vm(c).setShowBank(true);
    final rows = {for (final r in st(c).rows) r.id: r};
    // 楽天カード（29 日引落・月末締め）の 12/3 の利用 → 1/29（金）
    expect(vm(c).drawOf(rows['a']!)!.drawDate, DateTime(2027, 1, 29));
    expect(vm(c).drawOf(rows['d']!), isNull);
    expect(vm(c).drawOf(rows['e']!), isNull);
  });

  test('明細の操作は Repository の取引（メモ・支払済み・削除・分割）', () async {
    final (app, c) = await setup();
    vm(c).setNote('a', '  八百屋 ');
    vm(c).togglePaid('a');
    var a = st(c).rows.firstWhere((r) => r.id == 'a');
    expect((a.note, a.paid), ('八百屋', true));

    vm(c).remove('c');
    expect(ids(c), ['b', 'd', 'a']);
    expect(app.trashedPayments.map((p) => p.id), ['c']);
    // ⚠️ 消えた明細の支払済みを切り替えても何も起きない（以前は例外になった）
    vm(c).togglePaid('c');

    vm(c).convertToInstallment('a', 1); // 2 回未満は何もしない
    vm(c).convertToInstallment('a', 30000); // 桁を間違えた回数も何もしない
    expect(ids(c), contains('a'));
    vm(c).convertToInstallment('a', 3);
    expect(ids(c), ['b', 'd']);
    expect(app.installments.where((i) => i.totalAmount == 5000 && i.installmentCount == 3), hasLength(1));
  });

  test('Amazon の付け替え先に「その他」は出さない。Amazon でない明細は付け替えない', () async {
    final (_, c) = await setup();
    final targets = vm(c).amazonTargets();
    expect(targets, isNot(contains('その他')));
    expect(targets, contains('楽天カード'));
    expect(vm(c).moveAmazon('a', '三井OLIVE'), isFalse);
    expect(vm(c).moveAmazon('z', '楽天カード'), isTrue);
  });

  group('カードの利用を追加', () {
    test('金額が読めない・0 円なら理由を返して何も足さない。桁区切りは読む', () async {
      final (app, c) = await setup();
      c.listen(cardUsageFormViewModelProvider, (_, _) {});
      final form = c.read(cardUsageFormViewModelProvider.notifier);
      final s = c.read(cardUsageFormViewModelProvider);
      expect(s.cards.last, 'その他');
      expect(s.initialDate, testClock());
      final before = app.payments.length;
      expect(form.add(card: '楽天カード', amountText: '', date: DateTime(2026, 12, 18), note: ''), '利用額を入力してください');
      expect(form.add(card: '楽天カード', amountText: '0', date: DateTime(2026, 12, 18), note: ''), '利用額を入力してください');
      expect(app.payments.length, before);
      expect(form.add(card: '楽天カード', amountText: '1,500', date: DateTime(2026, 12, 18), note: ' 雑貨 '), isNull);
      final p = app.payments.last;
      expect((p.cardName, p.amount, p.paymentDate, p.source, p.note),
          ('楽天カード', 1500, DateTime(2026, 12, 18), PaymentSource.manual, '雑貨'));
      // 💡 一覧にもすぐ出る
      expect(st(c).rows.first.amount, 1500);
    });

    test('どの引き落としに入るかを出す（未登録のカードは drawDate が null）', () async {
      final (_, c) = await setup();
      c.listen(cardUsageFormViewModelProvider, (_, _) {});
      final form = c.read(cardUsageFormViewModelProvider.notifier);
      expect(form.drawOf('楽天カード', DateTime(2026, 12, 3))!.drawDate, DateTime(2027, 1, 29));
      expect(form.drawOf('三菱UFJカード', DateTime(2026, 12, 3))!.drawDate, isNull);
    });
  });
}
