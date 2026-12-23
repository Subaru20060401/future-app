// 💡 収入の計算（シフトの給料・実給料・給料日・予定入金・PayPay の出金）。残高のゲートは使わない（予想は ForecastEngine）。
import '../household/household_data.dart';
import '../household/keys.dart';
import '../models/models.dart';
import '../rules/date_keys.dart';

class IncomeCalc with HouseholdView {
  IncomeCalc(this.data);

  @override
  final HouseholdData data;

  Workplace? workplaceById(String? id) {
    if (id == null) return null;
    for (final w in workplaces) {
      if (w.id == id) return w;
    }
    return null;
  }

  // 指定日に適用される給料情報（effectiveFrom <= date で最大のもの。null=最古）
  WagePeriod? wagePeriodFor(Workplace w, DateTime date) {
    if (w.wagePeriods.isEmpty) return null;
    final sorted = [...w.wagePeriods]..sort((a, b) {
        if (a.effectiveFrom == null) return -1;
        if (b.effectiveFrom == null) return 1;
        return a.effectiveFrom!.compareTo(b.effectiveFrom!);
      });
    WagePeriod? result;
    for (final p in sorted) {
      final from = p.effectiveFrom;
      if (from == null || !date.isBefore(from)) {
        result = p; // この区間は date 以前に開始 → 候補
      } else {
        break; // 以降は未来の区間
      }
    }
    return result ?? sorted.first;
  }

  // 勤務先＋勤務日＋時刻から、給料情報をスナップショットした ShiftData を生成（Phase 4-8 で AppState から移した）。
  // 後から勤務先設定を変えても過去のシフト給与は変わらない。
  ShiftData buildShiftFromWorkplace(
    Workplace w,
    DateTime date,
    DateTime start,
    DateTime end, {
    int breakMinutes = 0,
    int? overrideWage,
  }) {
    final period = wagePeriodFor(w, date);
    return ShiftData(
      workplace: w.name,
      workplaceId: w.id,
      hourlyWage: overrideWage ?? period?.hourlyWage ?? 0,
      start: start,
      end: end,
      breakMinutes: breakMinutes,
      transportPerDay: period?.transportPerDay ?? 0,
      transportMonthlyCap: period?.transportMonthlyCap ?? 0,
      nightMultiplier: period?.nightMultiplier ?? 1.0,
      overtimeMultiplier: period?.overtimeMultiplier ?? 1.0,
      holidayMultiplier: period?.holidayMultiplier ?? 1.0,
    );
  }

  // 指定月に入る予定の入金（まだ受け取っていないもの）
  List<({PlannedIncome income, DateTime date})> plannedIncomesIn(DateTime month) {
    final out = <({PlannedIncome income, DateTime date})>[];
    for (final p in plannedIncomes) {
      final d = p.dateIn(month);
      if (d == null) continue;
      if (receivedPlannedKeys.contains(plannedIncomeKey(p.id, d))) continue;
      out.add((income: p, date: d));
    }
    out.sort((a, b) => a.date.compareTo(b.date));
    return out;
  }

  // 指定日の予定入金（カレンダー表示用・受け取り済みも含む）
  List<PlannedIncome> plannedIncomesOnDay(DateTime date) {
    final day = DateTime(date.year, date.month, date.day);
    return plannedIncomes.where((p) => p.dateIn(day) == day).toList();
  }

  // その勤務先の、その支払月の給料をもう受け取っているか
  bool isSalaryPaid(String wpId, DateTime payDate) {
    final through = salaryPaidThroughMonth;
    if (through != null) {
      final m = DateTime(payDate.year, payDate.month);
      if (!m.isAfter(DateTime(through.year, through.month))) return true;
    }
    return paidSalaryKeys.contains(salaryPaidKey(wpId, payDate));
  }

  // 入金の選択肢に出す勤務先（もう受け取った分は除く）
  List<Workplace> workplacesAwaitingSalary(DateTime payDate) =>
      workplaces.where((w) => !isSalaryPaid(w.id, payDate)).toList();

  // まだ受け取っていない出金（振込予定日の順）
  List<PayPayTransfer> get pendingTransfers {
    final out = paypayTransfers.where((t) => !receivedTransfers.containsKey(t.id)).toList();
    out.sort((a, b) => a.scheduledDate.compareTo(b.scheduledDate));
    return out;
  }

