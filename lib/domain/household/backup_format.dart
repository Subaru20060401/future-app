// 💡 バックアップ（書き出し・ドライブ同期の JSON）を、取り込む前に確かめる（GPT 第 2 回レビュー）。
//   以前は「JSON の表であること」しか見ておらず、`{}` や別のアプリの JSON を取り込むと、無い項目を全部「空」として
//   今の家計データを消していた。取り込み・復元・ドライブのすべてが、ここを通ってからでないと中身を差し替えられない
//   （HouseholdSession.importJson）。
//   確かめること:
//   ・JSON の表で、形式の番号（version）と書き出した日時がある
//   ・知らない新しい形式ではない（新しい版が足した項目を、黙って捨てない）
//   ・その版が必ず書いていた項目が全部ある（途中で欠けていない）
//   ・全部の値の型と、1 件ずつの項目（ID・金額・日付など）が読める
//   ・型は正しいが、ありえない値ではない（「2027-13」の年月・2/30・引落日 45 日など。下の「値の範囲」。GPT 再レビュー R3）
//   ⚠️ ここは読むだけ。家計データには触らない（中身を作るのは HouseholdBackup.toState。新しい入れ物に作る）
//   ⚠️ 理由の文に値を入れない（金額・店の名前などが画面・診断に出る）。どの項目かだけを書く
import 'dart:convert';

import '../income/salary_records.dart' show explainsLegacyKey;
import '../models/models.dart';
import '../pending/draw_ids.dart';
import '../rules/date_keys.dart';
import '../rules/row_records.dart';
import 'backup_version.dart';
import 'household_codec.dart';
import 'household_data.dart';
import 'household_state.dart';
import 'kept_records.dart';
import 'record_lineage.dart';
import 'newer_fields.dart';

export 'backup_version.dart';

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

  /// 書き出した日時（中の記録は、必ずこれより前に付いている）
  DateTime get exportedAt => DateTime.parse(_map['exportedAt'] as String).toLocal();

  /// 書いた版の形式の番号
  int get version => _map['version'] as int;

  /// 以前の版のアプリが書いた中身に、この版が書いたときの控えが入っていれば、それ（以前の版は、中を見ないでそのまま写す）
  late final KeptRecords? kept =
      version >= kBackupVersion ? null : KeptRecords.parse((_map['paymentNotes'] as Map?)?[kKeptRecordsNote] as String?);

  /// 中の記録の ID（どの家計のものか）
  late final RecordIds ids = RecordIds.of(_map);

  /// 請求の中身の行き先の記録があるか（形式 4 から必ずある。2 件目の請求の中身は、これが無いと分からない）
  bool get hasLinks => _map.containsKey('chargeLinks');

  /// 以前の版のアプリが書いた中身に、その版が捨てる項目を [kept] から戻したもの。戻すものが無ければ null。
  /// ⚠️ ファイルに入っていた控えか、ドライブの同期なら、この端末のいまの中身の控え（KeptRecords.of）を渡す。本人が選んだファイルの復元には、
  ///   この端末の中身を使わない（ファイルの中身どおりにする）
  HouseholdBackup? withRecordsFrom(KeptRecords kept) {
    if (version >= kBackupVersion) return null;
    // 💡 行を書き換えるので、写しを作ってから戻す
    final map = jsonDecode(jsonEncode(_map)) as Map<String, dynamic>, items = kept.items, fields = rowFieldsAddedAfter(version, kept.fields);
    var changed = false;
    for (final list in fields.keys) {
      if (restoreRowFields(list, map[list] as List? ?? const [], fields)) changed = true;
    }
    // カードの支払い方・請求の中身の行き先・済ませた支払いと明細の記録・確保しておきたい金額（以前の版には、変える手段が無い）
    for (final MapEntry(:key, :value) in items.entries) {
      if (map.containsKey(key) || const {'salaryReceipts', 'balanceStartedAt'}.contains(key)) continue;
      if (value == null || value == 0 || value is Map && value.isEmpty || value is List && value.isEmpty) continue;
      map[key] = jsonDecode(jsonEncode(value));
      changed = true;
    }
    // 一度も入力していない残高（以前の版で入力していれば、もう当てはまらない）
    if (items['balanceStartedAt'] case final String started when !map.containsKey('balanceStartedAt') && !_isDate(map['balanceEnteredAt'])) {
      map['balanceStartedAt'] = started;
      changed = true;
    }
    // 給料の受け取りの記録は、写し（paidSalaryKeys）が残っているものだけ戻す。
    // 💡 写しが消えたもの（以前の版で取り消した）・写しにしか無いもの（以前の版で受け取った）は、migrateSalaryRecords が扱う
    // ⚠️ 同じ月に 2 回入る勤務先で、控えが片方しか知らないときも戻さない。もう片方は別の端末が受け取ったのかもしれず、
    //   戻すと「説明が付いた」ことになって未受け取りに見える（もう一度受け取ると二重に足される）。戻さなければ、本人に聞く
    if (!map.containsKey('salaryReceipts')) {
      final keys = {...map['paidSalaryKeys'] as List? ?? const []};
      final workplaces = {for (final w in map['workplaces'] as List? ?? const []) w['id']: Workplace.fromJson(w)};
      final known = [for (final r in items['salaryReceipts'] as List? ?? const []) SalaryReceipt.fromJson(r as Map<String, dynamic>)];
      final receipts = [
        for (final r in known)
          if (keys.contains(r.legacyKey) && explainsLegacyKey(known, r.legacyKey, workplaces)) r.toJson(),
      ];
      if (receipts.isNotEmpty) {
        map['salaryReceipts'] = receipts;
        changed = true;
      }
    }
    return changed ? HouseholdBackup._(map) : null;
  }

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
  final at = _brokenAt(raw);
  if (at != null) throw BackupFormatException(BackupProblem.broken, 'バックアップの中身を読めません（$at）');
  return HouseholdBackup._(raw);
}

