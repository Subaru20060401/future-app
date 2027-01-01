// 💡 給料の受け取りの記録（GPT 再々レビュー R4・docs/salary-month-design.md §3）。受け取り済みの正本。
//   ・決まった記録（SettledReceipt）は「勤務先 ID＋支払月」で見分ける。受け取ったときの勤務月・入金日も持つ
//     （あとで給料日の設定を変えても、どの給料だったかが変わらない）
//   ・どの給料か分からない以前の記録（UnresolvedReceipt）は、候補を全部受け取り済みとして扱い、本人に聞く
//     （黙って未受け取りに戻さない・推測で決めない）
//   ⚠️ 以前の記録 paidSalaryKeys（「勤務先 ID|入金日の月」）は、公開中の版のための写しとして書き続ける（[legacyKey]）。
//     変えるときは lib/domain/income/salary_records.dart を通す（正本と写しがずれない）
import '../rules/date_keys.dart';

sealed class SalaryReceipt {
  const SalaryReceipt({required this.workplaceId});

  final String workplaceId;

  /// 以前の記録（paidSalaryKeys）の形「勤務先 ID|入金日の月」
  String get legacyKey;

  /// この記録で、[payMonth]（支払月）・[payDate]（入金日）の給料を受け取り済みとみなすか
  bool covers(String workplaceId, DateTime payMonth, DateTime payDate);

  Map<String, dynamic> toJson();

  /// ⚠️ 知らない種類・読めない値は例外（黙って捨てると、受け取った給料が未受け取りに戻る）
  static SalaryReceipt fromJson(Map<String, dynamic> json) =>
      json['kind'] == UnresolvedReceipt.kindName ? UnresolvedReceipt._fromJson(json) : SettledReceipt._fromJson(json);
}

enum SalaryReceiptKind {
  received, // 残高に足した
  included, // 入力した残高に入っている、と本人が確かめた
  migrated, // 以前の記録から引き継いだ（本人が選んだものを含む）
}

/// どの給料を受け取ったか決まっている記録
class SettledReceipt extends SalaryReceipt {
  const SettledReceipt({
    required super.workplaceId,
    required this.payMonth,
    required this.workMonth,
    required this.payDate,
    required this.kind,
    this.stray,
  });

  final DateTime payMonth; // 支払月（1 日の 0 時）
  final DateTime workMonth; // 勤務月（1 日の 0 時）
  final DateTime payDate; // 入金日（受け取ったときの給料日）
  final SalaryReceiptKind kind;

  /// 以前の版が、この給料の額を実給料として書いた**別の**勤務月と、その額。まだ本人に確かめていないときだけある
  final ({DateTime month, int amount})? stray;

  @override
  String get legacyKey => '$workplaceId|${monthKey(payDate)}';

  @override
  bool covers(String workplaceId, DateTime payMonth, DateTime payDate) =>
      this.workplaceId == workplaceId && this.payMonth == payMonth;

  /// 「別の月に書いた実給料」を確かめ終えた記録
  SettledReceipt withoutStray() => SettledReceipt(
      workplaceId: workplaceId, payMonth: payMonth, workMonth: workMonth, payDate: payDate, kind: kind);

  @override
  Map<String, dynamic> toJson() => {
        'workplaceId': workplaceId,
        'kind': kind.name,
        'payMonth': monthKey(payMonth),
        'workMonth': monthKey(workMonth),
        'payDate': dayKey(payDate),
        if (stray != null) 'strayMonth': monthKey(stray!.month),
        if (stray != null) 'strayAmount': stray!.amount,
      };

  factory SettledReceipt._fromJson(Map<String, dynamic> json) {
    final strayMonth = readMonthKey(json['strayMonth']);
    return SettledReceipt(
      workplaceId: json['workplaceId'] as String,
      kind: SalaryReceiptKind.values.byName(json['kind'] as String),
      payMonth: _month(json['payMonth']),
      workMonth: _month(json['workMonth']),
      payDate: DateTime.parse(json['payDate'] as String),
      stray: strayMonth == null ? null : (month: strayMonth, amount: json['strayAmount'] as int),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is SettledReceipt &&
      other.workplaceId == workplaceId &&
      other.payMonth == payMonth &&
      other.workMonth == workMonth &&
      other.payDate == payDate &&
      other.kind == kind &&
      other.stray == stray;

  @override
  int get hashCode => Object.hash(workplaceId, payMonth, workMonth, payDate, kind, stray);
}

/// 決められない理由
enum UnresolvedReason {
  twoPaydays, // その月に給料日が 2 回ある
  beforePayday, // 給料日より前に付いた記録（前の給料を後から入れたのかもしれない）
  noPayday, // いまの設定では、その月に給料日が無い
  undoneElsewhere, // 以前の版で取り消された（以前の記録だけが消えていた）
  noWorkplace, // 勤務先がもう無い・記録の形が読めない（候補を出せない。記録だけ残す）
}

/// どの給料を受け取ったか決められない、以前の記録
class UnresolvedReceipt extends SalaryReceipt {
  const UnresolvedReceipt({
    required super.workplaceId,
    required this.legacyKey,
    required this.candidates,
    required this.reason,
  });

  static const String kindName = 'unresolved';

  @override
  final String legacyKey;
  final List<DateTime> candidates; // 候補の支払月（古い順）
  final UnresolvedReason reason;

  /// 「どれも受け取っていない」を選べるか（ほかの理由の記録は、どれかを受け取ったから付いている）
  bool get mayBeNone => reason == UnresolvedReason.noPayday || reason == UnresolvedReason.undoneElsewhere;

  /// 💡 候補の全部と、以前の記録が指していた月の給料を受け取り済みとみなす（以前の版と同じか、それより多い。未受け取りに戻さない）
  @override
  bool covers(String workplaceId, DateTime payMonth, DateTime payDate) =>
      this.workplaceId == workplaceId &&
      (candidates.contains(payMonth) || legacyKey == '$workplaceId|${monthKey(payDate)}');

  @override
  Map<String, dynamic> toJson() => {
        'workplaceId': workplaceId,
        'kind': kindName,
        'legacyKey': legacyKey,
        'candidates': [for (final m in candidates) monthKey(m)],
        'reason': reason.name,
      };

  factory UnresolvedReceipt._fromJson(Map<String, dynamic> json) => UnresolvedReceipt(
        workplaceId: json['workplaceId'] as String,
        legacyKey: json['legacyKey'] as String,
        candidates: List.unmodifiable([for (final m in json['candidates'] as List) _month(m)]),
        reason: UnresolvedReason.values.byName(json['reason'] as String),
      );

  @override
  bool operator ==(Object other) =>
      other is UnresolvedReceipt &&
      other.workplaceId == workplaceId &&
      other.legacyKey == legacyKey &&
      other.reason == reason &&
      other.candidates.length == candidates.length &&
      [for (var i = 0; i < candidates.length; i++) other.candidates[i] == candidates[i]].every((same) => same);

  @override
  int get hashCode => Object.hash(workplaceId, legacyKey, reason, Object.hashAll(candidates));
}

DateTime _month(Object? v) => readMonthKey(v) ?? (throw const FormatException('給料の記録に月がありません'));
