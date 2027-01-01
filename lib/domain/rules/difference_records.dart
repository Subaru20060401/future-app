// 💡 「確定との差額」の記録（billDifferences。docs/bill-difference-proposal.md）。
//   見込みで引いた請求に、あとから届いた銀行の確定の額が違うとき、その差を聞くために残す。キーと値:
//   ・確定の ID（bankDrawId）→ [DifferenceNote] … 見込みで引いた分と対応させた確定
//   ・確定の ID → 'known' … この機能の無い版で、もう届いていた確定（差額を聞かない）
//   ・請求の ID（cardBillId）→ 'mixed' … 引いた請求と「残高に入っている」と確かめた請求を 1 つにまとめた（引いた額が、どこまでの分か分からない）
//   ⚠️ 何円分を済ませたかは、ここには書かない（rowPayments の 1 か所。どの処理が何円分か）。差額はいつも、それと確定の額から計算する。
//     2 か所に書くと、取り消し・確定の訂正・カードの統合で食い違う
import 'dart:convert';

import '../models/models.dart';

const String knownConfirmation = 'known';
const String mixedBill = 'mixed';

/// これより前に受け取ったメールの確定では、差額を聞かない（過去のメールを取り直したときに、昔の差額が並ばないように）。
/// 💡 端末ごとに記録せず、決まった日にする。端末ごとに違う時刻を書くと、更新しただけで、端末どうしの中身が食い違う。
///   この日より後でも、この機能の無い版で届いていた確定は聞かない（'known'。older_records.dart）。変えるのはテストだけ
DateTime differencesSince = DateTime(2026, 12, 29);

/// 確定 [p] は、差額を聞く対象になりうるか（受け取った時刻の無い以前のデータは、引き落とし日で見る）
bool isAfterDifferences(Payment p) =>
    p.source == PaymentSource.bank && !p.infoOnly && !(p.mailReceivedAt ?? p.paymentDate).isBefore(differencesSince);

/// 見込みで引いた分と対応させた確定 1 通について。
/// [drawnAt]: 見込みを残高から引いた時刻（何回かあれば、いちばん早いもの）。引いたと言えない・どこまでの分か決められないなら null。
///   残高をこのあとで入力し直していなければ、差額はまだ残高に入っていないと言える
/// [included]: 「残高に入っている」と確かめただけの処理（確認待ちの ID）。引いていないので、多く引いた額には数えない
/// [returned]: 多く引いた分を残高に戻した、入出金の履歴の行の ID → どの処理の分を何円戻したか（取り消すときに、元の額に戻す）
/// [kept]: 多く引いているが「そのまま」でよいと答えた額
/// [reopened]: 見込みの処理の一部を取り消した。残りは、もう差額ではなく、確定のふつうの残り（⚠️ 差額のままだと、残高に入っているか分からない
///   ときに、取り消して残高に戻した分まで見込みから抜ける。2026-12-28）
typedef DifferenceNote = ({DateTime? drawnAt, Set<String> included, Map<String, Map<String, int>> returned, int kept, bool reopened});

const DifferenceNote emptyDifferenceNote = (drawnAt: null, included: {}, returned: {}, kept: 0, reopened: false);

String differenceNoteText(DifferenceNote n) => jsonEncode({
      'drawnAt': ?n.drawnAt?.toIso8601String(),
      if (n.included.isNotEmpty) 'included': n.included.toList(),
      if (n.returned.isNotEmpty) 'returned': n.returned,
      if (n.kept != 0) 'kept': n.kept,
      if (n.reopened) 'reopened': true,
    });

/// 記録 [text] を読む（無い・'known' などなら null）
DifferenceNote? parseDifferenceNote(String? text) {
  if (text == null || !text.startsWith('{')) return null;
  try {
    final m = jsonDecode(text) as Map, at = m['drawnAt'] as String?;
    return (
      drawnAt: at == null ? null : DateTime.parse(at),
      included: {for (final id in m['included'] as List? ?? const []) id as String},
      returned: {
        for (final e in (m['returned'] as Map? ?? const {}).entries)
          e.key as String: {for (final p in (e.value as Map).entries) p.key as String: p.value as int},
      },
      kept: m['kept'] as int? ?? 0,
      reopened: m['reopened'] as bool? ?? false,
    );
  } catch (_) {
    return null;
  }
}

/// 記録として読めるか（取り込み・起動のときに確かめる。kRecordFormats）
bool isDifferenceRecord(String key, String text) {
  if (key.startsWith('card:')) return text == mixedBill;
  if (!key.startsWith('bank:')) return false;
  if (text == knownConfirmation) return true;
  final n = parseDifferenceNote(text);
  return n != null && n.kept >= 0 && n.returned.values.every((back) => back.isNotEmpty && back.values.every((v) => v > 0));
}
