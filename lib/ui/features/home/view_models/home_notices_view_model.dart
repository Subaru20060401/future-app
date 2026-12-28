// 💡 ホームの「確認待ち」と「今日・直近の予定」の ViewModel（Phase 5-6a）。
//   確認待ちは保存しない。開くたびに未処理の入出金などから組み立てる（PendingQueue.homeNotices。重要な順）。
//   開いただけでは残高を動かさない（反映・スキップの操作で解消する）。
// ⚠️ 行はモデル（Payment・Workplace）を持たず値を写す。操作に要る ID と表示の値だけ。
import 'package:flutter/foundation.dart' show immutable, listEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/providers.dart';
import '../../../../domain/models/money.dart' show DepositNotice;
import '../../../../domain/models/salary_receipt.dart';
import '../../../../domain/pending/pending.dart' show HomeNotice, HomeNoticeKind, kSmallDifference;
import '../../../../domain/rules/date_keys.dart' show monthDay;
import '../../../../money_format.dart';

export '../../../../domain/pending/pending.dart' show HomeNoticeKind;

/// 請求の月を判定できない銀行確定（どの月の請求か選んでもらう）
@immutable
class BankBillChoice {
  const BankBillChoice({
    required this.paymentId,
    required this.date,
    required this.cardName,
    required this.amount,
    required this.candidates,
  });

  final String paymentId;
  final DateTime date;
  final String cardName;
  final int amount;

  /// 選べる請求の月と、その月の請求なら設定上の引落日
  final List<({DateTime month, DateTime expectedDate})> candidates;

  @override
  bool operator ==(Object other) =>
      other is BankBillChoice &&
      other.paymentId == paymentId &&
      other.date == date &&
      other.cardName == cardName &&
      other.amount == amount &&
      listEquals(other.candidates, candidates);

  @override
  int get hashCode => Object.hash(paymentId, date, cardName, amount, Object.hashAll(candidates));
}

/// 確認待ちの 1 件
@immutable
class HomeNoticeRow {
  const HomeNoticeRow({
    required this.kind,
    required this.title,
    required this.detail,
    required this.amount,
    this.isOutgoing = false,
    this.draw,
    this.deposit,
    this.salary,
    this.salaryRecord,
    this.straySalary,
    this.bankBill,
  });

  final HomeNoticeKind kind;
  final String title;
  final String detail;
  final int? amount;

  /// 口座から出ていく額か（入金・戻す額なら false）
  final bool isOutgoing;

  // 操作に使う値（種類に応じてどれか 1 つ）
  // 💡 引き落とし・給料はダイアログ（balance_dialogs の PendingDraw・SalaryDue）と同じ形のレコード（形が同じなら同じ型）
  final ({String id, String label, int amount, DateTime date})? draw;
  final DepositNotice? deposit;
  final ({String workplaceId, String workplaceName, DateTime payMonth, DateTime payDate, int amount})? salary;
  final UnresolvedReceipt? salaryRecord; // 選択肢はダイアログを開くときに作る（BalanceActions）
  final SettledReceipt? straySalary;
  final BankBillChoice? bankBill;

  @override
  bool operator ==(Object other) =>
      other is HomeNoticeRow &&
      other.kind == kind &&
      other.title == title &&
      other.detail == detail &&
      other.amount == amount &&
      other.isOutgoing == isOutgoing &&
      other.draw == draw &&
      other.deposit?.sourceId == deposit?.sourceId &&
      other.deposit?.date == deposit?.date &&
      other.salary == salary &&
      other.salaryRecord == salaryRecord &&
      other.straySalary == straySalary &&
      other.bankBill == bankBill;

  @override
  int get hashCode =>
      Object.hash(kind, title, detail, amount, isOutgoing, draw, deposit?.sourceId, deposit?.date, salary, salaryRecord, straySalary, bankBill);
}

@immutable
class HomeNoticesState {
  const HomeNoticesState(this.rows);

  /// 重要な順（＝処理すべき順）
  final List<HomeNoticeRow> rows;

