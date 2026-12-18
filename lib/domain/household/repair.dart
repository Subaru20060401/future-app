// 💡 自己修復（古いデータの形をいまの形にそろえる）。Phase 4-4 で AppState から移した（中身は以前のまま）。
//   起動時の読込と、取り込み（ドライブ・バックアップ）の両方で AppState.repairData からここを通す。
//   ⚠️ 以前は取り込み時にローンの紐づけしか直しておらず、古い端末が上げたデータは次の起動まで直らないまま計算されていた（B8）。
//   ・何度走らせても結果が同じ（2回目は何も変えず false を返す）
//   ・失った情報を推測で作らない（例: 消えた予定のIDは戻さない）
//   ・時計を読まない（ID は呼び出し側から受け取る）
//   ⚠️ いまはモデルが変更可能なので、渡されたコレクションをその場で直す。Phase 4-7（不変のモデル）で新しい値を返す形にする。
import '../models/money.dart';
import '../models/shift.dart';
import '../models/workplace.dart';
import '../pending/draw_ids.dart';
import '../rules/billing_rules.dart';
import '../rules/date_keys.dart';
import '../rules/japanese_holidays.dart';

/// 自己修復で書き換える家計データ（AppState が持っている実物を渡す）
class RepairTarget {
  RepairTarget({
    required this.shifts,
    required this.workplaces,
    required this.payments,
    required this.installments,
    required this.loans,
    required this.plannedExpenses,
    required this.handledDrawIds,
    required this.paidPlannedExpenseKeys,
  });
  final Map<String, List<ShiftData>> shifts;
  final List<Workplace> workplaces;
  final List<Payment> payments;
  final List<Installment> installments;
  final List<Loan> loans;
  final List<PlannedExpense> plannedExpenses;
  final Set<String> handledDrawIds;
  final Set<String> paidPlannedExpenseKeys;
}

/// 全部の自己修復。何か直したら true（呼び出し側が保存する）。
/// [billing] は [target] と同じ実物を見ている読み取り口（ローンの紐づけで、直した結果をすぐ読む）。
/// [workplacePalette]: 自動で作る勤務先の色（ARGB）。[newWorkplaceId]: 勤務先の ID の採番。
bool repairHousehold(
  RepairTarget target, {
  required BillingRules billing,
  required List<int> workplacePalette,
  required String Function() newWorkplaceId,
}) {
  // 💡 「三井住友」は「三井OLIVE」に統合
  var changed = false;
  for (final p in target.payments) {
    if (p.cardName == '三井住友') {
      p.cardName = '三井OLIVE';
      changed = true;
    }
  }
  for (final i in target.installments) {
    if (i.cardName == '三井住友') {
      i.cardName = '三井OLIVE';
      changed = true;
    }
    // 旧データ: startDate が無ければ名前内の日付 "(2026-03-11)" から復元
    if (i.startDate == null) {
      final m = RegExp(r'(\d{4})-(\d{1,2})-(\d{1,2})').firstMatch(i.name);
      if (m != null) {
        i.startDate =
            DateTime(int.parse(m.group(1)!), int.parse(m.group(2)!), int.parse(m.group(3)!));
        changed = true;
      }
    }
  }
  if (migrateWorkplaces(target.shifts, target.workplaces,
      palette: workplacePalette, newId: newWorkplaceId)) {
    changed = true;
  }
  // 分割へ移した決済がカード側に残っていたら掃除（旧バージョンの取りこぼしを自己修復）
  if (cleanupInstallmentDuplicates(target.payments, target.installments) > 0) changed = true;
  if (repairLoanBillingLinks(target.payments, target.loans, billing: billing)) changed = true;
  if (markHandledPlannedExpensesPaid(target.handledDrawIds, target.paidPlannedExpenseKeys, target.plannedExpenses)) {
    changed = true;
  }
  return changed;
}

/// 処理済みにした予定支出の確認待ちに、払い済みの印を付ける。変えたら true。
/// ⚠️ 2026-12-18 まで「まとめて確認」は処理済みの印だけを付け、払い済みを付けていなかった。予想は予定支出を払い済みの印で
///   外すので、確認待ちからは消えたのに予想からは引かれ続けていた。ほかの処理（引く・確認した・払った）は両方を付ける。
/// 💡 処理済みの記録から決まる（推測で作らない）。消した予定支出のぶんは付けない（削除で払い済みの記録も消しているため）。
bool markHandledPlannedExpensesPaid(
    Set<String> handledDrawIds, Set<String> paidPlannedExpenseKeys, List<PlannedExpense> plannedExpenses) {
  final ids = {for (final e in plannedExpenses) e.id};
  var changed = false;
  for (final drawId in handledDrawIds) {
    final key = plannedKeyOfDrawId(drawId);
    if (key == null) continue;
    if (!ids.contains(key.substring(0, key.lastIndexOf('|')))) continue;
    if (paidPlannedExpenseKeys.add(key)) changed = true;
  }
  return changed;
}

/// すでに分割払いへ登録済みの決済と一致するか（カード・金額・利用日が同じ）。
/// 💡 分割に移した明細がGmail再取得で復活して二重計上になるのを防ぐ。
///   ＝分割払いは元の決済そのものなので、カード側にも残ると同じ買い物を2回計上してしまう。
bool matchesInstallment(Iterable<Installment> installments, String card, int amount, DateTime date) {
  return installments.any((i) =>
      i.cardName == card &&
      i.totalAmount == amount &&
      i.startDate != null &&
      dayKey(i.startDate!) == dayKey(date));
}

