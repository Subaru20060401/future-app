// 💡 口座の入金・引き落とし・給料の確認の ViewModel（Phase 5-5c）。
//   ・入金のお知らせ（メールに金額が無い）・手入力の入金・確認待ちの引き落とし・給料の入金確認のダイアログが使う
//   ・ホームの確認待ち・「口座から引き落とし」のシートから開く。ダイアログは続けて開くこと
//     （入金の前に引き落としを 1 件ずつ確かめる）があるので、操作は 1 つの窓口（BalanceActions）にまとめた
// ⚠️ 判定（二重に引かない・処理済みなら何もしない）は BalanceRepository の取引の中。ここは入力を読み、呼ぶだけ。
// ⚠️ 「入力した残高に含まれているか」は推定（drawReflectionOf）。断定する言葉にしない。
import 'package:flutter/foundation.dart' show immutable, listEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/providers.dart';
import '../../../../domain/household/household_calc.dart';
import '../../../../domain/models/money.dart' show DepositNotice;
import '../../../../domain/pending/pending.dart' show DrawReflection;
import '../../../../domain/repositories/balance_repository.dart';

export '../../../../domain/pending/pending.dart' show DrawReflection;

/// 確認待ちの引き落とし（予想と同じ日付・金額の規則）
typedef PendingDraw = ({String id, String label, int amount, DateTime date});

/// 給料日が過ぎて、まだ受け取っていない給料
typedef SalaryDue = ({String workplaceId, String workplaceName, DateTime payDate, int amount});

/// 入金の選択肢に出す勤務先
@immutable
class DepositWorkplace {
  const DepositWorkplace({required this.id, required this.name, required this.colorValue, required this.recommended});

  final String id;
  final String name;
  final int colorValue;

  /// 給料日が入金日に近い（「推奨」の印）
  final bool recommended;

  @override
  bool operator ==(Object other) =>
      other is DepositWorkplace &&
      other.id == id &&
      other.name == name &&
      other.colorValue == colorValue &&
      other.recommended == recommended;

  @override
  int get hashCode => Object.hash(id, name, colorValue, recommended);
}

/// 入金のお知らせのダイアログを開いたときの初期値
@immutable
class DepositSetup {
  const DepositSetup({
    required this.workplaces,
    required this.transfer,
    required this.initialWorkplaceId,
    required this.initialAmountText,
  });

  /// まだ受け取っていない勤務先（入金済みは出さない）
  final List<DepositWorkplace> workplaces;

  /// PayPay の出金の着金と見られるとき、その出金
  final ({String id, int amount, DateTime acceptedAt})? transfer;

  /// 初めに選んでおく勤務先（給料日が入金日に最も近い未入金の勤務先。出金のときは選ばない）
  final String? initialWorkplaceId;

  /// 金額欄の初期値（出金の額・見込みの手取り。どちらも無ければ空）
  final String initialAmountText;
}

/// 「入力した残高に含まれているか」の説明。⚠️ 「反映済み」とは言わない（前後関係からの推定）
String drawReflectionTextOf(DrawReflection r, DateTime? enteredAt) {
  final when = enteredAt == null ? '' : '${enteredAt.month}/${enteredAt.day} に入力した';
  return switch (r) {
    DrawReflection.maybeIncluded => '$when残高に、この引き落としが含まれている可能性があります。通帳やアプリの残高と比べてください',
    DrawReflection.likelyNotIncluded => '$when残高より後の引き落としです。まだ残高に入っていない見込みです',
    DrawReflection.unknown => enteredAt == null
        ? '残高を入力した記録が無いため、残高に入っているか分かりません'
        : '残高を入力した日と同じ日の引き落としです。入力の前か後か分かりません',
  };
}

/// 引き落としのシートの 1 行
@immutable
class PendingDrawLine {
  const PendingDrawLine({required this.draw, required this.reflection, required this.reflectionText});

  final PendingDraw draw;
  final DrawReflection reflection;
  final String reflectionText;

  @override
  bool operator ==(Object other) =>
      other is PendingDrawLine &&
      other.draw == draw &&
      other.reflection == reflection &&
      other.reflectionText == reflectionText;

  @override
  int get hashCode => Object.hash(draw, reflection, reflectionText);
}

/// 「口座から引き落とし」のシートの状態
@immutable
class DrawSheetState {
  const DrawSheetState({required this.balance, required this.lines});

  /// いまの残高（口座）
  final int balance;

  /// 確認待ちの引き落とし（古い順）
  final List<PendingDrawLine> lines;

  /// まとめて引けるもの（まだ残高に入っていない見込みのものだけ）
  /// 💡 以前の「すべて引く」は、入力した残高に含まれている可能性があるものまで引いていた
  List<PendingDraw> get notIncluded => [
        for (final l in lines)
          if (l.reflection == DrawReflection.likelyNotIncluded) l.draw,
      ];