  // 💡 銀行の「振込入金のお知らせ」が、どの出金の着金かを推定する。
  //   受付日〜振込予定日の3日後までに届いた入金通知を、予定日が近いものと結びつける。
  //   （予定日は「前後」なので幅を持たせる）
  PayPayTransfer? transferForDeposit(DepositNotice n) {
    final d = DateTime(n.date.year, n.date.month, n.date.day);
    PayPayTransfer? best;
    for (final t in pendingTransfers) {
      final from = DateTime(t.acceptedAt.year, t.acceptedAt.month, t.acceptedAt.day);
      final to = t.scheduledDate.add(const Duration(days: 3));
      if (d.isBefore(from) || d.isAfter(to)) continue;
      if (best == null ||
          (t.scheduledDate.difference(d).inDays.abs() <
              best.scheduledDate.difference(d).inDays.abs())) {
        best = t;
      }
    }
    return best;
  }

  // 給料日(payDate)に受け取る給料は、どの月の労働分か
  DateTime workMonthForPayday(Workplace w, DateTime payDate) =>
      DateTime(payDate.year, payDate.month - w.paydayMonthOffset);

  // 💡 実際の給料日（土日祝でずれた後の日付）の、もとの支払月。その勤務先の給料日でなければ null。
  //   ⚠️ 月末・月初が給料日だと、ずれて隣の月の日付になることがある（5/31 が日曜 → 6/1）
  DateTime? payMonthOf(Workplace w, DateTime payDate) {
    for (final back in const [0, 1, -1]) {
      final m = DateTime(payDate.year, payDate.month - back);
      final d = w.paydayIn(m);
      if (d.year == payDate.year && d.month == payDate.month && d.day == payDate.day) return m;
    }
    return null;
  }

  // 💡 その日が給料日にあたる勤務先（土日ズレを見込んで前後 tolerance 日まで許容）。
  //   入金通知のポップアップで「どのバイトの給料か」を推測するために使う。
  List<Workplace> workplacesWithPaydayNear(DateTime date, {int tolerance = 3}) {
    final matched = <({Workplace w, int diff})>[];
    final target = DateTime(date.year, date.month, date.day);
    for (final w in workplaces) {
      // 土日祝の調整を反映した「実際の給料日」と比べる
      final payday = w.paydayIn(DateTime(date.year, date.month));
      final diff = target.difference(payday).inDays.abs();
      if (diff <= tolerance) matched.add((w: w, diff: diff));
    }
    matched.sort((a, b) => a.diff.compareTo(b.diff)); // 近い順
    return matched.map((e) => e.w).toList();
  }

  // 指定月のシフト一覧を集める
  List<ShiftData> shiftsInMonth(DateTime month) {
    final prefix = monthKey(month);
    final out = <ShiftData>[];
    shifts.forEach((dateStr, list) {
      if (dateStr.startsWith(prefix)) out.addAll(list);
    });
    return out;
  }

  // 勤務先キー（workplaceId 優先、無ければ名前）
  String _shiftKey(ShiftData s) => s.workplaceId ?? 'name:${s.workplace}';

  // シフト群を勤務先ごとに集計し、交通費の月上限を適用した金額を返す。
  // 返り値: 勤務先キー → 給与合計（賃金＋上限適用後の交通費）
  Map<String, int> aggregateByWorkplace(Iterable<ShiftData> list) {
    final wage = <String, int>{};
    final transport = <String, int>{};
    final cap = <String, int>{};
    for (final s in list) {
      final k = _shiftKey(s);
      wage[k] = (wage[k] ?? 0) + s.wageEarnings;
      transport[k] = (transport[k] ?? 0) + s.transportPerDay;
      if (s.transportMonthlyCap > 0 && s.transportMonthlyCap > (cap[k] ?? 0)) {
        cap[k] = s.transportMonthlyCap;
      }
    }
    final result = <String, int>{};
    for (final k in {...wage.keys, ...transport.keys}) {
      var t = transport[k] ?? 0;
      final c = cap[k] ?? 0;
      if (c > 0 && t > c) t = c; // 月上限を適用
      result[k] = (wage[k] ?? 0) + t;
    }
    return result;
  }

