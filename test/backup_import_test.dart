// 💡 取り込みの検証（GPT 第 2 回レビュー S1）。
//   以前は「JSON の表であること」しか見ておらず、`{}` や別のアプリの JSON で家計データが消えた。
//   取り込みの 3 つの入口（貼り付け・ファイル／自動バックアップの復元／ドライブ）が、どれも
//   「確かめてから、独立した入れ物に作って、差し替える」を通ることと、断ったときに
//   メモリ・端末の保存・同期の記録がどれも変わらないことを確かめる。
@Timeout(Duration(minutes: 5)) // 乱数の家計をたくさん計算する。遅い端末（Windows で並列など）では既定の 30 秒に収まらない
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/app/household_session.dart';
import 'package:my_counter_app/domain/household/backup_format.dart';
import 'package:my_counter_app/domain/household/household_codec.dart';
import 'package:my_counter_app/domain/household/household_state.dart';
import 'package:my_counter_app/domain/household/kept_records.dart';
import 'package:my_counter_app/domain/household/keys.dart';
import 'package:my_counter_app/domain/models/models.dart';
import 'package:my_counter_app/app/sync/drive_sync.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'domain/household_codec_test.dart' show fullState;
import 'support/stored_values.dart';
import 'support/old_app.dart';
import 'support/fake_drive.dart';
import 'support/random_household.dart';

final _now = DateTime(2026, 12, 23, 10);

Future<HouseholdSession> _boot() async {
  SharedPreferences.resetStatic();
  final s = HouseholdSession(clock: () => _now);
  await s.load();
  return s;
}


/// 今の版の書き出し（全項目に値がある。番号と日時は HouseholdSession.exportJson が付けるものと同じ）
Map<String, dynamic> _export() => jsonDecode(jsonEncode({
      'version': kBackupVersion,
      'exportedAt': '2026-12-20T09:00:00.000',
      ...HouseholdCodec.toExport(fullState().view()),
    })) as Map<String, dynamic>;

/// 形式 1 の最後の版の書き出し（給料の受け取りの記録などがまだ無い）
Map<String, dynamic> _versionOne() => toVersion1(_export());