/// どの項目が読めない・ありえない値か（その版にはまだ無かった項目は見ない）。全部よければ null
String? _brokenAt(Map<String, dynamic> raw) {
  for (final e in _schema.entries) {
    if (!raw.containsKey(e.key)) continue;
    final at = e.value(raw[e.key]);
    if (at != null) return '${e.key}$at';
  }
  return _impossiblePaymentAt(raw);
}

/// 銀行の確定を済ませた記録（rowPayments）のうち、その確定の額と合わないもの。無ければ null。
/// 💡 確定の額は、いまある明細・ゴミ箱・なくなった明細の覚え書きから分かる。どこにも無ければ、向きだけを見る（kRecordFormats）。
///   済ませたあとで確定の額が変わった記録には、済ませたときの額が書いてある（keepPaidAmounts）ので、それと比べる
String? _impossiblePaymentAt(Map<String, dynamic> raw) {
  final paid = (raw['rowPayments'] as Map?)?.cast<String, String>() ?? const {};
  if (paid.isEmpty) return null;
  final traces = (raw['rowTraces'] as Map?)?.cast<String, String>() ?? const {};
  final rows = [
    for (final text in traces.values) ?parseRowTrace(text)?.row,
    for (final list in ['trashedPayments', 'payments'])
      for (final p in raw[list] as List? ?? const [])
        if ((p as Map<String, dynamic>)['source'] == PaymentSource.bank.index) Payment.fromJson(p),
  ];
  final amounts = {for (final p in rows) if (p.source == PaymentSource.bank) bankDrawId(p): p.amount};
  for (final (i, MapEntry(key: id, value: text)) in paid.entries.indexed) {
    final paid = parseRowPayments(text), was = confirmedWhenPaid(text);
    if (isPossiblePayments(paid, amount: was ?? amounts[id])) continue;
    if (was == null && _isDrawnInHistory(raw, paid)) continue; // 開発中の版（形式 6 の途中）が書いた。済ませたときの確定の額を書いていない
    return 'rowPayments[$i] の額';
  }
  return null;
}

