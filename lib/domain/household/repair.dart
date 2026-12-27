// 💡 自己修復（古いデータの形をいまの形にそろえる）。Phase 4-4 で AppState から移した（中身は以前のまま）。
//   起動時の読込と、取り込み（ドライブ・バックアップ）の両方で HouseholdSession.repairData からここを通す。
//   ⚠️ 以前は取り込み時にローンの紐づけしか直しておらず、古い端末が上げたデータは次の起動まで直らないまま計算されていた（B8）。
//   ・何度走らせても結果が同じ（2回目は何も変えず false を返す）
//   ・失った情報を推測で作らない（例: 消えた予定のIDは戻さない）
//   ・時計を読まない（ID は呼び出し側から受け取る）
//   ⚠️ 渡されたコレクションをその場で直す（中の 1 件は不変なので、直した 1 件と差し替える）。渡すのは「まだ正本でない写し」だけ
//     （読込・取り込みの新しい入れ物・取引の写し。HouseholdState の冒頭）。
import '../models/money.dart';
import '../models/shift.dart';
import '../models/workplace.dart';
import '../pending/draw_ids.dart';
import '../rules/billing_rules.dart';
import '../rules/date_keys.dart';
import '../rules/japanese_holidays.dart';
import 'keys.dart';

/// 自己修復で書き換える家計データ（写しのコレクションを渡す）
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
  final payments = target.payments;
  for (var i = 0; i < payments.length; i++) {
    if (payments[i].cardName == '三井住友') {
      payments[i] = payments[i].copyWith(cardName: '三井OLIVE');
      changed = true;
    }
  }
  final installments = target.installments;
  for (var i = 0; i < installments.length; i++) {
    if (installments[i].cardName == '三井住友') {
      installments[i] = installments[i].copyWith(cardName: '三井OLIVE');
      changed = true;
    }
    // 旧データ: startDate が無ければ名前内の日付 "(2026-03-11)" から復元
    if (installments[i].startDate == null) {
      final m = RegExp(r'(\d{4})-(\d{1,2})-(\d{1,2})').firstMatch(installments[i].name);
      if (m != null) {
        installments[i] = installments[i].copyWith(
            startDate: DateTime(int.parse(m.group(1)!), int.parse(m.group(2)!), int.parse(m.group(3)!)));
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

/// 分割払いと、そのもとの買い物の明細の対応。
/// 💡 分割払いは元の決済そのものなので、カード側にも残ると同じ買い物を 2 回計上してしまう（Gmail の再取得で復活する・
///   手で足した分割の通知があとから届く）。カード・金額・利用日が同じ明細を「もとの明細」とみなして外し、その ID を分割に書く。
/// ⚠️ 分割 1 件は買い物 1 つ。外すのは、カードの通知・Amazon の注文メールの種類ごとに 1 件だけ。以前は同じ明細を全部
///   外していたので、同じ日に同じ額の買い物が 2 つあると、片方を分割にしただけで、もう片方まで消えた（2026-12-24）
class InstallmentSources {
  /// [installments] に書き込む（取引・取り込みの写しを渡す）
  InstallmentSources(this._installments);
  final List<Installment> _installments;

  // 💡 手入力の買い物を分割にしたとき、同じ日・同じ額のメールの明細がもうあれば、それは別の買い物（両方を数えていた）。
  //   ⚠️ 控えないと、次の取り込みでその明細を分割のもとの買い物とみなして消す（2026-12-26。独立レビュー）
  static const _kOther = 'other:';

  /// 手入力の買い物 [p] を分割にするときの、もとの明細の控え（[payments]: いまの明細）
  static List<String> sourcesOf(Payment p, List<Payment> payments) => p.sourceId.isNotEmpty
      ? [p.sourceId]
      : [
          for (final o in payments)
            if (o.source.isPurchase && o.sourceId.isNotEmpty && o.cardName == p.cardName && o.amount == p.amount && dayKey(o.paymentDate) == dayKey(p.paymentDate))
              '$_kOther${o.sourceId}',
        ];

  /// 明細のメールの ID が [from] から [to] に変わった
  static void rename(List<Installment> installments, String from, String to) {
    for (var n = 0; n < installments.length; n++) {
      final ids = installments[n].sourceIds;
      if (!ids.contains('$_kOther$from')) continue;
      installments[n] = installments[n].copyWith(sourceIds: [for (final id in ids) id == '$_kOther$from' ? '$_kOther$to' : id]);
    }
  }

  /// この明細が、分割払いにした買い物そのものか（まだもとの明細が分からない分割があれば、その分割のものとして記録する）。
  /// ⚠️ 内容（カード・額・日）だけで決めるのは、買い物の明細だけ。引落確定・請求予定は、その分割とたまたま同じ額・同じ日の請求
  ///   （2026-12-26 まで消していて、確定の来た請求が見込みに戻った）。[converted]: 本人が分割にした明細と分かっている
  bool takes(String card, int amount, DateTime date, {required String sourceId, required PaymentSource source, bool converted = false}) {
    final sameContent = paymentDupKey(card, amount, date, source);
    final id = sourceId.isNotEmpty ? sourceId : sameContent;
    // 💡 メールの ID が無い以前の明細は「カード・額・時刻」で控えてある。同じメールが ID つきで届いても、その買い物
    if (_installments.any((i) => i.sourceIds.contains(id) || i.sourceIds.contains(sameContent))) return true;
    if (!source.isPurchase && !converted) return false;
    final at = _installments.indexWhere((i) =>
        i.cardName == card &&
        i.totalAmount == amount &&
        i.startDate != null &&
        dayKey(i.startDate!) == dayKey(date) &&
        !i.sourceIds.contains('$_kOther$id') &&
        !i.sourceIds.any((known) => !known.startsWith(_kOther) && isAmazonSourceId(known) == isAmazonSourceId(id)));
    if (at < 0) return false;
    final i = _installments[at];
    _installments[at] = i.copyWith(sourceIds: [...i.sourceIds, id]);
    return true;
  }
}

/// 分割払いへ移したはずの決済がカード側にも残っていたら取り除く（二重計上の自己修復）。消した件数を返す。
/// 💡 旧バージョンで変換した明細は sourceId の記録が無く復活しうるため、
///   起動時と取り込み時に既存の分割払いと突き合わせて掃除する。手動追加は対象外。
int cleanupInstallmentDuplicates(List<Payment> payments, List<Installment> installments) {
  if (installments.isEmpty) return 0;
  final before = payments.length;
  final sources = InstallmentSources(installments);
  payments.removeWhere((p) =>
      p.source != PaymentSource.manual &&
      sources.takes(p.cardName, p.amount, p.paymentDate, sourceId: p.sourceId, source: p.source));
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
    loans[loans.indexWhere((x) => identical(x, l))] = l.copyWith(bankBillingNames: [...l.bankBillingNames, name]);
    changed = true;
  }
  return changed;
}

/// 既存の手入力シフト（workplace文字列）から勤務先マスタを自動生成し、各シフトに workplaceId を紐付ける。
/// 変更があれば true。
/// ⚠️ 勤務先の ID を持つシフトからは作らない。以前は、勤務先を削除すると次の起動で同じ名前の勤務先が既定の設定（25 日払い・手当なし）で
///   作り直され、シフトは古い ID のままなので、中身の無い勤務先が残っていた。つながっていないシフトは、本人が勤務先を選ぶ
///   （IncomeCalc.unlinkedShifts・ShiftRepository.linkShifts）
bool migrateWorkplaces(
  Map<String, List<ShiftData>> shifts,
  List<Workplace> workplaces, {
  required List<int> palette,
  required String Function() newId,
}) {
  var changed = false;
  // 既存の勤務先名→id
  // 💡 同じ名前が勤務中と退職済みの両方にあれば、勤務中の方につなぐ
  final byName = <String, Workplace>{
    for (final w in workplaces)
      if (w.isRetired) w.name: w,
    for (final w in workplaces)
      if (!w.isRetired) w.name: w,
  };

  // シフトに登場する勤務先名と「最新シフトの時給」を集める
  final latestWageByName = <String, ({DateTime date, int wage})>{};
  shifts.forEach((dateKey, list) {
    final d = DateTime.tryParse(dateKey);
    for (final s in list) {
      if (s.workplaceId != null) continue;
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
      list[i] = s.copyWith(workplaceId: w.id);
      changed = true;
    }
  });

  return changed;
}
