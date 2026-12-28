// 💡 家計データの 3 つの形（HouseholdCodec。Phase 4-6a）を直接試す。
//   ・全項目に値を入れた家計データが、端末の保存・書き出しの両方で往復して変わらない
//   ・HouseholdState に項目を足したのに対応表に足し忘れると落ちる（ソースの検査）
//   ・初回の既定のカード・重複した ID の振り直し・古いバックアップの読み方（以前の AppState と同じ）
//   AppState を通した往復は test/persistence_test.dart にある。
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/domain/rules/card_type.dart';
import 'package:my_counter_app/domain/household/household_codec.dart';
import 'package:my_counter_app/domain/household/household_state.dart';
import 'package:my_counter_app/domain/models/models.dart';

import '../support/old_app.dart';

/// 端末の保存の代わり（保存した値の型のまま読む）
class MapValues implements StoredValues {
  MapValues(this.values);
  final Map<String, Object> values;
  @override
  String? getString(String key) => values[key] as String?;
  @override
  int? getInt(String key) => values[key] as int?;
  @override
  bool? getBool(String key) => values[key] as bool?;
  @override
  List<String>? getStringList(String key) => (values[key] as List?)?.cast<String>();
}

final _d = DateTime(2026, 11, 3, 9, 30);

/// 全項目に「既定でない値」を入れた家計データ
HouseholdState fullState() {
  final s = HouseholdState()
    ..dataUpdatedAt = DateTime(2026, 12, 1, 8)
    ..salaryPaidThroughMonth = DateTime(2026, 8)
    ..calendarAutoSync = true
    ..cardPaymentDays = {'テストカード': 27}
    ..cardClosingDays = {'テストカード': 15}
    ..cardIcons = {'テストカード': 'iVBORw0KGgo='}
    ..payments = [Payment(id: 'p1', cardName: 'テストカード', amount: 1200, paymentDate: _d, sourceId: 'gmail#1', note: 'メモ')]
    ..installments = [
      Installment(id: 'i1', name: '家電', cardName: 'テストカード', totalAmount: 60000, installmentCount: 6,
          remainingMonths: 5, monthlyAmount: 10000, startDate: _d)
    ]
    ..subscriptions = [Subscription(id: 'sb1', title: '動画', amount: 990, payDay: 10, method: 'テストカード', startMonth: DateTime(2026, 4), endMonth: DateTime(2027, 3))]
    ..loans = [Loan(id: 'l1', name: '奨学金', principal: 120000, totalCount: 12, startMonth: DateTime(2026, 4))]
    ..trashedPayments = [Payment(id: 'p9', cardName: 'テストカード', amount: 300, paymentDate: _d)]
    ..gmailFirstSyncDone = true
    ..plannedExpenses = [PlannedExpense(id: 'pe1', title: '旅行', amount: 30000, date: DateTime(2027, 1, 5))]
    ..plannedIncomes = [PlannedIncome(id: 'pi1', title: '返金', amount: 5000, date: DateTime(2026, 12, 20))]
    ..pendingDeposits = [DepositNotice(sourceId: 'dep1', date: _d)]
    ..withdrawals = [Withdrawal(id: 'w1', date: _d, amount: 10000, memo: 'ATM', movedToWallet: true)]
    ..currentBalance = 123456
    ..walletCash = 7000
    ..balanceUpdatedAt = DateTime(2026, 11, 30, 21)
    ..balanceEnteredAt = DateTime(2026, 11, 30, 20)
    ..balanceStartedAt = DateTime(2026, 11, 29, 9)
    ..balanceHistory = [
      BalanceEntry(id: 'b1', kind: BalanceEntryKind.deposit, label: '給料', amount: 80000, at: _d, balanceAfter: 123456,
          workplaceId: 'wp-1', salaryPayMonth: DateTime(2026, 10), salaryBefore: 50000)
    ]
    ..goalAmount = 500000
    ..goalDate = DateTime(2027, 3)
    ..reserveAmount = 30000;
  s.shifts['2026-11-03'] = [
    ShiftData(id: 'sh1', workplace: 'カフェ', workplaceId: 'wp-1', hourlyWage: 1200, start: _d, end: _d.add(const Duration(hours: 5)))
  ];
  s.workplaces.add(Workplace(id: 'wp-1', name: 'カフェ'));
  s.actualSalaries['2026-10'] = 50000;
  s.actualSalariesByWp['2026-10|wp-1'] = 50000;
  // 給料の受け取りの記録（決まったもの・決められないもの）と、以前の版のための写し
  s.salaryReceipts
    ..add(SettledReceipt(
        workplaceId: 'wp-1', payMonth: DateTime(2026, 10), workMonth: DateTime(2026, 9), payDate: DateTime(2026, 10, 23),
        kind: SalaryReceiptKind.migrated, stray: (month: DateTime(2026, 10), amount: 50000)))
    ..add(UnresolvedReceipt(
        workplaceId: 'wp-1', legacyKey: 'wp-1|2026-08', candidates: List.unmodifiable([DateTime(2026, 7), DateTime(2026, 8)]),
        reason: UnresolvedReason.beforePayday));
  s.paidSalaryKeys.addAll({'wp-1|2026-10', 'wp-1|2026-08'});
  s.events['2026-11-04'] = [EventData(id: 'ev1', title: '歯医者', start: DateTime(2026, 11, 4, 10))];
  s.todos['2026-11-05'] = [TodoData(id: 'td1', title: '振込', deadline: DateTime(2026, 11, 5))];
  s.specialCalendarIds['payday_wp-1_202611'] = 'cal1';
  s.specialCalendarSigs['payday_wp-1_202611'] = '2026-11-25|sig';
  s.cardInterestRates['テストカード'] = 12.5;
  s.cardAliases['ギンコウヒョウキ'] = 'テストカード';
  s.cardTypes['生活用'] = CardType.debit;
  s.chargeLinks['m:gmail#1'] = 'card:テストカード:2026-12#2';
  s.chargeLinks['e:2026-12:m:gmail#1'] = 'card:生活用:2026-12\ncard:テストカード:2026-12#2'; // enteredRef（カードごとに 1 つずつ）
  s.settledAt['sub:1:2026-12'] = '生活用|980|2026-12-15';
  s.rowPayments['bank:gmail#4'] = '{"bank:gmail#4":3000,"card:テストカード:2026-12":1000}';
  s.rowTraces['m:gmail#5'] = '{"beside":["p9"]}';
  s.keptRows.add('m:gmail#1');
  s.unsureDraws['card:テストカード:2026-11'] = 'card:テストカード:2026-11#2';
  s.billDifferences['bank:g#1'] = '{"drawnAt":"2026-12-10T09:00:00.000","kept":500}';
  s.bankBillMonths['bank|2026-11-27|5000'] = '2026-11';
  s.paymentNotes['gmail#1'] = 'メモ';
  s.amazonCardOverrides['amazon#1'] = 'テストカード';
  s.foldedDebitKeys.add('テストカード|500|2026-11-01|debit');
  s.convertedPaymentKeys.add('テストカード|60000|2026-10-01|card');
  s.convertedSourceIds.add('gmail#2');
  s.deletedSourceIds.add('gmail#3');
  s.deletedDupKeys.add('テストカード|100|2026-10-02|card');
  s.paidPlannedExpenseKeys.add('pe1|2027-01');
  s.receivedPlannedKeys.add('pi1|2026-12');
  s.handledDepositIds.add('dep0');
  s.paypayTransfers.add(PayPayTransfer(
      id: 'pp1', amount: 3000, acceptedAt: _d, scheduledDate: DateTime(2026, 11, 6), bank: '三井住友銀行'));
  s.receivedTransfers['pp1'] = 'dep-pp1';
  s.handledDrawIds.add('card|テストカード|2026-11');
  s.budgets['食費'] = 30000;
  return s;
}