  // 指定月のシフト給与合計（交通費の月上限を適用）。＝給料見込み。
  int salaryOf(DateTime month) =>
      aggregateByWorkplace(shiftsInMonth(month)).values.fold(0, (s, v) => s + v);

  // 指定月の総労働時間（実働の合計・休憩除く）
  double workHoursOf(DateTime month) =>
      shiftsInMonth(month).fold(0.0, (s, e) => s + e.workHours);

  // 指定月・勤務先名ごとの総労働時間（収入内訳の凡例用。ラベル＝勤務先名）
  double workHoursOfWorkplace(DateTime month, String workplaceName) =>
      shiftsInMonth(month)
          .where((s) => (workplaceById(s.workplaceId)?.name ?? s.workplace) == workplaceName)
          .fold(0.0, (sum, s) => sum + s.workHours);

  // #3 指定月の勤務先ごとの収入詳細（キー・名前・色・見込み・実給料・労働時間）。
  List<({String key, String name, int colorValue, int estimated, int? actual, double hours})>
      incomeByWorkplaceOf(DateTime month) {
    final monthShifts = shiftsInMonth(month);
    final est = aggregateByWorkplace(monthShifts);
    final hoursByKey = <String, double>{};
    final nameByKey = <String, String>{};
    final colorByKey = <String, int>{};
    for (final s in monthShifts) {
      final k = _shiftKey(s);
      hoursByKey[k] = (hoursByKey[k] ?? 0) + s.workHours;
      final w = workplaceById(s.workplaceId);
      nameByKey[k] = w?.name ?? s.workplace;
      colorByKey[k] = w?.colorValue ?? 0xFF9E9E9E;
    }
    final out = <({String key, String name, int colorValue, int estimated, int? actual, double hours})>[];
    est.forEach((k, amount) {
      out.add((
        key: k,
        name: nameByKey[k] ?? k.replaceFirst('name:', ''),
        colorValue: colorByKey[k] ?? 0xFF9E9E9E,
        estimated: amount,
        actual: actualSalaryOfWorkplace(month, k),
        hours: hoursByKey[k] ?? 0,
      ));
    });
    // シフトが無い登録勤務先も「実給料を手入力」できるよう含める（4月以前など）
    for (final w in workplaces) {
      if (out.any((e) => e.key == w.id)) continue;
      out.add((
        key: w.id,
        name: w.name,
        colorValue: w.colorValue,
        estimated: 0,
        actual: actualSalaryOfWorkplace(month, w.id),
        hours: 0,
      ));
    }
    out.sort((a, b) {
      final c = b.estimated.compareTo(a.estimated);
      return c != 0 ? c : a.name.compareTo(b.name);
    });
    return out;
  }

  // 月合計の実給料（勤務先別が入っていればその合計、無ければ旧・月合計）
  int? actualSalaryOf(DateTime month) {
    final byWp = _actualByWpTotal(month);
    if (byWp != null) return byWp;
    return actualSalaries[monthKey(month)];
  }

  // その月に勤務先別の実給料が1件でも入力されていれば合計を返す（なければ null）
  int? _actualByWpTotal(DateTime month) {
    final keys = aggregateByWorkplace(shiftsInMonth(month)).keys;
    int total = 0;
    bool any = false;
    for (final k in keys) {
      final v = actualSalariesByWp[workplaceSalaryKey(month, k)];
      if (v != null) {
        any = true;
        total += v;
      } else {
        // 実給料が未入力の勤務先は見込みで補完
        total += salaryByWorkplaceOf(month)[k] ?? 0;
      }
    }
    return any ? total : null;
  }

  // #3 勤務先別の実給料を設定
  int? actualSalaryOfWorkplace(DateTime month, String wpKey) =>
      actualSalariesByWp[workplaceSalaryKey(month, wpKey)];

  // 勤務先別の見込み給与（その月）
  Map<String, int> salaryByWorkplaceOf(DateTime month) =>
      aggregateByWorkplace(shiftsInMonth(month));

  int estimatedSalaryOfWorkplace(DateTime month, String wpKey) =>
      salaryByWorkplaceOf(month)[wpKey] ?? 0;

  // 勤務先別の手取り（実給料があればそれ、無ければ見込み）
  int takeHomeOfWorkplace(DateTime month, String wpKey) =>
      actualSalaryOfWorkplace(month, wpKey) ??
      estimatedSalaryOfWorkplace(month, wpKey);

