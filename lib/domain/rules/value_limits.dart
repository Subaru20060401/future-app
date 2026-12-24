// 💡 数の範囲と、入力の読み方（GPT 再々レビュー R5）。範囲は 2 種類あり、混ぜない:
//   ① 入力できる範囲 … 画面で打てる値。桁の打ち間違いを止めるためのもので、狭くてよい
//   ② 保存できる範囲 … Store の取引とバックアップの取り込みが受け付ける値（lib/domain/household/backup_format.dart）。
//      どの版のアプリも保存できた値は、変に見えても全部入れる
//   ⚠️ ①は必ず②の中に収める。②を①に合わせて狭めない。保存できたものを取り込みで断ると、その人は自分のバックアップを
//     二度と戻せない（金利 1,000,001% のローンは登録・保存・書き出しができるのに、取り込めなかった）。
//     ②に入れた値では、計算が例外にならず、必ず終わること（[roundYen]・回数を 1 回ずつ数えない）。
//     test/domain/value_limits_test.dart が境目と往復を確かめる

/// 入力できる金額の上限（1 兆円未満）
const int kMaxInputYen = 999999999999;

/// 入力できる年率の上限（%）
const double kMaxInputRate = 100;

/// 入力できる割増の倍率の上限
const double kMaxInputMultiplier = 10;

/// 分割・ローンの、入力できる回数の上限（100 年ぶん）
const int kMaxInputPaymentCount = 1200;

/// Web の数で 1 円単位まで表せる上限（2^53 − 1）
const int kMaxExactInt = 9007199254740991;

/// 計算した金額を円に丸める。
/// ⚠️ 無限大・NaN の [double.round] は例外になり、画面が開けなくなる。範囲の端に留める（ふつうの額では [double.round] と同じ）
int roundYen(double v) => v.isNaN ? 0 : v.clamp(-kMaxExactInt, kMaxExactInt).round();

/// 読んだ入力。[problem] があれば画面に出して保存しない（そのとき [value] は null）
typedef InputValue<T> = ({T? value, String? problem});

String _plain(String text) => text.replaceAll(',', '').replaceAll('，', '').trim();

/// 整数の入力を読む（「12,000」の桁区切り・前後の空白は無視）。読めなければ null
int? parseIntInput(String text) => int.tryParse(_plain(text));

/// 金額が、入力できる範囲を超えていれば理由
String? yenProblem(int v) => v.abs() > kMaxInputYen ? '金額が大きすぎます（1兆円未満で入力してください）' : null;

/// 0 円以上の金額の欄を読む。空欄は [empty]（省略すると空欄も問題にする）。
/// ⚠️ 読めない文字を 0 円にしない（「1,000,000」と打ったローンの元金が、黙って 0 円で保存されていた）
InputValue<int> readYenInput(String text, {required String label, int? empty}) {
  if (text.trim().isEmpty && empty != null) return (value: empty, problem: null);
  final v = parseIntInput(text);
  if (v == null || v < 0) return (value: null, problem: '$labelは0以上の数字で入力してください');
  final problem = yenProblem(v);
  return problem == null ? (value: v, problem: null) : (value: null, problem: '$label: $problem');
}

/// 年率（%）の欄を読む。空欄は [empty]（省略すると空欄も問題にする）
InputValue<double> readRateInput(String text, {required String label, double? empty}) {
  if (text.trim().isEmpty && empty != null) return (value: empty, problem: null);
  final v = double.tryParse(text.trim());
  // ⚠️ double.tryParse は「NaN」「Infinity」も読む。比較はどちらも false になるので、範囲の内側かで見る
  return v != null && v >= 0 && v <= kMaxInputRate
      ? (value: v, problem: null)
      : (value: null, problem: '$labelは0〜${kMaxInputRate.toInt()}の数字で入力してください');
}

/// 割増の倍率の欄を読む（1＝割増なし）
InputValue<double> readMultiplierInput(String text) {
  final v = double.tryParse(text.trim());
  return v != null && v >= 1 && v <= kMaxInputMultiplier
      ? (value: v, problem: null)
      : (value: null, problem: '倍率は1〜${kMaxInputMultiplier.toInt()}の数字で入力してください');
}

/// 入力できる休憩（分）か。1 日を超えない。⚠️ 負の休憩は、働いた時間が増える
bool isBreakMinutes(int v) => v >= 0 && v <= 24 * 60;

/// 休憩（分）の欄を読む（空欄は 0 分）
InputValue<int> readBreakInput(String text) {
  final v = text.trim().isEmpty ? 0 : parseIntInput(text);
  return v != null && isBreakMinutes(v)
      ? (value: v, problem: null)
      : (value: null, problem: '休憩は0〜1440分の数字で入力してください');
}

/// 毎月の何日か（1〜31。31＝月末）の欄を読む。空欄は [empty]（省略すると空欄も問題にする）
InputValue<int> readDayInput(String text, {required String label, int? empty}) {
  if (text.trim().isEmpty && empty != null) return (value: empty, problem: null);
  final v = parseIntInput(text);
  return v != null && v >= 1 && v <= 31
      ? (value: v, problem: null)
      : (value: null, problem: '$labelは1〜31の日にちを入力してください');
}

/// 分割・ローンの回数が、入力できる範囲を超えていれば理由
String? paymentCountProblem(int count) =>
    count > kMaxInputPaymentCount ? '$kMaxInputPaymentCount回までで入力してください' : null;

/// 年率を入力欄・画面に出す文字（15.0・1.25）。
/// ⚠️ 小数 1 桁に丸めない。入力欄に丸めた値を入れると、ほかの欄を直して保存しただけで金利が変わる（1.25% → 1.3%）
String rateText(double rate) => rate.isFinite && rate == rate.roundToDouble() ? rate.toStringAsFixed(1) : '$rate';
