// 💡 バックアップ（書き出し・ドライブ同期の JSON）を、取り込む前に確かめる（GPT 第 2 回レビュー）。
//   以前は「JSON の表であること」しか見ておらず、`{}` や別のアプリの JSON を取り込むと、無い項目を全部「空」として
//   今の家計データを消していた。取り込み・復元・ドライブのすべてが、ここを通ってからでないと中身を差し替えられない
//   （HouseholdSession.importJson）。
//   確かめること:
//   ・JSON の表で、形式の番号（version）と書き出した日時がある
//   ・知らない新しい形式ではない（新しい版が足した項目を、黙って捨てない）
//   ・その版が必ず書いていた項目が全部ある（途中で欠けていない）
//   ・全部の値の型と、1 件ずつの項目（ID・金額・日付など）が読める
//   ⚠️ ここは読むだけ。家計データには触らない（中身を作るのは HouseholdBackup.toState。新しい入れ物に作る）
//   ⚠️ 理由の文に値を入れない（金額・店の名前などが画面・診断に出る）。どの項目かだけを書く
import 'dart:convert';

import '../models/models.dart';
import 'household_codec.dart';
import 'household_state.dart';

/// 書き出しの形式の番号。⚠️ 項目を足す・意味を変えるときは上げる（古い版が、知らない項目を捨てて上書きしないように断れる）
const int kBackupVersion = 1;

enum BackupProblem {
  notJson, // JSON として読めない（途中で切れた・別のファイル）
  notBackup, // このアプリのバックアップではない
  newerVersion, // このアプリより新しい形式
  incomplete, // 必ずあるはずの項目が無い
  broken, // 値の型・形が違う
}

/// 取り込めないバックアップ。[message] はそのまま画面に出せる言葉
class BackupFormatException extends FormatException {
  const BackupFormatException(this.problem, String message) : super(message);
  final BackupProblem problem;
  @override
  String toString() => message;
}

/// 確かめ終わったバックアップ（[parseHouseholdBackup] でだけ作れる）
class HouseholdBackup {
  HouseholdBackup._(this._map);
  final Map<String, dynamic> _map;

  /// [base] の写しを、このバックアップの中身で置き換えた新しい入れ物（[base] は変えない）。
  /// バックアップに入れていない項目（変更時刻・カレンダーへの自動書き出し）は [base] のまま
  HouseholdState toState(HouseholdState base) {
    final next = base.copy();
    try {
      HouseholdCodec.readExport(next, _map);
    } catch (_) {
      throw const BackupFormatException(BackupProblem.broken, 'バックアップの中身を読めません');
    }
    return next;
  }
}

/// [text] を確かめて返す。取り込めないものは [BackupFormatException]
HouseholdBackup parseHouseholdBackup(String text) {
  final Object? raw;
  try {
    raw = jsonDecode(text);
  } catch (_) {
    throw const BackupFormatException(BackupProblem.notJson, 'JSON として読めません（途中で切れているか、別のファイルです）');
  }
  if (raw is! Map<String, dynamic>) throw _notBackup;
  final version = raw['version'];
  if (version is! int || version < 1) throw _notBackup;
  if (version > kBackupVersion) throw _newerVersion(version);
  if (!_isDate(raw['exportedAt'])) throw _notBackup;
  if (!_firstKeys.any(raw.containsKey)) throw _notBackup;

  final missing = _missingKeys(raw);
  if (missing.isNotEmpty) {
    throw BackupFormatException(
        BackupProblem.incomplete, 'バックアップの項目が足りません（${missing.join('・')}）。途中で欠けたファイルの可能性があります');
  }
  for (final e in _schema.entries) {
    if (!raw.containsKey(e.key)) continue; // その版にはまだ無かった項目
    final at = e.value(raw[e.key]);
    if (at != null) {
      throw BackupFormatException(BackupProblem.broken, 'バックアップの中身を読めません（${e.key}$at）');
    }
  }
  return HouseholdBackup._(raw);
}

