// 💡 以前の版の「受け取り済み」の記録の移行を、アプリの起動・取り込み・保存の失敗を通して確かめる（R4。規則の表は
//   test/domain/salary_records_test.dart）。あわせて、本人が決める操作（どの給料か・別の月に入った実給料）。
//   勤務先: 時給 1,000 円・月末締め・翌月末払い・翌営業日。2027/10/31 は日曜 → 9 月分 5,000 円は 11/1、10 月分 6,000 円は 11/30
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/app/event_log.dart';
import 'package:my_counter_app/app/household_session.dart';
import 'package:my_counter_app/domain/forecast/forecast.dart' show ForecastKind;
import 'package:my_counter_app/domain/household/backup_format.dart';
import 'package:my_counter_app/domain/household/household_codec.dart';
import 'package:my_counter_app/domain/household/household_state.dart';
import 'package:my_counter_app/domain/models/models.dart';
import 'package:my_counter_app/domain/pending/pending.dart' show HomeNoticeKind;
import 'package:my_counter_app/domain/repositories/balance_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'save_paths_test.dart' show install;
import 'support/old_app.dart';
import 'support/failing_prefs.dart';
import 'support/salary_targets.dart';

final _now = DateTime(2027, 11, 10, 10);
final _lastEdit = DateTime(2027, 11, 3, 10, 5);

/// 公開中の版（2026-12-18）が端末に持っていた中身。11/3 に 11/1 の給料 5,000 円を受け取っている
HouseholdState _old({
  bool withRow = true, // 履歴の行が残っているか（無ければ、どちらの給料か分からない）
  int? octoberActual = 5000, // 以前の版は、9 月分として受け取った額を 10 月分に書いていた
}) {
  final s = HouseholdState();
  s.workplaces.add(Workplace(
      id: 'w', name: 'カフェ', closingDay: 31, paydayDay: 31, paydayMonthOffset: 1, paydayAdjust: PaydayAdjust.after,
      wagePeriods: [WagePeriod(hourlyWage: 1000)]));
  for (final (day, hours) in [(DateTime(2027, 9, 2), 5), (DateTime(2027, 10, 2), 6)]) {
    final start = DateTime(day.year, day.month, day.day, 9);
    s.shifts['${day.year}-${'${day.month}'.padLeft(2, '0')}-02'] = [
      ShiftData(id: 's${day.month}', workplace: 'カフェ', workplaceId: 'w', hourlyWage: 1000, start: start, end: start.add(Duration(hours: hours))),
    ];
  }
  s.paidSalaryKeys.add('w|2027-11');
  if (octoberActual != null) s.actualSalariesByWp['2027-10|w'] = octoberActual;
  s
    ..currentBalance = 105000
    ..balanceUpdatedAt = DateTime(2027, 11, 3, 10)
    ..balanceEnteredAt = DateTime(2027, 10, 20, 9)
    ..dataUpdatedAt = _lastEdit
    ..balanceHistory = [
      if (withRow)
        BalanceEntry(id: 'h1', kind: BalanceEntryKind.deposit, label: 'カフェ', amount: 5000, at: DateTime(2027, 11, 3, 10), balanceAfter: 105000, workplaceId: 'w'),
    ];
  return s;
}

Map<String, Object> _oldDisk(HouseholdState s) => {
      ...HouseholdCodec.toStorage(s.view())..remove('saved_salary_receipts'),
      'migrated_salary_paid_through_202608': true,
    };

String _oldFile(HouseholdState s, {String exportedAt = '2027-11-04T09:00:00.000'}) =>
    jsonEncode(toVersion1(jsonDecode(jsonEncode({'exportedAt': exportedAt, ...HouseholdCodec.toExport(s.view())}))));

Future<HouseholdSession> _boot({DateTime? now}) async {
  SharedPreferences.resetStatic();
  final s = HouseholdSession(clock: () => now ?? _now);
  await s.load();
  return s;
}

Future<HouseholdSession> _start(HouseholdState old, {DateTime? now}) {
  SharedPreferences.setMockInitialValues(_oldDisk(old));
  return _boot(now: now);
}

String _md(DateTime d) => '${d.month}/${d.day}';
String _due(HouseholdSession s) => [for (final d in s.calc.pending.dueSalaries) '${_md(d.payDate)} ${d.amount}'].join('・');
String _forecast(HouseholdSession s) => [
      for (final m in s.calc.forecast.forecastMonths())
        for (final l in m.lines)
          if (l.kind == ForecastKind.income) '${_md(l.date)} ${l.amount}',
    ].join('・');