  // 指定月の収入内訳（勤務先ごと。円グラフ用）。金額>0のみ・降順。
  List<({String label, int amount, int colorValue})> incomeBreakdownOf(DateTime month) {
    final monthShifts = shiftsInMonth(month);
    final agg = aggregateByWorkplace(monthShifts);
    // 勤務先マスタが見つからない場合はシフトの勤務先名を表示名に使う。
    final nameByKey = <String, String>{};
    final colorByKey = <String, int>{};
    for (final s in monthShifts) {
      final k = _shiftKey(s);
      final w = workplaceById(s.workplaceId);
      nameByKey[k] = w?.name ?? s.workplace;
      colorByKey[k] = w?.colorValue ?? 0xFF9E9E9E;
    }
    final out = <({String label, int amount, int colorValue})>[];
    agg.forEach((key, amount) {
      if (amount <= 0) return;
      out.add((
        label: nameByKey[key] ?? key.replaceFirst('name:', ''),
        amount: amount,
        colorValue: colorByKey[key] ?? 0xFF9E9E9E,
      ));
    });
    out.sort((a, b) => b.amount.compareTo(a.amount));
    return out;
  }

  // 💡 指定月・指定勤務先の収入明細（円グラフの収入詳細用）。シフト1件ごと。
  List<({String title, String subtitle, int amount})> incomeDetailOf(DateTime month, String label) {
    final out = <({String title, String subtitle, int amount})>[];
    for (final s in shiftsInMonth(month)) {
      final name = workplaceById(s.workplaceId)?.name ?? s.workplace;
      if (name != label) continue;
      final d = s.start;
      out.add((
        title: '${d.month}/${d.day}（${s.workHours.toStringAsFixed(1)}h）',
        subtitle:
            '${s.start.hour}:${s.start.minute.toString().padLeft(2, '0')}'
            '〜${s.end.hour}:${s.end.minute.toString().padLeft(2, '0')}',
        amount: s.earnings,
      ));
    }
    out.sort((a, b) {
      // 日付順（古い→新しい）
      return a.title.compareTo(b.title);
    });
    return out;
  }

  // 💡 扶養・社保の「壁」。学生/主婦バイトの働き方の目安。
  static const List<({int amount, String label})> incomeWalls = [
    (amount: 1030000, label: '103万（所得税）'),
    (amount: 1060000, label: '106万（社保・大企業）'),
    (amount: 1300000, label: '130万（社保扶養）'),
    (amount: 1500000, label: '150万（配偶者特別控除）'),
  ];

  // 指定年の年収に対する「次の壁」と残り金額。全部超えていれば nextWall=null。
  ({int income, ({int amount, String label})? nextWall, int remaining}) incomeWallStatus(int year) {
    final income = salaryOfYear(year);
    for (final w in incomeWalls) {
      if (income < w.amount) {
        return (income: income, nextWall: w, remaining: w.amount - income);
      }
    }
    return (income: income, nextWall: null, remaining: 0);
  }

  // 指定年の給与合計（年収・見込み）。交通費の月上限は月ごとに適用するため月単位で合算。
  int salaryOfYear(int year) {
    int total = 0;
    for (var m = 1; m <= 12; m++) {
      total += salaryOf(DateTime(year, m));
    }
    return total;
  }

  // #2 見込み年収（＝salaryOfYear のエイリアス）
  int estimatedSalaryOfYear(int year) => salaryOfYear(year);

  // #2 実年収（実給料を入力した月だけ合計。未入力の月は計上しない）
  int actualSalaryOfYear(int year) {
    int total = 0;
    for (var m = 1; m <= 12; m++) {
      final month = DateTime(year, m);
      // 勤務先別の実入力分のみ合計
      final keys = salaryByWorkplaceOf(month).keys;
      for (final k in keys) {
        final v = actualSalariesByWp[workplaceSalaryKey(month, k)];
        if (v != null) total += v;
      }
      // 旧・月合計の実給料も加算（勤務先別が無い場合）
      if (keys.every((k) => actualSalariesByWp[workplaceSalaryKey(month, k)] == null)) {
        final old = actualSalaries[monthKey(month)];
        if (old != null) total += old;
      }
    }
    return total;
  }

