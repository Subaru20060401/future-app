// 💡 家計データ（HouseholdState）の 3 つの形（Phase 4-6a。AppState の _persistedValues・読込・exportJson/_importJson から移した）:
//   ① 端末の保存（キーごとの値。toStorage／readStorage）
//   ② 書き出し・ドライブ同期の JSON（toExport／readExport）
//   キー・JSON の形・読み方は以前と同じ（本文はそのまま移した）。⚠️ 形を変えると、既存の端末のデータ・バックアップが読めなくなる。
//   ⚠️ 項目を足したら 4 つ全部に足す（test/persistence_test.dart の往復テスト）。
//   ⚠️ ここは時計を読まない（書き出しの日時・変更時刻は呼び出し側が渡す）。
import 'dart:convert';

import '../models/models.dart';
import '../rules/card_type.dart';
import 'household_data.dart';
import 'household_state.dart';
import 'kept_records.dart';
import 'record_lineage.dart';
import 'newer_fields.dart';

/// 端末の保存の読み取り口（lib/data/stores の PersistedReader が実装する）
abstract interface class StoredValues {
  String? getString(String key);
  int? getInt(String key);
  bool? getBool(String key);
  List<String>? getStringList(String key);
}

/// 読込で見つけたこと（読み終えてから保存するかを呼び出し側が決める）
class HouseholdLoadReport {
  const HouseholdLoadReport({required this.reassignedIds, required this.seededCards, this.older});

  /// 旧データの重複した明細の ID を振り直した（＝この端末での変更として保存する）
  final bool reassignedIds;

  /// 初回起動なので既定のカードを書き込んだ（変更時刻を変えずに保存する）
  final bool seededCards;

  /// 以前の版のアプリが保存した。[KeptRecords] の控えと照らして、いまの版の記録とそろえる（older_records.dart。変更時刻を変えずに保存する）
  final OlderSave? older;
}

class HouseholdCodec {
  const HouseholdCodec._();

  /// 家計データの変更時刻のキー（読むだけ。複数のタブの判定で使う。書くのは保存の列だけ）
  static const String updatedAtKey = 'saved_data_updated_at';

  // 初回起動時にだけ配る初期カード（以後はただのデータ。削除も同期もできる）
  static const Map<String, int> kSeedCardPaymentDays = {
    '三井OLIVE': 26,
    '楽天カード': 29,
    'PayPayカード': 27,
    'Amazonマスター': 26, // 三井と同じ
    'メルカード': 26, // 三井と同じ
  };

  // ════════════ ① 端末の保存 ════════════

  /// 保存する全キーと値（この瞬間の状態）。キー・型は以前の saveData と同じ。
  /// 💡 変更時刻は、あれば必ず書く（この端末での変更でない保存でも、いまの値をそのまま書く。新しくするのは Store の取引だけ）。
  ///   ⚠️ 以前は「変更の保存」のときだけ書いていた。保存に失敗した後のやり直しで変更時刻だけが端末に残らず、再起動すると
  ///     その変更が「同期済み」に見えた（GPT 第 2 回レビュー。別の端末の内容で黙って置き換わるおそれ）
  static Map<String, Object> toStorage(HouseholdData s) {
    final values = _values(s);
    return {
      if (s.dataUpdatedAt != null) 'saved_data_updated_at': s.dataUpdatedAt!.toIso8601String(),
      ...values,
      kWrittenByKey: writerMarkOf(values),
    };
  }