/// このアプリより新しい形式か（読めないものは false。ドライブの新しい形式を、古い版の内容で上書きしないために見る）
bool isNewerBackupFormat(String text) {
  try {
    final raw = jsonDecode(text);
    final version = raw is Map ? raw['version'] : null;
    return version is int && version > kBackupVersion;
  } catch (_) {
    return false;
  }
}

/// 新しい形式を断るときの理由
BackupFormatException newerBackupFormat() => _newerVersion(null);

const BackupFormatException _notBackup =
    BackupFormatException(BackupProblem.notBackup, 'ポケットメイドのバックアップではありません');

BackupFormatException _newerVersion(int? version) => BackupFormatException(BackupProblem.newerVersion,
    'このアプリより新しい形式のバックアップです${version == null ? '' : '（形式 $version）'}。アプリを更新してから取り込んでください');

// ════════════ 版ごとの項目 ════════════
// 💡 書き出しには、値が無くても必ずキーを書いてきた（null・空の表）。だから「無い」のは、その項目がまだ無かった版か、
//   途中で欠けたファイルのどちらか。項目を足した順（git の履歴で確かめた）を持っておき、後から足した項目があるのに、
//   それより前からある項目が無ければ「欠けている」と分かる。

/// 最初の版（2026-09-05）から必ずある項目
const List<String> _firstKeys = [
  'shifts', 'workplaces', 'actualSalaries', 'actualSalariesByWp', 'balanceUpdatedAt', 'cardPaymentDays', 'events', //
  'todos', 'payments', 'installments', 'subscriptions', 'withdrawals', 'currentBalance', 'walletCash',
  'pendingDeposits', 'handledDepositIds', 'handledDrawIds', 'balanceHistory', 'paidSalaryKeys', 'plannedIncomes',
  'receivedPlannedKeys', 'salaryPaidThroughMonth', 'cardInterestRates', 'convertedPaymentKeys', 'convertedSourceIds',
  'trashedPayments', 'deletedSourceIds', 'deletedDupKeys', 'gmailFirstSyncDone', 'goalAmount', 'goalDate', 'budgets',
];

/// その後に足した項目（足した順。⚠️ 新しい項目は最後に足す。順を変えない）
const List<List<String>> _laterKeys = [
  ['cardClosingDays'], // 2026-09-05
  ['paymentNotes'], // 2026-09-06
  ['amazonCardOverrides'], // 2026-09-06
  ['cardAliases'], // 2026-09-07
  ['loans'], // 2026-09-08
  ['plannedExpenses', 'paidPlannedExpenseKeys'], // 2026-09-08
  ['foldedDebitKeys'], // 2026-09-28
  ['paypayTransfers', 'receivedTransfers'], // 2026-10-14
  ['specialCalendarIds', 'specialCalendarSigs'], // 2026-10-15
  ['balanceEnteredAt'], // 2026-11-20
  ['bankBillMonths'], // 2026-11-20
  ['cardIcons'], // 2026-11-20
];

List<String> _missingKeys(Map<String, dynamic> raw) {
  final newest = _laterKeys.lastIndexWhere((keys) => keys.any(raw.containsKey));
  return [
    for (final k in [..._firstKeys, for (final keys in _laterKeys.take(newest + 1)) ...keys])
      if (!raw.containsKey(k)) k,
  ];
}

/// 書き出しの全項目（テストで HouseholdCodec.toExport と同じことを確かめる）
List<String> get backupKeys => [..._firstKeys, for (final keys in _laterKeys) ...keys];

// ════════════ 値の形 ════════════

/// 値を確かめる。よければ null、だめなら「どこが」（'[3].amount' など）
typedef _Check = String? Function(Object? v);

String? Function(Object?) _is(bool Function(Object? v) ok) => (v) => ok(v) ? null : '';

bool _isDate(Object? v) => v is String && DateTime.tryParse(v) != null;

