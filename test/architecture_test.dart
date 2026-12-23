// 💡 依存の向きを固定する。純粋な部品（lib/domain: データ型・日付の規則・予想の行と月）は
//   保存・画面・外部サービス・Flutter に依存しない（それら → domain の一方向）。
//   破ると「部品を直したら状態や画面まで巻き込まれる」形に戻ってしまう。
//   2026-12: lib/models・lib/finance を lib/domain へ移した（Phase 4-2）。規則は下の「新しい層の依存の向き」。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  // 💡 取り込み中は家計データの変更を断る（GPT 再レビューの残件）。
  //   HouseholdSession の公開メソッドで保存するもの（saveData を呼ぶもの）は、始める前に ensureEditable で断る。
  //   ⚠️ 足し忘れると、取り込み中に受け付けた変更が、取り込みの失敗の巻き戻しで黙って消える
  //     （saveData の安全網で保存はされないが、入力できたように見えてから消える）。
  //   自動の処理（取り込みが終わるのを待って行うもの）は runWhenEditable を使う。
  //   （Repository の変更は Store の取引が断る）
  test('HouseholdSession の公開メソッドで保存するものは、取り込み中の変更を断る', () {
    // 保存の入口そのもの・取り込みの本体（自分で鍵を持つ）・取り込み中は何もしないもの
    expect(
        _unguardedSaves('lib/app/household_session.dart', 'HouseholdSession',
            const {'saveData', 'retryStorage', 'importJson', 'HouseholdSession'}),
        isEmpty,
        reason: '取り込み中の変更を断っていないメソッド');
  });

  // 💡 家計データを変える入口は Repository（Store の取引）だけ（Phase 4-6f で全部移した）。
  //   saveData を直接呼ぶのは、読込・取り込み・保存のやり直し（HouseholdSession の中の手順。Phase 5-7b で AppState から移した）だけにする。
  //   ⚠️ 外から saveData を呼ぶと、取り込み中の断り・リビジョン・保存の判断が取引と別の経路になる（4-6 で寄せたものが戻る）。
  test('saveData を呼ぶのは HouseholdSession の読込・取り込み・保存のやり直しだけ（ほかは Repository の取引）', () {
    const owners = {'lib/app/household_session.dart'};
    for (final f in dartFiles('lib')) {
      if (owners.contains(f.path)) continue;
      expect(codeOf(f).contains('saveData('), isFalse, reason: '${f.path} が saveData を呼んでいる（Repository を通す）');
    }
    final callers = _saveDataCallers('lib/app/household_session.dart');
    expect(callers.difference({'saveData', 'retryStorage', '_importJsonLocked', '_loadDataInner'}), isEmpty,
        reason: 'saveData を直接呼んでいるメソッド');
    expect(callers, containsAll(['_importJsonLocked', '_loadDataInner', 'retryStorage']));
  });

  // ───────────────────────────────────────────────
  // 💡 2026-12 の全面刷新（docs/architecture-plan.md §1・§15 A2）の依存の向き。
  //   まだ無い層はファイルが 0 件なので素通りする（作った時点から効く）。
  // ───────────────────────────────────────────────
  group('新しい層の依存の向き', () {
    test('lib/domain は dart:* と lib/domain だけを import する（Flutter・Riverpod・data・ui は不可）', () {
      expect(dartFiles('lib/domain'), isNotEmpty);
      expectImports('lib/domain', (to, _) => to.startsWith('dart:') || to.startsWith('lib/domain/'));
    });

    test('lib/domain は DateTime.now() を読まない（今日は引数で受け取る）', () {
      for (final f in dartFiles('lib/domain')) {
        expect(codeOf(f).contains('DateTime.now()'), isFalse, reason: f.path);
      }
    });

    test('lib/data/services は domain・repositories・stores・ui を import しない（通信の結果は生の型か DTO で返す）', () {
      expectImports(
          'lib/data/services',
          (to, _) => !_startsWithAny(to, [
                'lib/domain/', 'lib/data/repositories/', 'lib/data/stores/', 'lib/ui/', 'lib/app/',
                'lib/screens/', 'lib/widgets/',
              ]));
    });

    test('lib/data/repositories は ui を import せず、Repository どうしでも import しない', () {
      expectImports(
          'lib/data/repositories',
          (to, from) =>
              !_startsWithAny(to, ['lib/ui/', 'lib/app/', 'lib/screens/', 'lib/widgets/']) &&
              !(to.startsWith('lib/data/repositories/') && to != from));
    });

    // 💡 家計データを変える入口は Store の取引だけ（取り込み中は断る・保存の列・リビジョン・通知を 1 か所で行う。Phase 4-6）。
    //   ⚠️ Repository が保存を直接呼ぶと、取り込み中の変更を断れない・リビジョンが上がらない（自動同期が動かない）。
    test('Repository は家計データを Store の取引（transact）でだけ変える', () {
      final files = dartFiles('lib/data/repositories');
      expect(files, isNotEmpty);
      for (final f in files) {
        final code = codeOf(f);
        for (final banned in ['.commit(', '.write(', 'saveData(', 'bumpRevision(', 'putDeviceValue(', 'SharedPreferences']) {
          expect(code.contains(banned), isFalse, reason: '${f.path} が $banned を使っている（transact を通す）');
        }
        expect(code.contains('_store.transact('), isTrue, reason: f.path);
        // 実装は domain の抽象を実装する（§15 A2）
        expect(RegExp(r'class \w+ implements \w+Repository\b').hasMatch(code), isTrue, reason: f.path);
      }
    });

    test('Repository の抽象（lib/domain/repositories）は abstract interface class だけ', () {
      final files = dartFiles('lib/domain/repositories');
      expect(files, isNotEmpty);
      for (final f in files) {
        final classes = RegExp(r'^(?:abstract |final |base |sealed |interface |mixin )*class \w+', multiLine: true)
            .allMatches(codeOf(f))
            .map((m) => m.group(0)!)
            .toList();
        expect(classes, isNotEmpty, reason: f.path);
        for (final c in classes) {
          expect(c.startsWith('abstract interface class '), isTrue, reason: '${f.path}: $c');
        }
      }
    });

    test('lib/data/stores は repositories・ui を import しない（保存の仕組みだけ。業務の判断は持たない）', () {
      expectImports(
          'lib/data/stores',
          (to, _) => !_startsWithAny(to, [
                'lib/data/repositories/', 'lib/ui/', 'lib/app/', 'lib/screens/', 'lib/widgets/',
              ]));
    });

    test('lib/data は画面の部品（material・widgets・cupertino）と ui を import しない', () {
      expectImports(
          'lib/data',
          (to, _) => !_startsWithAny(to, [
                'package:flutter/material.dart', 'package:flutter/widgets.dart', 'package:flutter/cupertino.dart',
                'lib/ui/', 'lib/screens/', 'lib/widgets/',
              ]));
    });

    // 💡 Riverpod（Phase 5）は結線（lib/app）と画面（ViewModel・View）だけで使う。Store・Repository・Service は
    //   Riverpod を知らない（Provider で包むのは lib/app/providers.dart）。差し替え・テストが Riverpod なしでできるように
    test('lib/data は Riverpod を import しない（Provider で包むのは lib/app）', () {
      expectImports('lib/data', (to, _) => !_startsWithAny(to, ['package:flutter_riverpod/', 'package:riverpod/']));
    });

    test('lib/ui は services を直接 import しない（ViewModel → Repository・UseCase 経由）', () {
      expectImports('lib/ui', (to, _) => !to.startsWith('lib/data/services/'));
    });

    test('View（lib/ui/features/*/widgets）は Repository・Store・UseCase を import しない', () {
      for (final dir in subDirs('lib/ui/features')) {
        expectImports('$dir/widgets',
            (to, _) => !_startsWithAny(to, ['lib/data/', 'lib/domain/use_cases/']));
      }
    });

    test('実装の結線（data の import）は lib/app だけ。ui は data を import しない', () {
      expectImports('lib/ui', (to, _) => !to.startsWith('lib/data/'));
    });

    // 💡 Phase 5 の MVVM（docs/migration-progress.md「Phase 5 の進め方」）。View は ViewModel の状態を出し、操作を
    //   ViewModel に渡すだけ。結線（lib/app）は見ない。
    test('View（lib/ui/features/*/widgets）は結線（lib/app）を import しない', () {
      for (final dir in subDirs('lib/ui/features')) {
        expectImports(
            '$dir/widgets',
            (to, _) => !to.startsWith('lib/app/'));
      }
    });

    // 💡 5-8 で AppState（全部入りの入口）と provider パッケージを外した。戻さない
    test('AppState・provider パッケージを本番のコードに戻さない', () {
      expect(File('lib/app_state.dart').existsSync(), isFalse);
      expectImports('lib', (to, _) => !to.startsWith('package:provider/'));
      expect(RegExp(r'^\s+provider:', multiLine: true).hasMatch(File('pubspec.yaml').readAsStringSync()), isFalse);
      for (final f in dartFiles('lib')) {
        expect(RegExp(r'\bclass AppState\b').hasMatch(codeOf(f)), isFalse, reason: f.path);
      }
    });

    // 💡 家計の部品は main.dart が 1 つだけ作る（2 つ作ると保存の列・取り込みの鍵が分かれる）
    test('HouseholdSession を作るのは main.dart だけ', () {
      final makers = {
        for (final f in dartFiles('lib'))
          if (f.path != 'lib/app/household_session.dart' && RegExp(r'\bHouseholdSession\(').hasMatch(codeOf(f))) f.path,
      };
      expect(makers, {'lib/main.dart'});
    });

    // 💡 テスト用の入口（HouseholdHarness）は本番の部品への転送だけ。計算・判定を書くと、テストがアプリでなく入口を確かめることになる
    test('HouseholdHarness は転送だけ（本文の { } を持つのはコンストラクタと、本番の操作を呼ぶ道具だけ）', () {
      final lines = File('test/support/household_harness.dart').readAsLinesSync();
      final start = lines.indexWhere((l) => l.startsWith('class HouseholdHarness '));
      expect(start, isNot(-1));
      final blocks = <String>{};
      String? member;
      for (final l in lines.skip(start + 1)) {
        if (RegExp(r'^  [^ /}@]').hasMatch(l)) member = l;
        final code = l.replaceFirst(RegExp(r'\s*//.*$'), '');
        if (member != null && code.endsWith(' {')) blocks.add(_memberName.firstMatch(member)?.group(1) ?? member);
      }
      expect(blocks, {'HouseholdHarness', '_balanceActions'});
    });

    // 💡 ViewModel は画面の部品（色・Widget）を持たない。状態は不変の値で、計算は domain（householdCalcProvider 経由）
    test('ViewModel（lib/ui/features/*/view_models）は画面の部品・画面を import しない', () {
      final dirs = [for (final d in subDirs('lib/ui/features')) '$d/view_models'];
      expect(dirs.where((d) => dartFiles(d).isNotEmpty), isNotEmpty);
      for (final dir in dirs) {
        expectImports(
            dir,
            (to, _) => !_startsWithAny(to, [
                  'package:flutter/material.dart', 'package:flutter/widgets.dart', 'package:flutter/cupertino.dart',
                  'package:flutter/painting.dart',
                  'lib/screens/', 'lib/widgets/', 'lib/ui/features/',
                ]) ||
                // 同じ機能の ViewModel どうしは使ってよい
                to.startsWith(dir.replaceFirst(RegExp(r'view_models$'), 'view_models/')));
      }
    });
  });

  // ───────────────────────────────────────────────
  // 💡 「今日」は注入した時計（HouseholdSession.clock・clockProvider。CLAUDE.md）。新しく DateTime.now() を読むコードを増やさない。
  //   下は 2026-12-18 時点で残っている箇所（数）。どれも「今日」の判定ではない:
  //   ID の採番・認証/トークンの期限・ロック・ファイル名の時刻・Gmail の受信日時が取れないときの代わり。
  //   ⚠️ 数が変わったらこの表も直す（減らしたら下げる。増やすなら理由をコメントに書く）。
  //   Phase 4〜5 で ID の採番と Service の時刻を注入に移し、ここを減らす。
  // ───────────────────────────────────────────────
  test('DateTime.now() を読む箇所を増やさない（今日の判定は注入した時計）', () {
    const allowed = {
      'lib/app/household_session.dart': 1, // ID の採番（newId。5-7b で AppState から移した）
      'lib/data/services/google/gmail_api.dart': 2, // Gmail API のペース配分（実時間の間隔）
      'lib/data/services/google/google_auth_service.dart': 8, // トークン・スコープの確認の期限
      'lib/data/services/google/google_redirect_auth_web.dart': 4, // 認証の期限・state
      'lib/gmail_service.dart': 6, // 解析の「今」（MailParser に渡す。受信日時の代わり・年の無い日付が読めないとき）
      'lib/gmail_sync.dart': 1, // 最後に成功した時刻（表示用）
      'lib/google_calendar_sync.dart': 1, // 日付キーが読めないときの代わり
      'lib/lock_service.dart': 3, // 画面ロックの猶予
      'lib/notification_service.dart': 1, // 過去の通知を予約しない（端末の実時刻）
    };
    final actual = <String, int>{};
    for (final f in dartFiles('lib')) {
      final n = 'DateTime.now()'.allMatches(codeOf(f)).length;
      if (n > 0) actual[f.path] = n;
    }
    expect(actual, allowed);
  });

  // 💡 端末の保存（SharedPreferences）を直接使う場所を増やさない。家計データは HouseholdStore → KeyValueStore だけを通る
  //   （Phase 4-4）。端末ごとの設定・Google のトークン・カレンダーの ID・解析のキャッシュも KeyValueStore を通る（Phase 4-5）。
  //   残り 3 つは画面と一緒に Phase 5 で作り直す（画面ロックは保存に失敗したときの扱いを決めてから）。
  test('SharedPreferences を直接 import する場所を増やさない', () {
    const allowed = {
      'lib/data/services/key_value_store.dart', // 端末の保存の入口（false も失敗）
      'lib/gemini_client.dart', // API キー（local_ 始まり。書き出し・同期に含めない）
      'lib/lock_service.dart', // 画面ロック（暗証番号の保存に失敗したときの扱いを Phase 5 で決める）
    };
    final actual = {
      for (final f in dartFiles('lib'))
        if (codeOf(f).contains('package:shared_preferences/')) f.path,
    };
    expect(actual, allowed);
  });

  // 💡 テストは必ず時計を渡す（2026-12-18 に、時計を渡さないテストが実際の日付で落ちた。調査 B-1）。
  test('テストは時計を渡して家計の部品を作る', () {
    final bare = RegExp(r'\b(?:HouseholdHarness|HouseholdSession)\(\s*\)');
    for (final f in dartFiles('test')) {
      if (f.path.endsWith('architecture_test.dart')) continue;
      expect(bare.hasMatch(codeOf(f)), isFalse, reason: '${f.path}: clock: を渡す');
    }
  });

  // 💡 テストのデータも固定の時刻から作る。実際の時刻を使ってよいのは、
  //   アプリ側が実際の時刻で判定するもの（Google のトークンの期限）だけ。
  test('テストは DateTime.now() でデータを作らない', () {
    const allowed = {
      'test/gmail_fetch_scope_test.dart', // トークンの期限（gmail_service は実時刻で判定）
      'test/token_rejection_test.dart', // 同上
    };
    for (final f in dartFiles('test')) {
      if (f.path.endsWith('architecture_test.dart') || allowed.contains(f.path)) continue;
      expect(codeOf(f).contains('DateTime.now()'), isFalse, reason: '${f.path}: testClock() か固定の日付にする');
    }
  });

  // 💡 家計データのキーを書く入口は saveData（Store の保存の列）だけ（CLAUDE.md）。直接書くと保存の列を飛ばして古い値で上書きされる。
  //   保存する全キー（HouseholdCodec.toStorage。Phase 4-6a で AppState の _persistedValues から移した）を読み取り、
  //   ほかの場所で同じキーを書いていないかを見る。
  test('家計データのキーは保存の列（HouseholdCodec.toStorage）からだけ書く', () {
    const codecPath = 'lib/domain/household/household_codec.dart';
    final codec = File(codecPath).readAsStringSync();
    final start = codec.indexOf('static Map<String, Object> toStorage(');
    expect(start, isNot(-1));
    final end = codec.indexOf('      };', start);
    final keys = RegExp(r"'(saved_[a-z0-9_]+)'\s*:")
        .allMatches(codec.substring(start, end))
        .map((m) => m.group(1)!)
        .toSet();
    expect(keys, contains('saved_payments'));
    expect(keys.length, greaterThan(40));

    // ① 対応表（codec）は値を作って読むだけで、端末に直接書かない
    //   💡 Phase 2 で見つけた例外 2 つ（読込の途中の一度きりの移行・初回の既定のカード）は、
    //     Phase 4-4 で読込の終わりに保存の列で書くようにした（test/data/startup_writes_test.dart）。
    final direct = RegExp(r"""\.(?:set\w+|remove|put\w*)\(\s*'(saved_[a-z0-9_]+)'""");
    final found = {for (final m in direct.allMatches(codec)) m.group(1)!}.intersection(keys);
    expect(found, isEmpty, reason: '$codecPath が家計のキーを保存の列を通さずに書いている');
    // ② ほかのファイルは家計のキーを文字列として持たない（読み書きは HouseholdStore を通す）
    for (final f in dartFiles('lib')) {
      if (f.path == codecPath) continue;
      final code = codeOf(f);
      for (final k in keys) {
        expect(code.contains("'$k'"), isFalse, reason: '${f.path} が家計のキー $k を直接使っている');
      }
    }
  });
}


