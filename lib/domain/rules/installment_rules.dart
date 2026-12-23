// 💡 分割払いの規則（カードごとの最低金額・手数料無料の条件・金利）。
//   お金の計算なので domain に置く（以前は card_styles.dart にあった。card_styles.dart は今も同じ名前を再 export する）。
import '../models/money.dart';

// 分割できる最低金額（これ未満は分割不可）
//   三井OLIVE / Amazon : 1000円以上
//   楽天 / その他      : 3000円以上
int minInstallmentAmount(String name) {
  if (name.contains('三井') || name.contains('OLIVE')) return 1000;
  if (name.contains('Amazon') || name.contains('アマゾン')) return 1000;
  return 3000; // 楽天・PayPay・メル・その他
}

/// 分割・ローンの回数の上限（100 年ぶん）。残り回数・残債は 1 回ずつ数えるので、桁を間違えた回数（1 億回など）を入れると
/// 計算が終わらず、アプリが開けなくなる。入力の画面と、バックアップの取り込みの両方で確かめる
const int kMaxPaymentCount = 1200;

/// 分割の回数の入力に問題があれば理由
String? installmentCountProblem(int count) =>
    count < 2 ? '2回以上を入力してください' : (count > kMaxPaymentCount ? '$kMaxPaymentCount回までで入力してください' : null);

// この金額で分割可能か
bool canInstallment(String name, int amount) => amount >= minInstallmentAmount(name);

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