  static Map<String, Object> _values(HouseholdData s) {
    // 💡 以前の版が捨てる記録の控え（kept_records.dart）。2 か所に同じものを書く: 以前の版は、知らないキー（kKeptRecordsKey）には触らないが、
    //   書き出しには入れない。メモの中に入れたものは、書き出しにも入れるが、更新の前から開いていたタブが保存すると消える
    final kept = KeptRecords.of(s, toExport(s)).toText();
    return {
        'saved_shifts': jsonEncode(s.shifts),
        'saved_payment_notes': jsonEncode({...s.paymentNotes, kKeptRecordsNote: kept}),
        'saved_amazon_overrides': jsonEncode(s.amazonCardOverrides),
        'saved_card_aliases': jsonEncode(s.cardAliases),
        'saved_bank_bill_months': jsonEncode(s.bankBillMonths),
        'saved_card_types': jsonEncode({for (final e in s.cardTypes.entries) e.key: e.value.name}),
        'saved_charge_links': jsonEncode(s.chargeLinks),
        'saved_settled_at': jsonEncode(s.settledAt),
        'saved_row_payments': jsonEncode(s.rowPayments),
        'saved_row_traces': jsonEncode(s.rowTraces),
        'saved_kept_rows': s.keptRows.toList(),
        'saved_unsure_draws': jsonEncode(s.unsureDraws),
        'saved_bill_differences': jsonEncode(s.billDifferences),
        'saved_special_calendar_ids': jsonEncode(s.specialCalendarIds),
        'saved_special_calendar_sigs': jsonEncode(s.specialCalendarSigs),
        'saved_actual_salaries': jsonEncode(s.actualSalaries),
        'saved_actual_salaries_by_wp': jsonEncode(s.actualSalariesByWp),
        'saved_balance_updated_at': s.balanceUpdatedAt?.toIso8601String() ?? '',
        'saved_balance_entered_at': s.balanceEnteredAt?.toIso8601String() ?? '',
        'saved_balance_started_at': s.balanceStartedAt?.toIso8601String() ?? '',
        'saved_goal_amount': s.goalAmount,
        'saved_goal_date': s.goalDate?.toIso8601String() ?? '',
        'saved_budgets': jsonEncode(s.budgets),
        'saved_reserve_amount': s.reserveAmount,
        'saved_workplaces': jsonEncode(s.workplaces.map((e) => e.toJson()).toList()),
        'saved_events': jsonEncode(s.events),
        'saved_todos': jsonEncode(s.todos.map((k, v) => MapEntry(k, v.map((t) => t.toJson()).toList()))),
        'saved_payments': jsonEncode(s.payments.map((e) => e.toJson()).toList()),
        'saved_installments': jsonEncode(s.installments.map((e) => e.toJson()).toList()),
        'saved_subscriptions': jsonEncode(s.subscriptions.map((e) => e.toJson()).toList()),
        'saved_loans': jsonEncode(s.loans.map((e) => e.toJson()).toList()),
        'saved_planned_expenses': jsonEncode(s.plannedExpenses.map((e) => e.toJson()).toList()),
        'saved_paid_planned_expenses': s.paidPlannedExpenseKeys.toList(),
        'saved_withdrawals': jsonEncode(s.withdrawals.map((e) => e.toJson()).toList()),
        'saved_balance': s.currentBalance,
        'saved_wallet_cash': s.walletCash,
        'saved_pending_deposits': jsonEncode(s.pendingDeposits.map((e) => e.toJson()).toList()),
        'saved_handled_deposit_ids': s.handledDepositIds.toList(),
        'saved_paypay_transfers': jsonEncode(s.paypayTransfers.map((e) => e.toJson()).toList()),
        'saved_received_transfers': jsonEncode(s.receivedTransfers),
        'saved_handled_draw_ids': s.handledDrawIds.toList(),
        'saved_balance_history': jsonEncode(s.balanceHistory.map((e) => e.toJson()).toList()),
        'saved_salary_receipts': jsonEncode(s.salaryReceipts.map((e) => e.toJson()).toList()),
        'saved_paid_salary_keys': s.paidSalaryKeys.toList(),
        'saved_planned_incomes': jsonEncode(s.plannedIncomes.map((e) => e.toJson()).toList()),
        'saved_received_planned_keys': s.receivedPlannedKeys.toList(),
        'saved_salary_paid_through': s.salaryPaidThroughMonth?.toIso8601String() ?? '',
        'saved_card_rates': jsonEncode(s.cardInterestRates),
        'saved_converted_keys': s.convertedPaymentKeys.toList(),
        'saved_folded_debit_keys': s.foldedDebitKeys.toList(),
        'saved_converted_source_ids': s.convertedSourceIds.toList(),
        'saved_trashed_payments': jsonEncode(s.trashedPayments.map((e) => e.toJson()).toList()),
        'saved_deleted_source_ids': s.deletedSourceIds.toList(),
        'saved_deleted_dup_keys': s.deletedDupKeys.toList(),
        'saved_calendar_autosync': s.calendarAutoSync,
        'saved_first_sync': s.gmailFirstSyncDone,
        // ⚠️ カードの引落日・締め日も毎回書く（B1）。空でもキーを書く（無いと初回起動とみなされる）
        'saved_card_payment_days': jsonEncode(s.cardPaymentDays),
        'saved_card_closing_days': jsonEncode(s.cardClosingDays),
        'saved_card_icons': jsonEncode(s.cardIcons),
        kKeptRecordsKey: kept,
    };
  }

  static const String kKeptRecordsKey = 'saved_kept_records';

  /// どの版が書いたか（ほかの値の全部から作る印。kept_records.dart）
  static const String kWrittenByKey = 'saved_written_by';

  // あとの版で足した項目の、端末の保存のキー（kItemsAddedIn の全部。kept_records_test で確かめる）
  static const Map<String, String> _itemKeys = {
    'saved_salary_receipts': 'salaryReceipts',
    'saved_reserve_amount': 'reserveAmount',
    'saved_card_types': 'cardTypes',
    'saved_charge_links': 'chargeLinks',
    'saved_settled_at': 'settledAt',
    'saved_balance_started_at': 'balanceStartedAt',
    'saved_row_payments': 'rowPayments',
    'saved_row_traces': 'rowTraces',
    'saved_kept_rows': 'keptRows',
    'saved_unsure_draws': 'unsureDraws',
    'saved_bill_differences': 'billDifferences',
  };

  // 行の項目を控える一覧（kRowFieldsAddedIn にある名前）の、端末の保存のキー
  static const Map<String, String> _rowKeys = {
    'saved_workplaces': 'workplaces',
    'saved_balance_history': 'balanceHistory',
    'saved_subscriptions': 'subscriptions',
    'saved_installments': 'installments',
  };

  /// 家計データの保存キーの全部
  static List<String> get storageKeys => [updatedAtKey, ...toStorage(HouseholdState().view()).keys];

  /// 書き出し（バックアップ・ドライブ）に入れていない項目だけを端末の保存から読む（家計データを読めないときの、取り込みの土台）。
  /// 読めない項目は既定値のまま（例外にしない）
  static HouseholdState readUnexported(StoredValues pv) {
    final s = HouseholdState();
    try {
      s.dataUpdatedAt = DateTime.tryParse(pv.getString(updatedAtKey) ?? '');
      s.calendarAutoSync = pv.getBool('saved_calendar_autosync') ?? s.calendarAutoSync;
    } catch (_) {}
    return s;
  }

