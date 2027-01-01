// 💡 依存の向きを固定する。純粋な部品（lib/domain: データ型・日付の規則・予想の行と月）は
//   保存・画面・外部サービス・Flutter に依存しない（それら → domain の一方向）。
//   破ると「部品を直したら状態や画面まで巻き込まれる」形に戻ってしまう。
//   2026-12: lib/models・lib/finance を lib/domain へ移した（Phase 4-2）。規則は下の「新しい層の依存の向き」。
// 💡 Windows でも同じ検査をする（GPT 第 2 回レビュー A3。以前は Windows の区切り「\」のままパスを比べて 15 件落ちた）。
//   パスは dartFiles・subDirs の出口で「/」にそろえる（normalizePath）。検査の側は「/」だけを考えればよい。
//   ⚠️ 対象のファイルが 0 件の検査は失敗にする（フォルダの名前の間違い・区切りの違いで「何も見ずに成功」しないように）
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/domain/household/household_codec.dart';

void main() {
  group('検査の道具（Windows でも同じに動く）', () {
    test('パスの区切りをそろえる（Windows の一覧は「/」と「\\」が混ざる）', () {
      expect(normalizePath(r'lib\app\household_session.dart'), 'lib/app/household_session.dart');
      expect(normalizePath(r'lib/domain\models\money.dart'), 'lib/domain/models/money.dart');
      expect(normalizePath('lib/main.dart'), 'lib/main.dart');
    });

    test('import 先の解決は、読んだ側のパスの区切りに左右されない', () {
      for (final from in ['lib/ui/features/home/widgets/a.dart', r'lib/ui/features\home\widgets\a.dart']) {
        expect(resolveImport(from, '../../../../app/providers.dart'), 'lib/app/providers.dart');
        expect(resolveImport(from, 'b.dart'), 'lib/ui/features/home/widgets/b.dart');
        expect(resolveImport(from, 'package:my_counter_app/data/x.dart'), 'lib/data/x.dart');
      }
    });

    test('一覧のパスは「/」区切りで、実際のファイルを指す。0 件なら失敗にする', () {
      final files = dartFiles('lib');
      expect(files.length, greaterThan(100));
      for (final f in files) {
        expect(f.path, startsWith('lib/'));
        expect(f.path, isNot(contains(r'\')));
        expect(f.existsSync(), isTrue);
      }
      expect(() => dartFiles('lib/no_such_layer'), throwsA(isA<TestFailure>()));
    });
  });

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
  //   saveData を直接呼ぶのは、読込・保存のやり直し（HouseholdSession の中の手順。Phase 5-7b で AppState から移した）だけにする。
  //   ⚠️ 外から saveData を呼ぶと、取り込み中の断り・リビジョン・保存の判断が取引と別の経路になる（4-6 で寄せたものが戻る）。
  // 💡 取り込みの保存は 2026-12-23 から Store の writeImported（読めなかった端末の保存を、確かめたバックアップで置き換えられるように）
  test('saveData を呼ぶのは HouseholdSession の読込・保存のやり直しだけ（ほかは Repository の取引）', () {
    const owners = {'lib/app/household_session.dart'};
    for (final f in dartFiles('lib')) {
      if (owners.contains(f.path)) continue;
      expect(codeOf(f).contains('saveData('), isFalse, reason: '${f.path} が saveData を呼んでいる（Repository を通す）');
    }
    final callers = _callersOf('saveData(', 'lib/app/household_session.dart');
    expect(callers.difference({'saveData', 'retryStorage'}), isEmpty, reason: 'saveData を直接呼んでいるメソッド');
    expect(callers, contains('retryStorage'));
    // 💡 Phase 6a から、読込の終わりの保存は Store の commit を直接呼ぶ（「このタブで続ける」は鍵を持ったまま読み直すので、
    //   saveData だと鍵で断られる）。commit は鍵を見ないので、呼んでよいのはこの 2 つだけ
    expect(_callersOf('store.commit(', 'lib/app/household_session.dart'), {'saveData', '_loadDataInner'},
        reason: 'Store の commit を直接呼んでいるメソッド');
    for (final f in dartFiles('lib')) {
      if (owners.contains(f.path) || f.path == 'lib/data/stores/household_store.dart') continue;
      expect(codeOf(f).contains('store.commit('), isFalse, reason: '${f.path} が commit を直接呼んでいる');
    }
  });

  // ───────────────────────────────────────────────
  // 💡 2026-12 の全面刷新（docs/architecture-plan.md §1・§15 A2）の依存の向き。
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
      for (final dir in featureDirs('widgets')) {
        expectImports(dir,
            (to, _) => !_startsWithAny(to, ['lib/data/', 'lib/domain/use_cases/']));
      }
    });

    test('実装の結線（data の import）は lib/app だけ。ui は data を import しない', () {
      expectImports('lib/ui', (to, _) => !to.startsWith('lib/data/'));
    });

    // 💡 Phase 5 の MVVM（docs/migration-progress.md「Phase 5 の進め方」）。View は ViewModel の状態を出し、操作を
    //   ViewModel に渡すだけ。結線（lib/app）は見ない。
    test('View（lib/ui/features/*/widgets）は結線（lib/app）を import しない', () {
      for (final dir in featureDirs('widgets')) {
        expectImports(
            dir,
            (to, _) => !to.startsWith('lib/app/'));
      }
    });

    // 💡 5-8 で AppState（全部入りの入口）と provider パッケージを外した。戻さない
    // 💡 家計データの正本（書き換えられる入れ物）は Store の外に出さない（GPT 第 2 回レビュー A2）。
    //   テストの準備用の出口（debugMutableState・debugBumpRevision）を本番のコードから使わない
    test('正本を直接書き換える出口（debugMutableState など）は本番のコードから使わない', () {
      for (final f in dartFiles('lib')) {
        if (f.path == 'lib/data/stores/household_store.dart') continue;
        final code = codeOf(f);
        for (final banned in ['debugMutableState', 'debugBumpRevision']) {
          expect(code.contains(banned), isFalse, reason: '${f.path} が $banned を使っている');
        }
      }
    });

    // 💡 モデルは不変（全項目 final。変えるときは copyWith）。1 つでも書き換えられると、読み取り専用の見え方・計算の結果を
    //   通して正本を書き換えられる（リストだけを変更不能にしても防げない）
    test('家計データのモデル（lib/domain/models）は書き換えられる項目を持たない', () {
      // クラスの直下の「型 名前;」「型 名前 = …;」で final・static・const の付かないもの（トップレベルの関数の中は見ない）
      final classBody = RegExp(r'^class .*?^}', multiLine: true, dotAll: true);
      final mutable = RegExp(
          r'^  (?! |final |static |const |factory |late final )[\w<>?, ]+ \w+(?: = [^;]*)?;$',
          multiLine: true);
      var classes = 0;
      for (final f in dartFiles('lib/domain/models')) {
        for (final c in classBody.allMatches(codeOf(f).replaceAll('\r', ''))) {
          classes++;
          expect([for (final m in mutable.allMatches(c.group(0)!)) m.group(0)], isEmpty, reason: f.path);
          expect(RegExp(r'^  set ', multiLine: true).hasMatch(c.group(0)!), isFalse, reason: f.path);
        }
      }
      expect(classes, greaterThan(10));
    });

    // 💡 受け取りの記録は、正本（salaryReceipts）と以前の版のための写し（paidSalaryKeys）を必ずそろえて変える。
    //   片方だけ書くと、次の起動の移行が「以前の版で取り消された」「以前の版が足した」と読み違える
    test('給料の受け取りの記録を変えるのは salary_records.dart だけ（ほかは household の入れ物・読み書きの形）', () {
      final writes = RegExp(
          r'\b(salaryReceipts|paidSalaryKeys)\s*(=[^=>]|\.\.|\[[^\]]*\]\s*=[^=]|\.(add|addAll|remove|removeAt|removeWhere|removeAll|retainWhere|clear|insert|replaceRange)\()');
      final writers = {for (final f in dartFiles('lib')) if (writes.hasMatch(codeOf(f))) f.path};
      expect(writers, {
        'lib/domain/income/salary_records.dart',
        for (final f in ['codec', 'data', 'state']) 'lib/domain/household/household_$f.dart',
      });
    });

    // 💡 勤務月・支払月・入金日の対応は paydays.dart だけで決める（画面や計算で「入金日の月 − ずれ」をすると、休みで隣の月に
    //   ずれた給料の月を間違える。R4）。income.dart は、勤務先ごとに分けられない以前のデータの月の合計にだけ使う
    test('給料日の計算（paydayIn・paydayMonthOffset の足し引き）は paydays.dart だけ', () {
      final arithmetic = RegExp(r'\.paydayIn\(|[-+]\s*(\w+\.)*paydayMonthOffset|paydayMonthOffset\s*[-+]');
      final users = {for (final f in dartFiles('lib')) if (arithmetic.hasMatch(codeOf(f))) f.path};
      expect(users, {'lib/domain/income/paydays.dart'});
    });

    // 💡 カードの名前は本人が自由に変えられる。名前の文字から引かれ方を決めると、改名しただけで、もう引いた利用をもう一度引く（F6）。
    //   メールの文（mail_parser）と、色・マーク（card_styles・card_icon）は、お金の計算ではないので名前を見てよい
    test('カードの支払い方を名前から決めるのは CardType.ofName だけ。呼ぶのは typeOf と、設定の書き込みだけ', () {
      final byName = RegExp(r'''\.contains\(\s*r?['"](デビット|Amazon|アマゾン|三井|OLIVE|Olive|ポイントペイ|プリペイド)''');
      expect({for (final f in dartFiles('lib')) if (byName.hasMatch(codeOf(f))) f.path}, {
        'lib/domain/rules/card_type.dart',
        'lib/domain/gmail/mail_parser.dart',
        'lib/card_styles.dart',
        'lib/ui/card_icon.dart',
        'lib/data/repositories/balance_repository_local.dart', // カードではなく、PayPay の出金先の銀行の名前
      });
      expect({for (final f in dartFiles('lib')) if (codeOf(f).contains('CardType.ofName(')) f.path},
          {'lib/domain/rules/billing_rules.dart', 'lib/domain/household/bill_links.dart'});
    });

    // 💡 見込み・確認待ち・カレンダーが請求を別々に集めると、片方にだけ出る・日付が違う、が起きる（F8・F9）
    test('カードの請求を組み立てるのは card_bills.dart だけ。行き先・台帳を書くのは決まった場所だけ', () {
      Set<String> using(Pattern p) => {for (final f in dartFiles('lib')) if (codeOf(f).contains(p)) f.path};
      expect(using(RegExp(r'\bCardBills\(')), {'lib/domain/expense/card_bills.dart', 'lib/domain/household/household_calc.dart'});
      final writesLinks = RegExp(r'chargeLinks(\s*\[[^\]]*\]\s*=[^=]|\s*\.\.|\.(addAll|remove|removeWhere|putIfAbsent|clear)\()');
      expect(using(writesLinks), {
        'lib/domain/household/bill_links.dart',
        'lib/domain/household/commitment_changes.dart', // まだの支払いを、処理済みの請求と別の 1 件にする
        'lib/domain/household/settled_marks.dart', // 見分け方が変わったら引き継ぐ
        'lib/domain/household/older_card_names.dart', // 以前の版が、名前だけを変えた請求をつなぐ（控えが無いとき）
        'lib/domain/household/older_card_marks.dart', // 以前の版が処理した請求の印（控えがあるとき）
        for (final f in ['codec', 'state']) 'lib/domain/household/household_$f.dart',
      });
      final writesMarks = RegExp(r'settledAt(\s*\[[^\]]*\]\s*=[^=]|\s*\.\.|\.(addAll|remove|removeWhere|putIfAbsent|updateAll|clear)\()');
      expect(using(writesMarks), {
        'lib/domain/household/settled_marks.dart',
        'lib/domain/household/commitment_changes.dart', // デビットで払う支払いの、変える前の中身
        'lib/domain/household/older_records.dart', // 以前の版が取り消した記録をそろえる
        'lib/domain/household/older_card_names.dart', // 以前の版が名前を変えた記録をそろえる
        'lib/domain/household/older_card_marks.dart', // 写しだけ（以前の版で見えていた請求を作る）
        'lib/data/repositories/balance_repository_local.dart', // 確認待ちで処理した、デビットで払う支払いの中身
        'lib/domain/household/card_rename.dart', // カードの名前の張り替え
        for (final f in ['codec', 'state']) 'lib/domain/household/household_$f.dart',
      });
      final writesLedger = RegExp(r'foldedDebitKeys(\s*\[[^\]]*\]\s*=[^=]|\s*\.\.|\.(add|addAll|remove|removeWhere|clear)\()');
      expect(using(writesLedger), {
        'lib/domain/household/balance_fold.dart',
        for (final f in ['codec', 'state']) 'lib/domain/household/household_$f.dart',
      });
      // 明細 1 件ずつの記録（確定を済ませた処理と額・なくなった明細の覚え書き・残す明細）
      Pattern writes(String name) => RegExp('$name' r'(\s*\[[^\]]*\]\s*=[^=]|\s*\.\.|\.(add|addAll|remove|removeWhere|putIfAbsent|clear)\()');
      final stores = {for (final f in ['codec', 'state']) 'lib/domain/household/household_$f.dart'};
      expect(using(writes('rowPayments')), {
        ...stores,
        'lib/domain/household/settled_marks.dart',
        'lib/domain/household/commitment_changes.dart', // 見込みで処理した分を、行き先を変える前に書く
        'lib/domain/household/row_changes.dart', // 戻ってきた確定
        'lib/domain/household/older_records.dart', // 以前の版が捨てた、確定の一部だけを引いた記録
        'lib/domain/household/difference_notes.dart', // 見込みで引いた額を、届いた確定に充てる
      });
      expect(using(writes('billDifferences')), {...stores, for (final f in ['settled_marks', 'difference_notes']) 'lib/domain/household/$f.dart'});
      expect(using(writes('rowTraces')), {...stores, for (final f in ['settled_marks', 'row_changes']) 'lib/domain/household/$f.dart'});
      expect(using(writes('keptRows')), {
        ...stores,
        'lib/domain/household/settled_marks.dart',
        'lib/domain/gmail/reconcile.dart',
        'lib/data/repositories/card_repository_local.dart', // 本人が消した・ゴミ箱から戻した
      });
    });

    // 💡 請求の中身が増減すると、確定の額とぴったり合っていた請求が合わなくなり、もう払った分をもう一度聞く（2026-12-26）。
    //   changeContents・changeRows の中で足せば、その前に「この確定で数えた」と残る
    test('明細・定期・ローン・分割を足す・消すのは、changeContents・changeRows・changeCommitments の中だけ', () {
      final change = RegExp(r'\b(payments|subscriptions|installments|loans)\.(add|addAll|insert|remove|removeAt|removeWhere|clear)\(');
      var found = 0;
      for (final f in dartFiles('lib/data/repositories')) {
        final lines = codeOf(f).split('\n');
        for (final (i, line) in lines.indexed) {
          if (!change.hasMatch(line)) continue;
          found++;
          final near = lines.sublist(i < 4 ? 0 : i - 4, i + 1).join('\n');
          expect(RegExp(r'\b(changeContents|changeRows|changeCommitments)\(').hasMatch(near), isTrue, reason: '${f.path}:${i + 1} $line');
        }
      }
      expect(found, greaterThan(6));
    });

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
      expect(blocks, {'HouseholdHarness', '_withScreen'});
    });

    // 💡 ViewModel は画面の部品（色・Widget）を持たない。状態は不変の値で、計算は domain（householdCalcProvider 経由）
    test('ViewModel（lib/ui/features/*/view_models）は画面の部品・画面を import しない', () {
      for (final dir in featureDirs('view_models')) {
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
  test('DateTime.now を読む箇所を増やさない（今日の判定は注入した時計）', () {
    const allowed = {
      'lib/app/household_session.dart': 2, // 時計の既定・ID の採番（newId）
      'lib/data/services/google/gmail_api.dart': 2, // Gmail API のペース配分（実時間の間隔）
      'lib/data/services/google/google_auth_service.dart': 8, // トークン・スコープの確認の期限
      'lib/data/services/google/google_redirect_auth_web.dart': 4, // 認証の期限・state
      'lib/gmail_service.dart': 6, // 解析の「今」（MailParser に渡す。受信日時の代わり・年の無い日付が読めないとき）
      'lib/google_calendar_sync.dart': 1, // 日付キーが読めないときの代わり
      'lib/lock_service.dart': 1, // 画面ロックの猶予（離れていた時間）
      'lib/notification_service.dart': 1, // 過去の通知を予約しない（端末の実時刻）
    };
    final actual = <String, int>{};
    for (final f in dartFiles('lib')) {
      final n = RegExp(r'DateTime\.now\b').allMatches(codeOf(f)).length;
      if (n > 0) actual[f.path] = n;
    }
    expect(actual, allowed);
  });

  // 💡 自動の同期を動かすのは SyncCoordinator 1 つ（Phase 6d）。画面が自分のタイマーで通信を始めると、
  //   二重に動く・隠れている間も通信する・失敗したまま繰り返す、が戻ってくる。
  test('同期の部品を作るのは Provider だけ。画面はタイマーで通信しない', () {
    final makes = <String, List<String>>{};
    for (final f in dartFiles('lib')) {
      final code = codeOf(f);
      for (final type in ['SyncCoordinator', 'GmailSync', 'DriveSync', 'EditingSession']) {
        if (RegExp('(?<!class |factory )\\b$type\\(').hasMatch(code)) (makes[type] ??= []).add(f.path);
      }
    }
    // 自分のファイルの中のコンストラクタは除く
    for (final (type, own, maker) in [
      ('SyncCoordinator', 'lib/app/sync/sync_coordinator.dart', 'lib/app/sync/sync_providers.dart'),
      ('GmailSync', 'lib/app/sync/gmail_sync.dart', 'lib/app/providers.dart'),
      ('DriveSync', 'lib/app/sync/drive_sync.dart', 'lib/app/drive_link.dart'),
      ('EditingSession', 'lib/app/sync/editing_session.dart', 'lib/app/sync/sync_providers.dart'),
    ]) {
      expect(makes[type]!.where((p) => p != own), [maker], reason: type);
    }
    final timers = [
      for (final f in dartFiles('lib/ui').followedBy(dartFiles('lib/widgets')))
        if (RegExp(r'\bTimer(\.periodic)?\(').hasMatch(codeOf(f)) &&
            f.path != 'lib/widgets/animated_amount.dart' && // 金額の動き
            f.path != 'lib/widgets/notice_host.dart') // 「元に戻す」を消す時間
          f.path,
    ];
    expect(timers, isEmpty);
  });

  // 💡 端末の保存（SharedPreferences）を直接使う場所を増やさない。家計データは HouseholdStore → KeyValueStore だけを通る
  //   （Phase 4-4）。端末ごとの設定・Google のトークン・カレンダーの ID・解析のキャッシュも KeyValueStore を通る（Phase 4-5）。
  //   画面ロック・Gemini の設定も Phase 5 で寄せた。これで入口は 1 つだけ。
  test('SharedPreferences を直接 import するのは KeyValueStore だけ', () {
    const allowed = {
      'lib/data/services/key_value_store.dart', // 端末の保存の入口（false も失敗）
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
    final end = codec.indexOf('      };', codec.indexOf('static Map<String, Object> _values(', start));
    final keys = RegExp(r"'(saved_[a-z0-9_]+)'\s*:")
        .allMatches(codec.substring(start, end))
        .map((m) => m.group(1)!)
        .toSet();
    expect(keys, contains('saved_payments'));
    expect(keys.length, greaterThan(40));
    // 変更時刻は、複数のタブの判定で読むためにキーの名前だけを出している（対応表の書くキーと同じこと）
    expect(keys, contains(HouseholdCodec.updatedAtKey));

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
Set<String> _callersOf(String call, String path) {
  final callers = <String>{};
  String? current;
  for (final l in File(path).readAsLinesSync()) {
    if (_member.hasMatch(l)) current = _memberName.firstMatch(l)?.group(1);
    if (l.trimLeft().startsWith('//')) continue;
    if (l.contains(call) && current != null) callers.add(current);
  }
  return callers;
}

/// パスの区切りを「/」にそろえる（Windows の一覧は「lib/domain\\models\\money.dart」のように混ざって返る）
String normalizePath(String path) => path.replaceAll(r'\', '/');

/// [dir] の下の .dart ファイル（パスは「/」区切り）。
/// ⚠️ 1 件も無ければ失敗にする（検査したつもりで何も見ていない、を防ぐ）。無くてもよいときだけ [mayBeEmpty]
List<File> dartFiles(String dir, {bool mayBeEmpty = false}) {
  final d = Directory(dir);
  final files = [
    if (d.existsSync())
      for (final f in d.listSync(recursive: true).whereType<File>())
        if (f.path.endsWith('.dart')) File(normalizePath(f.path)),
  ];
  if (!mayBeEmpty) expect(files, isNotEmpty, reason: '$dir に検査する .dart が無い');
  return files;
}

/// [dir] の直下のフォルダ（パスは「/」区切り）。1 つも無ければ失敗にする
List<String> subDirs(String dir) {
  final dirs = [for (final e in Directory(dir).listSync().whereType<Directory>()) normalizePath(e.path)];
  expect(dirs, isNotEmpty, reason: '$dir に検査するフォルダが無い');
  return dirs;
}

/// 機能（lib/ui/features/*）ごとの [part]（widgets・view_models）のフォルダ。無い機能は飛ばすが、合わせて 0 件なら失敗にする
List<String> featureDirs(String part) {
  final dirs = [
    for (final d in subDirs('lib/ui/features'))
      if (dartFiles('$d/$part', mayBeEmpty: true).isNotEmpty) '$d/$part',
  ];
  expect(dirs, isNotEmpty, reason: 'lib/ui/features/*/$part に検査する .dart が無い');
  return dirs;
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
  final parts = normalizePath(fromPath).split('/')..removeLast();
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
