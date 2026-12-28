// 💡 性質のテスト: 以前の版（公開中＝形式 1）で「1 枚のカードだけを処理してから、2 枚をまとめた」データを、いまの版で開く。
//   済んだと言えるのは、残っている記録（引いた額・控え）で説明できる支払いだけ。説明できない支払いを、何も言わずに済みにしない
//   （2026-12-28。GPT 第 5 回レビュー R2・R3）。中身の種類 × 処理のしかた × 処理したあとで消したか × まとめる向き × 控えの有無の総当たり。
//   ・期待値は、まとめずに、2 枚のまま同じ処理をしたときの見込み（引いていない支払いは、1 回だけ引く）
//   ・見込みが期待値より多い（＝まだの支払いが消えた）のは、1 件でも不合格。少ない（もう一度聞く）のは、「前に処理した記録があります」と
//     知らせているときだけ
@Timeout(Duration(minutes: 3))
library;

import 'package:flutter_test/flutter_test.dart';

import 'support/older_merge_cases.dart';
import 'support/test_app.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final noted in [false, true]) {
    for (final way in UnprovenWay.values) {
      test('控え${noted ? 'あり' : 'なし'}・${way.name}: 証明できない支払いを、何も言わずに済みにしない', () async {
        final bad = <String>[];
        var asked = 0;
        for (final mine in UnprovenKind.values.take(6)) {
          for (final other in UnprovenKind.values) {
            for (final (withSubscription, removed, toOther) in [for (var i = 0; i < 8; i++) (i & 1 > 0, i & 2 > 0, i & 4 > 0)]) {
              final c = (mine: mine, withSubscription: withSubscription, other: other, way: way, removed: removed, toOther: toOther, noted: noted, others: kOthers, emptied: false);
              final result = await checkUnproven(c);
              if (result.wrong != null) bad.add('${nameOfCase(c)}: ${result.wrong}');
              if (result.asked) asked++;
            }
          }
        }
        expect(bad, isEmpty, reason: '${bad.length} 件\n${bad.join('\n')}');
        // 💡 全部を聞けば消えはしないが、済んだと分かる支払いまで聞かない（336 件中。2026-12-28 の値。減るのはよい）
        expect(asked, lessThanOrEqualTo(switch (way) { UnprovenWay.exact => noted ? 0 : 148, UnprovenWay.actual => noted ? 15 : 148, UnprovenWay.skip => noted ? 105 : 208 }));
      });
    }
  }

  // 💡 いまの版だけで同じことをしたときは、処理済みとまだを別の請求のまま持つので、聞き直しも要らない（分けられなければ、まとめる前に断る）
  test('いまの版だけで処理して、消して、まとめる: 残高・見込み・確認待ちの合計は変わらない', () async {
    final bad = <String>[];
    var refused = 0;
    for (final way in UnprovenWay.values) {
      for (final mine in UnprovenKind.values.take(6)) {
        for (final other in UnprovenKind.values) {
          for (final (withSubscription, removed, toOther) in [for (var i = 0; i < 8; i++) (i & 1 > 0, i & 2 > 0, i & 4 > 0)]) {
            final c = (mine: mine, withSubscription: withSubscription, other: other, way: way, removed: removed, toOther: toOther, noted: true, others: kOthers, emptied: false);
            var now = DateTime(2026, 12, 1, 9);
            final a = await clockApp(() => now);
            a.updateBalance(200000);
            for (final card in ['X', 'Y']) {
              a.setCardPaymentDay(card, 10);
            }
            addUnproven(a, mine, 'X', kMine);
            if (withSubscription) addUnproven(a, UnprovenKind.subscription, 'X', kExtra);
            addUnproven(a, other, 'Y', kOthers);
            now = unprovenNow;
            final d = a.pendingDraws.singleWhere((d) => d.amount >= kMine);
            expect(switch (way) { UnprovenWay.exact => a.applyDraw(d.id, d.amount), UnprovenWay.actual => a.applyDraw(d.id, d.amount - 120), UnprovenWay.skip => a.skipDraw(d.id) }, isTrue);
            if (removed) {
              switch (mine) {
                case UnprovenKind.installment:
                  a.removeInstallment(a.installments.firstWhere((i) => i.totalAmount == kMine).id);
                case UnprovenKind.loan || UnprovenKind.downPayment:
                  a.removeLoan(a.loans.firstWhere((l) => (mine == UnprovenKind.loan ? l.principal : l.downPayment) == kMine).id);
                default:
                  a.removePayment(a.payments.singleWhere((p) => p.amount == kMine).id);
              }
            }
            List<int> view() => [
                  a.effectiveBalance,
                  for (final m in a.forecastMonths(count: 3)) m.end,
                  a.pendingDraws.fold(0, (sum, d) => sum + d.amount),
                ];
            final before = view();
            if (a.renameOrMergeCard(toOther ? 'X' : 'Y', toOther ? 'Y' : 'X') != null) refused++;
            if ('${view()}' != '$before') bad.add('${nameOfCase(c)}: $before → ${view()}');
          }
        }
      }
    }
    expect(bad, isEmpty, reason: '${bad.length} 件（断った $refused 件）\n${bad.join('\n')}');
  });
}
