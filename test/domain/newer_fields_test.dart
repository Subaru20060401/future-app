// 💡 以前の版のアプリが保存し直しても、後の版で足した項目を失わないこと（Phase 6b。docs/architecture-plan.md §15 A7）
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/app/household_session.dart';
import 'package:my_counter_app/domain/household/backup_format.dart';
import 'package:my_counter_app/domain/household/household_codec.dart';
import 'package:my_counter_app/domain/household/household_state.dart';
import 'package:my_counter_app/domain/household/kept_records.dart';
import 'package:my_counter_app/domain/household/newer_fields.dart';
import 'package:my_counter_app/domain/income/paydays.dart';
import 'package:my_counter_app/domain/income/salary_records.dart';
import 'package:my_counter_app/domain/models/models.dart';
import 'package:my_counter_app/domain/models/salary_receipt.dart';
import 'package:my_counter_app/domain/rules/card_type.dart';

import '../support/old_app.dart';
import '../support/fake_browser.dart';

/// 形式 1 の最後の公開版（58d564a）が、1 件ずつの行に書いていた項目（git の履歴から写した。⚠️ 変えない）
const _publishedRowFields = {
  'BalanceEntry': 'id kind label amount at balanceAfter workplaceId sourceKey',
  'DepositNotice': 'sourceId date',
  'EventData': 'id title location url memo colorValue allDay start end notifyMinutesBefore calendarEventId',
  'Installment': 'id name cardName totalAmount installmentCount remainingMonths monthlyAmount interestRate startDate',
  'Loan': 'id name principal interestRate totalCount startMonth payDay method monthlyOverride firstPaymentAmount downPayment downPaymentDate downPaymentMethod bankBillingNames autoLinkBankBills',
  'PayPayTransfer': 'id amount acceptedAt scheduledDate bank',
  'Payment': 'id cardName amount paymentDate paid source sourceId mailReceivedAt note infoOnly',
  'PlannedExpense': 'id title amount date monthly',
  'PlannedIncome': 'id title amount date monthly',
  'ShiftData': 'id workplace hourlyWage start end breakMinutes workplaceId transportPerDay transportMonthlyCap nightMultiplier overtimeMultiplier holidayMultiplier calendarEventId',
  'Subscription': 'id title amount payDay method startMonth',
  'TodoData': 'id title description deadline completed priority repeatType label reminderDaysBefore hasTime',
  'WagePeriod': 'effectiveFrom hourlyWage transportPerDay transportMonthlyCap holidayMultiplier nightMultiplier overtimeMultiplier',
  'Withdrawal': 'id date amount memo movedToWallet',
  'Workplace': 'id name colorValue genre location closingDay paydayMonthOffset paydayDay paydayAdjust wagePeriods',
};

/// 行の型 → 書き出しの一覧の名前（後から項目を足した型だけ）
const _listOf = {'Workplace': 'workplaces', 'BalanceEntry': 'balanceHistory', 'Subscription': 'subscriptions', 'Installment': 'installments'};

/// 形式 2 で新しくできた型（以前の版に、その一覧ごと無い。別の方法で戻す）
const _newTypes = {'SettledReceipt', 'UnresolvedReceipt'};

/// lib/domain/models の toJson が書く項目
Map<String, Set<String>> _writtenFields() {
  final out = <String, Set<String>>{};
  for (final f in Directory('lib/domain/models').listSync().whereType<File>()) {
    final src = f.readAsStringSync();
    for (final m in RegExp(r'^(?:final |sealed )?class (\w+)[^{;]*\{', multiLine: true).allMatches(src)) {
      final next = RegExp(r'^\}', multiLine: true).firstMatch(src.substring(m.end));
      final body = src.substring(m.end, m.end + next!.start);
      final json = RegExp(r"toJson\(\)\s*(?:=>|\{[^{]*?)\s*\{(.*?)\n?\s*\};", dotAll: true).firstMatch(body);
      if (json == null) continue;
      out[m[1]!] = {for (final k in RegExp(r"'(\w+)'\s*:").allMatches(json[1]!)) k[1]!};
    }
  }
  return out;
}

