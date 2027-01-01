// 💡 older_unproven_test の総当たりを、まだのカード Y の額の方向に広げたもの（2026-12-28。GPT 第 6 回レビュー F4）。
//   引いた X の明細を消すと、残っているのは Y の中身だけ。その額が、引いた額（30,000 円）と同じ・1 円違い・1 割以内だと、Y が引いた請求に
//   見えて、引かれないまま消えていた。30,000 円と 10,000 円だけの総当たりでは見つからなかった。
@Timeout(Duration(minutes: 3))
library;

import 'package:flutter_test/flutter_test.dart';

import 'support/older_merge_cases.dart';

/// 引いた額（30,000。実際の額で引いたときは 29,880）と: 同じ・1 円違い・実際の額と同じ・1 割以内・ちょうど 1 割・1 割を超える・離れている
const _amounts = [30000, 29999, 30001, 29880, 29900, 27000, 26999, 33000, 33001, 26892, 26891, 20000];

/// 消した跡（ゴミ箱・消した明細の見分け方）が、以前の版のデータに残るもの
const _traced = {UnprovenKind.purchase, UnprovenKind.amazon};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final way in [UnprovenWay.exact, UnprovenWay.actual]) {
    for (final (name, kinds, emptied) in [
      ('消した明細がゴミ箱にある', _traced, false),
      ('ゴミ箱も空にした', _traced, true),
      ('分割・ローン・頭金を消した（跡が残らない）', const {UnprovenKind.installment, UnprovenKind.loan, UnprovenKind.downPayment}, false),
    ]) {
      test('$name・${way.name}: 額が近くても、まだの請求を、何も言わずに済みにしない', () async {
        final bad = <String>[];
        for (final mine in kinds) {
          for (final other in UnprovenKind.values) {
            for (final others in _amounts) {
              for (final toOther in [false, true]) {
                final c = (mine: mine, withSubscription: false, other: other, way: way, removed: true, toOther: toOther, noted: false, others: others, emptied: emptied);
                final result = await checkUnproven(c);
                if (result.wrong != null) bad.add('${nameOfCase(c)}: ${result.wrong}');
              }
            }
          }
        }
        // ⚠️ 残っている限界（504 件中 42 件）: 分割・ローン・頭金を消した跡は、以前の版のデータのどこにも無い。残った中身が、引いた額と 1 円まで
        //   同じだと、「その中身を引いた」場合とまったく同じデータになる。額が 1 円でも違えば聞く（docs の §10-10）
        if (kinds.contains(UnprovenKind.loan)) {
          final drawn = way == UnprovenWay.exact ? 30000 : 29880;
          expect(bad.where((b) => !b.contains(' $drawn 円の Y')), isEmpty);
          expect(bad.length, lessThanOrEqualTo(42));
        } else {
          expect(bad, isEmpty, reason: '${bad.length} 件\n${bad.join('\n')}');
        }
      });
    }
  }
}
