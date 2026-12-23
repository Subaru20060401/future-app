// 💡 家計データ（HouseholdState）の 3 つの形（Phase 4-6a。AppState の _persistedValues・読込・exportJson/_importJson から移した）:
//   ① 端末の保存（キーごとの値。toStorage／readStorage）
//   ② 書き出し・ドライブ同期の JSON（toExport／readExport）
//   キー・JSON の形・読み方は以前と同じ（本文はそのまま移した）。⚠️ 形を変えると、既存の端末のデータ・バックアップが読めなくなる。
//   ⚠️ 項目を足したら 4 つ全部に足す（test/persistence_test.dart の往復テスト）。
//   ⚠️ ここは時計を読まない（書き出しの日時・変更時刻は呼び出し側が渡す）。
import 'dart:convert';

import '../models/models.dart';
import 'household_state.dart';

/// 端末の保存の読み取り口（lib/data/stores の PersistedReader が実装する）
abstract interface class StoredValues {
  String? getString(String key);
  int? getInt(String key);
  bool? getBool(String key);
  List<String>? getStringList(String key);
}

/// 読込で見つけたこと（読み終えてから保存するかを呼び出し側が決める）
class HouseholdLoadReport {
  const HouseholdLoadReport({required this.reassignedIds, required this.seededCards});

  /// 旧データの重複した明細の ID を振り直した（＝この端末での変更として保存する）
  final bool reassignedIds;

  /// 初回起動なので既定のカードを書き込んだ（変更時刻を変えずに保存する）
  final bool seededCards;
}

class HouseholdCodec {
  const HouseholdCodec._();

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
  /// [includeUpdatedAt]: 変更時刻も書くか（この端末での変更のときだけ）
  static Map<String, Object> toStorage(HouseholdState s, {required bool includeUpdatedAt}) => {
        if (includeUpdatedAt && s.dataUpdatedAt != null)
          'saved_data_updated_at': s.dataUpdatedAt!.toIso8601String(),
        'saved_shifts': jsonEncode(s.shifts),
        'saved_payment_notes': jsonEncode(s.paymentNotes),
        'saved_amazon_overrides': jsonEncode(s.amazonCardOverrides),
        'saved_card_aliases': jsonEncode(s.cardAliases),
        'saved_bank_bill_months': jsonEncode(s.bankBillMonths),
        'saved_special_calendar_ids': jsonEncode(s.specialCalendarIds),
        'saved_special_calendar_sigs': jsonEncode(s.specialCalendarSigs),
        'saved_actual_salaries': jsonEncode(s.actualSalaries),
        'saved_actual_salaries_by_wp': jsonEncode(s.actualSalariesByWp),
        'saved_balance_updated_at': s.balanceUpdatedAt?.toIso8601String() ?? '',
        'saved_balance_entered_at': s.balanceEnteredAt?.toIso8601String() ?? '',
        'saved_goal_amount': s.goalAmount,
        'saved_goal_date': s.goalDate?.toIso8601String() ?? '',
        'saved_budgets': jsonEncode(s.budgets),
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
      };

