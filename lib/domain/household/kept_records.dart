// 💡 以前の版のアプリが保存し直しても、あとの版で足した記録を失わないための控え（docs/bill-and-debit-design.md §10）。
//   公開中の版（形式 1）は、知らない項目を黙って捨て、メールのなくなった明細も消して、端末・ドライブに書き戻す。更新したあとも、
//   別の端末・開いたままのタブでは以前の版が動くことがあるので、混ざったデータを読んだときに、失った分を戻せるようにしておく。
//   ・以前の版が中を見ないで写す所（paymentNotes の 1 件）に、全部を文字にして入れておく（kKeptRecordsNote）。端末の保存・書き出し・ドライブの
//     どれにも入れる。端末の保存では、以前の版が触らないキー（HouseholdCodec.kKeptRecordsKey）にも同じものを書く
//   ・端末の保存には、書いた版の印（HouseholdCodec.kWrittenByKey）を付ける。合わなければ、以前の版が書いた
//   ⚠️ 戻すのは older_records.dart。ここは控えの形だけ（家計データを変えない）
import 'dart:convert';

import '../models/models.dart';
import '../pending/draw_ids.dart';
import '../rules/bill_link.dart';
import '../rules/card_type.dart';
import '../rules/difference_records.dart';
import '../rules/row_records.dart';
import 'backup_version.dart';
import 'history_rows.dart';
import 'household_data.dart';
import 'newer_fields.dart';
import 'record_lineage.dart';

/// あとの版で足した項目（書き出しの項目名）→ 足した形式の番号。⚠️ 項目を足したらここにも足す（忘れると kept_records_test が落ちる）
const Map<String, int> kItemsAddedIn = {
  'salaryReceipts': 2,
  'reserveAmount': 3,
  'cardTypes': 4,
  'chargeLinks': 4,
  'settledAt': 4,
  'balanceStartedAt': 4,
  'rowPayments': 5,
  'rowTraces': 5,
  'keptRows': 5,
  'unsureDraws': 6,
  'billDifferences': 7,
};

/// 書き出しの paymentNotes（メールの ID → メモ）の中の、控えを入れておく所。
/// 💡 公開中の版は、メモを ID で引くだけで、一覧にしない・消さない。取り込んで書き出しても、そのまま残る
const String kKeptRecordsNote = 'pocket-maid:kept-records';

class KeptRecords {
  KeptRecords({
    required this.items,
    required this.fields,
    required this.rows,
    required this.rowsFrom,
    required this.cards,
    required this.ledger,
    required this.aliases,
    required this.paymentDays,
    required this.closingDays,
    required this.handled,
    this.draws = const {},
    this.installments = const [],
    this.loans = const [],
    this.subscriptions = const [],
    this.history = const [],
    this.entries = const [],
    this.historySize = 0,
    this.balanceAt,
  });

  /// あとの版で足した項目（[kItemsAddedIn]。書き出しの形）
  final Map<String, Object?> items;

  /// あとの版で、1 件ずつの行に足した項目（newer_fields.dart）
  final RowFields fields;

  /// 明細の写し（[rowsFrom] から後のものの全部）
  final List<Payment> rows;
  final DateTime? rowsFrom;

  /// 定期・ローン・頭金・分割・ゴミ箱の明細のカード（請求の中身の ID から、何回目かを除いたもの → カード。bill_link.dart）
  final Map<String, String> cards;

  /// デビットの台帳（debit_ledger.dart。以前の版は、読み方の違う同じ台帳に書き足す）
  final Set<String> ledger;

  /// カードの名前のまとめ（以前の版が、そのあとで名前を変えたかを見る）
  final Map<String, String> aliases;

  /// カードの引落日・締め日（以前の版は、名前を変えると、前の名前の設定を消す）
  final Map<String, int> paymentDays, closingDays;

  /// 処理済みの印（以前の版が、そのあとで処理した印を見分ける。印の名前だけでは、カードをまとめる・支払い方を変える前と後のどちらで処理したか分からない）
  final Set<String> handled;

  /// [handled] の印 → それを引いた履歴の行の ID（以前の版で取り消して、もう一度引いたのを見分ける。印の名前は同じなので、印だけでは分からない）
  final Map<String, String> draws;

  /// 分割・ローン・定期の写し（以前の版でどれかを消しても、処理したときの請求に何が入っていたかが分かるように）
  final List<Installment> installments;
  final List<Loan> loans;
  final List<Subscription> subscriptions;