  /// [stored]（端末にある値）のうち、読めない項目のキー（診断用。1 つずつ読んで確かめる）
  static List<String> unreadableKeys(Map<String, Object> stored) => [
        for (final e in stored.entries)
          if (!_readable(e.key, e.value)) e.key,
      ];

  static bool _readable(String key, Object value) {
    try {
      readStorage(HouseholdState(), _OneValue(key, value), newId: () => '');
      return true;
    } catch (_) {
      return false;
    }
  }

  /// 端末の保存から読む（起動時。新しい空の入れ物に読む）。
  /// ⚠️ 読めない値があれば例外（黙って捨てない。捨てると次の保存で上書きする）。
  /// ⚠️ ここでは保存しない（読込の途中で保存すると、まだ読んでいない項目を空の値で書く）。
  ///   直したこと・初回の書き込みは戻り値で知らせ、呼び出し側が読み終えてから 1 回だけ保存する。
  /// [newId]: 重複した明細の ID を振り直すときの採番
  /// 💡 以前の版のアプリが保存し直して消えた項目は、控えから戻して読む。この版の保存は、行と控えを必ず一緒に書くので、
  ///   食い違うのは以前の版が書いたときだけ（いつも確かめてよい）
  static HouseholdLoadReport readStorage(HouseholdState s, StoredValues stored, {required String Function() newId}) {
    final pv = _WithKept(stored);
    var reassignedIds = false;
    var seededCards = false;

    final shiftsStr = pv.getString('saved_shifts');
    if (shiftsStr != null) {
      (jsonDecode(shiftsStr) as Map<String, dynamic>).forEach((k, v) {
        s.shifts[k] = (v as List).map((e) => ShiftData.fromJson(e)).toList();
      });
    }

    s.actualSalaries.addAll(_storedMap<int>(pv, 'saved_actual_salaries'));
    s.actualSalariesByWp.addAll(_storedMap<int>(pv, 'saved_actual_salaries_by_wp'));
    s.balanceUpdatedAt = _storedDate(pv, 'saved_balance_updated_at');
    s.balanceEnteredAt = _storedDate(pv, 'saved_balance_entered_at');
    s.balanceStartedAt = _storedDate(pv, 'saved_balance_started_at');
    s.goalAmount = pv.getInt('saved_goal_amount') ?? 0;
    s.goalDate = _storedDate(pv, 'saved_goal_date');
    s.budgets.addAll(_storedMap<int>(pv, 'saved_budgets'));
    s.reserveAmount = pv.getInt('saved_reserve_amount') ?? 0;

    final workplacesStr = pv.getString('saved_workplaces');
    if (workplacesStr != null) {
      s.workplaces
        ..clear()
        ..addAll((jsonDecode(workplacesStr) as List).map((e) => Workplace.fromJson(e)));
    }

    final eventsStr = pv.getString('saved_events');
    if (eventsStr != null) {
      (jsonDecode(eventsStr) as Map<String, dynamic>).forEach((k, v) {
        s.events[k] = (v as List).map((e) => EventData.fromJson(e)).toList();
      });
    }

    final todosStr = pv.getString('saved_todos');
    if (todosStr != null) {
      (jsonDecode(todosStr) as Map<String, dynamic>).forEach((k, v) {
        s.todos[k] = (v as List).map((e) => TodoData.fromJson(e)).toList();
      });
    }

    final paymentsStr = pv.getString('saved_payments');
    if (paymentsStr != null) {
      s.payments = (jsonDecode(paymentsStr) as List).map((e) => Payment.fromJson(e)).toList();
      // 旧データの重複IDを振り直し（Keyの衝突・巻き込み削除を防ぐ）
      final seen = <String>{};
      for (var i = 0; i < s.payments.length; i++) {
        if (!seen.add(s.payments[i].id)) {
          s.payments[i] = s.payments[i].copyWith(id: newId());
          reassignedIds = true;
        }
      }
    }

    final installStr = pv.getString('saved_installments');
    if (installStr != null) {
      s.installments = (jsonDecode(installStr) as List).map((e) => Installment.fromJson(e)).toList();
    }

    final subsStr = pv.getString('saved_subscriptions');
    if (subsStr != null) {
      s.subscriptions = (jsonDecode(subsStr) as List).map((e) => Subscription.fromJson(e)).toList();
    }

    final loanStr = pv.getString('saved_loans');
    if (loanStr != null) {
      s.loans = (jsonDecode(loanStr) as List).map((e) => Loan.fromJson(e)).toList();
    }

    final peStr = pv.getString('saved_planned_expenses');
    if (peStr != null) {
      s.plannedExpenses = (jsonDecode(peStr) as List).map((e) => PlannedExpense.fromJson(e)).toList();
    }
    s.paidPlannedExpenseKeys
      ..clear()
      ..addAll(pv.getStringList('saved_paid_planned_expenses') ?? []);

    final wdStr = pv.getString('saved_withdrawals');
    if (wdStr != null) {
      s.withdrawals = (jsonDecode(wdStr) as List).map((e) => Withdrawal.fromJson(e)).toList();
    }

    s.currentBalance = pv.getInt('saved_balance') ?? 0;
    s.walletCash = pv.getInt('saved_wallet_cash') ?? 0;
    final ptStr = pv.getString('saved_paypay_transfers');
    if (ptStr != null) {
      s.paypayTransfers.addAll([
        for (final e in jsonDecode(ptStr) as List)
          PayPayTransfer.fromJson(e as Map<String, dynamic>) ??
              (throw const FormatException('saved_paypay_transfers の値の型が違います')),
      ]);
    }
    s.receivedTransfers.addAll(_storedMap<String>(pv, 'saved_received_transfers'));
    final pdStr = pv.getString('saved_pending_deposits');
    if (pdStr != null) {
      s.pendingDeposits = (jsonDecode(pdStr) as List).map((e) => DepositNotice.fromJson(e)).toList();
    }
    s.handledDepositIds
      ..clear()
      ..addAll(pv.getStringList('saved_handled_deposit_ids') ?? const []);
    s.handledDrawIds
      ..clear()
      ..addAll(pv.getStringList('saved_handled_draw_ids') ?? const []);
    final histStr = pv.getString('saved_balance_history');
    if (histStr != null) {
      s.balanceHistory = (jsonDecode(histStr) as List).map((e) => BalanceEntry.fromJson(e)).toList();
    }
    // 💡 給料の受け取りの記録。無ければ（以前の版の保存）空のまま、読んだあとの移行で以前の記録から作る
    final receiptsStr = pv.getString('saved_salary_receipts');
    if (receiptsStr != null) {
      s.salaryReceipts.addAll((jsonDecode(receiptsStr) as List).map((e) => SalaryReceipt.fromJson(e)));
    }
    s.paidSalaryKeys
      ..clear()
      ..addAll(pv.getStringList('saved_paid_salary_keys') ?? const []);
    final planStr = pv.getString('saved_planned_incomes');
    if (planStr != null) {
      s.plannedIncomes = (jsonDecode(planStr) as List).map((e) => PlannedIncome.fromJson(e)).toList();
    }
    s.receivedPlannedKeys
      ..clear()
      ..addAll(pv.getStringList('saved_received_planned_keys') ?? const []);
    s.salaryPaidThroughMonth = _storedDate(pv, 'saved_salary_paid_through');

    final ratesStr = pv.getString('saved_card_rates');
    if (ratesStr != null) {
      (jsonDecode(ratesStr) as Map<String, dynamic>).forEach((k, v) {
        s.cardInterestRates[k] = (v as num).toDouble();
      });
    }
    s.convertedPaymentKeys
      ..clear()
      ..addAll(pv.getStringList('saved_converted_keys') ?? const []);
    s.foldedDebitKeys
      ..clear()
      ..addAll(pv.getStringList('saved_folded_debit_keys') ?? const []);
    s.convertedSourceIds
      ..clear()
      ..addAll(pv.getStringList('saved_converted_source_ids') ?? const []);

    final trashStr = pv.getString('saved_trashed_payments');
    if (trashStr != null) {
      s.trashedPayments = (jsonDecode(trashStr) as List).map((e) => Payment.fromJson(e)).toList();
    }
    s.deletedSourceIds
      ..clear()
      ..addAll(pv.getStringList('saved_deleted_source_ids') ?? const []);
    s.deletedDupKeys
      ..clear()
      ..addAll(pv.getStringList('saved_deleted_dup_keys') ?? const []);
    s.calendarAutoSync = pv.getBool('saved_calendar_autosync') ?? false;

    if (pv.getString('saved_card_payment_days') == null) {
      // 初回起動：種をデータとして書き込む（以後はここを通らない）。⚠️ 保存は呼び出し側が読み終えてから
      s.cardPaymentDays = Map<String, int>.from(kSeedCardPaymentDays);
      seededCards = true;
    } else {
      // 保存済みの内容で「置き換える」。消したカードが復活しないように。
      s.cardPaymentDays
        ..clear()
        ..addAll(_storedMap<int>(pv, 'saved_card_payment_days'));
    }
    s.bankBillMonths.addAll(_storedMap<String>(pv, 'saved_bank_bill_months'));
    s.cardTypes.addAll(_storedRecords(pv, 'saved_card_types').map((k, v) => MapEntry(k, CardType.values.byName(v))));
    s.chargeLinks.addAll(_storedRecords(pv, 'saved_charge_links'));
    s.settledAt.addAll(_storedRecords(pv, 'saved_settled_at'));
    s.rowPayments.addAll(_storedRecords(pv, 'saved_row_payments'));
    s.rowTraces.addAll(_storedRecords(pv, 'saved_row_traces'));
    s.keptRows.addAll(pv.getStringList('saved_kept_rows') ?? const []);
    s.unsureDraws.addAll(_storedRecords(pv, 'saved_unsure_draws'));
    s.billDifferences.addAll(_storedRecords(pv, 'saved_bill_differences'));
    s.cardAliases.addAll(_storedMap<String>(pv, 'saved_card_aliases'));
    s.specialCalendarIds.addAll(_storedMap<String>(pv, 'saved_special_calendar_ids'));
    s.specialCalendarSigs.addAll(_storedMap<String>(pv, 'saved_special_calendar_sigs'));
    s.amazonCardOverrides.addAll(_storedMap<String>(pv, 'saved_amazon_overrides'));
    s.paymentNotes.addAll(_storedMap<String>(pv, 'saved_payment_notes')..remove(kKeptRecordsNote));
    s.cardIcons.addAll(_storedMap<String>(pv, 'saved_card_icons')..removeWhere((_, v) => v.isEmpty));
    s.cardClosingDays.addAll(_storedMap<int>(pv, 'saved_card_closing_days'));

    s.gmailFirstSyncDone = pv.getBool('saved_first_sync') ?? false;
    s.dataUpdatedAt = _storedDate(pv, updatedAtKey);

    return HouseholdLoadReport(
      reassignedIds: reassignedIds,
      seededCards: seededCards,
      older: pv.isOlder ? (kept: pv.kept, lostLinks: pv.getString('saved_charge_links') == null, setAside: pv.isReplaced ? pv._beside : null) : null,
    );
  }