final _Check _string = _is((v) => v is String);
final _Check _int = _is((v) => v is int);
final _Check _number = _is((v) => v is num && v.isFinite);
final _Check _bool = _is((v) => v is bool);
final _Check _date = _is(_isDate);
_Check _index(int length) => _is((v) => v is int && v >= 0 && v < length);
_Check _orNull(_Check check) => (v) => v == null ? null : check(v);
// 日付が無いことを空の文字で書いた版がある
final _Check _dateOrNone = _is((v) => v == null || v == '' || _isDate(v));

_Check _listOf(_Check item) => (v) {
      if (v is! List) return '';
      for (var i = 0; i < v.length; i++) {
        final at = item(v[i]);
        if (at != null) return '[$i]$at';
      }
      return null;
    };

_Check _mapOf(_Check item) => (v) {
      if (v is! Map<String, dynamic>) return '';
      var i = 0;
      for (final value in v.values) {
        final at = item(value);
        if (at != null) return '[$i]$at'; // ⚠️ キー（カード名など）は出さない
        i++;
      }
      return null;
    };

/// 1 件の形。[required]: 最初の版から必ず書いていた項目。[optional]: 後から足した項目（あれば確かめる）
_Check _item(Map<String, _Check> required, [Map<String, _Check> optional = const {}]) => (v) {
      if (v is! Map<String, dynamic>) return '';
      for (final e in required.entries) {
        if (!v.containsKey(e.key)) return '.${e.key}';
        final at = e.value(v[e.key]);
        if (at != null) return '.${e.key}$at';
      }
      for (final e in optional.entries) {
        if (!v.containsKey(e.key)) continue;
        final at = e.value(v[e.key]);
        if (at != null) return '.${e.key}$at';
      }
      return null;
    };

final _Check _shift = _item({
  'workplace': _string,
  'hourlyWage': _int,
  'start': _date,
  'end': _date,
  'breakMinutes': _int,
  'workplaceId': _orNull(_string),
  'transportPerDay': _int,
  'transportMonthlyCap': _int,
  'nightMultiplier': _number,
  'overtimeMultiplier': _number,
  'holidayMultiplier': _number,
  'calendarEventId': _orNull(_string),
}, {
  'id': _orNull(_string),
});

final _Check _workplace = _item({
  'id': _string,
  'name': _string,
  'colorValue': _int,
  'genre': _string,
  'location': _string,
  'closingDay': _int,
  'paydayMonthOffset': _int,
  'paydayDay': _int,
  'paydayAdjust': _index(PaydayAdjust.values.length),
  'wagePeriods': _listOf(_item({
    'effectiveFrom': _orNull(_date),
    'hourlyWage': _int,
    'transportPerDay': _int,
    'transportMonthlyCap': _int,
    'holidayMultiplier': _number,
    'nightMultiplier': _number,
    'overtimeMultiplier': _number,
  })),
});

final _Check _event = _item({
  'id': _string,
  'title': _string,
  'location': _string,
  'url': _string,
  'memo': _string,
  'colorValue': _int,
  'allDay': _bool,
  'start': _orNull(_date),
  'end': _orNull(_date),
  'notifyMinutesBefore': _orNull(_int),
  'calendarEventId': _orNull(_string),
});

final _Check _todo = _item({
  'id': _string,
  'title': _string,
  'description': _string,
  'deadline': _date,
  'completed': _bool,
  'priority': _index(Priority.values.length),
  'repeatType': _index(RepeatType.values.length),
  'label': _string,
  'reminderDaysBefore': _listOf(_int),
  'hasTime': _bool,
});

final _Check _payment = _item({
  'id': _string,
  'cardName': _string,
  'amount': _int,
  'paymentDate': _date,
  'paid': _bool,
  'source': _index(PaymentSource.values.length),
  'sourceId': _string,
  'note': _string,
}, {
  'mailReceivedAt': _dateOrNone,
  'infoOnly': _bool,
});

final _Check _installment = _item({
  'id': _string,
  'name': _string,
  'cardName': _string,
  'totalAmount': _int,
  'installmentCount': _int,
  'remainingMonths': _int,
  'monthlyAmount': _int,
  'interestRate': _number,
  'startDate': _orNull(_date),
});