  /// 入出金の履歴の新しい方から [_kHistory] 件の ID と、残高が最後に動いた時刻（同じ家計の続きかを見る。record_lineage.dart）
  final List<String> history;
  final DateTime? balanceAt;
  static const int _kHistory = 20;

  /// 入出金の履歴のうち、済んだ支払いで引いた額・多く引いて残高に戻した額の行（[rowsFrom] から後。戻した方は全部）。新しい順。
  /// 💡 以前の版は、300 件より古い行を消す（history_rows.dart）
  final List<BalanceEntry> entries;

  /// 入出金の履歴の件数（以前の版が、いっぱいになって消したかを見る。trimmedRows）
  final int historySize;

  /// 差額を聞く版（difference_records.dart）が、この控えを書いたときに知っていた明細（paymentRef）: 並んでいるもの・ゴミ箱・メールがなくなったもの。
  /// ⚠️ 並んでいるものだけを見ると、メールがなくなっている間に以前の版で保存し直した確定が、以前の版で届いたことになり、戻ってきたときに
  ///   聞かないまま消える（2027-01-01）
  Set<String> get seen => items['billDifferences'] == null
      ? const {}
      : {for (final p in rows) paymentRef(p), ...cards.keys, ...?(items['rowTraces'] as Map?)?.keys.cast<String>()};

  /// この控えの記録の ID
  late final RecordIds ids = () {
    final lasting = <String>{for (final id in history) RecordIds.historyRef(id)}, others = <String>{};
    others.addAll([for (final id in draws.values) if (!history.contains(id)) RecordIds.historyRef(id)]);
    for (final p in rows) {
      RecordIds.addPayment(p, lasting, others);
    }
    for (final ref in cards.keys) {
      if (ref.startsWith('d:')) continue; // 頭金（ローンと一緒に入っている）
      (ref.startsWith('m:') || ref.startsWith('p:') ? others : lasting).add(ref); // ゴミ箱は、空にできる
    }
    final withoutMail = {...items['keptRows'] as List? ?? const []};
    return RecordIds(
      lasting: lasting,
      others: others,
      mails: {for (final p in rows) if (p.source != PaymentSource.manual && !withoutMail.contains(paymentRef(p))) paymentRef(p)},
      balanceAt: balanceAt,
      paymentDays: paymentDays,
      history: [for (final e in entries) RecordIds.historyRef(e.id)], // 古いものから、以前の版が消していることがある
      historySize: historySize,
    );
  }();

  /// いまの家計データ [s] の控え。[export]: [s] の書き出し（HouseholdCodec.toExport）
  factory KeptRecords.of(HouseholdData s, Map<String, Object?> export) {
    final from = _rowsFrom(s), returned = returnedEntryIds(s);
    return KeptRecords(
      items: {for (final key in kItemsAddedIn.keys) key: export[key]},
      fields: rowFieldsUnknownTo(1, export),
      rows: [for (final p in s.payments) if (from != null && !p.paymentDate.isBefore(from)) p],
      rowsFrom: from,
      cards: {
        for (final i in s.installments) installmentRef(i.id): i.cardName,
        for (final l in s.loans) ...{loanRef(l.id): l.method, downPaymentRef(l.id): l.downPaymentMethod},
        for (final c in s.subscriptions) subscriptionAllRef(c.id): c.method,
        for (final p in s.trashedPayments) paymentRef(p): p.cardName, // 以前の版でゴミ箱から戻しても、新しい買い物とみなさない
      },
      ledger: s.foldedDebitKeys,
      aliases: s.cardAliases,
      paymentDays: s.cardPaymentDays,
      closingDays: s.cardClosingDays,
      handled: s.handledDrawIds,
      draws: {
        for (final e in s.balanceHistory)
          if (e.kind == BalanceEntryKind.draw && !e.recordOnly)
            if (e.sourceKey case final id? when s.handledDrawIds.contains(id)) id: e.id,
      },
      installments: s.installments,
      loans: s.loans,
      subscriptions: s.subscriptions,
      history: [for (final e in s.balanceHistory.take(_kHistory)) e.id],
      entries: [
        for (final e in s.balanceHistory)
          if (returned.contains(e.id) || isDrawnAmount(s, e) && !(from != null && e.at.isBefore(from))) e,
      ],
      historySize: s.balanceHistory.length,
      balanceAt: s.balanceUpdatedAt,
    );
  }