  // 💡 アプリが書いた値だけが入っているはずなので、型の違う値・読めない日付は「壊れている」とみなして例外にする。
  //   ⚠️ 以前は黙って捨てていた。捨てると、残りだけで計算し（残高の日付が消えると二重計上ゲートが外れる）、次の保存で
  //     元の値を上書きしていた（GPT 第 2 回レビュー S3 の横断確認）。例外にすれば、起動の段階が failed になり、端末の値は残る

  /// 表（キーは文字）。無ければ空
  static Map<String, T> _storedMap<T>(StoredValues pv, String key) {
    final str = pv.getString(key);
    if (str == null) return {};
    return {
      for (final e in (jsonDecode(str) as Map<String, dynamic>).entries)
        e.key: e.value is T ? e.value as T : throw FormatException('$key の値の型が違います'),
    };
  }

  /// 文字で持っている記録（中の形まで確かめる。kRecordFormats）
  static Map<String, String> _storedRecords(StoredValues pv, String key) {
    final values = _storedMap<String>(pv, key), ok = kRecordFormats[_itemKeys[key]]!;
    return values.entries.every((e) => ok(e.key, e.value)) ? values : throw FormatException('$key の値の形が違います');
  }

  /// 日付（無い・空の文字は null）
  static DateTime? _storedDate(StoredValues pv, String key) {
    final str = pv.getString(key);
    return str == null || str.isEmpty ? null : DateTime.parse(str);
  }

