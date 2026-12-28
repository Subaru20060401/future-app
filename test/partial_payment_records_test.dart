// 💡 確定 1 通を、どの処理が何円分済ませたかの記録（rowPayments）は、確定の額に対してありえるものだけを取り込む。ありえない記録を読むと、
//   まだ引いていない残りが、何も言わずに済んだことになる（2026-12-28。GPT 第 5 回レビュー R4）。
//   test/fixtures/gpt5/case6.json の partial: 確定 40,000（bank:s）のうち 30,000 を引いた家計。残高 70,000
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/domain/household/backup_format.dart';
import 'package:my_counter_app/domain/rules/row_records.dart';

import 'support/household_harness.dart';
import 'support/test_app.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final now = DateTime(2026, 12, 29, 10);

  Map<String, dynamic> seed() => jsonDecode(
          ((jsonDecode(File('test/fixtures/gpt5/case6.json').readAsStringSync()) as Map)['partial'] as Map)['json'] as String)
      as Map<String, dynamic>;
  Map<String, dynamic> row(Map<String, dynamic> m) => (m['payments'] as List).cast<Map<String, dynamic>>().firstWhere((p) => p['sourceId'] == 's');
  List<int> view(HouseholdHarness a) =>
      [a.effectiveBalance, a.forecastMonths(count: 1).single.end, ...a.pendingDraws.map((d) => d.amount).toList()..sort()];

  test('ありえる記録か（確定の額 → 記録）', () {
    for (final (amount, paid, isPossible) in <(int?, Map<String, int>, bool)>[
      (40000, {'a': 30000}, true),
      (40000, {'a': 30000, 'b': 10000}, true),
      (40000, {'a': 0}, true), // その確定の一部を引いたものではない
      (40000, {'a': 0, 'b': 40000}, true),
      (40000, {}, false),
      (40000, {'a': -1}, false),
      (40000, {'a': 40001}, false),
      (40000, {'a': 30000, 'b': 10001}, false),
      (40000, {'a': 50000, 'b': -10000}, false), // 合計は合っていても、マイナスの引き落としは無い
      (-5000, {'a': -5000}, true), // 払い戻しの確定
      (-5000, {'a': -2000, 'b': 0}, true),
      (-5000, {'a': 5000}, false),
      (-5000, {'a': -5001}, false),
      (null, {'a': 90000}, true), // 確定の額が分からない
      (null, {'a': -90000}, true),
      (null, {'a': 1, 'b': -1}, false),
      (null, {}, false),
    ]) {
      expect(isPossiblePayments(paid, amount: amount), isPossible, reason: '$amount $paid');
    }
    expect(isPossiblePayments(null), isFalse);
  });

  test('確定の額が減ったときの合わせ方: 合計はいつも確定の額。割合のまま', () {
    expect(fittedPayments({'a': 30000, 'b': 10000}, 20000), {'a': 15000, 'b': 5000});
    expect(fittedPayments({'a': 10000, 'b': 10000, 'c': 10000}, 10000), {'a': 3333, 'b': 3333, 'c': 3334});
    expect(fittedPayments({'a': -4000}, -3000), {'a': -3000});
  });

  group('取り込み', () {
    for (final (name, change, isPossible) in <(String, void Function(Map<String, dynamic> m), bool)>[
      ('30,000 を引いた', (m) {}, true),
      ('0 円（確定の一部ではない）と 30,000', (m) => m['rowPayments'] = {'bank:s': '{"card:三井OLIVE:2026-12":0,"bank:s":30000}'}, true),
      ('合計が確定より多い', (m) => m['rowPayments'] = {'bank:s': '{"bank:s":30000,"bank:s+2":10001}'}, false),
      ('払い戻しではないのにマイナス', (m) => m['rowPayments'] = {'bank:s': '{"bank:s":-1}'}, false),
      ('確定の無い記録（空）', (m) => m['rowPayments'] = {'bank:x': '{}'}, false),
      ('確定の無い記録', (m) => m['rowPayments'] = {'bank:s': '{"bank:s":30000}', 'bank:x': '{"bank:x":90000}'}, true),
      (
        'ゴミ箱の確定より多い',
        (m) {
          m['trashedPayments'] = [row(m)];
          (m['payments'] as List).remove(row(m));
          m['rowPayments'] = {'bank:s': '{"bank:s":90000}'};
        },
        false
      ),
      (
        'なくなった確定（覚え書き）より多い',
        (m) {
          m['rowTraces'] = {'m:s': rowTraceText((beside: const [], separate: false, counted: const {}, bill: '', total: 0, row: Payment.fromJson(row(m))))};
          (m['payments'] as List).remove(row(m));
          m['rowPayments'] = {'bank:s': '{"bank:s":90000}'};
        },
        false
      ),
    ]) {
      test('$name: ${isPossible ? '読む' : '入れ替える前に断る'}', () async {
        final a = await fixedApp(now)..updateBalance(123456);
        await settle();
        final before = jsonEncode(a.exportJson().replaceFirst(RegExp('"exportedAt":"[^"]*"'), '')), m = seed();
        change(m);
        if (isPossible) {
          await a.importJson(jsonEncode(m));
          expect(view(a), [70000, 60000, 10000]);
        } else {
          await expectLater(a.importJson(jsonEncode(m)), throwsA(isA<BackupFormatException>().having((e) => e.problem, 'problem', BackupProblem.broken)));
          expect(jsonEncode(a.exportJson().replaceFirst(RegExp('"exportedAt":"[^"]*"'), '')), before);
        }
      });
    }

    test('払い戻しの確定（−5,000）を反映した記録は読む', () async {
      final m = seed();
      row(m)['amount'] = -5000;
      m['rowPayments'] = {'bank:s': '{"bank:s":-5000}'};
      final a = await fixedApp(now);
      await a.importJson(jsonEncode(m));
      expect(a.payments.where((p) => p.sourceId == 's').single.amount, -5000);
      expect(a.store.state.rowPayments['bank:s'], '{"bank:s":-5000}');
    });
  });

  // 同じメールの確定の額が、あとから変わった（メールの読み取りを直したなど）。30,000 は引いてある
  for (final (amount, left) in [(35000, [5000]), (30000, <int>[]), (25000, <int>[])]) {
    test('確定が 40,000 → $amount に変わった: 残りは $left。書いたバックアップは必ず戻せる', () async {
      final a = await fixedApp(now);
      await a.importJson(jsonEncode(seed()));
      final d = DateTime(2026, 12, 10);
      a.reconcilePayments([(cardName: '三井OLIVE', amount: amount, date: d, source: PaymentSource.bank, sourceId: 's', note: '')],
          since: DateTime(2026, 11), mailReceivedAt: {'s': d});
      expect(view(a), [70000, 70000 - left.fold(0, (x, y) => x + y), ...left]);
      final before = view(a), text = a.exportJson();
      await a.importJson(text);
      expect(view(a), before);
      await settle();
      expect(view(await reloadApp(now)), before);
    });
  }
}