/// 済ませた額 [paid] が、どれも、履歴の「残高から引いた」行の額と同じか（いまの確定の額では説明できなくても、本人が引いた事実）
bool _isDrawnInHistory(Map<String, dynamic> raw, RowPayments? paid) {
  if (!isPossiblePayments(paid)) return false;
  final drawn = <String, int>{};
  for (final e in [for (final e in raw['balanceHistory'] as List? ?? const []) BalanceEntry.fromJson(e as Map<String, dynamic>)]) {
    if (e.kind != BalanceEntryKind.draw || e.recordOnly) continue;
    if (e.sourceKey case final id?) drawn[id] = (drawn[id] ?? 0) + e.amount;
  }
  return paid!.entries.every((e) => e.value == 0 || drawn[e.key] == e.value);
}

/// 書き出したら取り込めなくなる値があれば、その場所（'loans[0].interestRate' など）。無ければ null。
/// 💡 保存（HouseholdStore の取引）でも同じ規則で確かめる。保存できて取り込めない値を、二度と作らないため（GPT 再々レビュー R5）
String? unrestorableAt(HouseholdData data) => _brokenAt(HouseholdCodec.toExport(data));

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
  ['salaryReceipts'], // 2026-12-23（形式 2 から必ずある）
  ['reserveAmount'], // 2026-12-23（形式 3 から必ずある）
  ['cardTypes', 'chargeLinks', 'settledAt', 'balanceStartedAt'], // 2026-12-24（形式 4 から必ずある）
  ['rowPayments', 'rowTraces', 'keptRows'], // 2026-12-26（形式 5 から必ずある）
  ['unsureDraws'], // 2026-12-26（形式 6 から必ずある）
  ['billDifferences'], // 2026-12-28（形式 7 から必ずある）
];

// 形式の番号 → その形式に必ずある、いちばん新しい項目（形式 1 は、途中で項目が増えたので中身から決める）
const Map<int, String> _newestKeyIn = {2: 'salaryReceipts', 3: 'reserveAmount', 4: 'cardTypes', 5: 'rowPayments', 6: 'unsureDraws', 7: 'billDifferences'};

