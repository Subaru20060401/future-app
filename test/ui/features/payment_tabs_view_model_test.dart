// 支払い管理の「分割」「定期」「ローン」「ATM」タブ・上のバーの印・請求名の対応づけの ViewModel のテスト（Phase 5-5b）。
// 期待値は下のデータから手で計算した（計算式はそれぞれのテストのコメント）。
// 💡 時計は 2026-12-18 10:00。データは架空。
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:my_counter_app/app/providers.dart';
import '../../support/household_harness.dart';
import 'package:my_counter_app/ui/features/payments/view_models/billing_link_view_model.dart';
import 'package:my_counter_app/ui/features/payments/view_models/installments_view_model.dart';
import 'package:my_counter_app/ui/features/payments/view_models/loans_view_model.dart';
import 'package:my_counter_app/ui/features/payments/view_models/payment_screen_view_model.dart';
import 'package:my_counter_app/ui/features/payments/view_models/subscriptions_view_model.dart';
import 'package:my_counter_app/ui/features/payments/view_models/withdrawals_view_model.dart';

import '../../support/test_app.dart' show containerFor, testClock;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<(HouseholdHarness, ProviderContainer)> setup(void Function(HouseholdHarness app) seed) async {
    final app = HouseholdHarness(clock: testClock);
    await app.ready;
    // 💡 カードは架空の 2 枚だけにする（初回の既定のカードを消す）
    app.cardPaymentDays
      ..clear()
      ..addAll({'テストカード': 27, '楽天カード': 27});
    app.cardInterestRates['テストカード'] = 12.0;
    seed(app);
    final c = containerFor(app);
    addTearDown(c.dispose);
    return (app, c);
  }

  group('分割', () {
    // i1: PC   楽天カード   元金 36,000・12 回・金利 0・2026-12 から（最初の引落は 2027-01 → まだ 1 回も落ちていない）
    // i2: カメラ テストカード 元金 60,000・6 回・金利 12%・2025-01 から（2025 年中に全部落ちた → 完済）
    //     月額＝(60,000＋60,000×0.12×6/12＝3,600)÷6＝10,600。手数料＝10,600×6−60,000＝3,600
    void seed(HouseholdHarness app) => app.installments.addAll([
          Installment(id: 'i1', name: 'PC', cardName: '楽天カード', totalAmount: 36000,
              installmentCount: 12, remainingMonths: 12, monthlyAmount: 3000, startDate: DateTime(2026, 12)),
          Installment(id: 'i2', name: 'カメラ', cardName: 'テストカード', totalAmount: 60000,
              installmentCount: 6, remainingMonths: 6, monthlyAmount: 10600, interestRate: 12,
              startDate: DateTime(2025, 1, 10)),
        ]);

    Future<(HouseholdHarness, ProviderContainer, InstallmentsViewModel)> open() async {
      final (app, c) = await setup(seed);
      c.listen(installmentsViewModelProvider, (_, _) {});
      return (app, c, c.read(installmentsViewModelProvider.notifier));
    }

    test('一覧: 残り回数は経過から、手数料は金利込みの総額−元金。カードに「その他」は出さない', () async {
      final (_, c, _) = await open();
      final s = c.read(installmentsViewModelProvider);
      expect([for (final l in s.lines) (l.id, l.remaining, l.done, l.fee, l.monthly)], [
        ('i1', 12, false, 0, 3000),
        ('i2', 0, true, 3600, 10600),
      ]);
      expect(s.cards, ['テストカード', '楽天カード']);
    });

    test('編集の最初のカード: 選べないカード（空・その他）は未選択にする', () async {
      final (_, c, vm) = await open();
      final i1 = c.read(installmentsViewModelProvider).lines.first;
      expect(vm.initialCardOf(i1), '楽天カード');
      InstallmentLine withCard(String card) => InstallmentLine(id: 'x', name: 'x', cardName: card, totalAmount: 1,
          count: 2, interestRate: 0, fee: 0, remaining: 2, monthly: 1);
      expect(vm.initialCardOf(withCard('')), isNull);
      expect(vm.initialCardOf(withCard('その他')), isNull);
    });

    test('追加: 品名・総額・回数（2 回以上）・カードが無ければ理由を返して保存しない', () async {
      final (app, c, vm) = await open();
      final rev = c.read(householdRevisionProvider);
      expect(vm.add(name: ' ', totalText: '48000', countText: '4', card: '楽天カード'), '品名を入力してください');
      expect(vm.add(name: '自転車', totalText: '', countText: '4', card: '楽天カード'), '総額を入力してください');
      expect(vm.add(name: '自転車', totalText: '0', countText: '4', card: '楽天カード'), '総額を入力してください');
      expect(vm.add(name: '自転車', totalText: '48000', countText: '1', card: '楽天カード'), '回数は2回以上を入力してください');
      expect(vm.add(name: '自転車', totalText: '48000', countText: '', card: '楽天カード'), '回数は2回以上を入力してください');
      // 桁を間違えた回数（残り回数の計算が終わらず、アプリが開けなくなる。バックアップの取り込みも同じ上限で断る）
      expect(vm.add(name: '自転車', totalText: '48000', countText: '48000', card: '楽天カード'), '回数は1200回までで入力してください');
      expect(vm.planOfInput('楽天カード', '48000', '48000', interestFree: false), isNull);
      expect(vm.add(name: '自転車', totalText: '48000', countText: '4', card: null), 'カードを選んでください');
      expect(app.installments.length, 2);
      expect(c.read(householdRevisionProvider), rev, reason: '断ったときは保存しない');
    });

    // 💡 期待値を変えた（2026-12-23）: 以前は金利を渡しておらず、手入力の分割だけ 0%（月 12,000）になっていた。
    //   楽天カードは設定が無いので既定の 15%: 手数料 48,000×0.15×4÷12＝2,400 → (48,000＋2,400)÷4＝12,600
    test('追加: カンマ付きの総額も読む。金利はカードの設定から（見込みと保存が同じ）', () async {
      final (app, c, vm) = await open();
      expect(vm.add(name: ' 自転車 ', totalText: '48,000', countText: '4', card: '楽天カード'), isNull);
      final added = app.installments.last;
      expect((added.name, added.cardName, added.totalAmount, added.installmentCount, added.monthlyAmount),
          ('自転車', '楽天カード', 48000, 4, 12600));
      expect(added.interestRate, 15.0);
      expect(vm.planOfInput('楽天カード', '48,000', '4', interestFree: false)!.monthly, 12600);
      expect(added.startDate, testClock());
      expect(c.read(installmentsViewModelProvider).lines.length, 3);
    });

    test('編集: カードと回数を変えると新しいカードの金利で計算し直す（見込みと保存が同じ）', () async {
      final (app, _, vm) = await open();
      // テストカード（12%）で 6 回: 36,000×0.12×6/12＝2,160 → (36,000＋2,160)÷6＝6,360
      expect(vm.planOf('テストカード', 36000, 6).monthly, 6360);
      expect(vm.edit('i1', count: 6, card: 'テストカード'), isNull);
      final i1 = app.installments.firstWhere((e) => e.id == 'i1');
      expect((i1.cardName, i1.installmentCount, i1.interestRate, i1.monthlyAmount), ('テストカード', 6, 12.0, 6360));
    });

    test('編集: 1 回・カード未選択は断る。開いている間に消えていたら何も変えずに知らせる', () async {
      final (app, c, vm) = await open();
      expect(vm.edit('i1', count: 1, card: '楽天カード'), '2回以上を入力してください');
      expect(vm.edit('i1', count: 1201, card: '楽天カード'), '1200回までで入力してください');
      expect(vm.edit('i1', count: 6, card: null), 'カードを選んでください');
      vm.remove(c.read(installmentsViewModelProvider).lines.firstWhere((l) => l.id == 'i1'));
      final rev = c.read(householdRevisionProvider);
      expect(vm.edit('i1', count: 6, card: '楽天カード'), 'この分割払いは削除されています');
      expect(c.read(householdRevisionProvider), rev);
      expect([for (final i in app.installments) i.id], ['i2']);
    });
  });

  group('定期', () {
    // s1: 動画 990 円・毎月 10 日・口座振替・2026-12 から。s2: 音楽 1,080 円・25 日・テストカード・開始月なし（以前の版）
    void seed(HouseholdHarness app) => app.subscriptions.addAll([
          Subscription(id: 's1', title: '動画', amount: 990, payDay: 10, startMonth: DateTime(2026, 12)),
          Subscription(id: 's2', title: '音楽', amount: 1080, payDay: 25, method: 'テストカード'),
        ]);

    Future<(HouseholdHarness, ProviderContainer, SubscriptionsViewModel)> open() async {
      final (app, c) = await setup(seed);
      c.listen(subscriptionsViewModelProvider, (_, _) {});
      return (app, c, c.read(subscriptionsViewModelProvider.notifier));
    }

    test('一覧と今月。支払い方法の選択肢は「その他」も含む（以前と同じ）', () async {
      final (_, c, _) = await open();
      final s = c.read(subscriptionsViewModelProvider);
      expect([for (final l in s.lines) (l.id, l.methodLabel, l.startMonth)], [
        ('s1', '口座振替', DateTime(2026, 12)),
        ('s2', 'テストカード', null),
      ]);
      expect(s.thisMonth, DateTime(2026, 12));
      expect(s.cards, ['テストカード', '楽天カード', 'その他']);
    });

    test('最初に口座から落ちる月: 口座振替・手動は開始月、カードは翌月。開始月が未設定なら出さない', () async {
      final (_, _, vm) = await open();
      expect(vm.drawMonthOf('', DateTime(2026, 12)), DateTime(2026, 12));
      expect(vm.drawMonthOf(manualPayMethod, DateTime(2026, 12)), DateTime(2026, 12));
      expect(vm.drawMonthOf('テストカード', DateTime(2026, 12)), DateTime(2027, 1));
      expect(vm.drawMonthOf('テストカード', null), isNull);
    });

    test('追加: 名前・金額・支払日（1〜31）を確かめる。正しければ名前の前後の空白を除いて保存', () async {
      final (app, c, vm) = await open();
      final rev = c.read(householdRevisionProvider);
      String? add(String title, String amount, String day) =>
          vm.add(title: title, amountText: amount, payDayText: day, method: manualPayMethod, startMonth: DateTime(2027, 1));
      expect(add('', '7700', '5'), 'サービス名を入力してください');
      expect(add('ジム', '', '5'), '金額を入力してください');
      expect(add('ジム', '7700', '0'), '支払日は1〜31の日にちを入力してください');
      expect(add('ジム', '7700', '32'), '支払日は1〜31の日にちを入力してください');
      expect(add('ジム', '7700', ''), '支払日は1〜31の日にちを入力してください');
      expect(c.read(householdRevisionProvider), rev);
      expect(add(' ジム ', '7,700', '31'), isNull);
      final s = app.subscriptions.last;
      expect((s.title, s.amount, s.payDay, s.method, s.startMonth), ('ジム', 7700, 31, '手動', DateTime(2027, 1)));
    });

    test('設定の変更（支払い方法・開始月を未設定に）と削除', () async {
      final (app, c, vm) = await open();
      SubscriptionLine line(String id) => c.read(subscriptionsViewModelProvider).lines.firstWhere((l) => l.id == id);
      expect(vm.edit(line('s1'), method: 'テストカード', startMonth: null, endMonth: null), isNull);
      final s1 = app.subscriptions.firstWhere((e) => e.id == 's1');
      expect((s1.method, s1.startMonth), ('テストカード', null));
      vm.remove(line('s2'));
      expect([for (final s in app.subscriptions) s.id], ['s1']);
    });
  });

  group('ローン', () {
    // l1: 奨学金 元金 1,200,000・240 回・2027-04 から（まだ始まっていない）。月額 1,200,000÷240＝5,000
    //     完済予定＝2027-04 の 239 か月後＝2047-03
    // l2: 車 元金 600,000・60 回・2026-01 から・毎月 5 日・テストカード。頭金 100,000（2025-12-20）
    //     月額 600,000÷60＝10,000。今月（2026-12）は 12 回目＝10,000。残り＝60−11＝49 回、残債＝49×10,000＝490,000
    //     完済予定＝2026-01 の 59 か月後＝2030-12
    void seed(HouseholdHarness app) => app.loans.addAll([
          Loan(id: 'l1', name: '奨学金', principal: 1200000, totalCount: 240, startMonth: DateTime(2027, 4)),
          Loan(id: 'l2', name: '車', principal: 600000, totalCount: 60, startMonth: DateTime(2026, 1), payDay: 5,
              method: 'テストカード', downPayment: 100000, downPaymentDate: DateTime(2025, 12, 20)),
        ]);

    Future<(HouseholdHarness, ProviderContainer, LoansViewModel)> open() async {
      final (app, c) = await setup(seed);
      c.listen(loansViewModelProvider, (_, _) {});
      return (app, c, c.read(loansViewModelProvider.notifier));
    }

    test('一覧: 今月の額・残り回数・残債・完済予定は手計算どおり', () async {
      final (_, c, _) = await open();
      final s = c.read(loansViewModelProvider);
      expect(
          [
            for (final l in s.lines)
              (l.id, l.started, l.remainingCount, l.thisMonthAmount, l.remainingAmount, l.finishMonth, l.hasDownPayment)
          ],
          [
            ('l1', false, 240, 0, 1200000, DateTime(2047, 3), false),
            ('l2', true, 49, 10000, 490000, DateTime(2030, 12), true),
          ]);
      expect(s.cards, ['テストカード', '楽天カード']);
    });

    test('編集の入力欄の初期値はローンの値（任意の欄で 0 のものは空欄）。新規は今月から', () async {
      final (_, c, vm) = await open();
      expect(
          c.read(loansViewModelProvider).lines.last.input,
          LoanInput(
            name: '車',
            principalText: '600000',
            countText: '60',
            rateText: '0.0',
            payDayText: '5',
            startMonth: DateTime(2026, 1),
            method: 'テストカード',
            downText: '100000',
            downDate: DateTime(2025, 12, 20),
          ));
      expect(vm.newInput(), LoanInput(startMonth: DateTime(2026, 12)));
      expect((vm.newInput().countText, vm.newInput().payDayText), ('120', '27'));
    });

    test('見込み: 初回だけ違う契約は、保存後の計算と同じ丸め（元金 100・3%・3 回・初回 2 円 → 50 円×2）', () async {
      final (_, _, vm) = await open();
      // 手数料込み＝100＋100×0.03×3/12＝100.75 → 101。2 回目以降＝(101−2)÷2＝49.5 → 50。総額＝2＋50×2＝102
      final p = vm.preview(LoanInput(
          name: 'テスト', principalText: '100', countText: '3', rateText: '3', firstText: '2', startMonth: DateTime(2027, 1)));
      expect((p.valid, p.first, p.monthly, p.totalRepayment, p.finishMonth), (true, 2, 50, 102, DateTime(2027, 3)));
    });

    test('見込み: 頭金は総額に足す。回数 0・名前なしは保存できない', () async {
      final (_, _, vm) = await open();
      // 1,000,000÷36＝27,777.7… → 27,778。支払総額＝27,778×36＝1,000,008。総額＝頭金 200,000＋借入 1,000,000
      final p = vm.preview(LoanInput(
          name: '車', principalText: '1000000', countText: '36', downText: '200000', startMonth: DateTime(2027, 1)));
      expect((p.monthly, p.totalRepayment, p.downPayment, p.totalPrice), (27778, 1000008, 200000, 1200000));
      final zero = vm.preview(LoanInput(name: '車', principalText: '1000', countText: '0', startMonth: DateTime(2027, 1)));
      expect((zero.valid, zero.monthly, zero.totalRepayment, zero.finishMonth), (false, 0, 0, null));
      expect(vm.preview(LoanInput(name: ' ', countText: '3', startMonth: DateTime(2027, 1))).valid, isFalse);
    });

    test('追加: 名前・回数が無ければ断る。頭金は額と支払日の両方が要る（1 回の保存）', () async {
      final (app, c, vm) = await open();
      expect(vm.save(null, LoanInput(name: '', countText: '3', startMonth: DateTime(2027, 1))), '名前を入力してください');
      expect(vm.save(null, LoanInput(name: 'x', countText: '0', startMonth: DateTime(2027, 1))), '返済回数を入力してください');
      expect(vm.save(null, LoanInput(name: 'x', countText: '1201', startMonth: DateTime(2027, 1))), '返済回数は1200回までで入力してください');
      expect(app.loans.length, 2);

      // 頭金の額だけ（日付なし）→ 断る
      // ⚠️ 2026-12-24 に期待値を変えた: 以前は頭金を黙って捨てて、頭金なしのローンを足していた（見込みに頭金が入らない）
      var rev = c.read(householdRevisionProvider);
      LoanInput pc(String down) => LoanInput(name: 'PC', principalText: '120000', countText: '12', downText: down,
          downMethod: 'テストカード', startMonth: DateTime(2027, 2));
      expect(vm.save(null, pc('30000')), '頭金の支払日を選んでください');
      expect(c.read(householdRevisionProvider), rev);
      expect(vm.save(null, pc('')), isNull);
      expect(c.read(householdRevisionProvider), rev + 1, reason: '保存は 1 回');
      var l = app.loans.last;
      expect((l.name, l.principal, l.totalCount, l.payDay, l.downPayment, l.downPaymentDate, l.downPaymentMethod),
          ('PC', 120000, 12, 27, 0, null, ''));

      // 頭金の額と日付 → 頭金も同じ取引で
      // ⚠️ 2026-12-23 に期待値を変えた: 以前は返済日 40 を黙って 31 日にしていた。カード・定期の画面と同じく、理由を出して断る
      //   （GPT 再々レビュー R5: 入力の範囲をそろえる。打ち間違いを別の日で登録しない）
      rev = c.read(householdRevisionProvider);
      LoanInput bike(String payDay) => LoanInput(name: 'バイク', principalText: '300000', countText: '24', payDayText: payDay, downText: '50000',
          downDate: DateTime(2027, 1, 15), downMethod: 'テストカード', startMonth: DateTime(2027, 2));
      expect(vm.save(null, bike('40')), '返済日は1〜31の日にちを入力してください');
      expect(c.read(householdRevisionProvider), rev);
      expect(vm.save(null, bike('31')), isNull);
      expect(c.read(householdRevisionProvider), rev + 1);
      l = app.loans.last;
      expect((l.payDay, l.downPayment, l.downPaymentDate, l.downPaymentMethod), (31, 50000, DateTime(2027, 1, 15), 'テストカード'));
    });

    test('編集: 取引の中で当てる。返済日は 1〜31 だけ。消えていたら何も変えずに知らせる', () async {
      final (app, c, vm) = await open();
      final input = c.read(loansViewModelProvider).lines.last.input;
      LoanInput edited(String payDay) => LoanInput(name: ' 車（新） ', principalText: '500000', countText: '50', rateText: '1.5', payDayText: payDay,
          monthlyText: '11000', startMonth: input.startMonth, method: '', downText: input.downText,
          downDate: input.downDate, downMethod: input.downMethod);
      expect(vm.save('l2', edited('0')), '返済日は1〜31の日にちを入力してください'); // 以前は黙って 1 日にしていた（上と同じ理由で変えた）
      expect(app.loans.firstWhere((l) => l.id == 'l2').name, isNot('車（新）'));
      expect(vm.save('l2', edited('1')), isNull);
      final l2 = app.loans.firstWhere((l) => l.id == 'l2');
      expect((l2.name, l2.principal, l2.totalCount, l2.interestRate, l2.payDay, l2.monthlyOverride, l2.method),
          ('車（新）', 500000, 50, 1.5, 1, 11000, ''));
      expect((l2.downPayment, l2.downPaymentDate), (100000, DateTime(2025, 12, 20)));

      vm.remove(c.read(loansViewModelProvider).lines.firstWhere((l) => l.id == 'l2'));
      final rev = c.read(householdRevisionProvider);
      expect(vm.save('l2', input), 'このローンは削除されています');
      expect(c.read(householdRevisionProvider), rev);
    });
  });

  group('ATM', () {
    void seed(HouseholdHarness app) {
      app.currentBalance = 100000;
      app.withdrawals.addAll([
        Withdrawal(id: 'w1', date: DateTime(2026, 12, 1), amount: 10000, memo: '旅行'),
        Withdrawal(id: 'w2', date: DateTime(2026, 12, 15), amount: 5000),
      ]);
    }

    test('一覧は新しい順。追加は金額が無ければ断り、あれば口座から引いて財布に足す。消すと戻る', () async {
      final (app, c) = await setup(seed);
      c.listen(withdrawalsViewModelProvider, (_, _) {});
      final vm = c.read(withdrawalsViewModelProvider.notifier);
      expect([for (final w in c.read(withdrawalsViewModelProvider).lines) w.id], ['w2', 'w1']);
      expect(c.read(withdrawalsViewModelProvider).today, testClock());

      final rev = c.read(householdRevisionProvider);
      expect(vm.add(date: DateTime(2026, 12, 18), amountText: '', memo: ''), '金額を入力してください');
      expect(vm.add(date: DateTime(2026, 12, 18), amountText: '0', memo: ''), '金額を入力してください');
      expect(c.read(householdRevisionProvider), rev);
      expect(app.withdrawals.length, 2);

      final wallet = app.walletCash;
      expect(vm.add(date: DateTime(2026, 12, 18), amountText: '20,000', memo: ' 買い物 '), isNull);
      expect((app.currentBalance, app.walletCash - wallet), (80000, 20000));
      final added = c.read(withdrawalsViewModelProvider).lines.first;
      expect((added.amount, added.memo), (20000, '買い物'));

      vm.remove(added);
      expect((app.currentBalance, app.walletCash - wallet), (100000, 0));
    });
  });

  group('上のバーの印・請求名の対応づけ', () {
    // 請求会社: 銀行の引落確定 1 件（カードに無い名前）。ナゾカード: 利用 2 件（カードに無い名前）
    // PCのローン: 口座から落ちるローン（請求会社を対応づけられる）
    void seed(HouseholdHarness app) {
      app.loans.add(Loan(id: 'pc', name: 'PCのローン', principal: 192000, totalCount: 24,
          startMonth: DateTime(2026, 9), monthlyOverride: 8000));
      app.payments.addAll([
        Payment(id: 'b', cardName: '請求会社', amount: 9800, paymentDate: DateTime(2026, 10, 27), source: PaymentSource.bank),
        Payment(id: 'n1', cardName: 'ナゾカード', amount: 1000, paymentDate: DateTime(2026, 12, 1), source: PaymentSource.usage),
        Payment(id: 'n2', cardName: 'ナゾカード', amount: 2000, paymentDate: DateTime(2026, 12, 2), source: PaymentSource.usage),
        Payment(id: 't', cardName: 'テストカード', amount: 500, paymentDate: DateTime(2026, 12, 3), source: PaymentSource.usage),
      ]);
    }

    test('印: 対応を選んでいない請求名があるか・ゴミ箱の件数', () async {
      final (app, c) = await setup(seed);
      c.listen(paymentScreenBadgesProvider, (_, _) {});
      expect(c.read(paymentScreenBadgesProvider), (hasUnregisteredNames: true, trashCount: 0));
      c.read(cardRepositoryProvider).removePayment('t');
      expect(c.read(paymentScreenBadgesProvider), (hasUnregisteredNames: true, trashCount: 1));
      c.read(cardRepositoryProvider).renameOrMergeCard('ナゾカード', 'テストカード');
      c.read(commitmentRepositoryProvider).linkBankBillingToLoan('請求会社', 'pc');
      expect(c.read(paymentScreenBadgesProvider), (hasUnregisteredNames: false, trashCount: 1));
      expect(app.trashedPayments.single.id, 't');
    });

    test('候補: 銀行の確定がある名前だけローンを出す。名前が似ているものを先に', () async {
      final (app, c) = await setup(seed);
      app.cardPaymentDays['請求会社カード'] = 10;
      c.listen(billingLinkViewModelProvider, (_, _) {});
      final vm = c.read(billingLinkViewModelProvider.notifier);
      expect(c.read(billingLinkViewModelProvider).unregistered, [(name: 'ナゾカード', count: 2), (name: '請求会社', count: 1)]);
      expect([for (final t in vm.targetsOf('請求会社')) (t.isLoan, t.id, t.similar)], [
        (true, 'pc', false),
        (false, '請求会社カード', true),
        (false, 'テストカード', false),
        (false, '楽天カード', false),
      ]);
      // ナゾカードは銀行の確定が無い → ローンは出さない
      expect([for (final t in vm.targetsOf('ナゾカード')) t.isLoan], [false, false, false]);
    });

    test('対応づけ: ローンへ（以後その名前の確定はローンの引き落とし）・カードへ（名前をまとめる）・解除', () async {
      final (app, c) = await setup(seed);
      c.listen(billingLinkViewModelProvider, (_, _) {});
      final vm = c.read(billingLinkViewModelProvider.notifier);
      final loan = vm.targetsOf('請求会社').first;
      vm.link('請求会社', loan);
      expect(app.loanForBankBillingName('請求会社')?.id, 'pc');
      expect(c.read(billingLinkViewModelProvider).linked, [(loanId: 'pc', loanName: 'PCのローン', name: '請求会社')]);

      vm.link('ナゾカード', vm.targetsOf('ナゾカード').firstWhere((t) => t.id == 'テストカード'));
      expect([for (final p in app.payments) if (p.id.startsWith('n')) p.cardName], ['テストカード', 'テストカード']);
      expect(c.read(billingLinkViewModelProvider).unregistered, isEmpty);

      vm.unlink('pc', '請求会社');
      expect(app.loanForBankBillingName('請求会社'), isNull);
      expect(c.read(billingLinkViewModelProvider).unregistered, [(name: '請求会社', count: 1)]);
    });
  });
}
