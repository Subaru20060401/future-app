// 💡 カレンダーの引き落とし（公開前の確認 4）: 請求額と実際の引落日は予想と同じ。
//   ただし予想の除外（残高を書いた日より前）はカレンダーには使わない。
@Timeout(Duration(minutes: 5)) // 乱数の家計をたくさん計算する。遅い端末（Windows で並列など）では既定の 30 秒に収まらない
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/app/providers.dart';
import 'support/household_harness.dart';

import 'support/random_household.dart';
import 'support/rich_fixture.dart';
import 'support/test_app.dart';

void main() {
  Map<String, (int, bool)> on(HouseholdHarness a, DateTime d) => {
        for (final s in a.cardPaymentSummaryOnDay(d)) s.cardName: (s.amount, s.isConfirmed),
      };

  test('予想と同じ額・同じ日（締め期間・分割の合算・休みでずれた引落）', () async {
    final a = await richApp(DateTime(2026, 11, 1, 10));
    // 10/31(土) からずれた月末払いカードの10月請求（9月利用 6,000）
    expect(on(a, DateTime(2026, 11, 2))['月末払いカード'], (6000, false));
    // 15日締め・10日払いの三菱: 9/16〜10/15 の利用 7,000（以前は暦月の 12,000）
    expect(on(a, DateTime(2026, 11, 10))['三菱カード'], (7000, false));
    // 楽天: 10月利用 8,900 ＋ 分割 20,500（以前は 8,900）
    expect(on(a, DateTime(2026, 11, 27))['楽天カード'], (29400, false));
    // 三井OLIVE: 銀行確定 15,000（確定の日付）
    expect(on(a, DateTime(2026, 11, 26))['三井OLIVE'], (15000, true));
    // 予想の行と一致する
    final lines = a.forecastMonths(count: 1).first.lines;
    for (final (d, card) in [
      (DateTime(2026, 11, 2), '月末払いカード'),
      (DateTime(2026, 11, 10), '三菱カード'),
      (DateTime(2026, 11, 27), '楽天カード'),
      (DateTime(2026, 11, 26), '三井OLIVE'),
    ]) {
      final l = lines.singleWhere((l) => l.label == card && l.date == d);
      expect(on(a, d)[card]!.$1, -l.amount, reason: '$card $d');
    }
  });

  test('残高を書いた日より前の引落もカレンダーには残す（予想からは外れても）', () async {
    final a = await richApp(DateTime(2026, 11, 28, 10));
    a.balanceUpdatedAt = DateTime(2026, 11, 28, 9); // 11/27 の楽天は予想から外れる
    expect(a.forecastMonths(count: 1).first.lines.any((l) => l.label == '楽天カード' && l.date.day == 27),
        isFalse);
    expect(on(a, DateTime(2026, 11, 27))['楽天カード'], (29400, false));
  });

  test('月をまたぐ銀行確定は、ずれた先の日に確定として出し、翌月の請求は月末に残す', () async {
    final a = await richApp(DateTime(2026, 11, 3, 10));
    a.payments.add(Payment(
      id: 'bk',
      cardName: '月末払いカード',
      amount: 6100,
      paymentDate: DateTime(2026, 11, 2),
      source: PaymentSource.bank,
      sourceId: 'bank-matsu-1102',
    ));
    expect(on(a, DateTime(2026, 11, 2))['月末払いカード'], (6100, true));
    expect(on(a, DateTime(2026, 11, 30))['月末払いカード'], (7000, false));
  });

  // 💡 引き落としの詳細（タップで開く明細）。中身の合計は見出しの額と一致する。
  //   ⚠️ 以前の画面は「前の暦月の請求予定（billing）だけ」を並べていて、下の 3 つはどれも明細が空だった
  //     （楽天は 10 月の利用通知と分割、月末払いは 9 月の利用。三菱は締め期間）
  List<(String, int)> detail(HouseholdHarness a, String card, DateTime d) {
    final c = containerFor(a);
    addTearDown(c.dispose);
    return [for (final e in c.read(householdCalcProvider).forecast.cardBillDetailOnDay(card, d)) (e.title, e.amount)];
  }

  // 💡 カレンダーは定期を出さないので、確認待ちの額（定期を含む）と違って見える。その差を画面で言う
  test('カレンダーの額に入れていないカード払いの定期: 確認待ちの額との差と同じ。確定が来ていれば 0', () async {
    int beside(HouseholdHarness a, String card, DateTime d) {
      final c = containerFor(a);
      addTearDown(c.dispose);
      return c.read(householdCalcProvider).forecast.cardSubscriptionsBesideBillOnDay(card, d);
    }

    // 11/28 に見ると、11/27 の楽天は確認待ち。定期の動画配信 990 は楽天で払っている
    final a = await richApp(DateTime(2026, 11, 28, 10));
    final d = DateTime(2026, 11, 27);
    expect(beside(a, '楽天カード', d), 990);
    expect(beside(a, '三井OLIVE', DateTime(2026, 11, 26)), 0); // 定期は無い
    expect(beside(a, '楽天カード', DateTime(2026, 11, 26)), 0); // 引落日ではない
    // 確認待ち 30,390 ＝ カレンダー 29,400 ＋ 定期 990
    final pending = a.pendingDraws.singleWhere((p) => p.label.startsWith('楽天カード') && p.date == d);
    expect(pending.amount, 30390);
    expect(on(a, d)['楽天カード'], (29400, false));

    // 銀行の確定が来ると、定期は確定額の中（別に落ちるとは言わない）
    a.payments.add(Payment(
        id: 'bk', cardName: '楽天カード', amount: 30390, paymentDate: d, source: PaymentSource.bank, sourceId: 'bank-r-1127'));
    expect(on(a, d)['楽天カード'], (30390, true));
    expect(beside(a, '楽天カード', d), 0);
  });

  test('引き落としの詳細は見出しの額と同じものを並べる（締め期間・分割・ずれた引落・確定）', () async {
    final a = await richApp(DateTime(2026, 11, 1, 10));
    // 楽天 11/27: 10 月の利用 8,900 ＋ 分割（パソコン）20,500 ＝ 29,400（大きい順）
    expect(detail(a, '楽天カード', DateTime(2026, 11, 27)), [('分割: パソコン', 20500), ('利用', 8900)]);
    // 月末払い 11/2: 10/31(土) からずれた 10 月の請求＝9 月の利用 6,000（10 月の利用 7,000 ではない）
    expect(detail(a, '月末払いカード', DateTime(2026, 11, 2)), [('利用', 6000)]);
    // 三菱（15 日締め）11/10: 9/16〜10/15 の利用 7,000 だけ（10/16 の 5,000 は次の請求。分割は 11 月からなので無い）
    expect(detail(a, '三菱カード', DateTime(2026, 11, 10)), [('利用', 7000)]);
    // 三井OLIVE 11/26: 銀行確定 15,000（確定額に含まれる利用・ローンは並べない）
    expect(detail(a, '三井OLIVE', DateTime(2026, 11, 26)), [('銀行確定', 15000)]);
    // 引き落としの無い日・その日に落ちないカードは空
    expect(detail(a, '楽天カード', DateTime(2026, 11, 26)), isEmpty);
  });

  test('引き落としの詳細: 締め期間のカードに合算する分割、設定していない名前の銀行確定', () async {
    final a = await richApp(DateTime(2026, 12, 1, 10));
    // 三菱 12/10: 10/16〜11/15 の利用 5,000＋4,000、分割（イヤホン）11 月ぶん 10,000 ＝ 19,000
    expect(on(a, DateTime(2026, 12, 10))['三菱カード'], (19000, false));
    expect(detail(a, '三菱カード', DateTime(2026, 12, 10)), [('分割: イヤホン', 10000), ('利用', 5000), ('利用', 4000)]);
    // 設定していない名前の銀行確定は、その日の確定の明細
    a.payments.add(Payment(
      id: 'bk-x',
      cardName: '請求元X',
      amount: 3300,
      paymentDate: DateTime(2026, 12, 4),
      source: PaymentSource.bank,
      sourceId: 'bank-x',
    ));
    expect(on(a, DateTime(2026, 12, 4))['請求元X'], (3300, true));
    expect(detail(a, '請求元X', DateTime(2026, 12, 4)), [('銀行確定', 3300)]);
  });

  test('引き落としの詳細: 三井(OLIVE)の確定に含まれる Amazon は、額も明細も出さない', () async {
    final a = await richApp(DateTime(2026, 11, 1, 10));
    a.cardPaymentDays['Amazonマスター'] = 26;
    a.payments.add(Payment(
      id: 'amz-oct',
      cardName: 'Amazonマスター',
      amount: 3000,
      paymentDate: DateTime(2026, 10, 5),
      source: PaymentSource.usage,
      sourceId: 'amazon#order-oct',
    ));
    // 11/26 の三井OLIVE の確定（15,000）に 10 月の Amazon の利用が含まれる → Amazon の額は 0、明細も無い
    // ⚠️ 以前は合計 0 のまま、明細に 3,000 が並んだ
    expect(on(a, DateTime(2026, 11, 26))['Amazonマスター'], (0, false));
    expect(detail(a, 'Amazonマスター', DateTime(2026, 11, 26)), isEmpty);
  });

  test('引き落としの詳細の合計は、どの家計データ・どの日でも見出しの額と一致する（乱数の 40 件）', () async {
    for (var seed = 0; seed < 40; seed++) {
      final a = await randomHousehold(seed);
      final c = containerFor(a);
      final f = c.read(householdCalcProvider).forecast;
      final today = a.clockNow();
      for (var i = -40; i <= 70; i++) {
        final d = DateTime(today.year, today.month, today.day + i);
        final totals = <String, int>{};
        for (final s in f.cardPaymentSummaryOnDay(d)) {
          totals[s.cardName] = (totals[s.cardName] ?? 0) + s.amount;
        }
        for (final e in totals.entries) {
          final sum = f.cardBillDetailOnDay(e.key, d).fold(0, (t, x) => t + x.amount);
          expect(sum, e.value, reason: 'seed $seed ${e.key} $d');
        }
      }
      c.dispose();
    }
  });

  test('カレンダーの給料日の印は、まとめて求めても 1 日ずつ求めたのと同じ（乱数の 20 件・前後 90 日）', () async {
    for (var seed = 0; seed < 20; seed++) {
      final a = await randomHousehold(seed);
      final c = containerFor(a);
      final income = c.read(householdCalcProvider).income;
      final today = a.clockNow();
      final days = [for (var i = -90; i <= 90; i++) DateTime(today.year, today.month, today.day + i)];
      final all = income.paydaysOnDays(days);
      for (final d in days) {
        String sig(Iterable<SalaryOnPayday> xs) =>
            [for (final e in xs) '${e.workplace.id}|${e.amount}|${e.date}'].join(',');
        expect(sig(all[d]!), sig(income.paydaysOnDay(d)), reason: 'seed $seed $d');
      }
      c.dispose();
    }
  });
}