String _receipts(HouseholdSession s) => [
      for (final r in s.store.state.salaryReceipts)
        switch (r) {
          SettledReceipt() => '${_md(r.payDate)}${r.stray == null ? '' : ' 別の月'}',
          UnresolvedReceipt() => '? ${r.reason.name}',
        },
    ].join('・');
// 給料の記録のほかの全項目
String _rest(HouseholdState s) => jsonEncode(withoutCopies(HouseholdCodec.toStorage(s.view()))
  ..remove('saved_salary_receipts')
  ..remove('saved_paid_salary_keys'));
SeenPayday _pay(HouseholdSession s, int month, int day) => paydayOn(s.calc, 'w', DateTime(2027, month, day));
UnresolvedReceipt _asked(HouseholdSession s) => s.calc.pending.unresolvedSalaries.single.record;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('起動時の移行', () {
    test('記録だけを移して 1 回保存する。残高・基準日・履歴・実給料・変更時刻は変えず、次の起動では何も書かない', () async {
      final old = _old();
      final disk = await useCountingStore(_oldDisk(old));
      final s = await _boot();
      expect(_receipts(s), '11/1 別の月');
      expect(jsonEncode(withoutCopies(HouseholdCodec.toStorage(s.store.state))..removeWhere((k, _) => k.contains('salary_receipts') || k.contains('paid_salary'))), _rest(old));
      expect(s.store.state.dataUpdatedAt, _lastEdit, reason: '移しただけでは、この端末での変更に数えない');
      expect(s.store.state.paidSalaryKeys, {'w|2027-11'}, reason: '公開中の版で開いても、受け取り済みのまま');
      // 11/30 の給料が、予想に戻る（以前は 11/1 を受け取ると消えていた）。額は、別の月に入った実給料を確かめるまで 5,000 のまま
      expect((_due(s), _forecast(s)), ('', '11/30 5000'));
      await s.store.drain();
      expect(disk.keys.where((k) => k == 'flutter.saved_salary_receipts'), hasLength(1));

      disk.keys.clear();
      final again = await _boot();
      expect(_receipts(again), '11/1 別の月');
      await again.store.drain();
      expect(disk.keys.where((k) => k != 'flutter.${EventLog.kKey}'), isEmpty, reason: '2 回目は移すものが無い');
    });

    test('保存に失敗しても、編集は続けられ、次の起動で同じ移行をやり直す', () async {
      SharedPreferences.setMockInitialValues(_oldDisk(_old()));
      final disk = await install();
      disk.crashed = true;
      final s = await _boot();
      expect(_receipts(s), '11/1 別の月');
      await s.store.drain();
      expect(s.store.storageIssue, isNotNull);
      disk.heal();
      final again = await _boot();
      expect(_receipts(again), '11/1 別の月');
      expect((again.store.state.currentBalance, again.store.state.dataUpdatedAt), (105000, _lastEdit));
    });

    test('どちらの給料か分からない: 両方とも受け取り済みのまま。確認待ちに出す', () async {
      final s = await _start(_old(withRow: false));
      expect(_receipts(s), '? twoPaydays');
      expect((_due(s), _forecast(s)), ('', ''), reason: '以前の版の表示と同じ');
      final n = s.calc.pending.homeNotices.singleWhere((n) => n.kind == HomeNoticeKind.salaryRecord);
      expect((n.title, n.detail), ('給料の記録の確認：カフェ', '以前の記録が、どの給料のものか分かりません（11/1・11/30）'));
    });

    test('62 日より古い給料日しか残っていない・額が 0 円の記録は聞かない（記録は残す）', () async {
      final late = await _start(_old(withRow: false), now: DateTime(2028, 2, 1, 10));
      expect((late.calc.pending.unresolvedSalaries.length, _receipts(late)), (0, '? twoPaydays')); // 11/30 の 63 日後
      final edge = await _start(_old(withRow: false), now: DateTime(2028, 1, 31, 10));
      expect(edge.calc.pending.unresolvedSalaries, hasLength(1));
      final noShift = _old(withRow: false, octoberActual: null)..shifts.clear();
      expect((await _start(noShift)).calc.pending.unresolvedSalaries, isEmpty);
    });
  });

  group('取り込み（以前の版のファイル）', () {
    for (final way in ['利用者の復元', 'ドライブ']) {
      test('$way: 起動時と同じ規則で移し、ファイルを書き出した日時も証拠にする', () async {
        SharedPreferences.setMockInitialValues({});
        final s = await _boot();
        Future<void> take(String text) => way == 'ドライブ'
            ? s.runWithDataLock('ドライブ', (lock) => s.importFromDrive(text, lock: lock))
            : s.importJson(text);
        // 11/4 に書き出したファイル: 11/30 の給料を受け取っていたはずがない（履歴の行は無くてもよい）
        await take(_oldFile(_old(withRow: false)));
        expect(_receipts(s), '11/1');
        expect((s.store.state.currentBalance, _forecast(s)), (105000, '11/30 5000'));
        // 12/5 に書き出したファイル: 決められない
        await take(_oldFile(_old(withRow: false), exportedAt: '2027-12-05T09:00:00.000'));
        expect(_receipts(s), '? twoPaydays');
        // 同じファイルをもう一度取り込んでも同じ。再起動しても同じ
        await take(_oldFile(_old(withRow: false), exportedAt: '2027-12-05T09:00:00.000'));
        expect(_receipts(s), '? twoPaydays');
        await s.store.drain();
        expect(_receipts(await _boot()), '? twoPaydays');
      });
    }

    test('今の版の書き出し → 取り込みで、本人が決めた記録・取り消しに使う値がそのまま戻る', () async {
      final s = await _start(_old(withRow: false));
      s.balanceRepository.settleSalaryRecord(_asked(s), [_pay(s, 11, 1)]);
      s.balanceRepository.addDeposit(6000, salary: _pay(s, 11, 30));
      final text = s.exportJson();
      expect((jsonDecode(text) as Map)['version'], kBackupVersion);
      final before = _rest(parseHouseholdBackup(text).toState(HouseholdState()));
      SharedPreferences.setMockInitialValues({});
      final other = await _boot();
      await other.importJson(text);
      expect(_receipts(other), '11/1・11/30');
      expect(_rest(parseHouseholdBackup(other.exportJson()).toState(HouseholdState())), before);
      expect(other.balanceRepository.undoBalanceEntry(other.store.state.balanceHistory.first.id), UndoOutcome.done);
      expect(_receipts(other), '11/1');
      expect(other.store.state.actualSalariesByWp, {'2027-10|w': 5000}, reason: '受け取る前の実給料に戻る');
    });

    test('取り込みの保存に失敗したら、元の記録のまま（途中の移行が残らない）', () async {
      final s = await _start(_old());
      final disk = await install();
      final kept = _receipts(s);
      disk.crashed = true;
      await expectLater(s.importJson(_oldFile(_old(withRow: false), exportedAt: '2027-12-05T09:00:00.000')), throwsA(anything));
      expect(_receipts(s), kept);
      disk.heal();
      expect(_receipts(await _boot()), kept);
    });

    test('どの版の書き出しも取り込める（test/fixtures/backups）。以前の記録の数だけ記録ができ、写しは変わらない', () async {
      var records = 0;
      for (final f in Directory('test/fixtures/backups').listSync().whereType<File>()) {
        SharedPreferences.setMockInitialValues({});
        final s = await _boot();
        final text = f.readAsStringSync();
        await s.importJson(text);
        final keys = {...(jsonDecode(text) as Map)['paidSalaryKeys'] as List};
        expect(s.store.state.paidSalaryKeys, keys, reason: f.path);
        expect({for (final r in s.store.state.salaryReceipts) r.legacyKey}, keys, reason: f.path);
        records += keys.length;
      }
      expect(records, greaterThan(0));
    });
  });

  group('以前の版と行き来したとき（同じ端末の保存を、公開中の版が書き直した）', () {
    // 公開中の版は saved_salary_receipts を知らないので、触らずに残す
    Future<HouseholdSession> afterOldVersion(HouseholdSession s, void Function(HouseholdState s) edit) async {
      await s.store.drain();
      final kept = HouseholdCodec.toStorage(s.store.state)['saved_salary_receipts']!;
      final state = s.store.copyState();
      edit(state);
      SharedPreferences.setMockInitialValues({..._oldDisk(state), 'saved_salary_receipts': kept});
      return _boot();
    }

    test('取り消して記録が消えていた: 未受け取りに戻さず聞く。「受け取っていない」と答えたら確認待ちに戻る', () async {
      var s = await afterOldVersion(await _start(_old()), (o) {
        o.paidSalaryKeys.clear();
        o.balanceHistory = [];
      });
      expect((_receipts(s), _due(s)), ('? undoneElsewhere', ''));
      expect(s.balanceRepository.settleSalaryRecord(_asked(s), const []), isTrue);
      expect((_receipts(s), _due(s)), ('', '11/1 5000'));
      await s.store.drain();
      s = await _boot();
      expect((_receipts(s), _due(s)), ('', '11/1 5000'));
    });

    test('11/30 の分を受け取っていた（同じ月の記録なので増えない）: 記録は変わらず、11/30 は受け取っていないまま', () async {
      // ⚠️ 分かっている限界: 公開中の版は 11/30 を選べない（もう受け取り済みに見える）ので、実際には起きない
      final s = await afterOldVersion(await _start(_old()), (o) {});
      expect(_receipts(s), '11/1 別の月');
    });
  });

  group('どの給料か決める', () {
    test('11/1 の分だけ: 11/30 の給料が予想に戻る。残高・基準日・履歴・実給料は変えない。この端末の変更として残る', () async {
      final s = await _start(_old(withRow: false));
      final before = s.store.state;
      expect(s.balanceRepository.settleSalaryRecord(_asked(s), [_pay(s, 11, 1)]), isTrue);
      expect((_receipts(s), _due(s), _forecast(s)), ('11/1', '', '11/30 5000'));
      final after = s.store.state;
      expect([after.currentBalance, after.balanceUpdatedAt, after.balanceHistory, after.actualSalariesByWp],
          [before.currentBalance, before.balanceUpdatedAt, before.balanceHistory, before.actualSalariesByWp]);
      expect(after.dataUpdatedAt!.isAfter(_lastEdit), isTrue);
      expect(s.calc.pending.unresolvedSalaries, isEmpty);
      await s.store.drain();
      expect(_receipts(await _boot()), '11/1');
    });

    test('11/30 の分だけ・両方', () async {
      final late = await _start(_old(withRow: false), now: DateTime(2027, 12, 1, 10));
      expect(late.balanceRepository.settleSalaryRecord(_asked(late), [_pay(late, 11, 30)]), isTrue);
      expect((_receipts(late), _due(late)), ('11/30', '11/1 5000'));
      final both = await _start(_old(withRow: false), now: DateTime(2027, 12, 1, 10));
      expect(both.balanceRepository.settleSalaryRecord(_asked(both), [_pay(both, 11, 1), _pay(both, 11, 30)]), isTrue);
      expect((_receipts(both), _due(both)), ('11/1・11/30', ''));
    });

    test('断る: 2 回目・候補に無い給料・「どれも受け取っていない」（受け取ったから付いた記録）・開いている間に給料日が変わった', () async {
      final s = await _start(_old(withRow: false));
      final asked = _asked(s), first = _pay(s, 11, 1);
      final repo = s.balanceRepository;
      final revision = s.store.revision;
      expect(repo.settleSalaryRecord(asked, const []), isFalse);
      expect(repo.settleSalaryRecord(asked, [_pay(s, 9, 30)]), isFalse);
      expect(repo.settleSalaryRecord(asked, [first, _pay(s, 9, 30)]), isFalse, reason: '1 つでも違えば何もしない');
      expect(s.store.revision, revision);
      expect(repo.settleSalaryRecord(asked, [first]), isTrue);
      final settled = s.store.revision;
      expect(repo.settleSalaryRecord(asked, [first]), isFalse);
      expect(s.store.revision, settled, reason: '何も変えないなら、保存も、この端末の変更にもしない');

      final changed = await _start(_old(withRow: false));
      final seen = _asked(changed), pay = _pay(changed, 11, 1);
      changed.shiftRepository.updateWorkplace(changed.store.state.workplaces.single.copyWith(paydayAdjust: PaydayAdjust.before));
      expect(changed.balanceRepository.settleSalaryRecord(seen, [pay]), isFalse);
      expect(_receipts(changed), '? twoPaydays');
    });
  });

  group('以前の版が別の月に書いた実給料（9 月分として受け取った 5,000 円が、10 月分に入っている）', () {
    SettledReceipt stray(HouseholdSession s) => s.calc.pending.straySalaries.single.receipt;

    test('移す: 9 月分が 5,000 円になり、10 月分はシフトからの見込み 6,000 円に戻る。残高・履歴は変えない', () async {
      final s = await _start(_old());
      expect(s.calc.pending.straySalaries.single.canMove, isTrue);
      final n = s.calc.pending.homeNotices.singleWhere((n) => n.kind == HomeNoticeKind.straySalary);
      expect(n.detail, '10月分の実給料が、9月分として受け取った額と同じです');
      final seen = stray(s);
      expect(s.balanceRepository.moveStraySalary(seen), isTrue);
      expect(s.store.state.actualSalariesByWp, {'2027-09|w': 5000});
      expect((s.store.state.currentBalance, s.store.state.balanceHistory.length, _forecast(s)), (105000, 1, '11/30 6000'));
      expect(s.calc.pending.straySalaries, isEmpty);
      expect(s.balanceRepository.moveStraySalary(seen), isFalse, reason: '2 回目');
      await s.store.drain();
      expect((await _boot()).calc.pending.straySalaries, isEmpty);
    });

    test('10 月分の正しい額も入れる・このままにする', () async {
      final s = await _start(_old());
      expect(s.balanceRepository.moveStraySalary(stray(s), correctAmount: 6200), isTrue);
      expect(s.store.state.actualSalariesByWp, {'2027-09|w': 5000, '2027-10|w': 6200});
      final kept = await _start(_old());
      final seen = stray(kept);
      expect(kept.balanceRepository.keepStraySalary(seen), isTrue);
      expect(kept.store.state.actualSalariesByWp, {'2027-10|w': 5000});
      expect(kept.calc.pending.straySalaries, isEmpty);
      expect(kept.balanceRepository.keepStraySalary(seen), isFalse);
    });

    test('9 月分にもう額がある: 9 月分は変えない。10 月分の正しい額を入れたときだけ直す', () async {
      final s = await _start(_old()..actualSalariesByWp['2027-09|w'] = 5100);
      expect(s.calc.pending.straySalaries.single.canMove, isFalse);
      expect(s.balanceRepository.moveStraySalary(stray(s)), isFalse);
      expect(s.balanceRepository.moveStraySalary(stray(s), correctAmount: 6000), isTrue);
      expect(s.store.state.actualSalariesByWp, {'2027-09|w': 5100, '2027-10|w': 6000});
    });

    test('62 日より古い給料日（11/1）のものは聞かない。記録には残す', () async {
      expect((await _start(_old(), now: DateTime(2028, 1, 2, 10))).calc.pending.straySalaries, hasLength(1));
      final late = await _start(_old(), now: DateTime(2028, 1, 3, 10));
      expect((late.calc.pending.straySalaries.length, _receipts(late)), (0, '11/1 別の月'));
    });

    test('本人が先に実給料を直したら、聞かない。開いたままの画面からも動かさない', () async {
      final s = await _start(_old());
      final seen = stray(s);
      s.balanceRepository.setActualSalaryOfWorkplace(DateTime(2027, 10), 'w', 6000);
      expect(s.calc.pending.straySalaries, isEmpty);
      expect(s.balanceRepository.moveStraySalary(seen), isFalse);
      expect(s.store.state.actualSalariesByWp, {'2027-10|w': 6000});
    });
  });

  group('以前の版の行を取り消す', () {
    test('11/1 の分だけが戻り、残高は 105,000 − 5,000。実給料は、受け取る前の値が分からないので触らない', () async {
      final s = await _start(_old());
      expect(s.balanceRepository.undoBalanceEntry('h1'), UndoOutcome.done);
      expect((s.store.state.currentBalance, _receipts(s), _due(s)), (100000, '', '11/1 5000'));
      expect(s.store.state.actualSalariesByWp, {'2027-10|w': 5000});
    });

    test('同じ月に 2 回受け取っていた: どちらの行か決まらなければ、記録は残して知らせる', () async {
      final old = _old(octoberActual: 6000);
      old.balanceHistory = [
        BalanceEntry(id: 'h2', kind: BalanceEntryKind.deposit, label: 'カフェ', amount: 6000, at: DateTime(2027, 11, 30, 10), balanceAfter: 111000, workplaceId: 'w'),
        ...old.balanceHistory,
      ];
      final s = await _start(old, now: DateTime(2027, 12, 1, 10));
      expect(_receipts(s), '11/1・11/30');
      expect(s.balanceRepository.undoBalanceEntry('h2'), UndoOutcome.doneSalaryStillMarked);
      expect((s.store.state.currentBalance, _receipts(s)), (99000, '11/1・11/30')); // 105,000 − 6,000
    });
  });

  test('受け取りの取り消し: 受け取ったあとに本人が実給料を直していたら、その額は残す', () async {
    final s = await _start(_old(withRow: false, octoberActual: null)..paidSalaryKeys.clear());
    final repo = s.balanceRepository;
    expect(repo.receiveSalary(salaryOn(s.calc, 'w', DateTime(2027, 11, 1))), isTrue);
    repo.setActualSalaryOfWorkplace(DateTime(2027, 9), 'w', 5300);
    expect(repo.undoBalanceEntry(s.store.state.balanceHistory.first.id), UndoOutcome.done);
    expect(s.store.state.actualSalariesByWp, {'2027-09|w': 5300});
    expect(_due(s), '11/1 5300');
  });
}
