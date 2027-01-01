// 💡 残高の予想の「形」と、行の並びだけで決まる計算（純粋関数）。
//   ・予想の行（ForecastLine）は ForecastEngine.forecastMonths（forecast_engine.dart）が作る。ここは受け取った行を
//     足し合わせる・並べる・谷を探すだけで、規則（何をいつ引くか）は持たない
//   ・月末の金額・内訳・日ごとの並び・最低残高・足りなくなる日は、すべて同じ行から作る。
//     ⚠️ 以前は「起点＋入金−引き落とし−一度きり」の式が 7 か所にあり、直すたびに
//       そろえる必要があった（docs/survey.md）。式はここ（MonthForecast.end）だけに置く
//   ・DateTime.now() を読まない。今日は引数で受け取る

import '../expense/card_bills.dart';

/// 確からしさ。画面では「確定」と「見込み」の 2 段階で見せる（scheduled は見込みに含める）。
/// ⚠️ 「支払済み」「残高に反映済み」「確認待ち」は別の状態で、ここでは扱わない。
enum Certainty {
  confirmed, // 確定: 銀行の引落確定・入力した実給料
  scheduled, // 予定: 自分で登録した定期・ローン・予定の入出金、メールで分かった出金
  estimated, // 見込み: シフトからの推定給料、利用通知・請求予定からの推定
}

extension CertaintyLabel on Certainty {
  /// 画面に出す言葉（2 段階）
  String get label => this == Certainty.confirmed ? '確定' : '見込み';
}

enum ForecastKind { income, transfer, draw, oneTime }

/// 予想の 1 行。入金は +、出金は −。
class ForecastLine {
  final String key; // 同じ動きかを見分けるキー（変わった理由を出すときに、前回の記録と突き合わせる）
  final CardBill? bill; // どの請求で落ちるか（カード。カード払いの定期も、その請求）
  final ForecastKind kind;
  final String label; // 日ごとの並びに出す名前（例: カフェ、定期: スマホ）
  final String group; // 月の内訳でまとめる名前（例: 給料入金、定期支払い）
  final int amount;
  final DateTime date; // 入金日・引落日（その日の 0 時）
  final Certainty certainty;
  // 💡 請求の月を判定できない銀行確定が関わる行（金額が二重・抜けの可能性があり、利用者の確認が要る）
  final bool needsReview;

  const ForecastLine({
    required this.key,
    this.bill,
    required this.kind,
    required this.label,
    required this.group,
    required this.amount,
    required this.date,
    required this.certainty,
    this.needsReview = false,
  });
}

/// ひと月ぶんの予想。起点に行を足したものが月末。
class MonthForecast {
  final DateTime month; // その月の 1 日
  final int start; // 起点（今月は「残高−未反映デビット＋財布」、翌月以降は前月末）
  final List<ForecastLine> lines;

  const MonthForecast({required this.month, required this.start, required this.lines});

  int get end => start + lines.fold(0, (s, l) => s + l.amount);
  int get incomeTotal => lines.where((l) => l.amount > 0).fold(0, (s, l) => s + l.amount);
  int get outgoTotal => lines.where((l) => l.amount < 0).fold(0, (s, l) => s - l.amount);

  /// 内訳（group ごとに合計。行の順に並べ、合計 0 の group は出さない）。
  /// 💡 同じ名前の行は上書きせずに足す（以前の Map 版は同じ名前の予定支出が 1 件ぶん消えた）。
  List<({String group, int amount})> grouped() {
    final order = <String>[];
    final sum = <String, int>{};
    for (final l in lines) {
      if (!sum.containsKey(l.group)) order.add(l.group);
      sum[l.group] = (sum[l.group] ?? 0) + l.amount;
    }
    return [
      for (final g in order)
        if (sum[g] != 0) (group: g, amount: sum[g]!),
    ];
  }
}

/// 日付順の行。同じ日は出金を先、入金を後に並べる（その中は作った順のまま）。
/// ⚠️ 銀行が同じ日のどちらを先に処理するかは分からない。入金を先と決めつけると、「給料日と引き落としが同じ日で、
///   引き落としが先に来て足りなかった」を見落とす。慎重な側（出金が先）にそろえる（設計 §15 A5）
List<ForecastLine> linesByDate(Iterable<MonthForecast> months) {
  final all = [for (final m in months) ...m.lines];
  // ⚠️ List.sort は安定ソートではない。同じ日の並びが変わらないよう、元の順番を最後のキーにする
  final indexed = [for (var i = 0; i < all.length; i++) (i, all[i])];
  indexed.sort((a, b) {
    final c = a.$2.date.compareTo(b.$2.date);
    if (c != 0) return c;
    final sameDay = (a.$2.amount < 0 ? 0 : 1).compareTo(b.$2.amount < 0 ? 0 : 1);
    return sameDay != 0 ? sameDay : a.$1.compareTo(b.$1);
  });
  return [for (final e in indexed) e.$2];
}

