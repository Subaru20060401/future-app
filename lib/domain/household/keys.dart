// 💡 保存してある記録のキー（受け取り済み・払い済みなど）。計算と変更の両方が同じ形で作る。
//   ⚠️ 形を変えると、保存してある記録と一致しなくなる（処理済みのものが確認待ちに戻る・二重に数える）。
import '../models/models.dart';
import '../rules/date_keys.dart';

// 受け取り済みの予定入金（receivedPlannedKeys）のキー
String plannedIncomeKey(String id, DateTime date) =>
    '$id|${monthKey(date)}';

// 以前の版の受け取り済みの記録（paidSalaryKeys）のキー「勤務先ID|入金日の年月」。
// 💡 いまの正本は salaryReceipts（支払月で見分ける）。これは以前の版のための写しと、以前の記録の移行にだけ使う
String salaryPaidKey(String wpId, DateTime payDate) =>
    '$wpId|${monthKey(payDate)}';

// 勤務先別の実給料（actualSalariesByWp）のキー「労働月|勤務先キー」
String workplaceSalaryKey(DateTime m, String wpKey) => '${monthKey(m)}|$wpKey';

// 払い済みの予定支出（paidPlannedExpenseKeys）のキー
String plannedExpenseKey(String id, DateTime date) =>
    '$id|${monthKey(date)}';

// 重複判定キー: カード＋金額＋利用日時＋種別。
//   利用日時の「時刻」まで含むので、同額・同日でも時刻が違えば別取引として残る。
//   時刻が無い（00:00）同内容は1件に統合される。
String paymentDupKey(String card, int amount, DateTime date, PaymentSource source) =>
    '$card|$amount|${date.toIso8601String()}|${source.index}';

/// [paymentDupKey] から、カード・額・日時・種別だけが分かる明細（ID は無い。読めなければ null）
Payment? parseDupKey(String key) {
  final m = RegExp(r'^(.*)\|(-?\d+)\|([^|]+)\|(\d+)$', dotAll: true).firstMatch(key);
  final amount = int.tryParse(m?[2] ?? ''), date = DateTime.tryParse(m?[3] ?? ''), source = int.tryParse(m?[4] ?? '');
  if (m == null || amount == null || date == null || source == null || source >= PaymentSource.values.length) return null;
  return Payment(id: '', cardName: m[1]!, amount: amount, paymentDate: date, source: PaymentSource.values[source]);
}

// 💡 「年-月」（0 埋めなし）。要確認の判定（カード×請求の月）にだけ使う。
String ymNoPad(DateTime d) => '${d.year}-${d.month}';

// 💡 Amazon の注文・発送メールから作った明細の sourceId の頭（支払いカードが書いていないので、付け替えられる）
const String amazonSourcePrefix = 'amazon#';
bool isAmazonSourceId(String sourceId) => sourceId.startsWith(amazonSourcePrefix);

// 💡 同じカード・同じ日・同じ金額の「本物の買い物の明細」（Amazon 由来でない）が既にあるか。
//   あるならカード会社の通知が来たということなので、Amazon 明細の付け替えは二重になる（付け替えない・記録のみにする）。
Payment? realChargeLike(Iterable<Payment> payments, String card, DateTime date, int amount, {String? exceptId}) {
  final day = dayKey(date);
  return payments.where((p) =>
      p.id != exceptId &&
      p.source.isPurchase &&
      !isAmazonSourceId(p.sourceId) &&
      p.cardName == card &&
      p.amount == amount &&
      dayKey(p.paymentDate) == day).firstOrNull;
}
