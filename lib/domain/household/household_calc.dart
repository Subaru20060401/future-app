// 💡 家計データ（HouseholdData）と「今」から、計算のクラスを組み立てる入口。
//   ViewModel（householdCalcProvider）はこれを通して計算を呼ぶ。中の計算は必要になったときに 1 回だけ作る。
import '../expense/bill_differences.dart';
import '../expense/card_bills.dart';
import '../expense/expense.dart';
import '../forecast/forecast_engine.dart';
import '../income/income.dart';
import '../models/models.dart';
import '../pending/pending.dart';
import '../rules/billing_rules.dart';
import '../rules/date_keys.dart';
import 'household_data.dart';

class HouseholdCalc with HouseholdView {
  HouseholdCalc(this.data, this.now);

  @override
  final HouseholdData data;
  final DateTime now;

  late final BillingRules billing = BillingRules(data);
  late final IncomeCalc income = IncomeCalc(data);
  late final ExpenseCalc expense = ExpenseCalc(data, now, billing);
  late final CardBills bills = CardBills(data, now, billing, expense);
  late final BillDifferences differences = BillDifferences(data, bills);
  late final ForecastEngine forecast =
      ForecastEngine(data, now, billing: billing, income: income, expense: expense, bills: bills, differences: differences);
  late final PendingQueue pending =
      PendingQueue(data, now, billing: billing, income: income, expense: expense, bills: bills, differences: differences, forecast: forecast);

  // ───── 年間集計（過去データの振り返り・年収計算用）─────
  // データが存在する年の一覧（新しい順）
  List<int> get dataYears {
    final years = <int>{};
    for (final k in shifts.keys) {
      final y = int.tryParse(k.split('-').first);
      if (y != null) years.add(y);
    }
    for (final p in payments) {
      years.add(p.paymentDate.year);
    }
    final list = years.toList()..sort((a, b) => b.compareTo(a));
    return list;
  }

  // 直近 months か月の月次推移（収入＝給料見込み・支出＝支出内訳合計）。古い順。
  List<({DateTime month, int income, int expense})> monthlyTrend(int months) {
    final out = <({DateTime month, int income, int expense})>[];
    for (var i = months - 1; i >= 0; i--) {
      final m = DateTime(now.year, now.month - i);
      final salary = income.salaryOf(m);
      final spent = expense.expenseBreakdownOf(m).fold(0, (s, e) => s + e.amount);
      out.add((month: m, income: salary, expense: spent));
    }
    return out;
  }

  // ───── 入出金の一覧（Phase 4-8 で AppState から移した）─────
  // 💡 入出金の履歴に並べるものを1本化する。
  //   デビットは口座から即時に出ていくお金なのに、残高そのものを書き換えない
  //   （予想の起点で差し引く方式）ため、履歴に出てこなかった。
  // ⚠️ デビットを BalanceEntry として保存してはいけない。
  //   Gmailの取り込みは「自動明細の作り直し」なので、明細が変わったときに
  //   履歴だけが残ってズレる。表示のたびに明細から作ること。
  List<LedgerRow> balanceLedger() {
    final out = <LedgerRow>[
      for (final e in balanceHistory)
        LedgerRow(
          at: e.at,
          label: e.label,
          amount: e.amount,
          isDeposit: e.kind == BalanceEntryKind.deposit,
          entry: e,
          balanceAfter: e.balanceAfter,
        ),
      for (final p in payments)
        if (billing.isDebitCard(p.cardName) && !p.infoOnly)
          LedgerRow(
            at: p.paymentDate,
            label: p.note.isEmpty ? p.cardName : '${p.cardName}（${p.note}）',
            amount: p.amount,
            isDeposit: false,
          ),
    ];
    out.sort((a, b) => b.at.compareTo(a.at)); // 新しい順
    return out;
  }