// ───── 検査の道具 ─────

final _member = RegExp(r'^  [^ /}@]');
final _memberName = RegExp(r'([A-Za-z_]\w*)\s*(?:<[^>]*>)?\(');

/// [path] の [className] の公開メソッドのうち、保存する（saveData を呼ぶ）のに取り込み中の変更を断っていないもの
List<String> _unguardedSaves(String path, String className, Set<String> allowed) {
  final lines = File(path).readAsLinesSync();
  final start = lines.indexWhere((l) => l.startsWith('class $className'));
  expect(start, isNot(-1), reason: '$path に class $className が無い');
  final end = lines.indexWhere((l) => l == '}', start);
  final missing = <String>[];
  var i = start + 1;
  while (i < end) {
    if (!_member.hasMatch(lines[i]) || lines[i].contains(' get ') || lines[i].trimLeft().startsWith('static ')) {
      i++;
      continue;
    }
    var j = i + 1;
    while (j < end && !_member.hasMatch(lines[j])) {
      j++;
    }
    final m = _memberName.firstMatch(lines[i]);
    final body = lines.sublist(i, j).where((l) => !l.trimLeft().startsWith('//')).join('\n');
    if (m != null && !m.group(1)!.startsWith('_') && !allowed.contains(m.group(1))) {
      final saves = body.contains('saveData(') || body.contains('_saveCardPaymentDays(');
      final guarded = body.contains('ensureEditable()') || body.contains('runWhenEditable(');
      if (saves && !guarded) missing.add(m.group(1)!);
    }
    i = j;
  }
  return missing;
}