HouseholdState _state() => HouseholdState()
  ..workplaces.addAll([
    Workplace(id: 'w1', name: 'カフェ', retiredOn: DateTime(2026, 11, 30)),
    Workplace(id: 'w2', name: '書店'),
  ])
  ..balanceHistory = [
    BalanceEntry(id: 'b1', kind: BalanceEntryKind.values.first, label: '給料', amount: 50000, at: DateTime(2026, 12, 25), balanceAfter: 60000,
        paidSalaryKey: 'w1|2026-12', salaryPayMonth: DateTime(2026, 12), salaryBefore: 48000),
    BalanceEntry(id: 'b2', kind: BalanceEntryKind.values.first, label: '記録', amount: 100, at: DateTime(2026, 12, 25), balanceAfter: 60000, recordOnly: true),
  ];

/// 以前の版のアプリが読んで書き戻した形（知らない項目が無い）
Map<String, dynamic> _asOldApp(Map<String, dynamic> export) {
  final m = jsonDecode(jsonEncode({'exportedAt': '2026-12-24T10:00:00.000', ...export})) as Map<String, dynamic>;
  return toVersion1(m);
}

void main() {
  test('後から行に足した項目は、全部 kRowFieldsAddedIn にある（足し忘れると、以前の版のアプリが保存し直したときに消える）', () {
    final written = _writtenFields();
    expect(written.keys.toSet(), {..._publishedRowFields.keys, ..._newTypes}, reason: '行の型が増えた・減った');
    for (final MapEntry(key: type, value: fields) in _publishedRowFields.entries) {
      final added = {for (final lists in kRowFieldsAddedIn.values) ...?lists[_listOf[type]]};
      expect(written[type]!.difference(fields.split(' ').toSet()), added, reason: type);
    }
  });

  test('抜き出し: 値のある項目だけ・その版が知らない項目だけ', () {
    final export = HouseholdCodec.toExport(_state().view());
    final kept = rowFieldsUnknownTo(1, export);
    expect(kept, {
      'workplaces': {
        'w1': {'retiredOn': '2026-11-30'},
      },
      'balanceHistory': {
        'b1': {'paidSalaryKey': 'w1|2026-12', 'salaryBefore': 48000, 'salaryPayMonth': '2026-12'},
        'b2': {'recordOnly': true},
      },
    });
    expect(rowFieldsUnknownTo(2, export), isEmpty);
    expect(readRowFields(jsonDecode(jsonEncode(kept))), kept);
    final row = {'id': 'w1', 'retiredOn': '2026-12-01'};
    expect(restoreRowFields('workplaces', [row, 3, {'id': 'w9'}], kept), isFalse);
    expect(row['retiredOn'], '2026-12-01', reason: 'この版が書いた値には触らない');
    for (final broken in [null, 1, [1], {'workplaces': 1}, {'workplaces': {'w1': 2}}]) {
      expect(readRowFields(broken), isEmpty, reason: '$broken');
    }
  });

  group('端末の保存: 以前の版のアプリで開いて保存し直した', () {
    final at = DateTime(2026, 12, 24, 9);

    Future<(FakeBrowser, HouseholdSession)> saved() async {
      final browser = FakeBrowser();
      final s = await browser.open(() => at);
      s.shiftRepository
        ..addWorkplace(Workplace(id: 'w1', name: 'カフェ'))
        ..addWorkplace(Workplace(id: 'w2', name: '書店'))
        ..retireWorkplace('w1', DateTime(2026, 11, 30));
      s.balanceRepository.updateBalance(1000);
      await s.store.drain();
      return (browser, s);
    }

    /// 以前の版の保存: 知っている項目だけの行に書き直す（控えのキーは知らないので残る）
    void oldAppSaves(FakeBrowser b, {bool removeRow = false}) {
      final rows = jsonDecode(b.storage['saved_workplaces']! as String) as List;
      if (removeRow) rows.removeWhere((w) => w['id'] == 'w1');
      for (final w in rows) {
        (w as Map).remove('retiredOn');
      }
      b.storage.data['flutter.saved_workplaces'] = jsonEncode(rows);
    }

    test('次にこの版で開くと戻る。戻したことは、この端末の変更にしない・次の起動でも残る', () async {
      final (browser, s) = await saved();
      final changedAt = s.store.state.dataUpdatedAt;
      oldAppSaves(browser);
      for (var i = 0; i < 2; i++) {
        final again = await browser.open(() => at.add(const Duration(days: 1)));
        await again.store.drain();
        expect([for (final w in again.store.state.workplaces) w.retiredOn], [DateTime(2026, 11, 30), null]);
        expect(again.store.state.dataUpdatedAt, changedAt);
        expect(browser.storage['saved_workplaces'], contains('2026-11-30'), reason: '戻した中身を保存した');
      }
    });

    test('以前の版で消した行・この版で勤務中に戻した行は、控えから戻らない', () async {
      final (browser, s) = await saved();
      s.shiftRepository.restoreWorkplace('w1');
      await s.store.drain();
      oldAppSaves(browser);
      expect((await browser.open(() => at)).store.state.workplaces.map((w) => w.retiredOn), [null, null]);
      final (other, _) = await saved();
      oldAppSaves(other, removeRow: true);
      expect((await other.open(() => at)).store.state.workplaces.map((w) => w.id), ['w2']);
    });

    test('定期支払いの終了月も戻る。以前の版で終了月より後に開始し直した定期には、戻さない（どの月にも載らなくなる）', () async {
      for (final (startByOldApp, end) in [(null, DateTime(2026, 11)), ('2026-11', DateTime(2026, 11)), ('2026-12', null)]) {
        final browser = FakeBrowser();
        final s = await browser.open(() => at);
        s.commitmentRepository.addSubscription(title: '動画', amount: 990, payDay: 10, endMonth: DateTime(2026, 11));
        s.budgetRepository.setReserve(30000);
        await s.store.drain();
        final rows = jsonDecode(browser.storage['saved_subscriptions']! as String) as List;
        final row = rows.single as Map..remove('endMonth');
        if (startByOldApp != null) row['startMonth'] = startByOldApp;
        browser.storage.data['flutter.saved_subscriptions'] = jsonEncode(rows);
        final again = (await browser.open(() => at)).store.state;
        expect(again.subscriptions.single.endMonth, end, reason: '$startByOldApp');
        expect(again.reserveAmount, 30000);
      }
    });

    test('控えが壊れていても、家計データは読める', () async {
      final (browser, _) = await saved();
      for (final broken in ['{', '[]', '{"rows":3}']) {
        browser.storage.data['flutter.${HouseholdCodec.kKeptRecordsKey}'] = broken;
        browser.storage.data['flutter.saved_payment_notes'] = jsonEncode({kKeptRecordsNote: broken});
        expect((await browser.open(() => at)).store.state.currentBalance, 1000);
      }
    });
  });

  group('ドライブ: 以前の版のアプリが書いた中身', () {
    HouseholdBackup from(Map<String, dynamic> m) => parseHouseholdBackup(jsonEncode(m));
    // この端末のいまの中身の控え（ドライブの同期で使う）
    KeptRecords keptOf(HouseholdState s) => KeptRecords.of(s.view(), HouseholdCodec.toExport(s.view()));

    test('この端末にある項目を戻す。以前の版で変えた値・消した行・足した行はそのまま', () {
      final local = _state();
      final m = _asOldApp(HouseholdCodec.toExport(local.view()));
      (m['workplaces'] as List)[0]['name'] = 'カフェ（改名）';
      (m['workplaces'] as List).add({...(m['workplaces'] as List)[1] as Map, 'id': 'w3', 'name': '新しい店'});
      (m['balanceHistory'] as List).removeAt(1); // 以前の版で取り消した
      final before = jsonEncode(m);
      final filled = from(m).withRecordsFrom(keptOf(local))!;
      expect(jsonEncode(m), before);
      final s = filled.toState(HouseholdState());
      expect([for (final w in s.workplaces) (w.name, w.retiredOn)], [('カフェ（改名）', DateTime(2026, 11, 30)), ('書店', null), ('新しい店', null)]);
      final e = s.balanceHistory.single;
      expect((e.id, e.paidSalaryKey, e.salaryPayMonth, e.salaryBefore, e.recordOnly), ('b1', 'w1|2026-12', DateTime(2026, 12), 48000, false));
    });

    test('定期支払いの終了月・確保しておきたい金額（以前の版は知らない）を戻す。この版で 0 円にしたものは 0 円', () {
      final local = _state()
        ..reserveAmount = 30000
        ..subscriptions.addAll([
          for (final id in ['s1', 's2'])
            Subscription(id: id, title: id, amount: 990, payDay: 10, startMonth: DateTime(2026, 4), endMonth: DateTime(2026, 11)),
        ]);
      final m = _asOldApp(HouseholdCodec.toExport(local.view()));
      (m['subscriptions'] as List)[1]['startMonth'] = '2026-12'; // 以前の版で開始し直した
      final s = from(m).withRecordsFrom(keptOf(local))!.toState(HouseholdState());
      expect([for (final x in s.subscriptions) (x.startMonth, x.endMonth)],
          [(DateTime(2026, 4), DateTime(2026, 11)), (DateTime(2026, 12), null)]);
      expect(s.reserveAmount, 30000);
      final cleared = {...m, 'version': 3, 'reserveAmount': 0, 'salaryReceipts': const []};
      expect(from(cleared).withRecordsFrom(keptOf(local)), isNull);
    });

    // ⚠️ 戻さないと、名前を変えたデビットが次の同期でクレジットになって、もう引いた利用をもう一度引く（2026-12-24）
    test('カードの支払い方・請求の中身の行き先（以前の版は知らない）を戻す。この版で消したものは、消えたまま', () {
      final local = _state()
        ..cardTypes.addAll({'生活用': CardType.debit})
        ..chargeLinks.addAll({'p:1': 'card:A:2026-12'})
        ..settledAt.addAll({'sub:1:2026-12': '生活用|980|2026-12-15'})
        ..rowPayments.addAll({'bank:g#1': '{"bank:g#1":3000}'})
        ..rowTraces.addAll({'m:g#2': '{"separate":true}'})
        ..keptRows.addAll({'m:g#3'});
      final m = _asOldApp(HouseholdCodec.toExport(local.view()));
      final s = from(m).withRecordsFrom(keptOf(local))!.toState(HouseholdState());
      expect(s.cardTypes, {'生活用': CardType.debit});
      expect(s.chargeLinks, {'p:1': 'card:A:2026-12'});
      expect(s.settledAt, {'sub:1:2026-12': '生活用|980|2026-12-15'});
      expect(s.rowPayments, {'bank:g#1': '{"bank:g#1":3000}'});
      expect(s.rowTraces, {'m:g#2': '{"separate":true}'});
      expect(s.keptRows, {'m:g#3'});
      final now = {...HouseholdCodec.toExport(_state().view()), 'version': kBackupVersion, 'exportedAt': m['exportedAt']};
      expect(from(jsonDecode(jsonEncode(now)) as Map<String, dynamic>).withRecordsFrom(keptOf(local)), isNull);
    });

    test('「残高を一度も入力していない」は、以前の版で入力していなければ戻す', () {
      final started = DateTime(2026, 12, 20, 9);
      final local = _state()
        ..balanceStartedAt = started
        ..balanceUpdatedAt = started;
      final m = _asOldApp(HouseholdCodec.toExport(local.view()));
      final s = from(m).withRecordsFrom(keptOf(local))!.toState(HouseholdState());
      expect((s.balanceStartedAt, s.view().balanceUpdatedAt), (started, started));

      final entered = {...m, 'balanceEnteredAt': '2026-12-22T10:00:00.000', 'balanceUpdatedAt': '2026-12-22T10:00:00.000'};
      final e = (from(entered).withRecordsFrom(keptOf(local)) ?? from(entered)).toState(HouseholdState());
      expect((e.balanceStartedAt, e.balanceEnteredAt), (null, DateTime(2026, 12, 22, 10)));
    });

    test('給料の受け取りの記録は、以前の版でも受け取り済みのままのものだけ戻す（取り消したものは戻さない）', () {
      final local = _state();
      SettledReceipt receipt(int month) => SettledReceipt(
          workplaceId: 'w1', kind: SalaryReceiptKind.values.first, payMonth: DateTime(2026, month), workMonth: DateTime(2026, month - 1), payDate: DateTime(2026, month, 25));
      local.salaryReceipts.addAll([receipt(11), receipt(12)]);
      local.paidSalaryKeys.addAll([for (final r in local.salaryReceipts) r.legacyKey]);
      final m = _asOldApp(HouseholdCodec.toExport(local.view()));
      m['paidSalaryKeys'] = [local.salaryReceipts[0].legacyKey, 'w2|2026-12']; // 12 月を取り消し、別の勤務先を受け取った
      final s = from(m).withRecordsFrom(keptOf(local))!.toState(HouseholdState());
      expect([for (final r in s.salaryReceipts) r.legacyKey], [local.salaryReceipts[0].legacyKey]);
      expect(s.paidSalaryKeys, {local.salaryReceipts[0].legacyKey, 'w2|2026-12'}); // 残りは読んだ後の移行が扱う
    });

    test('同じ月に給料が 2 回入り、この端末が片方しか知らないなら、戻さずに本人に聞く（もう片方が未受け取りに見えない）', () {
      final w = Workplace(id: 'w1', name: 'カフェ', paydayMonthOffset: 1, paydayDay: 31, paydayAdjust: PaydayAdjust.after);
      // 2027-01-31 は日曜 → 2/1。2/28 も日曜 → 3/1。3/31 は水曜 → 3 月に 2 回入る
      final days = paydaysInCalendarMonth(w, DateTime(2027, 3));
      expect([for (final p in days) p.date], [DateTime(2027, 3, 1), DateTime(2027, 3, 31)]);
      HouseholdState received(int n) {
        final s = HouseholdState()
          ..workplaces.add(w)
          ..salaryPaidThroughMonth = DateTime(2026, 12);
        for (final p in days.take(n)) {
          addSalaryReceipt(s, p, SalaryReceiptKind.received);
        }
        return s;
      }

      List<bool> coveredAfterPull({required int known, required int inFile}) {
        final file = jsonDecode(jsonEncode(HouseholdCodec.toExport(received(inFile).view()))) as Map<String, dynamic>
          ..addAll({'exportedAt': DateTime(2027, 4, 2).toIso8601String()});
        final parsed = parseHouseholdBackup(jsonEncode(toVersion1(file)));
        final s = (parsed.withRecordsFrom(keptOf(received(known))) ?? parsed).toState(HouseholdState());
        migrateSalaryRecords(s, writtenBy: parsed.exportedAt);
        return [for (final p in days) s.salaryReceipts.any((r) => r.covers('w1', p.payMonth, p.date))];
      }

      expect(coveredAfterPull(known: 1, inFile: 2), [true, true], reason: '別の端末で 2 回目も受け取っていた');
      expect(coveredAfterPull(known: 2, inFile: 2), [true, true]);
      expect(coveredAfterPull(known: 0, inFile: 2), [true, true]);
    });

    test('この版が書いた中身・戻すものが無いときは null（ドライブの中身どおり）', () {
      final local = _state();
      final same = jsonDecode(jsonEncode({'version': kBackupVersion, 'exportedAt': '2026-12-24T10:00:00.000', ...HouseholdCodec.toExport(local.view())}));
      ((same as Map<String, dynamic>)['workplaces'] as List)[0].remove('retiredOn'); // この版で勤務中に戻した
      expect(from(same).withRecordsFrom(keptOf(local)), isNull);
      expect(from(_asOldApp(HouseholdCodec.toExport(local.view()))).withRecordsFrom(keptOf(HouseholdState())), isNull);
    });
  });
}