/// 日ごとの、いちばん少なくなる瞬間（出金を全部引いた後・入金の前）の残高。
///   今日より前の日付の行（残高を書いた日より後で、まだ反映していないもの）は、いまの残高に織り込むだけで日としては返さない。
///   [now] は織り込んだ後の、いまの残高。[events] は日付順（同じ日の並びは問わない）
({int now, List<({DateTime date, int balance, List<String> draws})> days}) _dailyLows({
  required int start,
  required List<ForecastLine> events,
  required DateTime today,
}) {
  final day = DateTime(today.year, today.month, today.day);
  var running = start;
  var i = 0;
  while (i < events.length && events[i].date.isBefore(day)) {
    running += events[i].amount;
    i++;
  }
  final now = running;
  final days = <({DateTime date, int balance, List<String> draws})>[];
  while (i < events.length) {
    final date = events[i].date;
    var income = 0;
    final draws = <String>[];
    while (i < events.length && events[i].date == date) {
      final l = events[i];
      if (l.amount < 0) {
        running += l.amount;
        draws.add(l.label);
      } else {
        income += l.amount;
      }
      i++;
    }
    days.add((date: date, balance: running, draws: draws));
    running += income;
  }
  return (now: now, days: days);
}

/// 今日から先で、残高がいちばん少なくなる日とそのときの残高（同じ日は出金が先）。
///   今この時点の残高も候補にする（入金が先に来るとき、入金後の額を最低と出さないため）。行が無ければ、いまの残高
({DateTime date, int balance}) lowestBalance({
  required int start,
  required List<ForecastLine> events,
  required DateTime today,
}) {
  final r = _dailyLows(start: start, events: events, today: today);
  var low = (date: DateTime(today.year, today.month, today.day), balance: r.now);
  for (final d in r.days) {
    if (d.balance < low.balance) low = (date: d.date, balance: d.balance);
  }
  return low;
}

/// 残高が足りなくなる日と、その日の引き落とし（同じ日は出金が先）。
///   ⚠️ 引き落としがある日だけ。入金だけの日は「引き落としに足りない日」ではない。
List<({DateTime date, int balance, List<String> labels})> shortfallDays({
  required int start,
  required List<ForecastLine> events,
  required DateTime today,
}) =>
    [
      for (final d in _dailyLows(start: start, events: events, today: today).days)
        if (d.balance < 0 && d.draws.isNotEmpty) (date: d.date, balance: d.balance, labels: d.draws),
    ];

/// 残高が足りなくなる最初の日（同じ日は出金が先）。いまの残高がもう足りなければ、今日。
///   ⚠️ shortfallDays は引き落としがある日だけなので、「口座からすぐ払って、もう足りない」が出てこない
({DateTime date, int balance})? firstShortage({
  required int start,
  required List<ForecastLine> events,
  required DateTime today,
}) {
  final r = _dailyLows(start: start, events: events, today: today);
  final day = DateTime(today.year, today.month, today.day);
  final first = r.days.where((d) => d.balance < 0 && d.draws.isNotEmpty).firstOrNull;
  if (r.now < 0 && first?.date != day) return (date: day, balance: r.now);
  return first == null ? null : (date: first.date, balance: first.balance);
}

/// 自由に使える金額（設計 §9.2・§15 A5）。いまから期間の終わりまでに、いちばん少なくなる残高から、確保しておきたい金額を引く。
///   月末だけでなく途中の日も見る（給料日の前にカードが落ちると、月末は足りていても途中で足りない）
class FreeToSpend {
  const FreeToSpend({
    required this.low,
    required this.reserve,
    required this.lowWithoutExpectedIncome,
    required this.hasExpected,
    required this.needsReview,
  });

  /// いちばん少なくなる日と、そのときの残高
  final ({DateTime date, int balance}) low;

  /// 確保しておきたい金額（家計の設定）
  final int reserve;

  /// まだ確かでない入金（シフトからの給料・予定入金など、確定していないもの）が 1 円も入らないときの、いちばん少ない残高
  final int lowWithoutExpectedIncome;

  /// 確定していない行（見込み・予定）が入っているか
  final bool hasExpected;

  /// 請求の月を判定できない引き落としがある（金額が二重・抜けの可能性）
  final bool needsReview;

  /// 使っても、期間中ずっと確保額を割らない金額
  int get free => _over(low.balance);

  /// 確保額に足りない分（足りていれば 0）
  int get shortage => low.balance < reserve ? reserve - low.balance : 0;

  /// 確かでない入金を除いて数えたとき
  int get freeWithoutExpectedIncome => _over(lowWithoutExpectedIncome);

  int _over(int balance) => balance > reserve ? balance - reserve : 0;
}

FreeToSpend freeToSpend({
  required int start,
  required List<ForecastLine> events,
  required DateTime today,
  required int reserve,
}) {
  int lowOf(List<ForecastLine> lines) => lowestBalance(start: start, events: lines, today: today).balance;
  return FreeToSpend(
    low: lowestBalance(start: start, events: events, today: today),
    reserve: reserve,
    lowWithoutExpectedIncome:
        lowOf([for (final l in events) if (l.amount <= 0 || l.certainty == Certainty.confirmed) l]),
    hasExpected: events.any((l) => l.certainty != Certainty.confirmed),
    needsReview: events.any((l) => l.needsReview),
  );
}