  // 控えておく明細の、いちばん古い日。これより前の明細は、残高にも見込みにも影響しない: 残高を書いた日の 4 か月前から
  // （支払いは、使ってから口座から落ちるまで長くて 3 か月）。見込みは 1 年より前を見ないので、いちばん新しい明細の 13 か月前まで。
  // 💡 時計を読まない（いちばん新しい明細の日を、いまとみなす）
  static DateTime? _rowsFrom(HouseholdData s) {
    if (s.payments.isEmpty) return null;
    final last = s.payments.map((p) => p.paymentDate).reduce((a, b) => a.isAfter(b) ? a : b);
    final written = s.balanceEnteredAt ?? s.balanceStartedAt ?? s.balanceUpdatedAt;
    final near = written != null && written.isBefore(last) ? written : last, oldest = DateTime(last.year, last.month - 13);
    final from = DateTime(near.year, near.month - 4);
    return from.isBefore(oldest) ? oldest : from;
  }

  /// 明細・定期・ローン・頭金・分割 [ref]（bill_link.dart。何回目かは付けない）が、この控えのときに、どのカードのものだったか（無かったものは null）
  String? cardOf(String ref) => _rowCards[ref] ?? cards[ref];
  late final Map<String, String> _rowCards = {for (final p in rows) paymentRef(p): p.cardName};

  String toText() => jsonEncode({
        'version': kBackupVersion,
        'items': items,
        'fields': fields,
        'rowsFrom': rowsFrom?.toIso8601String(),
        'rows': [for (final p in rows) p.toJson()],
        'cards': cards,
        'ledger': ledger.toList(),
        'aliases': aliases,
        'paymentDays': paymentDays,
        'closingDays': closingDays,
        'handled': handled.toList(),
        'draws': draws,
        'installments': [for (final i in installments) i.toJson()],
        'loans': [for (final l in loans) l.toJson()],
        'subscriptions': [for (final c in subscriptions) c.toJson()],
        'history': history,
        'entries': [for (final e in entries) e.toJson()],
        'historySize': historySize,
        'balanceAt': balanceAt?.toIso8601String(),
      });

  /// 読めなければ null（無いものとして扱う。⚠️ 例外にしない。控えが壊れていても家計データは読む）
  static KeptRecords? parse(String? text) {
    if (text == null) return null;
    try {
      final m = jsonDecode(text) as Map<String, dynamic>, items = m['items'] as Map<String, dynamic>? ?? const {};
      if (items.entries.any((e) => kItemsAddedIn.containsKey(e.key) && !_isReadable(e.key, e.value))) return null;
      final from = m['rowsFrom'] as String?;
      return KeptRecords(
        items: {for (final key in kItemsAddedIn.keys) if (items.containsKey(key)) key: items[key]},
        fields: readRowFields(m['fields']),
        rows: [for (final p in m['rows'] as List) Payment.fromJson(p as Map<String, dynamic>)],
        rowsFrom: from == null ? null : DateTime.parse(from),
        cards: (m['cards'] as Map).cast<String, String>().map(MapEntry.new),
        ledger: {for (final key in m['ledger'] as List) key as String},
        aliases: (m['aliases'] as Map).cast<String, String>().map(MapEntry.new),
        paymentDays: (m['paymentDays'] as Map).cast<String, int>().map(MapEntry.new),
        closingDays: (m['closingDays'] as Map).cast<String, int>().map(MapEntry.new),
        handled: {for (final id in m['handled'] as List) id as String},
        draws: (m['draws'] as Map? ?? const {}).cast<String, String>().map(MapEntry.new),
        installments: [for (final i in m['installments'] as List? ?? const []) Installment.fromJson(i as Map<String, dynamic>)],
        loans: [for (final l in m['loans'] as List? ?? const []) Loan.fromJson(l as Map<String, dynamic>)],
        subscriptions: [for (final c in m['subscriptions'] as List? ?? const []) Subscription.fromJson(c as Map<String, dynamic>)],
        history: (m['history'] as List? ?? const []).cast<String>().toList(),
        entries: [for (final e in m['entries'] as List? ?? const []) BalanceEntry.fromJson(e as Map<String, dynamic>)],
        historySize: m['historySize'] as int? ?? 0,
        balanceAt: switch (m['balanceAt']) { final String at => DateTime.parse(at), _ => null },
      );
    } catch (_) {
      return null;
    }
  }

