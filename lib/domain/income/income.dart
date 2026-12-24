// 💡 収入の計算（シフトの給料・実給料・給料日・予定入金・PayPay の出金）。残高のゲートは使わない（予想は ForecastEngine）。
import '../household/household_data.dart';
import '../household/keys.dart';
import '../models/models.dart';
import '../rules/date_keys.dart';
import 'paydays.dart';

export 'paydays.dart';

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

  /// 受け取り済みの記録がある（受け取った・残高に入っていると確かめた・決められない以前の記録の候補）
  bool hasReceipt(Payday p) => salaryReceipts.any((r) => r.covers(p.workplace.id, p.payMonth, p.date));

  /// もう受け取った給料か（記録があるか、初期移行で受け取り済みとみなす月まで。その月は入金日で比べる）
  bool isReceived(Payday p) {
    final through = salaryPaidThroughMonth;
    return (through != null && !DateTime(p.date.year, p.date.month).isAfter(DateTime(through.year, through.month))) ||
        hasReceipt(p);
  }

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
      // 💡 退職した後の月は、シフトも実給料も無い勤務先を出さない（合計は変わらない）
      if (w.retiredOn case final on?
          when month.isAfter(DateTime(on.year, on.month)) && actualSalaryOfWorkplace(month, w.id) == null) {
        continue;
      }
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
    final rows = [
      for (final s in shiftsInMonth(month))
        if ((workplaceById(s.workplaceId)?.name ?? s.workplace) == label) s,
    ]..sort((a, b) => a.start.compareTo(b.start)); // 日付順（古い→新しい）
    for (final s in rows) {
      final d = s.start;
      out.add((
        title: '${d.month}/${d.day}（${s.workHours.toStringAsFixed(1)}h）',
        subtitle:
            '${s.start.hour}:${s.start.minute.toString().padLeft(2, '0')}'
            '〜${s.end.hour}:${s.end.minute.toString().padLeft(2, '0')}',
        amount: s.earnings,
      ));
    }
    // 💡 交通費の月の上限は、月でまとめたときに効く。1 件ずつ足しても内訳の額にならないので、その差を行にする
    final over = aggregateByWorkplace(rows).values.fold<int>(0, (s, v) => s + v) - out.fold<int>(0, (s, e) => s + e.amount);
    if (over != 0) out.add((title: '交通費の上限を超えた分', subtitle: '勤務先の設定の月の上限', amount: over));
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

  // ────── 給料日（lib/domain/income/paydays.dart。勤務月・支払月・入金日を分ける）──────

  /// その給料日の手取り（勤務月の実給料、無ければ見込み）。#4 勤務先ごとの額（月の総額ではない）
  int amountOf(Payday p) => takeHomeOfWorkplace(p.workMonth, p.workplace.id);

  /// 勤務月 [month] の給料の給料日を、全勤務先分（手取りが 0 円の勤務先は出さない）
  List<SalaryOnPayday> paydaysInMonth(DateTime month) => [
        for (final w in workplaces)
          if (paydayOf(w, payMonthOfWork(w, month)) case final p)
            if (amountOf(p) case final amount when amount > 0) _onPayday(p, amount),
      ];

  /// 入金日が [from]〜[to]（両端の日を含む）の給料日を、全勤務先分。入金日の順、同じ日は勤務月の古い順・勤務先の並び順
  List<SalaryOnPayday> paydaysWithin(DateTime from, DateTime to) {
    final all = [
      for (final w in workplaces)
        for (final p in paydaysBetween(w, from, to))
          if (amountOf(p) case final amount when amount > 0) _onPayday(p, amount),
    ];
    final order = {for (var i = 0; i < all.length; i++) all[i]: i};
    return all
      ..sort((a, b) {
        final byDate = a.date.compareTo(b.date);
        if (byDate != 0) return byDate;
        final byWork = a.workMonth.compareTo(b.workMonth);
        return byWork != 0 ? byWork : order[a]!.compareTo(order[b]!);
      });
  }

  /// [w] の、まだ受け取っていない給料（給料日が [now] の 62 日前〜翌々月末。給料日の順）
  List<({Payday payday, int amount})> unpaidSalariesOf(Workplace w, DateTime now) => [
        for (final p in paydaysBetween(
            w, DateTime(now.year, now.month, now.day - kReceiptWindowDays), DateTime(now.year, now.month + 3, 0)))
          if (!isReceived(p))
            if (amountOf(p) case final amount when amount > 0) (payday: p, amount: amount),
      ];

  static SalaryOnPayday _onPayday(Payday p, int amount) =>
      (date: p.date, workplace: p.workplace, amount: amount, workMonth: p.workMonth);

  // ────── 入金した日から、どの給料かを選ぶ（入金のお知らせ・手入力の入金） ──────
  // ⚠️ 入金した日の月の給料だ、と決めつけない（12/24 の給料を 1/4 に入れると、1/25 の分になっていた）。

  /// [date] に入金した給料の候補: 入金日が [date] の 62 日前〜10 日先で、まだ受け取っていないもの（勤務先の並び順・古い順）。
  /// 💡 手取りの見込みが 0 円の給料日は、[date] の近く（前後 3 日）か、その勤務先にほかの候補が無いときだけ出す
  ///   （シフトを入れていない勤務先の給料も記録できるように）。退職済みの勤務先は、見込みのある給料だけ
  List<SalaryCandidate> salariesForDeposit(DateTime date) {
    final from = DateTime(date.year, date.month, date.day - kReceiptWindowDays);
    final to = DateTime(date.year, date.month, date.day + 10);
    return [
      for (final w in workplaces)
        if ([
          for (final p in paydaysBetween(w, from, to))
            if (!isReceived(p)) (payday: p, amount: amountOf(p), near: daysApart(p.date, date) <= kPaydayTolerance),
        ] case final all)
          if (all.where((c) => c.amount > 0 || (c.near && !w.isRetired)).toList() case final likely)
            ...likely.isEmpty && !w.isRetired ? all : likely,
    ];
  }

  /// 初めに選んでおく候補: 1 つだけならそれ。いくつもあれば、[near]（入金した日の近く）が 1 つだけのときのそれ。
  /// 決められなければ null（本人に選んでもらう）
  static SalaryCandidate? likeliest(List<SalaryCandidate> candidates) {
    final near = candidates.where((c) => c.near);
    return candidates.length == 1 ? candidates.single : (near.length == 1 ? near.single : null);
  }

  /// 候補に無い給料（本人が勤務月を選ぶ）: [date] の 12 か月前〜2 か月先の支払月で、受け取った記録の無いもの。新しい順
  /// 💡 初期移行で受け取り済みとみなす月も出す（記録を後から入れられる。以前と同じ）
  List<SalaryCandidate> otherSalariesFor(DateTime date) {
    final listed = {for (final c in salariesForDeposit(date)) c.payday};
    return [
      for (final w in workplaces)
        for (var m = 2; m >= -12; m--)
          if (paydayOf(w, DateTime(date.year, date.month + m)) case final p when !hasReceipt(p) && !listed.contains(p))
            (payday: p, amount: amountOf(p), near: false),
    ];
  }

  // ────── 勤務先とつながっていないシフト（以前の版で勤務先を削除したもの） ──────

  /// 勤務先の ID を持つのに、その勤務先がもう無いシフトを、ID ごとにまとめたもの（新しい順）。
  /// ⚠️ 給料日が分からないので、このシフトの給料は残高の予想・確認待ちに入らない。どの勤務先かは本人に選んでもらう（推測しない）
  List<UnlinkedShifts> get unlinkedShifts {
    final known = {for (final w in workplaces) w.id};
    final byId = <String, List<ShiftData>>{};
    for (final s in shifts.values.expand((e) => e)) {
      if (s.workplaceId case final id? when !known.contains(id)) (byId[id] ??= []).add(s);
    }
    return [
      for (final MapEntry(:key, :value) in byId.entries)
        if (value..sort((a, b) => a.start.compareTo(b.start)) case final sorted)
          (missingId: key, name: sorted.last.workplace, count: sorted.length, first: sorted.first.start, last: sorted.last.start),
    ]..sort((a, b) => b.last.compareTo(a.last));
  }

  /// 入金日が [date] の給料（カレンダーで選んだ日）
  List<SalaryOnPayday> paydaysOnDay(DateTime date) => paydaysWithin(date, date);

  /// 💡 複数の日の給料日（カレンダーの印。表示している月の前後の日をまとめて）。
  ///   1 日ずつ paydaysOnDay を呼ぶのと同じ結果で、月ごとの給料の計算を使い回す。キーはその日の 0 時
  Map<DateTime, List<SalaryOnPayday>> paydaysOnDays(Iterable<DateTime> days) {
    final out = {for (final d in days) DateTime(d.year, d.month, d.day): <SalaryOnPayday>[]};
    if (out.isEmpty) return out;
    final sorted = out.keys.toList()..sort();
    for (final e in paydaysWithin(sorted.first, sorted.last)) {
      out[e.date]?.add(e);
    }
    return out;
  }
}

/// 勤務先がもう無いシフトのまとまり（[missingId]: シフトが覚えている勤務先の ID、[name]: 最後のシフトに書かれた名前）
typedef UnlinkedShifts = ({String missingId, String name, int count, DateTime first, DateTime last});

/// 入金した給料の候補（[near]: 給料日が入金した日の前後 3 日）
typedef SalaryCandidate = ({Payday payday, int amount, bool near});

/// 給料日と、その日に入る手取り
typedef SalaryOnPayday = ({DateTime date, Workplace workplace, int amount, DateTime workMonth});
