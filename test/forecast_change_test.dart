// 💡 月末の見込みが変わった理由（lib/domain/forecast/forecast_change.dart）。
//   いちばん大事なのは「理由の合計＝月末の差」。説明できない差を黙って捨てると、本人が原因を探せない。
@Timeout(Duration(minutes: 5)) // 乱数の家計をたくさん計算する。遅い端末（Windows で並列など）では既定の 30 秒に収まらない
library;

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'support/household_harness.dart';
import 'support/random_household.dart';
import 'support/test_app.dart';

void main() {
  // 口座 100,000円（12/20 に入力）。楽天カード 27 日払い: 12/5 に Amazon 3,000・12/6 にスーパー 2,000 → 1/27 に 5,000円
  //   カード払いの定期「音楽」980円（楽天。翌月 27 日に落ちる）・口座振替の定期「ジム」3,000円（10日）
  //   予定支出「会費」1/15 に 1,000円・予定入金「お年玉」1/3 に 10,000円
  Future<HouseholdHarness> setUpApp({DateTime? now}) async {
    final app = await fixedApp(now ?? DateTime(2026, 12, 23, 10));
    app.currentBalance = 100000;
    app.balanceUpdatedAt = DateTime(2026, 12, 20, 9);
    app.cardPaymentDays['楽天カード'] = 27;
    app.payments.addAll([
      usage('楽天カード', 3000, DateTime(2026, 12, 5, 12), note: 'Amazon'),
      usage('楽天カード', 2000, DateTime(2026, 12, 6, 12), note: 'スーパー'),
    ]);
    app.subscriptions.addAll([
      Subscription(id: 'm', title: '音楽', amount: 980, payDay: 5, method: '楽天カード', startMonth: DateTime(2026, 12)),
      Subscription(id: 'g', title: 'ジム', amount: 3000, payDay: 10, startMonth: DateTime(2027, 1)),
    ]);
    app.plannedExpenses.add(PlannedExpense(id: 'p', title: '会費', amount: 1000, date: DateTime(2027, 1, 15)));
    app.plannedIncomes.add(PlannedIncome(id: 'o', title: 'お年玉', amount: 10000, date: DateTime(2027, 1, 3)));
    return app;
  }

  final jan = DateTime(2027, 1), feb = DateTime(2027, 2), dec = DateTime(2026, 12);

  List<String> reasons(HouseholdHarness app, ForecastRecord before, DateTime month) {
    final c = app.changeSince(before, month)!;
    expect(c.reasons.fold(0, (s, r) => s + r.amount), c.amount, reason: '理由の合計＝月末の差');
    return [for (final r in c.reasons) '${r.kind.name} ${r.label} ${r.amount}'];
  }

  test('記録の月末は、予想の月末と同じ（1 月末 = 100,000 + 10,000 − 3,000 − 1,000 − 5,980 = 100,020）', () async {
    final app = await setUpApp();
    final r = app.forecastRecord();
    expect([for (final m in app.forecastMonths()) r.endOf(m.month)], [for (final m in app.forecastMonths()) m.end]);
    expect((r.endOf(dec), r.endOf(jan)), (100000, 100020));
    expect(r.endOf(jan), app.nextMonthBalance);
  });

  test('何も変えていなければ、理由は無い。日付が進んだだけでも無い（月をまたいでも）', () async {
    final before = (await setUpApp()).forecastRecord();
    for (final now in [DateTime(2026, 12, 23, 10), DateTime(2026, 12, 31), DateTime(2027, 1, 4), DateTime(2027, 1, 30)]) {
      final app = await setUpApp(now: now);
      expect(reasons(app, before, jan), isEmpty, reason: '$now');
      expect(app.changeSince(before, feb)!.amount, 0, reason: '$now');
    }
  });

  test('前回の記録に無い月は比べられない', () async {
    final before = (await setUpApp()).forecastRecord(); // 12・1・2 月
    final app = await setUpApp(now: DateTime(2027, 1, 4)); // 1・2・3 月
    expect(app.changeSince(before, DateTime(2027, 3)), isNull);
    expect(app.changeSince(before, dec), isNull, reason: '過ぎた月');
    expect(app.changeSince(before, jan), isNotNull);
  });

  test('カードの利用が増えた・減った・額が変わったら、店の名前で出す', () async {
    final app = await setUpApp();
    final before = app.forecastRecord();
    app.payments.add(usage('楽天カード', 2500, DateTime(2026, 12, 21, 12), note: 'Amazon'));
    app.payments.add(usage('楽天カード', 700, DateTime(2026, 12, 21, 13), note: 'カフェ'));
    app.payments.removeWhere((p) => p.note == 'スーパー');
    expect(reasons(app, before, jan), ['changed Amazon -2500', 'removed スーパー 2000', 'added カフェ -700']);
    final amazon = app.changeSince(before, jan)!.reasons.first;
    expect((amazon.before, amazon.after, amazon.bill), (-3000, -5500, (label: '楽天カード', date: DateTime(2027, 1, 27))));
    expect(reasons(app, before, dec), isEmpty);
  });

  test('銀行の確定: 額が同じなら理由は無く、違えば「確定」の 1 件（定期の分も合わせて比べる）', () async {
    Payment bank(int yen) => Payment(
        id: 'b', sourceId: 'b', cardName: '楽天カード', amount: yen, paymentDate: DateTime(2027, 1, 27), source: PaymentSource.bank);
    final app = await setUpApp();
    final before = app.forecastRecord();
    app.payments.add(bank(5980)); // 5,000 ＋ 定期 980
    expect(reasons(app, before, jan), isEmpty);
    app.payments.removeLast();
    app.payments.add(bank(6500));
    expect(reasons(app, before, jan), ['confirmed 楽天カード -520']);
  });

  test('予定・定期を足した・消した・額や日付を変えた', () async {
    final app = await setUpApp();
    final before = app.forecastRecord();
    app.plannedExpenses[0] = app.plannedExpenses.single.copyWith(amount: 1500);
    app.plannedIncomes[0] = app.plannedIncomes.single.copyWith(date: DateTime(2027, 2, 3)); // 1 月 → 2 月
    app.subscriptions.removeWhere((s) => s.id == 'g');
    app.plannedExpenses.add(PlannedExpense(id: 'q', title: '旅行', amount: 8000, date: DateTime(2027, 1, 20)));
    expect(reasons(app, before, jan), ['moved お年玉 -10000', 'added 旅行 -8000', 'removed 定期: ジム 3000', 'changed 会費 -500']);
    final moved = app.changeSince(before, jan)!.reasons.first;
    expect((moved.from, moved.to), (DateTime(2027, 1, 3), DateTime(2027, 2, 3)));
    // 2 月末では、お年玉は戻る（日付が動いただけ）。ジムは 1・2 月の 2 回分
    expect(reasons(app, before, feb), ['added 旅行 -8000', 'removed 定期: ジム 3000', 'removed 定期: ジム 3000', 'changed 会費 -500']);
  });

  test('予定どおりに引いた・受け取ったなら、理由は無い。額が違った分だけが「残高」に出る', () async {
    final before = (await setUpApp()).forecastRecord();
    final app = await setUpApp(now: DateTime(2027, 1, 28, 10));
    for (final d in app.pendingDraws.toList()) {
      // 楽天カードは 5,980円のはずが、実際は 6,480円だった
      app.applyDraw(d.id, d.label.startsWith('楽天') ? d.amount + 500 : d.amount);
    }
    app.receivePlannedIncome('o', 10000, DateTime(2027, 1, 3));
    expect(app.pendingDraws, isEmpty);
    expect(app.currentBalance, 100000 + 10000 - 3000 - 1000 - 6480);
    expect(reasons(app, before, jan), ['balance 残高の修正・予想に無かった出入り -500']);
  });

  test('残高を書き直した: 予想に入っていた動きは打ち消し、残りだけを出す', () async {
    final before = (await setUpApp()).forecastRecord();
    // ジムの 1/10 は日曜、1/11 は成人の日なので、落ちるのは 1/12
    final app = await setUpApp(now: DateTime(2027, 1, 12, 10));
    // 1/12 までの予定: +10,000 − 3,000 → 107,000 のはずが、数えたら 105,500
    app.updateBalance(105500);
    expect(reasons(app, before, jan), ['balance 残高の修正・予想に無かった出入り -1500']);
  });

  test('カードの名前をまとめただけなら、理由は無い', () async {
    final app = await setUpApp();
    app.payments.add(usage('ラクテン', 900, DateTime(2026, 12, 8, 12), note: '本'));
    app.cardPaymentDays['ラクテン'] = 27;
    final before = app.forecastRecord();
    app.mergeCardName('ラクテン', '楽天カード');
    expect(app.payments.every((p) => p.cardName == '楽天カード'), isTrue);
    expect(reasons(app, before, jan), isEmpty);
  });

  test('記録は、書いて読んでも同じ。読めないものは記録なし', () async {
    final app = await setUpApp();
    final r = app.forecastRecord();
    final back = ForecastRecord.tryParse(jsonDecode(jsonEncode(r.toJson())))!;
    expect(back.toJson(), r.toJson());
    app.payments.add(usage('楽天カード', 700, DateTime(2026, 12, 21, 13), note: 'カフェ'));
    expect(reasons(app, back, jan), ['added カフェ -700']);
    for (final broken in [null, 3, <String, dynamic>{}, {...r.toJson(), 'format': 9}, {...r.toJson(), 'start': 'x'}]) {
      expect(ForecastRecord.tryParse(broken), isNull, reason: '$broken');
    }
  });

  // 💡 5 件ずつに分ける（CI の機械は遅く、40 件をまとめると 1 本 30 秒の制限を超える）
  for (var first = 0; first < 40; first += 5) {
    test('乱数の家計データどうし（$first〜${first + 4}）でも、どの月も「理由の合計＝月末の差」', () async {
      var compared = 0;
      for (var seed = first; seed < first + 5; seed++) {
        final a = await randomHousehold(seed);
        final before = a.forecastRecord();
        for (final m in a.forecastMonths()) {
          expect(before.endOf(m.month), m.end, reason: '種 $seed');
        }
        // 同じ「今」の別の家計データ・日付を進めて残高の書き直しと確認待ちの処理をした同じデータ
        final clock = parityClocks[seed % parityClocks.length];
        final other = await randomHousehold(seed + parityClocks.length);
        final later = await fixedApp(clock.add(Duration(days: 5 + seed)));
        await later.importJson((await randomHousehold(seed)).exportJson());
        for (final (i, d) in later.pendingDraws.toList().indexed) {
          i.isEven ? later.applyDraw(d.id, d.amount + 10) : later.skipDraw(d.id);
        }
        if (seed.isOdd) later.updateBalance(later.currentBalance - 777);
        for (final app in [other, later]) {
          for (final m in app.forecastMonths()) {
            final c = app.changeSince(before, m.month);
            if (c == null) continue;
            compared++;
            expect(c.after, m.end, reason: '種 $seed');
            expect(c.reasons.fold(0, (s, r) => s + r.amount), c.amount, reason: '種 $seed ${m.month}');
            expect(c.reasons.every((r) => r.amount != 0), isTrue);
          }
        }
      }
      expect(compared, greaterThan(15));
    });
  }
}