  /// 端末の保存から読む（起動時。新しい空の入れ物に読む）。
  /// ⚠️ ここでは保存しない（読込の途中で保存すると、まだ読んでいない項目を空の値で書く）。
  ///   直したこと・初回の書き込みは戻り値で知らせ、呼び出し側が読み終えてから 1 回だけ保存する。
  /// [newId]: 重複した明細の ID を振り直すときの採番
  static HouseholdLoadReport readStorage(HouseholdState s, StoredValues pv, {required String Function() newId}) {
    var reassignedIds = false;
    var seededCards = false;

    final shiftsStr = pv.getString('saved_shifts');
    if (shiftsStr != null) {
      (jsonDecode(shiftsStr) as Map<String, dynamic>).forEach((k, v) {
        s.shifts[k] = (v as List).map((e) => ShiftData.fromJson(e)).toList();
      });
    }

    final actualSalStr = pv.getString('saved_actual_salaries');
    if (actualSalStr != null) {
      (jsonDecode(actualSalStr) as Map<String, dynamic>).forEach((k, v) {
        if (v is int) s.actualSalaries[k] = v;
      });
    }
    final actualSalWpStr = pv.getString('saved_actual_salaries_by_wp');
    if (actualSalWpStr != null) {
      (jsonDecode(actualSalWpStr) as Map<String, dynamic>).forEach((k, v) {
        if (v is int) s.actualSalariesByWp[k] = v;
      });
    }
    final buaStr = pv.getString('saved_balance_updated_at');
    s.balanceUpdatedAt = (buaStr != null && buaStr.isNotEmpty) ? DateTime.tryParse(buaStr) : null;
    final beaStr = pv.getString('saved_balance_entered_at');
    s.balanceEnteredAt = (beaStr != null && beaStr.isNotEmpty) ? DateTime.tryParse(beaStr) : null;
    s.goalAmount = pv.getInt('saved_goal_amount') ?? 0;
    final goalStr = pv.getString('saved_goal_date');
    s.goalDate = (goalStr != null && goalStr.isNotEmpty) ? DateTime.tryParse(goalStr) : null;
    final budgetsStr = pv.getString('saved_budgets');
    if (budgetsStr != null) {
      (jsonDecode(budgetsStr) as Map<String, dynamic>).forEach((k, v) {
        if (v is int) s.budgets[k] = v;
      });
    }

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
      for (final p in s.payments) {
        if (!seen.add(p.id)) {
          p.id = newId();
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
    final rtStr = pv.getString('saved_received_transfers');
    _readTransfers(s, ptStr == null ? null : jsonDecode(ptStr), rtStr == null ? null : jsonDecode(rtStr));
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
    final sptStr = pv.getString('saved_salary_paid_through');
    s.salaryPaidThroughMonth = (sptStr != null && sptStr.isNotEmpty) ? DateTime.tryParse(sptStr) : null;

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

    final cpdStr = pv.getString('saved_card_payment_days');
    if (cpdStr == null) {
      // 初回起動：種をデータとして書き込む（以後はここを通らない）。⚠️ 保存は呼び出し側が読み終えてから
      s.cardPaymentDays = Map<String, int>.from(kSeedCardPaymentDays);
      seededCards = true;
    } else {
      // 保存済みの内容で「置き換える」。消したカードが復活しないように。
      s.cardPaymentDays
        ..clear()
        ..addAll({
          for (final e in (jsonDecode(cpdStr) as Map<String, dynamic>).entries)
            if (e.value is int) e.key: e.value as int
        });
    }
    final bbmStr = pv.getString('saved_bank_bill_months');
    if (bbmStr != null) {
      (jsonDecode(bbmStr) as Map<String, dynamic>).forEach((k, v) {
        if (v is String) s.bankBillMonths[k] = v;
      });
    }
    final caStr = pv.getString('saved_card_aliases');
    if (caStr != null) {
      (jsonDecode(caStr) as Map<String, dynamic>).forEach((k, v) {
        if (v is String) s.cardAliases[k] = v;
      });
    }
    for (final (key, target) in [
      ('saved_special_calendar_ids', s.specialCalendarIds),
      ('saved_special_calendar_sigs', s.specialCalendarSigs),
    ]) {
      final str = pv.getString(key);
      if (str == null) continue;
      (jsonDecode(str) as Map<String, dynamic>).forEach((k, v) {
        if (v is String) target[k] = v;
      });
    }
    final aoStr = pv.getString('saved_amazon_overrides');
    if (aoStr != null) {
      (jsonDecode(aoStr) as Map<String, dynamic>).forEach((k, v) {
        if (v is String) s.amazonCardOverrides[k] = v;
      });
    }
    final pnStr = pv.getString('saved_payment_notes');
    if (pnStr != null) {
      (jsonDecode(pnStr) as Map<String, dynamic>).forEach((k, v) {
        if (v is String) s.paymentNotes[k] = v;
      });
    }
    final iconStr = pv.getString('saved_card_icons');
    if (iconStr != null) {
      (jsonDecode(iconStr) as Map<String, dynamic>).forEach((k, v) {
        if (v is String && v.isNotEmpty) s.cardIcons[k] = v;
      });
    }
    final ccdStr = pv.getString('saved_card_closing_days');
    if (ccdStr != null) {
      (jsonDecode(ccdStr) as Map<String, dynamic>).forEach((k, v) {
        if (v is int) s.cardClosingDays[k] = v;
      });
    }

    s.gmailFirstSyncDone = pv.getBool('saved_first_sync') ?? false;
    final duaStr = pv.getString('saved_data_updated_at');
    s.dataUpdatedAt = (duaStr == null || duaStr.isEmpty) ? null : DateTime.tryParse(duaStr);

    return HouseholdLoadReport(reassignedIds: reassignedIds, seededCards: seededCards);
  }

  // ════════════ ② 書き出し・ドライブ同期の JSON ════════════

  /// 書き出しの中身（'version'・'exportedAt' は呼び出し側が先頭に付ける。キーの順は以前と同じ）
  static Map<String, Object?> toExport(HouseholdState s) => {
        'shifts': s.shifts.map((k, v) => MapEntry(k, v.map((e) => e.toJson()).toList())),
        'workplaces': s.workplaces.map((e) => e.toJson()).toList(),
        'actualSalaries': s.actualSalaries,
        'actualSalariesByWp': s.actualSalariesByWp,
        'balanceUpdatedAt': s.balanceUpdatedAt?.toIso8601String(),
        'balanceEnteredAt': s.balanceEnteredAt?.toIso8601String(),
        'paymentNotes': s.paymentNotes,
        'amazonCardOverrides': s.amazonCardOverrides,
        'cardAliases': s.cardAliases,
        'bankBillMonths': s.bankBillMonths,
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
      };

  /// 書き出した JSON で置き換える（マージしない。別の端末で消したものが復活するため）。
  /// 古いバックアップに無い項目は空になる（currentBalance・walletCash・gmailFirstSyncDone・cardPaymentDays は今の値のまま）。
  /// ⚠️ 自己修復は呼び出し側（HouseholdSession.repairData）。失敗の巻き戻しでは修復しないため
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
      if (v is String) s.paymentNotes['$k'] = v;
    });
    s.amazonCardOverrides.clear();
    (map['amazonCardOverrides'] as Map?)?.forEach((k, v) {
      if (v is String) s.amazonCardOverrides['$k'] = v;
    });
    s.cardAliases.clear();
    (map['cardAliases'] as Map?)?.forEach((k, v) {
      if (v is String) s.cardAliases['$k'] = v;
    });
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
    final gd = map['goalDate'] as String?;
    s.goalDate = (gd != null && gd.isNotEmpty) ? DateTime.tryParse(gd) : null;

    s.budgets.clear();
    (map['budgets'] as Map?)?.forEach((k, v) {
      if (v is int) s.budgets[k] = v;
    });
  }

  // 💡 PayPay の出金は保存・書き出しの両方で同じ読み方（置き換え。古いバックアップには項目が無いので空になる）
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