  @override
  bool operator ==(Object other) => other is HomeNoticesState && listEquals(other.rows, rows);

  @override
  int get hashCode => Object.hashAll(rows);
}

/// 行の見出し。💡 「引き落としの確認：」のような前置きは付けない（何の用事かは、下の一行・矢印の印・金額の符号で分かる。
///   付けると、狭い画面では前置きだけで一行が埋まり、肝心の名前が折り返す）
String _subjectOf(HomeNotice n) => switch (n.kind) {
      HomeNoticeKind.draw => n.draw!.label,
      HomeNoticeKind.difference || HomeNoticeKind.unsureDifference => switch (n.differences) {
          [final d] => d.draw?.label ?? d.overpaid!.label,
          final all => all.first.draw != null ? '確定との差額（${all.length}件）' : '多く引いた分（${all.length}件）',
        },
      HomeNoticeKind.salary => '${n.salary!.payday.workplace.name} の給料',
      HomeNoticeKind.plannedIncome => '${n.planned!.income.title.isEmpty ? '入金' : n.planned!.income.title}（予定の入金）',
      _ => n.title,
    };

// 確定との差額の、下の一行（式。金額の書き方は画面の側で決める）
String? _differenceDetailOf(HomeNotice n) => switch (n.differences) {
      [] => null,
      [final d] => '${monthDay(d.date)} の引き落とし・${differenceFormulaOf(d)}。${switch (d) {
          _ when d.overpaid != null => '残高に戻すか確かめてください',
          _ when d.isUnsure => '残高に入っているか確かめてください',
          _ => 'まだ残高に入っていない見込みです',
        }}',
      _ => '${yen(kSmallDifference)} 未満のものをまとめています',
    };

final homeNoticesProvider = Provider.autoDispose<HomeNoticesState>((ref) {
  final calc = ref.watch(householdCalcProvider);
  return HomeNoticesState([
    for (final n in calc.pending.homeNotices)
      HomeNoticeRow(
        kind: n.kind,
        title: _subjectOf(n),
        detail: _differenceDetailOf(n) ?? n.detail,
        amount: n.amount,
        isOutgoing: n.draw != null || n.differences.any((d) => d.draw != null),
        draw: n.draw,
        deposit: n.deposit,
        salary: n.salary == null
            ? null
            : (
                workplaceId: n.salary!.payday.workplace.id,
                workplaceName: n.salary!.payday.workplace.name,
                payMonth: n.salary!.payday.payMonth,
                payDate: n.salary!.payday.date,
                amount: n.salary!.amount,
              ),
        salaryRecord: n.salaryRecord?.record,
        straySalary: n.straySalary?.receipt,
        bankBill: n.bankRecord == null
            ? null
            : BankBillChoice(
                paymentId: n.bankRecord!.id,
                date: n.bankRecord!.paymentDate,
                cardName: n.bankRecord!.cardName,
                amount: n.bankRecord!.amount,
                candidates: calc.billing.billMonthCandidatesOf(n.bankRecord!),
              ),
      ),
  ]);
});

// ───── 今日・直近の予定 ─────

/// 予定の 1 件（承認済みのシフトと予定だけ。時刻順）
typedef ScheduleItem = ({DateTime start, DateTime? end, String title, bool isShift, bool allDay});

@immutable
class UpcomingScheduleState {
  const UpcomingScheduleState({required this.items, required this.today});

  /// 今日から 3 日以内
  final List<ScheduleItem> items;

  /// 今日（日付だけ。「今日」「明日」の表示と、追加の日付の初期値）
  final DateTime today;

  @override
  bool operator ==(Object other) =>
      other is UpcomingScheduleState && listEquals(other.items, items) && other.today == today;

  @override
  int get hashCode => Object.hash(Object.hashAll(items), today);
}

final upcomingScheduleProvider = Provider.autoDispose<UpcomingScheduleState>((ref) {
  final calc = ref.watch(householdCalcProvider);
  final now = calc.now;
  return UpcomingScheduleState(items: calc.upcomingSchedule(), today: DateTime(now.year, now.month, now.day));
});