  // ════════════ ② 書き出し・ドライブ同期の JSON ════════════

  /// 書き出しの中身（'version'・'exportedAt' は呼び出し側が先頭に付ける。キーの順は以前と同じ）
  static Map<String, Object?> toExport(HouseholdData s) => {
        'shifts': s.shifts.map((k, v) => MapEntry(k, v.map((e) => e.toJson()).toList())),
        'workplaces': s.workplaces.map((e) => e.toJson()).toList(),
        'actualSalaries': s.actualSalaries,
        'actualSalariesByWp': s.actualSalariesByWp,
        'balanceUpdatedAt': s.balanceUpdatedAt?.toIso8601String(),
        'balanceEnteredAt': s.balanceEnteredAt?.toIso8601String(),
        'balanceStartedAt': s.balanceStartedAt?.toIso8601String(),
        'paymentNotes': s.paymentNotes,
        'amazonCardOverrides': s.amazonCardOverrides,
        'cardAliases': s.cardAliases,
        'bankBillMonths': s.bankBillMonths,
        'cardTypes': {for (final e in s.cardTypes.entries) e.key: e.value.name},
        'chargeLinks': s.chargeLinks,
        'settledAt': s.settledAt,
        'rowPayments': s.rowPayments,
        'rowTraces': s.rowTraces,
        'keptRows': s.keptRows.toList(),
        'unsureDraws': s.unsureDraws,
        'billDifferences': s.billDifferences,
        // 💡 カレンダーのイベントIDは同じGoogleアカウントで共通。別の端末で同じ給料日を
        //   二重に作らないよう、同期データにも入れる。
        'specialCalendarIds': s.specialCalendarIds,
        'specialCalendarSigs': s.specialCalendarSigs,
        'cardPaymentDays': s.cardPaymentDays,
        'cardClosingDays': s.cardClosingDays,
        'cardIcons': s.cardIcons,
        'events': s.events.map((k, v) => MapEntry(k, v.map((e) => e.toJson()).toList())),
        'todos': s.todos.map((k, v) => MapEntry(k, v.map((e) => e.toJson()).toList())),
        'payments': s.payments.map((e) => e.toJson()).toList(),
        'installments': s.installments.map((e) => e.toJson()).toList(),
        'subscriptions': s.subscriptions.map((e) => e.toJson()).toList(),
        'loans': s.loans.map((e) => e.toJson()).toList(),
        'plannedExpenses': s.plannedExpenses.map((e) => e.toJson()).toList(),
        'paidPlannedExpenseKeys': s.paidPlannedExpenseKeys.toList(),
        'withdrawals': s.withdrawals.map((e) => e.toJson()).toList(),
        'currentBalance': s.currentBalance,
        'walletCash': s.walletCash,
        'pendingDeposits': s.pendingDeposits.map((e) => e.toJson()).toList(),
        'paypayTransfers': s.paypayTransfers.map((e) => e.toJson()).toList(),
        'receivedTransfers': s.receivedTransfers,
        'handledDepositIds': s.handledDepositIds.toList(),
        'handledDrawIds': s.handledDrawIds.toList(),
        'balanceHistory': s.balanceHistory.map((e) => e.toJson()).toList(),
        'paidSalaryKeys': s.paidSalaryKeys.toList(),
        'plannedIncomes': s.plannedIncomes.map((e) => e.toJson()).toList(),
        'receivedPlannedKeys': s.receivedPlannedKeys.toList(),
        'salaryPaidThroughMonth': s.salaryPaidThroughMonth?.toIso8601String(),
        'cardInterestRates': s.cardInterestRates,
        'convertedPaymentKeys': s.convertedPaymentKeys.toList(),
        'foldedDebitKeys': s.foldedDebitKeys.toList(),
        'convertedSourceIds': s.convertedSourceIds.toList(),
        'trashedPayments': s.trashedPayments.map((e) => e.toJson()).toList(),
        'deletedSourceIds': s.deletedSourceIds.toList(),
        'deletedDupKeys': s.deletedDupKeys.toList(),
        'gmailFirstSyncDone': s.gmailFirstSyncDone,
        'goalAmount': s.goalAmount,
        'goalDate': s.goalDate?.toIso8601String(),
        'budgets': s.budgets,
        'salaryReceipts': s.salaryReceipts.map((e) => e.toJson()).toList(),
        'reserveAmount': s.reserveAmount,
      };

