// 💡 分割払いの規則（カードごとの最低金額・手数料無料の条件・金利）。
//   お金の計算なので domain に置く（以前は card_styles.dart にあった。card_styles.dart は今も同じ名前を再 export する）。
import '../models/money.dart';
import 'value_limits.dart';

// 分割できる最低金額（これ未満は分割不可）
//   三井OLIVE / Amazon : 1000円以上
//   楽天 / その他      : 3000円以上
int minInstallmentAmount(String name) {
  if (name.contains('三井') || name.contains('OLIVE')) return 1000;
  if (name.contains('Amazon') || name.contains('アマゾン')) return 1000;
  return 3000; // 楽天・PayPay・メル・その他
}

/// 分割の回数の入力に問題があれば理由
String? installmentCountProblem(int count) =>
    count < 2 ? '2回以上を入力してください' : paymentCountProblem(count);

// この金額で分割可能か
bool canInstallment(String name, int amount) => amount >= minInstallmentAmount(name);

/// この明細を分割払いに変えられるか。
/// ⚠️ 次の 2 つは変えられない（2026-12-24 まで変えられて、同じ買い物を 2 回数えていた）
///   ・記録のみ: ほかのカードの明細で数えている
///   ・銀行の引落確定: ひと月分の請求そのもの。外すと、確定に含まれていた利用がもう一度数えられる
bool canConvertToInstallment(Payment p) =>
    !p.infoOnly && p.source != PaymentSource.bank && canInstallment(p.cardName, p.amount);

// 手数料無料になる条件（Amazonカードは2・3回払いが無料）
bool isInstallmentInterestFree(String name, int count) {
  final isAmazon = name.contains('Amazon') || name.contains('アマゾン');
  return isAmazon && (count == 2 || count == 3);
}

/// カードの分割の金利（年率%）。設定が無ければ 15%
const double kDefaultInstallmentRate = 15.0;
double cardInterestRateOf(Map<String, double> rates, String card) => rates[card] ?? kDefaultInstallmentRate;

/// カードの規則を考えた実際の金利（Amazon の 2・3 回は無料＝0%）
double effectiveInstallmentRate(Map<String, double> rates, String card, int count) =>
    isInstallmentInterestFree(card, count) ? 0.0 : cardInterestRateOf(rates, card);

/// そのカード・回数で分割したときの条件（金利・手数料無料か・月額）。
/// [interestFree] は「この買い物は手数料なし」と本人が選んだとき（店の無金利の分割など。カードの金利より優先）。
/// 💡 画面に出す見込みと、保存（追加・変換・編集）の両方がこれを使う。
///   ⚠️ 以前は「分割払いを編集」の見込みが元のカードの金利で計算していて、
///     カードを変えると保存後の月額（新しいカードの金利）と食い違っていた。
({double rate, bool free, int monthly}) installmentPlanOf(
    Map<String, double> rates, String cardName, int principal, int count,
    {bool interestFree = false}) {
  final rate = interestFree ? 0.0 : effectiveInstallmentRate(rates, cardName, count);
  return (
    rate: rate,
    free: isInstallmentInterestFree(cardName, count),
    monthly: computeInstallmentMonthly(principal, count, rate),
  );
}

/// 新しい分割払い（[start]＝利用日。その日が入る請求の月から [count] 回）。登録と「買ったらどうなるか」の試算の両方が使う
Installment newInstallment({
  required String id,
  required String name,
  required String cardName,
  required int totalAmount,
  required int count,
  required double interestRate,
  required DateTime start,
}) =>
    Installment(
      id: id,
      name: name,
      cardName: cardName,
      totalAmount: totalAmount,
      installmentCount: count,
      remainingMonths: count,
      monthlyAmount: computeInstallmentMonthly(totalAmount, count, interestRate),
      interestRate: interestRate,
      startDate: start,
    );
