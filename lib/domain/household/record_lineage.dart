// 💡 以前の版が書いたデータが、この端末に別に残っている控え（ドライブの同期なら、この端末のいまの中身）と、同じ家計の続きか
//   （docs/bill-and-debit-design.md §10-9。2026-12-28。GPT 第 5 回レビュー R1）。
//   控えは 2 か所にある:
//   ・中身と一緒に写るもの（paymentNotes の 1 件）。以前の版は、保存し直すとそのまま写し、別のバックアップを取り込むと一緒に入れ替える。
//     中に入っていることが、続きの証拠になる
//   ・端末の別のキー。更新する前から開いていたタブが、控えの無い中身で上書きしたときのためのもの。⚠️ 以前の版で別のバックアップに
//     入れ替えても残っているので、あるだけでは続きとは言えない（前の家計の明細・デビットの利用が、入れ替えた家計に入った）
//   続きと言えるのは、以前の版なら失うはずのない記録が 1 つも欠けていなくて、同じ記録があるか、よその記録が混ざっていないとき。
//   言えなければ使わない（中身だけから分かることで読む。控えは、本人が選べるように取っておく＝set_aside_records.dart）
import '../models/models.dart';
import '../rules/bill_link.dart';
import 'history_rows.dart' show trimmedRows;

/// 記録の ID（どの家計のものか）
class RecordIds {
  RecordIds({
    required this.lasting,
    required this.others,
    required this.mails,
    required this.balanceAt,
    required this.paymentDays,
    this.history = const [],
    this.historySize = 0,
  });

  /// 書き出しの形の表（読めない行があれば例外）
  factory RecordIds.of(Map<String, Object?> export) {
    List<Map<String, dynamic>> rows(String key) => [for (final e in export[key] as List? ?? const []) e as Map<String, dynamic>];
    final lasting = <String>{}, others = <String>{}, mails = <String>{};
    for (final p in [for (final e in rows('payments')) Payment.fromJson(e)]) {
      addPayment(p, lasting, others);
      if (p.source != PaymentSource.manual) mails.add(paymentRef(p));
    }
    // 本人が消した・分割にしたメールの明細（ゴミ箱を空にしても、ID は残る）
    for (final key in const ['deletedSourceIds', 'convertedSourceIds']) {
      others.addAll([for (final id in export[key] as List? ?? const []) mailRef('$id')]);
    }
    for (final e in rows('trashedPayments')) {
      final p = Payment.fromJson(e);
      addPayment(p, others, others);
      if (p.source == PaymentSource.manual) lasting.add(paymentRef(p)); // 以前の版で消した手入力も、ゴミ箱に残っている
    }
    for (final (key, refOf) in const [
      ('installments', installmentRef),
      ('loans', loanRef),
      ('subscriptions', subscriptionAllRef),
      ('balanceHistory', historyRef),
    ]) {
      for (final e in rows(key)) {
        if (e['id'] case final String id when id.isNotEmpty) lasting.add(refOf(id)); // 以前のデータには、ID の無い行がある
      }
    }
    final at = export['balanceUpdatedAt'] as String?;
    return RecordIds(
      lasting: lasting,
      others: others,
      mails: mails,
      balanceAt: at == null || at.isEmpty ? null : DateTime.parse(at),
      paymentDays: (export['cardPaymentDays'] as Map? ?? const {}).cast<String, int>(),
      history: [for (final e in rows('balanceHistory')) if (e['id'] case final String id when id.isNotEmpty) historyRef(id)],
    );
  }

  /// 以前の版が自分では消さない記録（手入力の明細・分割・ローン・定期・入出金の履歴）
  final Set<String> lasting;

  /// 消えることのある記録（メールの明細は、メールがなくなると、以前の版が消す）
  final Set<String> others;

  /// 一覧にある、メールのまだある明細（以前の版が取得し直しても、なくならないはずのもの）
  final Set<String> mails;

  /// 残高が最後に動いた時刻（分からなければ null）
  final DateTime? balanceAt;
  final Map<String, int> paymentDays;

  /// 入出金の履歴（新しい順）。控えは、残してある行だけ（引いた額・戻した額。KeptRecords.entries）と、そのときの件数
  final List<String> history;
  final int historySize;

  static String historyRef(String id) => 'h:$id';

  /// 明細 [p] の ID を足す
  static void addPayment(Payment p, Set<String> lasting, Set<String> others) {
    (p.source == PaymentSource.manual ? lasting : others).add(paymentRef(p));
    others.add('row:${p.id}');
  }

  /// [later]（以前の版が書いた中身）は、これ（控え）の続きと言えるか
  /// ⚠️ 同じ家計でも、前のバックアップに戻したのかもしれない（残高の時刻は変わらず、操作は記録に残らない）。見分ける手がかりは、なくなった
  ///   メールの明細だけ（2026-12-28。GPT 第 6 回レビュー F5）:
  ///   ・もうメールが無いと分かっていた明細（keptRows）は、以前の版が取得し直すと必ず捨てる。なくなっていても、続きのまま（足し直す）
  ///   ・メールのある明細は、取得し直しても残る。本人が消した跡も無くなくなっているのは、その明細が届く前の中身に戻したからかもしれない。
  ///     足し直すと、戻したはずの利用で残高が動くので、黙って足さずに聞く
  bool isContinuedBy(RecordIds later) {
    if (!{...later.lasting, ...later.others}.containsAll(mails)) return false;
    final trimmed = trimmedRows(later.history, entries: history, recent: lasting, size: historySize).difference(lasting);
    if (!later.lasting.containsAll({...lasting, ...history}.difference(trimmed))) return false; // 前のバックアップ・よその家計に入れ替えた
    if (balanceAt case final at? when later.balanceAt?.isBefore(at) ?? true) return false; // 前のバックアップに入れ替えた
    final known = {...lasting, ...others, ...history}, theirs = {...later.lasting, ...later.others};
    if (theirs.any(known.contains)) return true;
    // 同じ記録が 1 つも無い: よその記録も無く、残高・カードも同じなら、メールの明細がなくなっただけ
    return theirs.isEmpty &&
        (balanceAt == null || balanceAt == later.balanceAt) &&
        paymentDays.length == later.paymentDays.length &&
        paymentDays.entries.every((e) => later.paymentDays[e.key] == e.value);
  }
}