  /// 書き出した JSON で置き換える（マージしない。別の端末で消したものが復活するため）。
  /// 古いバックアップに無い項目は空になる（currentBalance・walletCash・gmailFirstSyncDone・cardPaymentDays は今の値のまま）。
  /// ⚠️ 形式・型は先に parseHouseholdBackup（backup_format.dart）で確かめる。自己修復は呼び出し側（HouseholdSession）
  static void readExport(HouseholdState s, Map<String, dynamic> map) {
    s.shifts.clear();
    (map['shifts'] as Map?)?.forEach((k, v) => s.shifts[k] = (v as List).map((e) => ShiftData.fromJson(e)).toList());

    s.workplaces
      ..clear()
      ..addAll((map['workplaces'] as List? ?? []).map((e) => Workplace.fromJson(e)));

    s.actualSalaries.clear();
    (map['actualSalaries'] as Map?)?.forEach((k, v) {
      if (v is int) s.actualSalaries[k] = v;
    });
    s.actualSalariesByWp.clear();
    (map['actualSalariesByWp'] as Map?)?.forEach((k, v) {
      if (v is int) s.actualSalariesByWp[k] = v;
    });
    final buaStr = map['balanceUpdatedAt'] as String?;
    s.balanceUpdatedAt = (buaStr != null && buaStr.isNotEmpty) ? DateTime.tryParse(buaStr) : null;
    // 💡 旧版の書き出しには無い → null（含まれているか判断できない＝利用者に聞く）
    final beaStr = map['balanceEnteredAt'] as String?;
    s.balanceEnteredAt = (beaStr != null && beaStr.isNotEmpty) ? DateTime.tryParse(beaStr) : null;
    s.paymentNotes.clear();
    (map['paymentNotes'] as Map?)?.forEach((k, v) {
      if (v is String && k != kKeptRecordsNote) s.paymentNotes['$k'] = v;
    });
    s.amazonCardOverrides.clear();
    (map['amazonCardOverrides'] as Map?)?.forEach((k, v) {
      if (v is String) s.amazonCardOverrides['$k'] = v;
    });
    s.cardAliases.clear();
    (map['cardAliases'] as Map?)?.forEach((k, v) {
      if (v is String) s.cardAliases['$k'] = v;
    });
    final bsaStr = map['balanceStartedAt'] as String?;
    s.balanceStartedAt = (bsaStr != null && bsaStr.isNotEmpty) ? DateTime.tryParse(bsaStr) : null;
    s.cardTypes
      ..clear()
      ..addAll({
        for (final e in (map['cardTypes'] as Map? ?? const {}).entries) '${e.key}': CardType.values.byName(e.value as String),
      });
    s.chargeLinks
      ..clear()
      ..addAll({for (final e in (map['chargeLinks'] as Map? ?? const {}).entries) '${e.key}': e.value as String});
    s.settledAt
      ..clear()
      ..addAll({for (final e in (map['settledAt'] as Map? ?? const {}).entries) '${e.key}': e.value as String});
    s.rowPayments
      ..clear()
      ..addAll({for (final e in (map['rowPayments'] as Map? ?? const {}).entries) '${e.key}': e.value as String});
    s.rowTraces
      ..clear()
      ..addAll({for (final e in (map['rowTraces'] as Map? ?? const {}).entries) '${e.key}': e.value as String});
    s.keptRows
      ..clear()
      ..addAll([for (final v in map['keptRows'] as List? ?? const []) v as String]);
    s.unsureDraws
      ..clear()
      ..addAll({for (final e in (map['unsureDraws'] as Map? ?? const {}).entries) '${e.key}': e.value as String});
    s.billDifferences
      ..clear()
      ..addAll({for (final e in (map['billDifferences'] as Map? ?? const {}).entries) '${e.key}': e.value as String});
    s.bankBillMonths.clear();
    (map['bankBillMonths'] as Map?)?.forEach((k, v) {
      if (v is String) s.bankBillMonths['$k'] = v;
    });
    s.specialCalendarIds.clear();
    (map['specialCalendarIds'] as Map?)?.forEach((k, v) {
      if (v is String) s.specialCalendarIds['$k'] = v;
    });
    s.specialCalendarSigs.clear();
    (map['specialCalendarSigs'] as Map?)?.forEach((k, v) {
      if (v is String) s.specialCalendarSigs['$k'] = v;
    });
    // 💡 マージだと、別端末で削除したカードが取り込みのたびに復活する。置き換える。
    final cpd = map['cardPaymentDays'] as Map?;
    if (cpd != null) {
      s.cardPaymentDays.clear();
      cpd.forEach((k, v) {
        if (v is int) s.cardPaymentDays['$k'] = v;
      });
    }
    s.cardClosingDays.clear();
    (map['cardClosingDays'] as Map?)?.forEach((k, v) {
      if (v is int) s.cardClosingDays[k] = v;
    });
    s.cardIcons.clear();
    (map['cardIcons'] as Map?)?.forEach((k, v) {
      if (v is String && v.isNotEmpty) s.cardIcons['$k'] = v;
    });

    s.events.clear();
    (map['events'] as Map?)?.forEach((k, v) => s.events[k] = (v as List).map((e) => EventData.fromJson(e)).toList());

    s.todos.clear();
    (map['todos'] as Map?)?.forEach((k, v) => s.todos[k] = (v as List).map((e) => TodoData.fromJson(e)).toList());

    s.payments = (map['payments'] as List? ?? []).map((e) => Payment.fromJson(e)).toList();
    s.installments = (map['installments'] as List? ?? []).map((e) => Installment.fromJson(e)).toList();
    s.subscriptions = (map['subscriptions'] as List? ?? []).map((e) => Subscription.fromJson(e)).toList();
    s.loans = (map['loans'] as List? ?? []).map((e) => Loan.fromJson(e)).toList();
    s.plannedExpenses = (map['plannedExpenses'] as List? ?? []).map((e) => PlannedExpense.fromJson(e)).toList();
    s.paidPlannedExpenseKeys
      ..clear()
      ..addAll((map['paidPlannedExpenseKeys'] as List? ?? []).map((e) => '$e'));
    s.withdrawals = (map['withdrawals'] as List? ?? []).map((e) => Withdrawal.fromJson(e)).toList();

    s.currentBalance = map['currentBalance'] ?? s.currentBalance;
    s.walletCash = map['walletCash'] ?? s.walletCash;
    s.pendingDeposits = (map['pendingDeposits'] as List? ?? []).map((e) => DepositNotice.fromJson(e)).toList();
    _readTransfers(s, map['paypayTransfers'], map['receivedTransfers']);
    s.handledDepositIds
      ..clear()
      ..addAll((map['handledDepositIds'] as List? ?? []).map((e) => e.toString()));
    s.handledDrawIds
      ..clear()
      ..addAll((map['handledDrawIds'] as List? ?? []).map((e) => e.toString()));
    s.balanceHistory = (map['balanceHistory'] as List? ?? []).map((e) => BalanceEntry.fromJson(e)).toList();
    // ⚠️ 以前の版のファイルには salaryReceipts が無い。前の中身を残さず空にして、移行で以前の記録から作り直す
    s.salaryReceipts
      ..clear()
      ..addAll((map['salaryReceipts'] as List? ?? []).map((e) => SalaryReceipt.fromJson(e)));
    s.paidSalaryKeys
      ..clear()
      ..addAll((map['paidSalaryKeys'] as List? ?? []).map((e) => e.toString()));
    s.plannedIncomes = (map['plannedIncomes'] as List? ?? []).map((e) => PlannedIncome.fromJson(e)).toList();
    s.receivedPlannedKeys
      ..clear()
      ..addAll((map['receivedPlannedKeys'] as List? ?? []).map((e) => e.toString()));
    final sptStr = map['salaryPaidThroughMonth'] as String?;
    s.salaryPaidThroughMonth = (sptStr != null && sptStr.isNotEmpty) ? DateTime.tryParse(sptStr) : null;

    s.cardInterestRates.clear();
    (map['cardInterestRates'] as Map?)?.forEach((k, v) {
      s.cardInterestRates[k] = (v as num).toDouble();
    });

    s.convertedPaymentKeys
      ..clear()
      ..addAll((map['convertedPaymentKeys'] as List? ?? []).map((e) => e.toString()));
    s.foldedDebitKeys
      ..clear()
      ..addAll((map['foldedDebitKeys'] as List? ?? []).map((e) => e.toString()));
    s.convertedSourceIds
      ..clear()
      ..addAll((map['convertedSourceIds'] as List? ?? []).map((e) => e.toString()));

    s.trashedPayments = (map['trashedPayments'] as List? ?? []).map((e) => Payment.fromJson(e)).toList();
    s.deletedSourceIds
      ..clear()
      ..addAll((map['deletedSourceIds'] as List? ?? []).map((e) => e.toString()));
    s.deletedDupKeys
      ..clear()
      ..addAll((map['deletedDupKeys'] as List? ?? []).map((e) => e.toString()));

    s.gmailFirstSyncDone = map['gmailFirstSyncDone'] ?? s.gmailFirstSyncDone;
    s.goalAmount = map['goalAmount'] ?? 0;
    s.reserveAmount = map['reserveAmount'] ?? 0;
    final gd = map['goalDate'] as String?;
    s.goalDate = (gd != null && gd.isNotEmpty) ? DateTime.tryParse(gd) : null;

    s.budgets.clear();
    (map['budgets'] as Map?)?.forEach((k, v) {
      if (v is int) s.budgets[k] = v;
    });
  }