  int get notIncludedTotal => notIncluded.fold<int>(0, (s, d) => s + d.amount);

  @override
  bool operator ==(Object other) => other is DrawSheetState && other.balance == balance && listEquals(other.lines, lines);

  @override
  int get hashCode => Object.hash(balance, Object.hashAll(lines));
}

final drawSheetProvider = Provider.autoDispose<DrawSheetState>((ref) {
  final calc = ref.watch(householdCalcProvider);
  final enteredAt = calc.balanceEnteredAt;
  return DrawSheetState(
    balance: calc.forecast.effectiveBalance,
    lines: [
      for (final d in calc.pending.pendingDraws)
        () {
          final r = calc.pending.drawReflectionOf(d.date);
          return PendingDrawLine(draw: d, reflection: r, reflectionText: drawReflectionTextOf(r, enteredAt));
        }(),
    ],
  );
});

/// 💡 ダイアログが続けて使う操作の窓口。呼ぶたびに今の計算（householdCalcProvider）を読む。
///   ⚠️ 受け取った値を持ち続けない（取引のたびに作り直される）
final balanceActionsProvider = Provider<BalanceActions>(BalanceActions.new);

class BalanceActions {
  BalanceActions(this._ref);

  final Ref _ref;

  HouseholdCalc get _calc => _ref.read(householdCalcProvider);
  BalanceRepository get _repo => _ref.read(balanceRepositoryProvider);

  /// 金額の入力を読む（カンマ・前後の空白は無視）。読めなければ null
  static int? amountOf(String text) => int.tryParse(text.replaceAll(',', '').trim());

  // ───── 引き落とし ─────

  /// いまの残高（口座）
  int get effectiveBalance => _calc.forecast.effectiveBalance;

  List<PendingDraw> pendingDraws() => _calc.pending.pendingDraws;

  /// 入金などで残高の基準日が進んだら、予想から外れてしまう未処理の引き落とし
  List<PendingDraw> drawsAtRisk() => _calc.pending.drawsAtRiskOnSnapshotAdvance;

  /// まだ確認待ちか（処理したら false）
  bool isPending(String drawId) => pendingDraws().any((d) => d.id == drawId);

  DrawReflection reflectionOf(DateTime drawDate) => _calc.pending.drawReflectionOf(drawDate);

  String reflectionText(DrawReflection r) => drawReflectionTextOf(r, _calc.balanceEnteredAt);

  /// 引き落とし額の入力を読む。空なら [fallback]（見込みの額）。読めない・負なら null
  /// 💡 以前は負の額を受け付け、「引く」と残高が増えた
  static int? drawAmountOf(String text, {required int fallback}) {
    if (text.trim().isEmpty) return fallback;
    final v = amountOf(text);
    if (v == null || v < 0) return null;
    return v;
  }

  /// 「残高はそのまま（確認した）」。状態を変えたら true（処理済みなら false）
  bool skipDraw(String id) => _repo.skipDraw(id);

  /// 残高から引く。実際に引いたら true（処理済みなら何もせず false＝二重に引かない）
  bool applyDraw(PendingDraw draw, int amount) => _repo.applyDraw(draw.id, amount, label: draw.label);

  /// まだ残高に入っていない見込みのものだけをまとめて引く（含まれている可能性があるもの・判断できないものは引かない）
  /// 💡 推定は残高を入力した時刻で決まり、引いても変わらないので、先に選んでよい
  ({int count, int amount}) applyLikelyNotIncluded() {
    final calc = _calc;
    return _repo.applyDraws([
      for (final d in calc.pending.pendingDraws)
        if (calc.pending.drawReflectionOf(d.date) == DrawReflection.likelyNotIncluded)
          (id: d.id, amount: d.amount, label: d.label),
    ]);
  }

  /// すべて確認済みにする（残高はそのまま）
  void skipAll() => _repo.skipDraws([for (final d in pendingDraws()) d.id]);

  /// 手入力で引く（通知に無い引き落とし・現金払いなど）。入力に問題があれば理由を返す（引かない）
  String? subtract(String amountText) {
    final amount = amountOf(amountText) ?? 0;
    if (amount <= 0) return '金額を入力してください';
    _repo.subtractFromBalance(amount);
    return null;
  }

  // ───── 入金 ─────