  // ───── カード名の確認（Phase 4-8 で AppState から移した）─────
  // 💡 設定に登録されていないカード名で入っている明細（＝割れている候補）。
  List<({String name, int count})> get unregisteredCardNames {
    final counts = <String, int>{};
    for (final p in payments) {
      final n = p.cardName.trim();
      if (n.isEmpty || n == BillingRules.kOtherCard) continue;
      if (cardPaymentDays.containsKey(n)) continue;
      if (billing.loanForBankBillingName(n) != null) continue;
      counts[n] = (counts[n] ?? 0) + 1;
    }
    final out = [for (final e in counts.entries) (name: e.key, count: e.value)];
    out.sort((a, b) => b.count.compareTo(a.count));
    return out;
  }

  // ───── シフト・予定（Phase 4-8 で AppState から移した）─────
  // 💡 ホームに出す「今日・直近の予定」（シフトと予定をまとめて時刻順）。
  //   終わったものは出さない。終日の予定はその日の先頭に置く。
  List<({DateTime start, DateTime? end, String title, bool isShift, bool allDay})>
      upcomingSchedule({int days = 3, DateTime? from}) {
    final now = from ?? this.now;
    final today = DateTime(now.year, now.month, now.day);
    final out = <({DateTime start, DateTime? end, String title, bool isShift, bool allDay})>[];
    for (var i = 0; i < days; i++) {
      final day = today.add(Duration(days: i));
      final key = dayKey(day);
      for (final s in shifts[key] ?? const <ShiftData>[]) {
        if (s.end.isBefore(now)) continue;
        out.add((start: s.start, end: s.end, title: s.workplace, isShift: true, allDay: false));
      }
      for (final e in events[key] ?? const <EventData>[]) {
        final start = e.allDay || e.start == null ? day : e.start!;
        final end = e.end;
        if (!e.allDay && end != null && end.isBefore(now)) continue;
        out.add((start: start, end: e.allDay ? null : end, title: e.title, isShift: false, allDay: e.allDay));
      }
    }
    out.sort((a, b) => a.start.compareTo(b.start));
    return out;
  }

  /// [workplaceId] の、今日より後のシフトの件数
  int shiftsAfterToday(String workplaceId) {
    final today = dayKey(now);
    return shifts.entries
        .where((e) => e.key.compareTo(today) > 0)
        .fold(0, (n, e) => n + e.value.where((s) => s.workplaceId == workplaceId).length);
  }

  // 💡 過去のシフトから定型（勤務先＋時刻＋休憩）を新しい順に重複なく抽出。
  //   「履歴から追加」でワンタップ再入力するために使う。
  List<({String? workplaceId, String workplace, int hourlyWage, int startHour, int startMinute, int endHour, int endMinute, int breakMinutes})>
      recentShiftTemplates({int limit = 8}) {
    // 日付キー新しい順に走査
    final keys = shifts.keys.toList()..sort((a, b) => b.compareTo(a));
    final seen = <String>{};
    final out = <({String? workplaceId, String workplace, int hourlyWage, int startHour, int startMinute, int endHour, int endMinute, int breakMinutes})>[];
    final retired = {
      for (final w in workplaces)
        if (w.isRetired) w.id,
    };
    for (final k in keys) {
      for (final s in shifts[k]!) {
        if (retired.contains(s.workplaceId)) continue; // 退職済みの勤務先は、新しいシフトの候補に出さない
        final sig = '${s.workplaceId ?? s.workplace}|${s.start.hour}:${s.start.minute}'
            '|${s.end.hour}:${s.end.minute}|${s.breakMinutes}';
        if (!seen.add(sig)) continue;
        out.add((
          workplaceId: s.workplaceId,
          workplace: s.workplace,
          hourlyWage: s.hourlyWage,
          startHour: s.start.hour,
          startMinute: s.start.minute,
          endHour: s.end.hour,
          endMinute: s.end.minute,
          breakMinutes: s.breakMinutes,
        ));
        if (out.length >= limit) return out;
      }
    }
    return out;
  }
}