final _Check _subscription = _item({
  'id': _string,
  'title': _string,
  'amount': _int,
  'payDay': _int,
  'method': _string,
}, {
  'startMonth': _orNull(_string),
});

final _Check _loan = _item({
  'id': _string,
  'name': _string,
  'principal': _int,
  'interestRate': _number,
  'totalCount': _int,
  'startMonth': _date,
  'payDay': _int,
  'method': _string,
  'monthlyOverride': _int,
}, {
  'firstPaymentAmount': _int,
  'downPayment': _int,
  'downPaymentDate': _orNull(_date),
  'downPaymentMethod': _string,
  'bankBillingNames': _listOf(_string),
  'autoLinkBankBills': _bool,
});

final _Check _planned = _item({'id': _string, 'title': _string, 'amount': _int, 'date': _date, 'monthly': _bool});

final _Check _balanceEntry = _item({
  'id': _string,
  'kind': _index(BalanceEntryKind.values.length),
  'label': _string,
  'amount': _int,
  'at': _date,
  'balanceAfter': _int,
  'workplaceId': _orNull(_string),
  'sourceKey': _orNull(_string),
}, {
  'recordOnly': _bool,
  'paidSalaryKey': _orNull(_string),
  'receivedPlannedKey': _orNull(_string),
});

final Map<String, _Check> _schema = {
  'shifts': _mapOf(_listOf(_shift)),
  'workplaces': _listOf(_workplace),
  'actualSalaries': _mapOf(_int),
  'actualSalariesByWp': _mapOf(_int),
  'balanceUpdatedAt': _dateOrNone,
  'balanceEnteredAt': _dateOrNone,
  'paymentNotes': _mapOf(_string),
  'amazonCardOverrides': _mapOf(_string),
  'cardAliases': _mapOf(_string),
  'bankBillMonths': _mapOf(_string),
  'specialCalendarIds': _mapOf(_string),
  'specialCalendarSigs': _mapOf(_string),
  'cardPaymentDays': _mapOf(_int),
  'cardClosingDays': _mapOf(_int),
  'cardIcons': _mapOf(_string),
  'events': _mapOf(_listOf(_event)),
  'todos': _mapOf(_listOf(_todo)),
  'payments': _listOf(_payment),
  'installments': _listOf(_installment),
  'subscriptions': _listOf(_subscription),
  'loans': _listOf(_loan),
  'plannedExpenses': _listOf(_planned),
  'paidPlannedExpenseKeys': _listOf(_string),
  'withdrawals': _listOf(_item({'id': _string, 'date': _date, 'amount': _int, 'memo': _string}, {'movedToWallet': _bool})),
  'currentBalance': _int,
  'walletCash': _int,
  'pendingDeposits': _listOf(_item({'sourceId': _string, 'date': _date})),
  'paypayTransfers': _listOf(
      _item({'id': _string, 'amount': _int, 'acceptedAt': _date, 'scheduledDate': _date}, {'bank': _string})),
  'receivedTransfers': _mapOf(_string),
  'handledDepositIds': _listOf(_string),
  'handledDrawIds': _listOf(_string),
  'balanceHistory': _listOf(_balanceEntry),
  'paidSalaryKeys': _listOf(_string),
  'plannedIncomes': _listOf(_planned),
  'receivedPlannedKeys': _listOf(_string),
  'salaryPaidThroughMonth': _dateOrNone,
  'cardInterestRates': _mapOf(_number),
  'convertedPaymentKeys': _listOf(_string),
  'foldedDebitKeys': _listOf(_string),
  'convertedSourceIds': _listOf(_string),
  'trashedPayments': _listOf(_payment),
  'deletedSourceIds': _listOf(_string),
  'deletedDupKeys': _listOf(_string),
  'gmailFirstSyncDone': _bool,
  'goalAmount': _int,
  'goalDate': _dateOrNone,
  'budgets': _mapOf(_int),
};