  static bool _isReadable(String key, Object? v) => switch (key) {
        'salaryReceipts' => v is List && v.every((r) => r is Map<String, dynamic> && _reads(() => SalaryReceipt.fromJson(r))),
        'reserveAmount' => v is int && v >= 0,
        'balanceStartedAt' => v == null || v is String && (v.isEmpty || DateTime.tryParse(v) != null),
        'keptRows' => v is List && v.every((r) => r is String),
        _ => v is Map<String, dynamic> && v.entries.every((e) => e.value is String && (kRecordFormats[key]?.call(e.key, e.value as String) ?? true)),
      };

  static bool _reads(Object? Function() read) {
    try {
      read();
      return true;
    } catch (_) {
      return false;
    }
  }
}

/// 文字で持っている記録の、中の形が正しいか（書き出しの項目名 → 記録のキーと、値の文字）。
/// ⚠️ 読めない記録を「記録が無い」とみなすと、確定の一部だけを引いてあるのに、全額が済んだことになる（2026-12-26。GPT 第 4 回レビュー E）。
///   取り込み・起動のときに確かめて、読めなければ断る。どの版も、読めない形は書いていない
final Map<String, bool Function(String key, String text)> kRecordFormats = {
  'cardTypes': (_, v) => CardType.values.any((t) => t.name == v),
  'chargeLinks': isBillLinkRecord,
  'settledAt': (_, v) => isSettledPlace(v),
  'rowPayments': (_, v) => isRowRecord(v),
  'rowTraces': (_, v) => parseRowTrace(v) != null,
  'unsureDraws': (_, v) => v.isNotEmpty,
  'billDifferences': isDifferenceRecord,
};

/// 済んだ支払いをどこで数えたか（settledAt の値。bill_link.dart）として読めるか
bool isSettledPlace(String at) =>
    at.isEmpty || parseDebitDue(at) != null || at.startsWith('m:') || at.startsWith('p:') || parseCardBillId(at) != null || bankRowId(at) != null;

/// 書き出しの表 [export] から控えを除いたもの。💡 控えは家計データの中身ではないので、中身の比較（contentHash）に入れない
Map<String, dynamic> withoutKeptRecords(Map<String, dynamic> export) => switch (export['paymentNotes']) {
      final Map notes when notes.containsKey(kKeptRecordsNote) => {...export, 'paymentNotes': {...notes}..remove(kKeptRecordsNote)},
      _ => export,
    };

/// 端末の保存が、以前の版の書いたもののとき: 控え（無ければ null）と、請求の中身の行き先の記録（chargeLinks）が残っていないか。
/// [setAside]: 端末に残っていたが、同じ家計の続きと言えないので、使わなかった控え
typedef OlderSave = ({KeptRecords? kept, bool lostLinks, KeptRecords? setAside});

// ── 端末の保存を、どの版が書いたか ──
// 💡 以前の版は、知らないキーを消さずに残す。あとから足したキーがあるだけでは、いまの版が書いたとは言えない（2026-12-26。GPT 第 4 回レビュー D:
//   新しい版が書いた端末を、以前の版で開いて保存すると、キーはあるのに、明細・処理の記録と食い違っていた）。
//   保存のたびに、書いた値の全部から作った印を一緒に書く。以前の版が 1 つでも書き換えれば、印が合わなくなる

/// [values]（端末の保存に書く値。キーごと）から作る印
String writerMarkOf(Map<String, Object> values) {
  var sum = 0;
  for (final MapEntry(:key, :value) in values.entries) {
    sum = (sum + _hash('$key\u0000${value is List ? value.join('\u0001') : value}')) & 0xffffffff;
  }
  return '$kBackupVersion:$sum';
}

// 💡 まちがい探しのための印（だれかが細工するのを防ぐものではない）。Web の整数でも正確な範囲（2^53）で計算する
int _hash(String text) {
  var h = 7;
  for (var i = 0; i < text.length; i++) {
    h = (h * 31 + text.codeUnitAt(i)) & 0xffffffff;
  }
  return h;
}

/// 印 [mark] が付いた値 [values] は、この版（か、もっと新しい版）が書いたままか
bool isWrittenByThis(String? mark, Map<String, Object> values) {
  final version = mark == null ? null : int.tryParse(mark.split(':').first);
  if (version == null || version < kBackupVersion) return false;
  return version > kBackupVersion || mark == writerMarkOf(values);
}
