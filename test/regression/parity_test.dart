// 💡 差分テスト（設計 §11）: AppState の中身を Domain・Store へ移しても、出力が 1 円も変わらないことを確かめる。
//   乱数（種を固定）で作る架空の家計データを多数用意し、移す前の実装の出力を項目ごとのハッシュで記録しておく。
//   移したあとの実装で同じデータを計算し、全項目のハッシュが一致することを確かめる。
//   ⚠️ 記録（parity_hashes.json）は「記録した時点の実装の出力」。正しさの根拠ではない（正しさは手計算のテスト）。
//   ⚠️ 計算を意図して変えたとき・データの作り方を変えたときだけ記録し直し、変わった項目と理由をコミットに書く:
//     flutter test test/regression/parity_test.dart --dart-define=UPDATE_PARITY=true
//   食い違ったときの調べ方: 失敗の表示に種と項目が出る。記録したコミット（parity_hashes.json の _recordedAt。記録し直すときは --dart-define=PARITY_COMMIT=<SHA> も付ける）を
//     別の作業ツリーで開き、同じ種で paritySnapshotOf の出力を JSON に書いて、今の出力と比べる
//     （--dart-define=PARITY_DUMP=<種> を付けると、その種の今の出力を build/parity_<種>.json に書く）。
@Timeout(Duration(minutes: 5)) // 乱数の家計をたくさん計算する。遅い端末（Windows で並列など）では既定の 30 秒に収まらない
library;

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

  final expected =
      update || !file.existsSync() ? null : jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
  final recorded = <String, Map<String, String>>{}; // 記録し直すときの出力

  // 💡 同じデータで「計算は家計データを書き換えない」も確かめる（Phase 4-7）。モデルと見え方は 2026-12-23 に不変にしたので、
  //   書き換えは型か実行時に断られる。ここは、それでも中身が変わっていないことを結果から見る。
  //   出力を全部求める前と後で、書き出しの形（家計データの全項目）が 1 文字も変わらないことを見る。
  //   10 件ずつに分ける（1 つのテストで全部流すと、遅い端末で時間切れになる）
  for (var from = 0; from < _seeds; from += 10) {
    test('乱数で作った家計データ $from〜${from + 9} で、予想・集計・確認待ちの出力が記録と一致し、計算は家計データを書き換えない（差分テスト）', () async {
      final mutated = <int>[];
      final diffs = <String>[];
      for (var seed = from; seed < from + 10; seed++) {
        final app = await randomHousehold(seed);
        final before = app.exportJson();
        final r = app.revision;
        final snap = paritySnapshotOf(app);
        if (app.exportJson() != before || app.revision != r) mutated.add(seed);
        final act = recorded['$seed'] = {for (final e in snap.entries) e.key: _hash(e.value)};
        if (seed == dump) {
          Directory('build').createSync(recursive: true);
          File('build/parity_$seed.json').writeAsStringSync(const JsonEncoder.withIndent('  ').convert(snap));
        }
        if (expected == null) continue;
        final exp = (expected['$seed'] as Map?)?.cast<String, dynamic>();
        if (exp == null) {
          diffs.add('種 $seed: 記録が無い');
          continue;
        }
        diffs.addAll([for (final k in {...exp.keys, ...act.keys}) if (exp[k] != act[k]) '種 $seed: $k']);
      }
      expect(mutated, isEmpty, reason: '出力を求めただけで家計データが変わった種');
      expect(diffs, isEmpty, reason: '記録と違う出力（種: 項目）。上のコメントの手順で中身を比べる');
    });
  }

  if (expected == null) {
    test('記録し直す', () {
      expect(recorded, hasLength(_seeds), reason: '一部のテストだけを流したときは記録しない');
      file.writeAsStringSync('${const JsonEncoder.withIndent(' ').convert({
            '_note': 'test/regression/parity_test.dart の記録。正しさの根拠ではない（記録した時点の出力）',
            '_recordedAt': const String.fromEnvironment('PARITY_COMMIT', defaultValue: '（記録したコミットを --dart-define=PARITY_COMMIT=... で渡す）'),
            ...recorded,
          })}\n');
      markTestSkipped('記録し直した: ${file.path}');
    });
  }
}