/// 分割払いへ移したはずの決済がカード側にも残っていたら取り除く（二重計上の自己修復）。消した件数を返す。
/// 💡 旧バージョンで変換した明細は sourceId の記録が無く復活しうるため、
///   起動時と取り込み時に既存の分割払いと突き合わせて掃除する。手動追加は対象外。
int cleanupInstallmentDuplicates(List<Payment> payments, List<Installment> installments) {
  if (installments.isEmpty) return 0;
  final before = payments.length;
  payments.removeWhere((p) =>
      p.source != PaymentSource.manual &&
      matchesInstallment(installments, p.cardName, p.amount, p.paymentDate));
  return before - payments.length;
}

/// 銀行確定の行をローンに紐づける。何か紐づけたら true。
/// 💡 既存の行も起動時・取り込み時に照合する。銀行の行は消さず正本として残す。
///   自動紐づけは名前が一致する場合か、表記が既知のジャックスに限定する。
///   同社のローンが複数ある場合や、金額・予定日が合わない場合は選んでもらう。
bool repairLoanBillingLinks(List<Payment> payments, List<Loan> loans, {required BillingRules billing}) {
  var changed = false;
  for (final p in payments) {
    if (p.source != PaymentSource.bank || p.infoOnly) continue;
    if (billing.loanForBankBillingName(p.cardName) != null) continue;
    final name = billing.resolveCardName(p.cardName);
    if (billing.cardPaymentDays.containsKey(name)) continue;
    final key = BillingRules.billingNameKey(name);
    if (key.isEmpty) continue;
    final candidates = loans.where((l) {
      final lk = BillingRules.billingNameKey(l.name);
      return l.isFromAccount && (lk == key ||
          (key == 'jaccs' && lk.contains('jaccs')));
    }).toList();
    if (candidates.length != 1) continue;
    final l = candidates.single;
    if (!l.autoLinkBankBills) continue;
    final payMonth = DateTime(p.paymentDate.year, p.paymentDate.month);
    final useMonth = DateTime(payMonth.year, payMonth.month - 1);
    final last = DateTime(payMonth.year, payMonth.month + 1, 0).day;
    final expectedDate = nextBusinessDay(DateTime(payMonth.year, payMonth.month,
        l.payDay.clamp(1, last)));
    final actualDate = DateTime(p.paymentDate.year, p.paymentDate.month, p.paymentDate.day);
    final repaymentMatches = expectedDate == actualDate &&
        l.amountIn(useMonth) > 0 && l.amountIn(useMonth) == p.amount;
    final downMatches = l.hasDownPayment && l.isDownPaymentFromAccount &&
        nextBusinessDay(l.downPaymentDate!) == actualDate && l.downPayment == p.amount;
    if (!repaymentMatches && !downMatches) continue;
    l.bankBillingNames.add(name);
    changed = true;
  }
  return changed;
}

/// 既存の手入力シフト（workplace文字列）から勤務先マスタを自動生成し、各シフトに workplaceId を紐付ける。
/// 変更があれば true。
bool migrateWorkplaces(
  Map<String, List<ShiftData>> shifts,
  List<Workplace> workplaces, {
  required List<int> palette,
  required String Function() newId,
}) {
  var changed = false;
  // 既存の勤務先名→id
  final byName = <String, Workplace>{for (final w in workplaces) w.name: w};

  // シフトに登場する勤務先名と「最新シフトの時給」を集める
  final latestWageByName = <String, ({DateTime date, int wage})>{};
  shifts.forEach((dateKey, list) {
    final d = DateTime.tryParse(dateKey);
    for (final s in list) {
      final name = s.workplace.trim();
      if (name.isEmpty) continue;
      if (d != null) {
        final cur = latestWageByName[name];
        if (cur == null || d.isAfter(cur.date)) {
          latestWageByName[name] = (date: d, wage: s.hourlyWage);
        }
      }
      latestWageByName.putIfAbsent(name, () => (date: DateTime(2000), wage: s.hourlyWage));
    }
  });

  // 未登録の勤務先を生成
  for (final entry in latestWageByName.entries) {
    if (byName.containsKey(entry.key)) continue;
    final w = Workplace(
      id: newId(),
      name: entry.key,
      colorValue: palette[workplaces.length % palette.length],
      wagePeriods: [WagePeriod(hourlyWage: entry.value.wage)],
    );
    workplaces.add(w);
    byName[entry.key] = w;
    changed = true;
  }

  // シフトに workplaceId を紐付け（未設定のものだけ）
  shifts.forEach((dateKey, list) {
    for (var i = 0; i < list.length; i++) {
      final s = list[i];
      if (s.workplaceId != null) continue;
      final w = byName[s.workplace.trim()];
      if (w == null) continue;
      // ⚠️ ID と予定のIDを引き継ぐ。以前は作り直しで新しいIDになり、予定IDも消えていた
      //   （カレンダーに同じ予定が二重にでき、メールの予定提案との対応も外れる＝B2）。
      list[i] = ShiftData(
        id: s.id,
        legacyId: s.legacyId,
        calendarEventId: s.calendarEventId,
        workplace: s.workplace,
        workplaceId: w.id,
        hourlyWage: s.hourlyWage,
        start: s.start,
        end: s.end,
        breakMinutes: s.breakMinutes,
        transportPerDay: s.transportPerDay,
        transportMonthlyCap: s.transportMonthlyCap,
        nightMultiplier: s.nightMultiplier,
        overtimeMultiplier: s.overtimeMultiplier,
        holidayMultiplier: s.holidayMultiplier,
      );
      changed = true;
    }
  });

  return changed;
}
