// 💡 依存の向きを固定する: finance（計算部品）と models（データ型）は
//   AppState・画面・外部サービス・Flutter に依存しない（AppState → finance/models の一方向）。
//   破ると「部品を直したら状態や画面まで巻き込まれる」形に戻ってしまう。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final forbidden = RegExp(
      r"""^import\s+['"](?:package:flutter/|package:shared_preferences|package:googleapis|package:provider|.*app_state\.dart|.*screens/|.*widgets/|.*gmail_|.*drive_sync|.*google_)""");

  for (final dir in ['lib/finance', 'lib/models']) {
    test('$dir は状態・画面・外部サービス・Flutter を import しない', () {
      final files = Directory(dir)
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart'));
      expect(files, isNotEmpty);
      for (final f in files) {
        for (final line in f.readAsLinesSync()) {
          expect(forbidden.hasMatch(line.trim()), isFalse, reason: '${f.path}: $line');
        }
      }
    });
  }

  test('finance は DateTime.now() を読まない（基準時刻は引数で受け取る）', () {
    for (final f in Directory('lib/finance').listSync(recursive: true).whereType<File>()) {
      final code = f
          .readAsLinesSync()
          .where((l) => !l.trimLeft().startsWith('//'))
          .join('\n');
      expect(code.contains('DateTime.now()'), isFalse, reason: f.path);
    }
  });

  // 💡 取り込み中は家計データの変更を断る（GPT 再レビューの残件）。
  //   AppState の公開メソッドで保存するもの（saveData を呼ぶもの）は、始める前に _ensureEditable で断る。
  //   ⚠️ 足し忘れると、取り込み中に受け付けた変更が、取り込みの失敗の巻き戻しで黙って消える
  //     （saveData の安全網で保存はされないが、入力できたように見えてから消える）。
  //   自動の処理（取り込みが終わるのを待って行うもの）は runWhenEditable を使う。
  test('AppState の公開メソッドで保存するものは、取り込み中の変更を断る', () {
    final lines = File('lib/app_state.dart').readAsLinesSync();
    final start = lines.indexWhere((l) => l.startsWith('class AppState'));
    final end = lines.indexWhere((l) => l == '}', start);
    final member = RegExp(r'^  [^ /}@]');
    final name = RegExp(r'([A-Za-z_]\w*)\s*(?:<[^>]*>)?\(');
    // 保存の入口そのもの・取り込みの本体（自分で鍵を持つ）・取り込み中は何もしないもの
    const allowed = {'saveData', 'retryStorage', 'importJson', 'AppState'};
    final missing = <String>[];
    var i = start + 1;
    while (i < end) {
      if (!member.hasMatch(lines[i]) || lines[i].contains(' get ') || lines[i].trimLeft().startsWith('static ')) {
        i++;
        continue;
      }
      var j = i + 1;
      while (j < end && !member.hasMatch(lines[j])) {
        j++;
      }
      final m = name.firstMatch(lines[i]);
      final body = lines.sublist(i, j).where((l) => !l.trimLeft().startsWith('//')).join('\n');
      if (m != null && !m.group(1)!.startsWith('_') && !allowed.contains(m.group(1))) {
        final saves = body.contains('saveData(') || body.contains('_saveCardPaymentDays(');
        final guarded = body.contains('_ensureEditable()') || body.contains('runWhenEditable(');
        if (saves && !guarded) missing.add(m.group(1)!);
      }
      i = j;
    }
    expect(missing, isEmpty, reason: '取り込み中の変更を断っていないメソッド');
  });

  // ───────────────────────────────────────────────
  // 💡 2026-12 の全面刷新（docs/architecture-plan.md §1・§15 A2）の依存の向き。
  //   まだ無い層はファイルが 0 件なので素通りする（作った時点から効く）。
  // ───────────────────────────────────────────────
  group('新しい層の依存の向き', () {
    test('lib/domain は dart:* と lib/domain だけを import する（Flutter・Riverpod・data・ui は不可）', () {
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
                'lib/screens/', 'lib/widgets/', 'lib/app_state.dart',
              ]));
    });

    test('lib/data/repositories は ui を import せず、Repository どうしでも import しない', () {
      expectImports(
          'lib/data/repositories',
          (to, from) =>
              !_startsWithAny(to, ['lib/ui/', 'lib/app/', 'lib/screens/', 'lib/widgets/']) &&
              !(to.startsWith('lib/data/repositories/') && to != from));
    });

    test('lib/data は画面の部品（material・widgets・cupertino）と ui を import しない', () {
      expectImports(
          'lib/data',
          (to, _) => !_startsWithAny(to, [
                'package:flutter/material.dart', 'package:flutter/widgets.dart', 'package:flutter/cupertino.dart',
                'lib/ui/', 'lib/screens/', 'lib/widgets/',
              ]));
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
  });

  // ───────────────────────────────────────────────
  // 💡 「今日」は AppState.clockNow()（CLAUDE.md）。新しく DateTime.now() を読むコードを増やさない。
  //   下は 2026-12-18 時点で残っている箇所（数）。どれも「今日」の判定ではない:
  //   ID の採番・認証/トークンの期限・ロック・ファイル名の時刻・Gmail の受信日時が取れないときの代わり・
  //   廃止予定のメールから予定（Phase 3 で消す）。
  //   ⚠️ 数が変わったらこの表も直す（減らしたら下げる。増やすなら理由をコメントに書く）。
  //   Phase 4〜5 で ID の採番と Service の時刻を注入に移し、ここを減らす。
  // ───────────────────────────────────────────────
  test('DateTime.now() を読む箇所を増やさない（今日の判定は AppState.clockNow()）', () {
    const allowed = {
      'lib/app_state.dart': 1, // ID の採番（_id）
      'lib/gmail_service.dart': 20, // トークン・スコープの確認の期限、受信日時の代わり
      'lib/gmail_sync.dart': 1, // 最後に成功した時刻（表示用）
      'lib/google_calendar_sync.dart': 1, // 日付キーが読めないときの代わり
      'lib/google_redirect_auth_web.dart': 4, // 認証の期限・state
      'lib/lock_service.dart': 3, // 画面ロックの猶予
      'lib/mail_schedule_service.dart': 1, // Phase 3 で削除
      'lib/models/calendar_items.dart': 1, // 古いデータの ID の採番
      'lib/models/shift.dart': 1, // ID の採番
      'lib/notification_service.dart': 1, // 過去の通知を予約しない（端末の実時刻）
      'lib/screens/settings_screen.dart': 1, // 書き出すファイル名の時刻
      'lib/screens/todo_screen.dart': 1, // ID の採番
      'lib/widgets/mail_schedule_review_sheet.dart': 2, // Phase 3 で削除
    };
    final actual = <String, int>{};
    for (final f in dartFiles('lib')) {
      final n = 'DateTime.now()'.allMatches(codeOf(f)).length;
      if (n > 0) actual[f.path] = n;
    }
    expect(actual, allowed);
  });

  // 💡 テストは必ず時計を渡す（2026-12-18 に、時計を渡さないテストが実際の日付で落ちた。調査 B-1）。
  test('テストは時計を渡して AppState を作る', () {
    final bare = RegExp(r'\bAppState\(\s*\)');
    for (final f in dartFiles('test')) {
      if (f.path.endsWith('architecture_test.dart')) continue;
      expect(bare.hasMatch(codeOf(f)), isFalse, reason: '${f.path}: AppState(clock: ...) にする');
    }
  });

  // 💡 テストのデータも固定の時刻から作る。実際の時刻を使ってよいのは、
  //   アプリ側が実際の時刻で判定するもの（Google のトークンの期限）だけ。
  test('テストは DateTime.now() でデータを作らない', () {
    const allowed = {
      'test/gmail_fetch_scope_test.dart', // トークンの期限（gmail_service は実時刻で判定）
      'test/gmail_schedule_fetch_test.dart', // 同上
      'test/token_rejection_test.dart', // 同上
    };
    for (final f in dartFiles('test')) {
      if (f.path.endsWith('architecture_test.dart') || allowed.contains(f.path)) continue;
      expect(codeOf(f).contains('DateTime.now()'), isFalse, reason: '${f.path}: testClock() か固定の日付にする');
    }
  });

  // 💡 家計データのキーを書く入口は saveData だけ（CLAUDE.md）。直接書くと保存の列を飛ばして古い値で上書きされる。
  //   保存する全キー（_persistedValues）を読み取り、ほかの場所で同じキーを書いていないかを見る。
  test('家計データのキーは AppState の保存の列（_persistedValues）からだけ書く', () {
    final app = File('lib/app_state.dart').readAsStringSync();
    final start = app.indexOf('Map<String, Object> _persistedValues(');
    expect(start, isNot(-1));
    final end = app.indexOf('};', start);
    final keys = RegExp(r"'(saved_[a-z0-9_]+)'\s*:")
        .allMatches(app.substring(start, end))
        .map((m) => m.group(1)!)
        .toSet();
    expect(keys, contains('saved_payments'));
    expect(keys.length, greaterThan(40));

    // ① AppState の中で、保存の列を通さずに家計のキーを直接書いていない
    //   ⚠️ 既知の例外（2026-12-18 時点。どちらも読込の途中の一度きりの書き込み）。
    //     Phase 4 で Store の起動時の移行（StartupRecovery）に移し、保存の列で書いてからここを空にする。
    //     ここで直そうとすると起動のたびに全量の保存が走り、回復待ちなど起動時の挙動が変わるため、保存の作り直しと一緒に行う。
    const knownDirect = {
      'saved_salary_paid_through', // 2026-08 までの給料を受け取り済みにする一度きりの移行
      'saved_card_payment_days', // 初回起動の既定のカード（kSeedCardPaymentDays）の書き込み
    };
    final direct = RegExp(r"""\.(?:set\w+|remove)\(\s*'(saved_[a-z0-9_]+)'""");
    final found = {for (final m in direct.allMatches(app)) m.group(1)!}.intersection(keys);
    expect(found, knownDirect, reason: 'app_state.dart が家計のキーを保存の列を通さずに書いている（減らしたら表も直す）');
    // ② ほかのファイルは家計のキーを文字列として持たない（読み書きは AppState を通す）
    for (final f in dartFiles('lib')) {
      if (f.path == 'lib/app_state.dart') continue;
      final code = codeOf(f);
      for (final k in keys) {
        expect(code.contains("'$k'"), isFalse, reason: '${f.path} が家計のキー $k を直接使っている');
      }
    }
  });
}


// ───── 検査の道具 ─────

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