String exportText(HouseholdState s) => jsonEncode(HouseholdCodec.toExport(s.view()));

void main() {
  test('全項目が端末の保存で往復して変わらない', () {
    final values = HouseholdCodec.toStorage(fullState().view());
    final back = HouseholdState();
    final r = HouseholdCodec.readStorage(back, MapValues(values), newId: () => fail('ID は重なっていない'));
    expect(r.reassignedIds, isFalse);
    expect(r.seededCards, isFalse);
    expect(HouseholdCodec.toStorage(back.view()), values);
    // 端末の保存から読んだものは、書き出しの形でも元と同じ（保存に入っていない項目が無い）
    expect(exportText(back), exportText(fullState()));
  });

  test('全項目が書き出し・取り込みで往復して変わらない（端末ごとの扱いの 2 項目を除く）', () {
    final text = exportText(fullState());
    final back = HouseholdState();
    HouseholdCodec.readExport(back, jsonDecode(text) as Map<String, dynamic>);
    expect(exportText(back), text);
    // 💡 変更時刻とカレンダーの自動書き出しは、書き出しに入れない（以前と同じ。端末ごとに決める）
    expect(back.dataUpdatedAt, isNull);
    expect(back.calendarAutoSync, isFalse);
    Map<String, Object> shared(HouseholdState s) => withoutCopies(HouseholdCodec.toStorage(s.view()))
      ..remove('saved_calendar_autosync')
      ..remove('saved_data_updated_at');
    expect(shared(back), shared(fullState()));
  });

  // 💡 以前は「この端末での変更のときだけ書く」で、保存のやり直しでは書かなかった。そのため、保存に失敗した変更を
  //   やり直すと変更時刻だけが端末に残らず、再起動後に「同期済み」に見えた（GPT 第 2 回レビュー S4）。
  //   新しい時刻を出すか（取引・commit）と、いまの時刻を書くか（ここ）は別のこと
  test('変更時刻は、あれば必ず書く。無ければ書かない（空の値で上書きしない）', () {
    final s = fullState();
    expect(HouseholdCodec.toStorage(s.view())['saved_data_updated_at'], '2026-12-01T08:00:00.000');
    s.dataUpdatedAt = null;
    expect(HouseholdCodec.toStorage(s.view()).containsKey('saved_data_updated_at'), isFalse);
  });

  // ⚠️ HouseholdState に項目を足して対応表に足し忘れると、保存しても次の起動で消える・別の端末へ届かない。
  //   ソースの文字で、全項目が 4 つの形のすべてに出てくることを確かめる。
  test('HouseholdState の全項目が、保存・読込・書き出し・取り込みのすべてに出てくる', () {
    final stateSrc = File('lib/domain/household/household_state.dart').readAsStringSync();
    final classBody = stateSrc.substring(stateSrc.indexOf('class HouseholdState {'), stateSrc.indexOf('HouseholdData view()'));
    final fields = RegExp(r'^  (?:final )?[A-Za-z][A-Za-z<>?, ]* ([a-zA-Z]+)(?: = [^;]*)?;', multiLine: true)
        .allMatches(classBody)
        .map((m) => m.group(1)!)
        .toList();
    expect(fields.length, 60);
    final codec = File('lib/domain/household/household_codec.dart').readAsStringSync();
    String part(String from, String to) => codec.substring(codec.indexOf(from), codec.indexOf(to, codec.indexOf(from)));
    final parts = {
      '保存（toStorage）': part('static Map<String, Object> toStorage(', 'static HouseholdLoadReport readStorage('),
      '読込（readStorage）': part('static HouseholdLoadReport readStorage(', 'static Map<String, Object?> toExport('),
      '書き出し（toExport）': part('static Map<String, Object?> toExport(', 'static void readExport('),
      '取り込み（readExport）': part('static void readExport(', 'static void _readTransfers('),
    };
    // 💡 PayPay の出金の 2 項目は、取り込みでは _readTransfers で読む
    const viaTransfers = {'paypayTransfers', 'receivedTransfers'};
    // 💡 書き出しに入れない項目（端末ごと）
    const notExported = {'dataUpdatedAt', 'calendarAutoSync'};
    for (final f in fields) {
      for (final e in parts.entries) {
        if (e.key.startsWith('取り込み') && viaTransfers.contains(f)) continue;
        if ((e.key.startsWith('書き出し') || e.key.startsWith('取り込み')) && notExported.contains(f)) continue;
        expect(e.value.contains('s.$f'), isTrue, reason: '$f が ${e.key} に無い');
      }
    }
  });

  test('初回起動（引落日のキーが無い）は既定のカードを書き込み、知らせる', () {
    final s = HouseholdState();
    final r = HouseholdCodec.readStorage(s, MapValues({}), newId: () => 'x');
    expect(r.seededCards, isTrue);
    expect(s.cardPaymentDays, HouseholdCodec.kSeedCardPaymentDays);
    // ⚠️ 写しを持つ（既定の表そのものを書き換えない）
    s.cardPaymentDays['新しいカード'] = 1;
    expect(HouseholdCodec.kSeedCardPaymentDays.containsKey('新しいカード'), isFalse);
  });

  test('引落日のキーが空の表なら、既定のカードを戻さない（消したカードを復活させない）', () {
    final s = HouseholdState();
    final r = HouseholdCodec.readStorage(s, MapValues({'saved_card_payment_days': '{}'}), newId: () => 'x');
    expect(r.seededCards, isFalse);
    expect(s.cardPaymentDays, isEmpty);
  });

  test('旧データの重なった明細の ID は 2 件目から振り直し、知らせる', () {
    final p = Payment(id: 'dup', cardName: 'A', amount: 1, paymentDate: _d);
    final values = {'saved_payments': jsonEncode([p.toJson(), p.toJson(), p.toJson()])};
    var n = 0;
    final s = HouseholdState();
    final r = HouseholdCodec.readStorage(s, MapValues(values), newId: () => 'new${n++}');
    expect(r.reassignedIds, isTrue);
    expect(s.payments.map((e) => e.id), ['dup', 'new0', 'new1']);
  });

  test('古いバックアップに無い項目: 残高・財布・初回取得の済み・引落日は今の値のまま、ほかは空にする', () {
    final s = fullState();
    HouseholdCodec.readExport(s, {'payments': []});
    expect(s.currentBalance, 123456);
    expect(s.walletCash, 7000);
    expect(s.gmailFirstSyncDone, isTrue);
    expect(s.cardPaymentDays, {'テストカード': 27});
    // ほかは置き換え（マージしない）
    expect(s.payments, isEmpty);
    expect(s.shifts, isEmpty);
    expect(s.cardClosingDays, isEmpty);
    expect(s.deletedSourceIds, isEmpty);
    expect(s.paypayTransfers, isEmpty);
    expect(s.goalAmount, 0);
    expect(s.balanceEnteredAt, isNull);
  });
}