  // 💡 PayPay の出金（置き換え。古いバックアップには項目が無いので空になる）
  static void _readTransfers(HouseholdState s, Object? list, Object? received) {
    s.paypayTransfers
      ..clear()
      ..addAll([
        for (final e in (list is List ? list : const []))
          if (e is Map<String, dynamic>) PayPayTransfer.fromJson(e),
      ].whereType<PayPayTransfer>());
    s.receivedTransfers
      ..clear()
      ..addAll({
        if (received is Map)
          for (final e in received.entries) '${e.key}': '${e.value}',
      });
  }
}

/// 1 つの項目だけがある端末の保存（unreadableKeys 用）
class _OneValue implements StoredValues {
  _OneValue(this._key, this._value);
  final String _key;
  final Object _value;

  Object? _get(String k) => k == _key ? _value : null;

  @override
  String? getString(String k) => _get(k) as String?;
  @override
  int? getInt(String k) => _get(k) as int?;
  @override
  bool? getBool(String k) => _get(k) as bool?;
  @override
  List<String>? getStringList(String k) => (_get(k) as List?)?.cast<String>().toList();
}

/// 端末の保存に、控えの項目を戻して読む（値は書き換えない）
class _WithKept implements StoredValues {
  _WithKept(this._pv);
  final StoredValues _pv;

