// 💡 使わなかった控え（同じ家計の続きと確かめられなかったもの。record_lineage.dart）を、本人が選べるように取っておく形。
//   以前の版で別のバックアップに入れ替えたのなら、使わないのが正しい。続きだったのなら、戻さないと、以前の版が捨てた記録（メールのなく
//   なった明細・カードの支払い方・どの請求で数えたか）がなくなる。どちらかは記録からは決められないので、件数と額を見せて選んでもらう
//   （2026-12-28。GPT 第 5 回レビュー R1）。
//   戻すときは、以前の版が書いた中身に控えを入れたファイルとして取り込む（控えの入ったバックアップを開くのと同じ手順。別の式を作らない）
import 'dart:convert';

import '../rules/bill_link.dart';
import 'household_codec.dart';
import 'household_data.dart';
import 'kept_records.dart';

class SetAsideRecords {
  const SetAsideRecords({required this.text, required this.rows, required this.amount, required this.others, this.at});

  /// 以前の版が書いた中身（[older]。直す前のもの）と、使わなかった控え [kept]。[at]: 以前の版が書いた日時（分からなければ null）。
  /// 戻すものが無ければ null
  static SetAsideRecords? of(HouseholdData older, KeptRecords kept, DateTime? at, DateTime now) {
    final there = {for (final p in [...older.payments, ...older.trashedPayments]) paymentRef(p)};
    final rows = [for (final p in kept.rows) if (!there.contains(paymentRef(p)) && !older.deletedSourceIds.contains(p.sourceId)) p];
    // 明細のほかの記録（支払い方・請求の行き先・済ませた所・給料の受け取り・確保しておきたい金額など）の件数。
    // ⚠️ 1 つの数で持つもの（確保額）も数える。数えないと、それだけが残ったときに、選べないまま消える（2026-12-28。GPT 第 6 回レビュー F6）
    final others = kept.items.values.fold(0, (sum, v) => sum + switch (v) { final Map m => m.length, final List l => l.length, final num n => n == 0 ? 0 : 1, _ => 0 });
    if (rows.isEmpty && others == 0) return null;
    final export = {...HouseholdCodec.toExport(older)}..removeWhere((key, _) => kItemsAddedIn.containsKey(key));
    return SetAsideRecords(
      text: jsonEncode({
        'version': 1,
        'exportedAt': (at ?? now).toIso8601String(),
        ...export,
        'paymentNotes': {...older.paymentNotes, kKeptRecordsNote: kept.toText()},
      }),
      rows: rows.length,
      amount: rows.fold(0, (sum, p) => sum + p.amount),
      others: others,
      at: at,
    );
  }

  /// 取り込める形の全文（公開中の版の形式＋控え）
  final String text;

  /// 控えにだけある明細の件数と合計、明細のほかの記録の件数
  final int rows, amount, others;

  /// 以前の版が書いた日時（分からなければ null。推測しない）
  final DateTime? at;

  String toJson() => jsonEncode({'text': text, 'rows': rows, 'amount': amount, 'others': others, 'at': ?at?.toIso8601String()});

  /// 読めなければ null（家計データは変わらない）
  static SetAsideRecords? tryParse(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    try {
      final m = jsonDecode(raw) as Map<String, dynamic>;
      return SetAsideRecords(text: m['text'] as String, rows: m['rows'] as int, amount: m['amount'] as int, others: m['others'] as int, at: DateTime.tryParse(m['at'] as String? ?? ''));
    } catch (_) {
      return null;
    }
  }
}