BackupProblem _problemOf(Object? json) {
  try {
    parseHouseholdBackup(json is String ? json : jsonEncode(json));
  } on BackupFormatException catch (e) {
    return e.problem;
  }
  throw TestFailure('断られなかった');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('形式の検証', () {
    test('書き出しの項目と、検証が知っている項目は同じ（足し忘れると、欠けた・古いの判定が狂う）', () {
      expect(_export().keys.toSet(), {'version', 'exportedAt', ...backupKeys});
      expect(_export()['version'], kBackupVersion);
      // ⚠️ 項目を足したら kBackupVersion も上げる（上げないと、前の版が知らない項目を黙って捨てて上書きする）。両方そろえてここを直す
      expect((kBackupVersion, backupKeys.length), (7, 60 - 2)); // 家計の 60 項目のうち、変更時刻とカレンダーの自動書き出しは入れない
    });

    test('断る: JSON でない・途中で切れた・表でない・別のアプリの JSON', () {
      final text = jsonEncode(_export());
      expect(_problemOf(''), BackupProblem.notJson);
      expect(_problemOf('こんにちは'), BackupProblem.notJson);
      expect(_problemOf(text.substring(0, text.length ~/ 2)), BackupProblem.notJson);
      expect(_problemOf('[]'), BackupProblem.notBackup);
      expect(_problemOf('null'), BackupProblem.notBackup);
      expect(_problemOf('{}'), BackupProblem.notBackup);
      expect(_problemOf({'name': 'my-app', 'version': '1.0.0', 'dependencies': {}}), BackupProblem.notBackup);
      expect(_problemOf({'version': 1, 'payments': []}), BackupProblem.notBackup, reason: '書き出した日時が無い');
      expect(_problemOf({'version': 1, 'exportedAt': '2026-12-01T00:00:00.000'}), BackupProblem.notBackup,
          reason: '家計データの項目が 1 つも無い');
      expect(_problemOf({..._export(), 'version': 0}), BackupProblem.notBackup);
      expect(_problemOf(_export()..remove('version')), BackupProblem.notBackup);
    });

    test('断る: 新しい形式（知らない項目を黙って捨てない）', () {
      final newer = {..._export(), 'version': kBackupVersion + 1, 'somethingNew': []};
      expect(_problemOf(newer), BackupProblem.newerVersion);
      expect(isNewerBackupFormat(jsonEncode(newer)), isTrue);
      expect(isNewerBackupFormat(jsonEncode(_export())), isFalse);
      expect(isNewerBackupFormat('{broken'), isFalse);
    });

    test('断る: 必ず書いている項目が 1 つでも無い（全項目を 1 つずつ抜く。形式 1 で後から足した最後の項目だけは、古い版と見分けられない）', () {
      for (final k in backupKeys) {
        expect(_problemOf(_export()..remove(k)), BackupProblem.incomplete, reason: k);
        if (keysAddedAfterVersion1.contains(k)) continue; // 形式 1 には無い
        final v1 = _versionOne()..remove(k);
        if (k == 'cardIcons') {
          expect(parseHouseholdBackup(jsonEncode(v1)), isNotNull);
        } else {
          expect(_problemOf(v1), BackupProblem.incomplete, reason: '形式 1 の $k');
        }
      }
    });

    test('形式 2〜6 は、そのあとに足した項目が無くても取り込める。その形式に必ずある項目が無ければ断る', () {
      for (final (version, later, must) in [
        (2, ['reserveAmount', 'cardTypes', 'chargeLinks', 'settledAt', 'balanceStartedAt', 'rowPayments', 'rowTraces', 'keptRows', 'unsureDraws', 'billDifferences'], 'salaryReceipts'),
        (3, ['cardTypes', 'chargeLinks', 'settledAt', 'balanceStartedAt', 'rowPayments', 'rowTraces', 'keptRows', 'unsureDraws', 'billDifferences'], 'reserveAmount'),
        (4, ['rowPayments', 'rowTraces', 'keptRows', 'unsureDraws', 'billDifferences'], 'cardTypes'),
        (5, ['unsureDraws', 'billDifferences'], 'rowPayments'),
        (6, ['billDifferences'], 'unsureDraws'),
      ]) {
        final m = {..._export(), 'version': version}..removeWhere((k, _) => later.contains(k));
        final s = parseHouseholdBackup(jsonEncode(m)).toState(HouseholdState());
        if (version < 4) expect((s.cardTypes.length, s.chargeLinks.length, s.balanceStartedAt), (0, 0, null), reason: '形式 $version');
        if (version < 5) expect((s.rowPayments.length, s.rowTraces.length, s.keptRows.length), (0, 0, 0), reason: '形式 $version');
        if (version < 6) expect(s.unsureDraws, isEmpty, reason: '形式 $version');
        expect(s.billDifferences, isEmpty, reason: '形式 $version');
        expect(_problemOf({...m}..remove(must)), BackupProblem.incomplete, reason: '形式 $version の $must');
      }
    });

    test('断る: 値の型が違う（全項目を 1 つずつ、別の型に変える）', () {
      for (final k in backupKeys) {
        for (final wrong in [true, 'abc', 1.5, <Object>[1], {'x': <Object>[1]}]) {
          final original = _export()[k];
          if (wrong.runtimeType == original.runtimeType) continue;
          if (wrong == 1.5 && original is num) continue;
          expect(_problemOf({..._export(), k: wrong}), BackupProblem.broken, reason: '$k に $wrong');
        }
      }
    });

    test('断る: 1 件の中の必須の値が無い・型が違う。理由に値（金額・名前）を出さない', () {
      String? messageOf(Map<String, dynamic> e) {
        try {
          parseHouseholdBackup(jsonEncode(e));
        } on BackupFormatException catch (x) {
          return x.message;
        }
        return null;
      }

      final e = _export();
      (e['payments'] as List).first['amount'] = 'ひみつの額';
      expect(messageOf(e), 'バックアップの中身を読めません（payments[0].amount）');
      final noDate = _export();
      ((noDate['shifts'] as Map).values.first as List).first.remove('start');
      expect(messageOf(noDate), 'バックアップの中身を読めません（shifts[0][0].start）');
      final names = _export();
      (names['budgets'] as Map)['ひみつの名前'] = '30000';
      expect(messageOf(names), isNot(contains('ひみつ')));
      // 読む側が並び順で引く値（列挙）は、範囲も見る
      final kind = _export();
      (kind['payments'] as List).first['source'] = 99;
      expect(messageOf(kind), 'バックアップの中身を読めません（payments[0].source）');
    });

    test('受け取る: 後から足した項目が無い古い版（足した順にさかのぼる）。無い項目は空になる', () {
      // 💡 後から足した項目を新しい順に落としていくと、その時点の版の書き出しと同じ項目になる
      const later = [
        'cardIcons', 'bankBillMonths', 'balanceEnteredAt', 'specialCalendarSigs', 'specialCalendarIds',
        'receivedTransfers', 'paypayTransfers', 'foldedDebitKeys', 'paidPlannedExpenseKeys', 'plannedExpenses',
        'loans', 'cardAliases', 'amazonCardOverrides', 'paymentNotes', 'cardClosingDays',
      ];
      // 同じ時に足した組は、組ごとに落とす
      const together = {'specialCalendarSigs', 'receivedTransfers', 'paidPlannedExpenseKeys'};
      final e = _versionOne();
      for (final k in later) {
        e.remove(k);
        if (together.contains(k)) continue;
        final next = parseHouseholdBackup(jsonEncode(e)).toState(HouseholdState());
        expect(next.currentBalance, fullState().currentBalance, reason: '$k まで落とした版');
      }
      final oldest = parseHouseholdBackup(jsonEncode(e)).toState(fullState());
      expect(oldest.loans, isEmpty, reason: '置き換えなので、今のデータのローンも残さない（以前と同じ）');
      expect(oldest.payments, hasLength(fullState().payments.length));
    });

    test('受け取る: 廃止した項目・知らない項目が混じっていても読む（同じ形式の番号なら）', () {
      final e = {..._export(), 'scheduleSuggestions': [{'x': 1}], 'mailEntityLinks': {}, 'unknown': 1};
      expect(parseHouseholdBackup(jsonEncode(e)).toState(HouseholdState()).payments, isNotEmpty);
    });

    test('受け取る: 乱数で作った家計データの書き出しは必ず通り、同じ中身に戻る', () async {
      for (var seed = 0; seed < 25; seed++) {
        final text = (await randomHousehold(seed)).exportJson();
        final next = parseHouseholdBackup(text).toState(HouseholdState());
        final again = jsonDecode(jsonEncode(HouseholdCodec.toExport(next.view()))) as Map..remove('exportedAt');
        final original = withoutKeptRecords(jsonDecode(text) as Map<String, dynamic>);
        expect(original.remove('version'), kBackupVersion);
        expect(again, original..remove('exportedAt'), reason: '種 $seed');
      }
    });

    // 💡 過去の版のアプリ（コミットを取り出して実際に動かしたもの）が書いた JSON。架空のデータ
    test('受け取る: 過去の版のアプリが実際に書いた書き出し', () {
      final files = Directory('test/fixtures/backups').listSync().whereType<File>().where((f) => f.path.endsWith('.json'));
      expect(files.length, greaterThanOrEqualTo(4));
      for (final f in files) {
        final text = f.readAsStringSync();
        final next = parseHouseholdBackup(text).toState(HouseholdState());
        final raw = jsonDecode(text) as Map<String, dynamic>;
        expect(next.payments, hasLength((raw['payments'] as List).length), reason: f.path);
        expect(next.payments, isNotEmpty, reason: f.path);
        expect(next.currentBalance, raw['currentBalance'], reason: f.path);
      }
    });
  });

  group('断ったとき、何も変わらない', () {
    Future<HouseholdSession> withData() async {
      final s = await _boot();
      s.balanceRepository.updateBalance(85000);
      s.balanceRepository.addPlannedIncome(title: '返金', amount: 500, date: _now);
      await s.store.drain();
      await s.driveSyncRecord.markSynced(localAt: DateTime(2026, 12, 1), remoteAt: DateTime(2026, 12, 1));
      return s;
    }

    final bad = <String, String>{
      '空の表': '{}',
      '別のアプリの JSON': '{"name":"x","version":"1.0.0"}',
      '途中で切れた JSON': jsonEncode(_export()).substring(0, 200),
      '項目が欠けた': jsonEncode(_export()..remove('payments')),
      '新しい形式': jsonEncode({..._export(), 'version': kBackupVersion + 1}),
      '金額が文字': jsonEncode(_export()..['currentBalance'] = '85000'),
      // 型は正しいがありえない値（値ごとの表は test/domain/backup_values_test.dart）
      '開始月が 2027-13': jsonEncode(_export()
        ..['subscriptions'] = [
          {'id': 's1', 'title': '動画', 'amount': 990, 'payDay': 5, 'method': '', 'startMonth': '2027-13'},
        ]),
      '残高の基準日が 2/30': jsonEncode(_export()..['balanceUpdatedAt'] = '2026-02-30T00:00:00.000'),
    };

    /// 取り込む [run] が断られ、メモリ・リビジョン・端末・同期の記録・取り込みの鍵が元のままか
    Future<void> expectUntouched(HouseholdSession s, Future<void> Function() run, String name) async {
      final before = jsonDecode(s.exportJson()) as Map..remove('exportedAt');
      final disk = await storedValues();
      final revision = s.store.revision;
      final at = s.store.state.dataUpdatedAt;
      final synced = (s.driveSyncRecord.syncedAt, s.driveSyncRecord.knownRemoteAt);
      await run();
      expect((jsonDecode(s.exportJson()) as Map)..remove('exportedAt'), before, reason: name);
      expect(s.store.revision, revision, reason: name);
      expect(s.store.state.dataUpdatedAt, at, reason: name);
      expect(await storedValues(), disk, reason: '$name: 復旧点も書かない');
      expect((s.driveSyncRecord.syncedAt, s.driveSyncRecord.knownRemoteAt), synced, reason: name);
      expect((s.dataLocked, s.store.storageIssue, s.phase), (false, null, StartupPhase.ready), reason: name);
      // 続けて編集できる
      s.balanceRepository.updateWalletCash(s.store.state.walletCash + 1);
      await s.store.drain();
      expect((await _boot()).store.state.plannedIncomes, hasLength(1), reason: '$name: 再起動後');
    }

    test('貼り付け・ファイル（importJson）', () async {
      final s = await withData();
      for (final b in bad.entries) {
        await expectUntouched(
            s, () => expectLater(s.importJson(b.value), throwsA(isA<BackupFormatException>()), reason: b.key), b.key);
      }
    });

    test('自動バックアップの復元（restoreFromBackup）', () async {
      final dir = Directory.systemTemp.createTempSync('pocket_maid_bad');
      addTearDown(() => dir.deleteSync(recursive: true));
      final s = await withData();
      for (final b in bad.entries) {
        final file = File('${dir.path}/backup.json')..writeAsStringSync(b.value);
        await expectUntouched(
            s, () => expectLater(s.restoreFromBackup(file), throwsA(isA<BackupFormatException>()), reason: b.key), b.key);
      }
    });

    test('ドライブ（pullNow）。同期済みにもしない。理由をそのまま読める言葉で返す', () async {
      final s = await withData();
      for (final b in bad.entries) {
        final drive = FakeDriveStore()
          ..remote = DriveSnapshot(updatedAt: DateTime(2026, 12, 22), json: b.value, device: 'テスト端末');
        await expectUntouched(s, () async {
          final r = await DriveSync.withStore(drive).pullNow(s);
          expect(r.state, DriveSyncState.error, reason: b.key);
          expect(r.message, startsWith('ドライブの内容を取り込めません。'), reason: b.key);
        }, b.key);
      }
    });

    test('ドライブが新しい形式なら、判定を「失敗」にする（この端末の内容で自動的に上書きしない）', () async {
      final s = await withData();
      final at = DateTime(2026, 12, 1);
      final drive = FakeDriveStore()
        ..remote = DriveSnapshot(updatedAt: at, json: bad['新しい形式']!, device: 'テスト端末');
      final r = await DriveSync.withStore(drive).check(s);
      expect(r.state, DriveSyncState.error); // 形式を見なければ localNewer ＝ 自動保存が上書きしていた
      expect(r.message, contains('アプリを更新してから'));
    });
  });

  group('取り込めたとき', () {
    test('確かめた中身に丸ごと置き換わり、再起動しても同じ。カレンダーへの自動書き出しは端末のまま', () async {
      final s = await _boot();
      s.balanceRepository.updateBalance(1);
      final at = s.store.state.dataUpdatedAt;
      await s.importJson(jsonEncode(_export()));
      // 💡 期待値を変えた（2026-12-23・GPT 再レビュー R1）: 以前は変更時刻も端末のままだった。利用者の取り込みは「この端末での変更」
      //   なので新しくする（変えないと同期済みに見え、別の端末の内容で上書きされる。ドライブからの取り込みは変えない＝save_retry_stamp_test）
      final restoredAt = s.store.state.dataUpdatedAt!;
      expect(restoredAt.isAfter(at!), isTrue);
      for (final x in [s, await _boot()]) {
        expect(x.store.state.currentBalance, fullState().currentBalance);
        expect(x.store.state.dataUpdatedAt, restoredAt);
        expect(x.store.state.calendarAutoSync, isFalse);
        expect(withoutKeptRecords(jsonDecode(x.exportJson()) as Map<String, dynamic>)..remove('exportedAt'), _export()..remove('exportedAt'));
      }
    });

    test('取り込む前に受け取った見え方は、取り込んでも変わらない（正本と分かれている）', () async {
      final s = await _boot();
      s.balanceRepository.updateBalance(1234);
      final before = s.store.state;
      await s.importJson(jsonEncode(_export()));
      expect(before.currentBalance, 1234);
      expect(before.payments, isEmpty);
    });

    test('自己修復は、取り込む中身に当ててから差し替える（二重の明細が一瞬も見えない）', () async {
      final e = _export();
      // 分割に移したはずの明細がカード側に残っている古いデータ（repair が取り除くもの）
      final p = Payment(
          id: 'dup', cardName: 'テストカード', amount: 60000, paymentDate: DateTime(2026, 11, 3), source: PaymentSource.usage, sourceId: 'gmail#dup');
      (e['payments'] as List).add(jsonDecode(jsonEncode(p.toJson())));
      (e['installments'] as List).add(jsonDecode(jsonEncode(Installment(
              id: 'inst-dup', name: '分割', cardName: 'テストカード', totalAmount: 60000, installmentCount: 6,
              remainingMonths: 6, monthlyAmount: 10000, startDate: DateTime(2026, 11, 3))
          .toJson())));
      final s = await _boot();
      final seen = <int>[];
      s.store.addRevisionListener(() => seen.add(s.store.state.payments.where((x) => x.id == 'dup').length));
      await s.importJson(jsonEncode(e));
      expect(seen, isNotEmpty);
      expect(seen.toSet(), {0});
      expect(paymentDupKey('テストカード', 60000, p.paymentDate, p.source), isNotEmpty);
    });
  });
}
