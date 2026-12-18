// 💡 差分テスト（設計 §11）: AppState の中身を Domain・Store へ移しても、出力が 1 円も変わらないことを確かめる。
//   乱数（種を固定）で作る架空の家計データを多数用意し、移す前の実装の出力を項目ごとのハッシュで記録しておく。
//   移したあとの実装で同じデータを計算し、全項目のハッシュが一致することを確かめる。
//   ⚠️ 記録（parity_hashes.json）は「記録した時点の実装の出力」。正しさの根拠ではない（正しさは手計算のテスト）。
//   ⚠️ 計算を意図して変えたとき・データの作り方を変えたときだけ記録し直し、変わった項目と理由をコミットに書く:
//     flutter test test/regression/parity_test.dart --dart-define=UPDATE_PARITY=true
//   食い違ったときの調べ方: 失敗の表示に種と項目が出る。記録したコミット（parity_hashes.json の _recordedAt。記録し直すときは --dart-define=PARITY_COMMIT=<SHA> も付ける）を
//     別の作業ツリーで開き、同じ種で paritySnapshotOf の出力を JSON に書いて、今の出力と比べる
//     （--dart-define=PARITY_DUMP=<種> を付けると、その種の今の出力を build/parity_<種>.json に書く）。
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/random_household.dart';
import '../support/snapshot.dart';

const _seeds = 120;

String _hash(Object? v) => sha256.convert(utf8.encode(jsonEncode(v))).toString().substring(0, 16);

void main() {
  const update = bool.fromEnvironment('UPDATE_PARITY');
  const dump = int.fromEnvironment('PARITY_DUMP', defaultValue: -1);
  final file = File('test/regression/parity_hashes.json');

  // 💡 同じデータで「計算は家計データを書き換えない」も確かめる（Phase 4-7）。モデルは書き換えられる入れ物のままにしたので
  //   （docs/migration-progress.md の 4-7）、計算の途中で明細などを書き換えると、保存・同期に紛れて静かに広がる。
  //   出力を全部求める前と後で、書き出しの形（家計データの全項目）が 1 文字も変わらないことを見る。
  test('乱数で作った $_seeds 件の家計データで、予想・集計・確認待ちの出力が記録と一致し、計算は家計データを書き換えない（差分テスト）', () async {
    final actual = <String, Map<String, String>>{};
    final mutated = <int>[];
    for (var seed = 0; seed < _seeds; seed++) {
      final app = await randomHousehold(seed);
      final before = app.exportJson();
      final r = app.revision;
      final snap = paritySnapshotOf(app);
      if (app.exportJson() != before || app.revision != r) mutated.add(seed);
      actual['$seed'] = {for (final e in snap.entries) e.key: _hash(e.value)};
      if (seed == dump) {
        Directory('build').createSync(recursive: true);
        File('build/parity_$seed.json').writeAsStringSync(const JsonEncoder.withIndent('  ').convert(snap));
      }
    }
    expect(mutated, isEmpty, reason: '出力を求めただけで家計データが変わった種');
    if (update || !file.existsSync()) {
      file.writeAsStringSync('${const JsonEncoder.withIndent(' ').convert({
            '_note': 'test/regression/parity_test.dart の記録。正しさの根拠ではない（記録した時点の出力）',
            '_recordedAt': const String.fromEnvironment('PARITY_COMMIT', defaultValue: '（記録したコミットを --dart-define=PARITY_COMMIT=... で渡す）'),
            ...actual,
          })}\n');
      markTestSkipped('記録し直した: ${file.path}');
      return;
    }
    final expected = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
    final diffs = <String>[];
    for (var seed = 0; seed < _seeds; seed++) {
      final exp = (expected['$seed'] as Map?)?.cast<String, dynamic>();
      if (exp == null) {
        diffs.add('種 $seed: 記録が無い');
        continue;
      }
      final act = actual['$seed']!;
      for (final k in {...exp.keys, ...act.keys}) {
        if (exp[k] != act[k]) diffs.add('種 $seed: $k');
      }
    }
    expect(diffs, isEmpty, reason: '記録と違う出力（種: 項目）。上のコメントの手順で中身を比べる');
  }, timeout: const Timeout(Duration(minutes: 5)));
}