  /// 入金のお知らせのダイアログの初期値
  DepositSetup depositSetupOf(DepositNotice notice) {
    final income = _calc.income;
    // 💡 まだ受け取っていない勤務先だけを選択肢に出す（入金済みは消す）
    final awaiting = income.workplacesAwaitingSalary(notice.date);
    // 入金日が給料日に近い勤務先（近い順）。未入金のものだけ推奨にする
    final near = [
      for (final w in income.workplacesWithPaydayNear(notice.date))
        if (awaiting.any((a) => a.id == w.id)) w.id,
    ];
    final t = income.transferForDeposit(notice);
    // 💡 PayPay の出金の着金と見られるなら、メールに載っていた金額を入れて選んでおく。
    //   ⚠️ 結びつけずに保存すると、振込予定日がまだ先のとき予想でもう一度足されるので、既定で選ぶ
    final initialWp = t != null ? null : (near.isNotEmpty ? near.first : null);
    final initialAmount = t != null
        ? t.amount
        : initialWp == null
            ? 0
            : estimateOf(initialWp, notice.date);
    return DepositSetup(
      workplaces: [
        for (final w in awaiting)
          DepositWorkplace(id: w.id, name: w.name, colorValue: w.colorValue, recommended: near.contains(w.id)),
      ],
      transfer: t == null ? null : (id: t.id, amount: t.amount, acceptedAt: t.acceptedAt),
      initialWorkplaceId: initialWp,
      initialAmountText: initialAmount > 0 ? '$initialAmount' : '',
    );
  }

  /// その勤務先の、この入金日に払われる月の見込みの手取り（勤務先が無ければ 0）
  int estimateOf(String workplaceId, DateTime depositDate) {
    final income = _calc.income;
    final w = income.workplaceById(workplaceId);
    if (w == null) return 0;
    return income.takeHomeOfWorkplace(income.workMonthForPayday(w, depositDate), w.id);
  }

  /// 「〇月分」（その勤務先の、この入金日に払われる勤務月）。勤務先が無ければ空
  String workMonthLabelOf(String workplaceId, DateTime depositDate) {
    final income = _calc.income;
    final w = income.workplaceById(workplaceId);
    if (w == null) return '';
    return '${income.workMonthForPayday(w, depositDate).month}月分';
  }

  /// 入金のお知らせを「スキップ」（残高は変えない。同じお知らせは二度と出さない）
  void skipDeposit(String sourceId) => _repo.skipDepositNotice(sourceId);

  /// 開いている間にほかの操作（取り込み・別のお知らせ）で処理が済んでいて、残高に足さなかったときの知らせ。
  /// ⚠️ これが返ったら、選択肢が古いのでダイアログを閉じる（入力の直しではない）
  static const String alreadyReceived = '残高には足していません。この入金か、選んだ給料・出金は受け取り済みです';

  /// 入金のお知らせに金額を入れて残高へ足す。足さなかったら理由を返す（入力の問題か [alreadyReceived]）
  String? applyDeposit(String sourceId, String amountText, {String? workplaceId, String? transferId}) {
    final amount = amountOf(amountText) ?? 0;
    if (amount <= 0) return '入金額を入力してください';
    return _repo.applyDepositNotice(sourceId, amount, workplaceId: workplaceId, transferId: transferId)
        ? null
        : alreadyReceived;
  }

  /// 手入力の入金で選べる勤務先（今日の時点でまだ受け取っていない勤務先）
  List<DepositWorkplace> manualDepositWorkplaces() {
    final calc = _calc;
    return [
      for (final w in calc.income.workplacesAwaitingSalary(calc.now))
        DepositWorkplace(id: w.id, name: w.name, colorValue: w.colorValue, recommended: false),
    ];
  }

  /// 手入力で入金する。足さなかったら理由を返す（入力の問題か [alreadyReceived]）
  String? addDeposit(String amountText, {String? workplaceId}) {
    final amount = amountOf(amountText) ?? 0;
    if (amount <= 0) return '入金額を入力してください';
    return _repo.addDeposit(amount, workplaceId: workplaceId) ? null : alreadyReceived;
  }

  // ───── 給料 ─────

  /// 受け取った給料の額を読む。0 以下・読めなければ null
  /// 💡 以前は空・0 のまま「受け取った」を押せ、残高は増えずに給料が予想から消えた
  static int? salaryAmountOf(String text) {
    final v = amountOf(text);
    if (v == null || v <= 0) return null;
    return v;
  }

  /// 給料を受け取った → 残高に足して、その月の給料を受け取り済みにする（実給料にも記録）。
  /// もう受け取り済みなら何もせず false（二重に足さない）
  bool receiveSalary(SalaryDue s, int amount) => _repo.receiveSalary(s.workplaceId, s.payDate, amount);

  /// 給料はもう入力した残高に入っている → 残高は変えず、受け取り済みにする。もう受け取り済みなら何もせず false
  bool markSalaryIncluded(SalaryDue s) => _repo.markSalaryIncluded(s.workplaceId, s.payDate);
}
