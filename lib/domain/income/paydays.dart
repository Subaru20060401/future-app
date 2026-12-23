// 💡 給料日（GPT 再々レビュー R4・docs/salary-month-design.md）。3 つの日付を分けて、ここ 1 か所で作る。
//   ・勤務月 workMonth … いつ働いた分か（見込み・実給料の保存先）
//   ・支払月 payMonth … 休日でずらす**前**の給料日の月（受け取り済みの識別。勤務先 ID＋支払月）
//   ・入金日 date …… 休日でずらした**後**の実際の日（残高の予想・確認待ち・カレンダー・ゲート）
//   ⚠️ 入金日の月から支払月・勤務月を逆算しない。月末払い・翌営業日では 10/31（日）の給料が 11/1 に入り、11/30 の給料と
//     同じ月になる。以前は入金日の月で受け取り済みを付けていて、受け取っていない給料が消え、実給料が別の月に入っていた。
//   💡 同じ勤務先の別の支払月が、同じ入金日になることはない（もとの給料日は 1 か月ほど離れ、ずれは長くても数日）
import '../models/workplace.dart';

/// ある勤務先の、ある支払月の給料日
class Payday {
  const Payday._({required this.workplace, required this.payMonth, required this.date});

  final Workplace workplace;

  /// 支払月（1 日の 0 時）。受け取り済みはこの月で見分ける
  final DateTime payMonth;

  /// 実際の入金日（休日でずらした後）
  final DateTime date;

  /// 勤務月（1 日の 0 時）
  DateTime get workMonth => workMonthOf(workplace, payMonth);

  @override
  bool operator ==(Object other) =>
      other is Payday && other.workplace.id == workplace.id && other.payMonth == payMonth && other.date == date;

  @override
  int get hashCode => Object.hash(workplace.id, payMonth, date);

  @override
  String toString() => 'Payday(${workplace.id} $payMonth → $date)';
}

/// 支払月に払われる給料の勤務月
DateTime workMonthOf(Workplace w, DateTime payMonth) => DateTime(payMonth.year, payMonth.month - w.paydayMonthOffset);

/// 勤務月の給料が払われる支払月
DateTime payMonthOfWork(Workplace w, DateTime workMonth) =>
    DateTime(workMonth.year, workMonth.month + w.paydayMonthOffset);

/// [payMonth]（支払月）の給料日
Payday paydayOf(Workplace w, DateTime payMonth) =>
    Payday._(workplace: w, payMonth: DateTime(payMonth.year, payMonth.month), date: w.paydayIn(payMonth));

/// 入金日が [from]〜[to]（両端の日を含む）の給料日を、入金日の順に。
/// 💡 支払月は前後 1 か月広く見る（休日で前の月・次の月へずれて、範囲に入ってくる分を落とさない）
List<Payday> paydaysBetween(Workplace w, DateTime from, DateTime to) {
  final first = DateTime(from.year, from.month, from.day), last = DateTime(to.year, to.month, to.day);
  return [
    for (var m = DateTime(first.year, first.month - 1);
        !m.isAfter(DateTime(last.year, last.month + 1));
        m = DateTime(m.year, m.month + 1))
      if (paydayOf(w, m) case final p when !p.date.isBefore(first) && !p.date.isAfter(last)) p,
  ];
}

/// 入金日が [month] の月に入る給料日（0〜2 個。月末払い・翌営業日などでは、同じ月に 2 回あることがある）
List<Payday> paydaysInCalendarMonth(Workplace w, DateTime month) =>
    paydaysBetween(w, DateTime(month.year, month.month), DateTime(month.year, month.month + 1, 0));

/// 給料日どうし・入金した日とのずれの日数（銀行の都合で前後 [kPaydayTolerance] 日までは、同じ給料日とみなす）
int daysApart(DateTime a, DateTime b) =>
    DateTime.utc(a.year, a.month, a.day).difference(DateTime.utc(b.year, b.month, b.day)).inDays.abs();

/// 受け取ったかを本人に確かめる給料は、入金日が何日前のものまでか（確認待ち・入金の候補・以前の記録の確認）
const int kReceiptWindowDays = 62;

/// 前後何日までを同じ給料日とみなすか（入金のお知らせ・記録の移行）
const int kPaydayTolerance = 3;