List<String> _missingKeys(Map<String, dynamic> raw) {
  final has = _newestKeyIn[raw['version']];
  final newest = _laterKeys.lastIndexWhere((keys) => has == null ? keys.any(raw.containsKey) : keys.contains(has));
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

// ════════════ 値の範囲 ════════════
// 💡 断るのは「どの版の画面・処理も書かなかった値」だけ。以前の画面が書けた値は、変に見えても断らない
//   （断ると、その人は自分のバックアップを二度と戻せない。各版の入力は git の履歴で確かめた）。断らないもの:
//   ・定期支払いの支払日 0 や 45（以前の画面は確かめずに保存していた。計算は 1 日〜月末に丸める）
//   ・分割の回数 0・1・負・桁違い、ローンの桁違いの回数（以前の画面は確かめずに保存していた。0 回以下はどの月にも載らない）
//   ・負の金額・0 円（返金の明細・マイナスの残高・以前の画面の入力）、日をまたぐシフト
//   ・桁違いの金額・金利・倍率（以前の画面には上限が無かった）
//   入力の画面が受け付ける範囲（lib/domain/rules/value_limits.dart）は、これより狭い。
//   ⚠️ 受け付ける値では、計算が例外にならず、必ず終わること。計算が苦手な値を断って済ませない
//     （端末に既にその値がある人が、自分のバックアップを戻せなくなる。金利で一度やった＝GPT 再々レビュー R5）
//   ⚠️ 範囲を狭めるときは、以前の版が書けないことを履歴で確かめ、test/domain/backup_values_test.dart の表に足す

// 実際にある日時か。⚠️ DateTime.parse は 2026-13-45 や 2026-02-30 も繰り上げて読む（別の日の支払いとして取り込んでいた）
bool _isDate(Object? v) => v is String && isStoredDate(v);
bool _isMonth(Object? v) => v is String && parseMonthKey(v) != null;

final _Check _string = _is((v) => v is String);
// 金額・回数など。どの版の画面にも桁の上限が無かったので、整数なら断らない。
// ⚠️ Web の整数は中身が小数なので、足し算が無限大になる桁（1e300 より上）だけは断る（端末の整数はここまで大きくならない）
final _Check _int = _is((v) => v is int && v.abs() <= 1e300);
_Check _between(int min, int max) => _is((v) => v is int && v >= min && v <= max);
final _Check _day = _between(1, 31); // どの版も 1〜31 に丸めて保存していた（31＝月末）
// 年利。どの版の画面も数字なら何でも保存できた（計算の結果が無限大になっても roundYen が端に留める）
final _Check _rate = _is((v) => v is num && v.isFinite);
// 割増の倍率。どの版も 1.0（なし）以上で保存していた
final _Check _multiplier = _is((v) => v is num && v.isFinite && v >= 1);
final _Check _bool = _is((v) => v is bool);
final _Check _date = _is(_isDate);
final _Check _month = _is(_isMonth); // 「2026-03」
// 受け取り済み・払い済みの記録「ID|2026-03」。⚠️ 月が読めないと、済ませた支払い・給料が確認待ちと予想に戻る
final _Check _idAndMonth = _is((v) => v is String && v.contains('|') && _isMonth(v.substring(v.lastIndexOf('|') + 1)));
bool _isDay(String key) => isDayKey(key);
bool _isMonthAndId(String key) => key.length > 8 && key[7] == '|' && _isMonth(key.substring(0, 7));
_Check _index(int length) => _is((v) => v is int && v >= 0 && v < length);
_Check _nameOf(List<Enum> values) => _is((v) => values.any((e) => e.name == v));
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

_Check _mapOf(_Check item, {bool Function(String key)? key, bool Function(String key, String text)? record}) => (v) {
      if (v is! Map<String, dynamic>) return '';
      var i = 0;
      for (final e in v.entries) {
        if (key != null && !key(e.key)) return '[$i] の日付'; // ⚠️ キー（カード名など）は出さない
        final at = item(e.value) ?? (record == null || record(e.key, e.value as String) ? null : '');
        if (at != null) return '[$i]$at';
        i++;
      }
      return null;
    };

/// 順に確かめて、最初の問題を返す
_Check _all(List<_Check> checks) => (v) {
      for (final check in checks) {
        final at = check(v);
        if (at != null) return at;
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
  'nightMultiplier': _multiplier,
  'overtimeMultiplier': _multiplier,
  'holidayMultiplier': _multiplier,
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
  'closingDay': _day,
  'paydayMonthOffset': _between(0, 2), // 当月・翌月・翌々月
  'paydayDay': _day,
  'paydayAdjust': _index(PaydayAdjust.values.length),
  'wagePeriods': _listOf(_item({
    'effectiveFrom': _orNull(_date),
    'hourlyWage': _int,
    'transportPerDay': _int,
    'transportMonthlyCap': _int,
    'holidayMultiplier': _multiplier,
    'nightMultiplier': _multiplier,
    'overtimeMultiplier': _multiplier,
  })),
}, {
  'retiredOn': _orNull(_date),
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
  'interestRate': _rate,
  'startDate': _orNull(_date),
}, {
  'sourceIds': _listOf(_string),
});

final _Check _subscription = _all([_subscriptionFields, _endNotBeforeStart]);

// ⚠️ 開始月より前の終了月は、どの月にも載らない（予想から黙って消える）。どの版の画面も作らないので断る
final _Check _endNotBeforeStart = _is((v) {
  final start = (v as Map)['startMonth'], end = v['endMonth'];
  return start is! String || end is! String || end.compareTo(start) >= 0;
});

final _Check _subscriptionFields = _item({
  'id': _string,
  'title': _string,
  'amount': _int,
  'payDay': _int,
  'method': _string,
}, {
  'startMonth': _orNull(_month), // 項目が無い・null は「開始月なし」（以前のデータ）
  'endMonth': _orNull(_month), // 項目が無い・null は「終了しない」
});

final _Check _loan = _item({
  'id': _string,
  'name': _string,
  'principal': _int,
  'interestRate': _rate,
  'totalCount': _is((v) => v is int && v >= 1 && v <= 1e300), // どの版も 1 回以上で保存していた
  'startMonth': _date,
  'payDay': _day,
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
  'paidSalaryKey': _orNull(_idAndMonth),
  'receivedPlannedKey': _orNull(_idAndMonth),
  'salaryPayMonth': _month,
  'salaryBefore': _int,
});

// 給料の受け取りの記録。決まった記録と、どの給料か決められない以前の記録で形が違う
String? _salaryReceipt(Object? v) {
  if (v is Map && v['kind'] == UnresolvedReceipt.kindName) return _unresolvedReceipt(v);
  final at = _settledReceipt(v);
  if (at != null) return at;
  return (v as Map).containsKey('strayMonth') == v.containsKey('strayAmount') ? null : '.strayAmount'; // 月と額は組
}

final _Check _settledReceipt = _item({
  'workplaceId': _string,
  'kind': _nameOf(SalaryReceiptKind.values),
  'payMonth': _month,
  'workMonth': _month,
  'payDate': _date,
}, {
  'strayMonth': _month,
  'strayAmount': _int,
});

final _Check _unresolvedReceipt = _item({
  'workplaceId': _string,
  'kind': _string,
  'legacyKey': _idAndMonth,
  'candidates': _listOf(_month),
  'reason': _nameOf(UnresolvedReason.values),
});

final Map<String, _Check> _schema = {
  'shifts': _mapOf(_listOf(_shift), key: _isDay),
  'workplaces': _listOf(_workplace),
  'actualSalaries': _mapOf(_int, key: _isMonth),
  'actualSalariesByWp': _mapOf(_int, key: _isMonthAndId),
  'balanceUpdatedAt': _dateOrNone,
  'balanceEnteredAt': _dateOrNone,
  'balanceStartedAt': _dateOrNone,
  'paymentNotes': _mapOf(_string),
  'amazonCardOverrides': _mapOf(_string),
  'cardAliases': _mapOf(_string),
  'bankBillMonths': _mapOf(_month),
  // 文字で持っている記録は、中の形まで確かめる（kept_records.dart）
  for (final MapEntry(:key, value: ok) in kRecordFormats.entries) key: _mapOf(_string, record: ok),
  'keptRows': _listOf(_string),
  'specialCalendarIds': _mapOf(_string),
  'specialCalendarSigs': _mapOf(_string),
  'cardPaymentDays': _mapOf(_day),
  'cardClosingDays': _mapOf(_day),
  'cardIcons': _mapOf(_string),
  'events': _mapOf(_listOf(_event), key: _isDay),
  'todos': _mapOf(_listOf(_todo), key: _isDay),
  'payments': _listOf(_payment),
  'installments': _listOf(_installment),
  'subscriptions': _listOf(_subscription),
  'loans': _listOf(_loan),
  'plannedExpenses': _listOf(_planned),
  'paidPlannedExpenseKeys': _listOf(_idAndMonth),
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
  'salaryReceipts': _listOf(_salaryReceipt),
  'paidSalaryKeys': _listOf(_idAndMonth),
  'plannedIncomes': _listOf(_planned),
  'receivedPlannedKeys': _listOf(_idAndMonth),
  'salaryPaidThroughMonth': _dateOrNone,
  'cardInterestRates': _mapOf(_rate),
  'convertedPaymentKeys': _listOf(_string),
  'foldedDebitKeys': _listOf(_string),
  'convertedSourceIds': _listOf(_string),
  'trashedPayments': _listOf(_payment),
  'deletedSourceIds': _listOf(_string),
  'deletedDupKeys': _listOf(_string),
  'gmailFirstSyncDone': _bool,
  'goalAmount': _int,
  'reserveAmount': _is((v) => v is int && v >= 0 && v <= 1e300),
  'goalDate': _dateOrNone,
  'budgets': _mapOf(_int),
};