/// [path] の中で saveData を呼んでいるメンバーの名前
Set<String> _saveDataCallers(String path) {
  final callers = <String>{};
  String? current;
  for (final l in File(path).readAsLinesSync()) {
    if (_member.hasMatch(l)) current = _memberName.firstMatch(l)?.group(1);
    if (l.trimLeft().startsWith('//')) continue;
    if (l.contains('saveData(') && current != null) callers.add(current);
  }
  return callers;
}

/// [dir] の下の .dart ファイル（無ければ空）
List<File> dartFiles(String dir) {
  final d = Directory(dir);
  if (!d.existsSync()) return const [];
  return d
      .listSync(recursive: true)
      .whereType<File>()
      .where((f) => f.path.endsWith('.dart'))
      .toList();
}

/// [dir] の直下のフォルダ（無ければ空）
List<String> subDirs(String dir) {
  final d = Directory(dir);
  if (!d.existsSync()) return const [];
  return [for (final e in d.listSync().whereType<Directory>()) e.path];
}

/// コメント行を除いたコード
String codeOf(File f) =>
    f.readAsLinesSync().where((l) => !l.trimLeft().startsWith('//')).join('\n');

final _importLine = RegExp(r"""^\s*(?:import|export)\s+['"]([^'"]+)['"]""", multiLine: true);

/// import 先を「lib/...」（このパッケージ）か「package:...」「dart:...」にそろえる
String resolveImport(String fromPath, String uri) {
  if (uri.startsWith('dart:')) return uri;
  if (uri.startsWith('package:my_counter_app/')) return 'lib/${uri.substring('package:my_counter_app/'.length)}';
  if (uri.startsWith('package:')) return uri;
  final parts = fromPath.split('/')..removeLast();
  for (final seg in uri.split('/')) {
    if (seg == '..') {
      parts.removeLast();
    } else if (seg != '.') {
      parts.add(seg);
    }
  }
  return parts.join('/');
}

/// [dir] の下の全ファイルの import 先が [ok] を満たすか
void expectImports(String dir, bool Function(String to, String from) ok) {
  for (final f in dartFiles(dir)) {
    for (final m in _importLine.allMatches(f.readAsStringSync())) {
      final to = resolveImport(f.path, m.group(1)!);
      expect(ok(to, f.path), isTrue, reason: '${f.path} → ${m.group(1)}');
    }
  }
}

bool _startsWithAny(String s, List<String> prefixes) => prefixes.any(s.startsWith);