  // #2 実給料が1件でも入力されている年か
  bool hasActualSalaryInYear(int year) {
    for (var m = 1; m <= 12; m++) {
      final month = DateTime(year, m);
      if (actualSalaries[monthKey(month)] != null) return true;
      for (final k in salaryByWorkplaceOf(month).keys) {
        if (actualSalariesByWp[workplaceSalaryKey(month, k)] != null) return true;
      }
    }
    return false;
  }

  // 💡 給料日までのズレ（月）。勤務先の paydayMonthOffset の最頻値（無ければ翌月=1）。
  //   締日締め→給料日に入金、を予測へ反映するために使う。
  int get paydayOffsetMonths {
    if (workplaces.isEmpty) return 1;
    final counts = <int, int>{};
    for (final w in workplaces) {
      counts[w.paydayMonthOffset] = (counts[w.paydayMonthOffset] ?? 0) + 1;
    }
    return counts.entries.reduce((a, b) => a.value >= b.value ? a : b).key;
  }

  // その月の手取り（実給料があればそれ、無ければ給料見込み）
  int takeHomeOf(DateTime month) => actualSalaryOf(month) ?? salaryOf(month);

  // 指定月に「給料日として入金される」見込み額。＝給料日offsetぶん前の労働月の手取り。
  int incomeArrivingIn(DateTime payMonth) {
    final wm = DateTime(payMonth.year, payMonth.month - paydayOffsetMonths);
    return takeHomeOf(wm);
  }

  String _wpKeyOf(Workplace w) => w.id;

  // ────── 給料日ヘルパー ──────
  // 指定月(workMonth)の給料日を全勤務先分返す。#4 金額は勤務先ごとの手取り。
  List<({DateTime date, Workplace workplace, int amount})> paydaysInMonth(DateTime month) {
    final result = <({DateTime date, Workplace workplace, int amount})>[];
    for (final w in workplaces) {
      final payMonth = DateTime(month.year, month.month + w.paydayMonthOffset);
      final payDate = w.paydayIn(payMonth); // 土日祝は設定に応じて前後にズラす
      // #4 その勤務先・その労働月の手取りのみ（月総額ではない）
      final amount = takeHomeOfWorkplace(month, _wpKeyOf(w));
      if (amount > 0) result.add((date: payDate, workplace: w, amount: amount));
    }
    return result;
  }

  // 表示範囲（前後N月）の全給料日を返す。
  List<({DateTime date, Workplace workplace, int amount})> paydaysNear(DateTime center, {int before = 2, int ahead = 3}) {
    final result = <({DateTime date, Workplace workplace, int amount})>[];
    for (var dm = -before; dm <= ahead; dm++) {
      result.addAll(paydaysInMonth(DateTime(center.year, center.month + dm)));
    }
    return result;
  }

  // 指定日付の給料日エントリを返す（カレンダー表示用）。
  List<({Workplace workplace, int amount, DateTime date})> paydaysOnDay(DateTime date) {
    return paydaysNear(date).where((e) =>
      e.date.year == date.year && e.date.month == date.month && e.date.day == date.day
    ).toList();
  }

  // 💡 複数の日の給料日（カレンダーの印。表示している月の前後の日をまとめて）。
  //   1 日ずつ paydaysOnDay を呼ぶのと同じ結果（同じ前後の月から探す）で、月ごとの給料の計算を使い回す
  //   （paydaysOnDay は 1 日ごとに 6 か月分の給料を計算する）。キーはその日の 0 時
  Map<DateTime, List<({DateTime date, Workplace workplace, int amount})>> paydaysOnDays(Iterable<DateTime> days) {
    final byMonth = <DateTime, List<({DateTime date, Workplace workplace, int amount})>>{};
    final out = <DateTime, List<({DateTime date, Workplace workplace, int amount})>>{};
    for (final d in days) {
      final day = DateTime(d.year, d.month, d.day);
      out[day] = [
        for (var dm = -2; dm <= 3; dm++)
          for (final e in byMonth.putIfAbsent(
              DateTime(day.year, day.month + dm), () => paydaysInMonth(DateTime(day.year, day.month + dm))))
            if (e.date.year == day.year && e.date.month == day.month && e.date.day == day.day) e,
      ];
    }
    return out;
  }
}