  /// 以前の版のアプリが保存したか
  late final bool isOlder = !isWrittenByThis(_pv.getString(HouseholdCodec.kWrittenByKey), {
    for (final MapEntry(:key, :value) in HouseholdCodec._values(HouseholdState().view()).entries)
      key: ?switch (value) {
        String() => _pv.getString(key),
        int() => _pv.getInt(key),
        bool() => _pv.getBool(key),
        _ => _pv.getStringList(key),
      },
  });

  // 以前の版が取り込んだファイルに入っていた控え。💡 端末のキーに残っているものは、その前にこの端末で使っていた中身の控えなので、
  // 使わない（取り込んだときに、端末の中身は全部入れ替わっている）
  late final KeptRecords? _carried = () {
    try {
      return isOlder ? KeptRecords.parse((jsonDecode(_pv.getString('saved_payment_notes') ?? '{}') as Map)[kKeptRecordsNote] as String?) : null;
    } catch (_) {
      return null; // 読めない値は、その項目を読むときに例外になる
    }
  }();

  // 端末の別のキーの控え（中身と一緒に写っていないとき）
  late final KeptRecords? _beside = isOlder && _carried == null ? KeptRecords.parse(_pv.getString(HouseholdCodec.kKeptRecordsKey)) : null;

  /// 以前の版で、別の中身に入れ替えた（端末に残っている控えは、その前の家計のもの）。
  /// ⚠️ あとの版で足した項目のキーも、以前の版は触らないので、前の家計のものが残っている。控えと同じく使わない
  late final bool isReplaced = _beside != null && !_beside.ids.isContinuedBy(_ids);

  RecordIds get _ids {
    List<dynamic> rows(String key) => jsonDecode(_pv.getString(key) ?? '[]') as List;
    return RecordIds.of({
      'payments': rows('saved_payments'),
      'trashedPayments': rows('saved_trashed_payments'),
      'installments': rows('saved_installments'),
      'loans': rows('saved_loans'),
      'subscriptions': rows('saved_subscriptions'),
      'balanceHistory': rows('saved_balance_history'),
      'deletedSourceIds': _pv.getStringList('saved_deleted_source_ids'),
      'convertedSourceIds': _pv.getStringList('saved_converted_source_ids'),
      'balanceUpdatedAt': _pv.getString('saved_balance_updated_at'),
      'cardPaymentDays': jsonDecode(_pv.getString('saved_card_payment_days') ?? '{}'),
    });
  }

  /// 控え（無ければ null）
  late final KeptRecords? kept = _carried ?? (isReplaced ? null : _beside);

  bool _isLeft(String key) => HouseholdCodec._itemKeys.containsKey(key) && isReplaced;

  // 控えから読む項目の値（控えを使わない・その項目でないなら null）
  Object? _item(String key) => _carried?.items[HouseholdCodec._itemKeys[key]];

  @override
  String? getString(String key) {
    if (_item(key) case final item?) return item is String ? item : jsonEncode(item);
    if (_isLeft(key)) return null;
    final text = _pv.getString(key);
    final list = HouseholdCodec._rowKeys[key];
    if (text == null || list == null || kept?.fields[list] == null) return text;
    final rows = jsonDecode(text) as List;
    return restoreRowFields(list, rows, kept!.fields) ? jsonEncode(rows) : text;
  }

  @override
  int? getInt(String key) => _item(key) as int? ?? (_isLeft(key) ? null : _pv.getInt(key));
  @override
  bool? getBool(String key) => _pv.getBool(key);
  @override
  List<String>? getStringList(String key) => (_item(key) as List?)?.cast<String>() ?? (_isLeft(key) ? null : _pv.getStringList(key));
}
