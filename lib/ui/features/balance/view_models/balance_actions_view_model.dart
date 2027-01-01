// 💡 口座の入金・引き落とし・給料の確認の ViewModel（Phase 5-5c）。
//   ・入金のお知らせ（メールに金額が無い）・手入力の入金・確認待ちの引き落とし・給料の入金確認のダイアログが使う
//   ・ホームの確認待ち・「口座から引き落とし」のシートから開く。ダイアログは続けて開くこと
//     （入金の前に引き落としを 1 件ずつ確かめる）があるので、操作は 1 つの窓口（BalanceActions）にまとめた
// ⚠️ 判定（二重に引かない・処理済みなら何もしない）は BalanceRepository の取引の中。ここは入力を読み、呼ぶだけ。
// ⚠️ 「入力した残高に含まれているか」は推定（drawReflectionOf）。断定する言葉にしない。
import 'package:flutter/foundation.dart' show immutable, listEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/providers.dart';
import '../../../../app/undo.dart';
import '../../../../domain/household/household_calc.dart';
import '../../../../domain/income/income.dart';
import '../../../../domain/models/money.dart' show BalanceEntry, DepositNotice;
import '../../../../domain/models/salary_receipt.dart';
import '../../../../domain/pending/pending.dart' show BillDifference, BillDifferenceAmount, StraySalary, UnresolvedSalary;
import '../../../../domain/repositories/balance_repository.dart';
import '../../../../domain/rules/date_keys.dart';
import '../../../../domain/rules/value_limits.dart';
import '../../../../money_format.dart';

export '../../../../domain/pending/pending.dart' show DrawReflection, OverpaidDraw, PendingDraw, kSmallDifference;

/// 給料日が過ぎて、まだ受け取っていない給料（[payMonth]＝支払月で、どの給料かを見分ける）
typedef SalaryDue = ({String workplaceId, String workplaceName, DateTime payMonth, DateTime payDate, int amount});

/// 入金の選択肢に出す給料 1 つ
@immutable
class SalaryChoice {
  const SalaryChoice({
    required this.workplaceId,
    required this.workplaceName,
    required this.payMonth,
    required this.payDate,
    required this.workMonth,
    required this.amount,
  });

  SalaryChoice._of(SalaryCandidate c)
      : this(
          workplaceId: c.payday.workplace.id,
          workplaceName: c.payday.workplace.name,
          payMonth: c.payday.payMonth,
          payDate: c.payday.date,
          workMonth: c.payday.workMonth,
          amount: c.amount,
        );

  final String workplaceId;
  final String workplaceName;
  final DateTime payMonth; // 支払月（どの給料かの識別）
  final DateTime payDate; // 給料日（休日でずらした後）
  final DateTime workMonth; // 勤務月
  final int amount; // 見込みの手取り（実給料があればそれ）。無ければ 0

  /// 「11/1 の給料（9月分）」
  String get label => '${payDate.month}/${payDate.day} の給料（${workMonth.month}月分）';

  /// 年も付ける（「2027/11/1 の給料（9月分）」。1 年前まで並ぶ一覧・以前の記録の確認で）
  String get longLabel => '${payDate.year}/$label';

  SeenPayday get seen => (workplaceId: workplaceId, payMonth: payMonth, payDate: payDate);

  @override
  bool operator ==(Object other) => other is SalaryChoice && other.seen == seen && other.amount == amount;

  @override
  int get hashCode => Object.hash(seen, amount);
}

/// 入金の選択肢に出す勤務先と、まだ受け取っていない給料（1 つ以上）
@immutable
class DepositWorkplace {
  const DepositWorkplace({
    required this.id,
    required this.name,
    required this.colorValue,
    required this.recommended,
    required this.salaries,
    required this.suggested,
  });

  final String id;
  final String name;
  final int colorValue;

  /// 給料日が入金日に近い（「推奨」の印）
  final bool recommended;

  /// 古い順
  final List<SalaryChoice> salaries;

  /// この勤務先を選んだときに初めから選んでおく給料。決められなければ null（選んでもらう）
  final SalaryChoice? suggested;

  @override
  bool operator ==(Object other) =>
      other is DepositWorkplace &&
      other.id == id &&
      other.name == name &&
      other.colorValue == colorValue &&
      other.recommended == recommended &&
      other.suggested == suggested &&
      listEquals(other.salaries, salaries);

  @override
  int get hashCode => Object.hash(id, name, colorValue, recommended, suggested, Object.hashAll(salaries));
}

/// 何の入金か（ダイアログで選ぶ。まだ選んでいなければ null）
sealed class DepositTarget {
  const DepositTarget();
}

/// 給料でも PayPay の出金でもない入金
class OtherDeposit extends DepositTarget {
  const OtherDeposit();
}

/// PayPay の出金の着金
class TransferDeposit extends DepositTarget {
  const TransferDeposit(this.transferId);
  final String transferId;
}

/// 給料。[workplaceId] が null なら「一覧に無い給料」。[choice] が null なら、どの給料かをまだ選んでいない
class SalaryDeposit extends DepositTarget {
  const SalaryDeposit({required this.workplaceId, this.choice});
  final String? workplaceId;
  final SalaryChoice? choice;
}

/// 入金のダイアログを開いたときの選択肢と初期値
@immutable
class DepositSetup {
  const DepositSetup({
    required this.workplaces,
    required this.others,
    required this.transfer,
    required this.initialTarget,
    required this.initialAmountText,
  });

  /// まだ受け取っていない給料がある勤務先（入金済みは出さない）
  final List<DepositWorkplace> workplaces;

  /// 上の一覧に無い給料（本人が勤務月を選ぶ。新しい順）
  final List<SalaryChoice> others;

  /// PayPay の出金の着金と見られるとき、その出金
  final ({String id, int amount, DateTime acceptedAt})? transfer;

  /// 初めに選んでおくもの。給料日が近い給料が 2 つ以上あれば null（⚠️ 決めつけずに選んでもらう）
  final DepositTarget? initialTarget;

  /// 金額欄の初期値（出金の額・見込みの手取り。どちらも無ければ空）
  final String initialAmountText;

  /// 何の入金かを選んでもらうか（勤務先も出金も無ければ、聞くことが無い）
  bool get hasChoices => workplaces.isNotEmpty || others.isNotEmpty || transfer != null;
}

/// どの給料か決められない以前の記録（本人に選んでもらう）
@immutable
class SalaryRecordQuestion {
  SalaryRecordQuestion(UnresolvedSalary u)
      : record = u.record,
        workplaceName = u.workplace.name,
        choices = [for (final c in u.candidates) SalaryChoice._of((payday: c.payday, amount: c.amount, near: false))];

  final UnresolvedReceipt record;
  final String workplaceName;

  /// 候補（古い順）
  final List<SalaryChoice> choices;

  /// 「どれも受け取っていない」を選べるか
  bool get mayBeNone => record.mayBeNone;

  /// なぜ分からないか
  String get reasonText {
    final month = parseMonthKey(record.legacyKey.substring(record.legacyKey.lastIndexOf('|') + 1))?.month;
    return switch (record.reason) {
      UnresolvedReason.twoPaydays => '$month月は給料日が2回あり、どちらを受け取った記録か分かりません。',
      UnresolvedReason.beforePayday => '$month月の給料を、給料日より前に受け取った記録があります。前の給料をあとから入れた記録かもしれません。',
      UnresolvedReason.noPayday => '$month月に受け取った記録がありますが、いまの設定では$month月に給料日がありません。',
      UnresolvedReason.undoneElsewhere => '以前の版のアプリで、受け取った記録が消されています。',
      UnresolvedReason.noWorkplace => '',
    };
  }

  @override
  bool operator ==(Object other) =>
      other is SalaryRecordQuestion &&
      other.record == record &&
      other.workplaceName == workplaceName &&
      listEquals(other.choices, choices);

  @override
  int get hashCode => Object.hash(record, workplaceName, Object.hashAll(choices));
}

/// 以前の版が別の月に書いた実給料（本人に確かめてもらう）
@immutable
class StraySalaryQuestion {
  StraySalaryQuestion(StraySalary s)
      : receipt = s.receipt,
        workplaceName = s.workplace.name,
        canMove = s.canMove;

  final SettledReceipt receipt;
  final String workplaceName;

  /// 正しい月がまだ空で、移せる
  final bool canMove;

  DateTime get writtenMonth => receipt.stray!.month; // 書かれている（違うかもしれない）月
  int get amount => receipt.stray!.amount;
  DateTime get rightMonth => receipt.workMonth;

  @override
  bool operator ==(Object other) =>
      other is StraySalaryQuestion &&
      other.receipt == receipt &&
      other.workplaceName == workplaceName &&
      other.canMove == canMove;

  @override
  int get hashCode => Object.hash(receipt, workplaceName, canMove);
}

/// 残高に入っているか分からない差額の説明
const String kUnsureDifferenceText = '残高を入力し直したなどで、この差額が残高に入っているか分かりません。見込みには入れていません。通帳やアプリの残高と比べてください';

/// 「入力した残高に含まれているか」の説明。⚠️ 「反映済み」とは言わない（前後関係からの推定）
/// [earlier]: 前に引いた記録（DrawReflection.maybeDrawn のとき）。[isPart]: その記録が、この引き落としの一部かもしれない（以前の版の記録）
/// [isDifference]: 確定との差額で、残高に入っているか分からないもの（DrawReflection.unknown のとき）
String drawReflectionTextOf(DrawReflection r, DateTime? enteredAt, {BalanceEntry? earlier, bool isPart = false, bool isDifference = false}) {
  if (isDifference && r == DrawReflection.unknown) return kUnsureDifferenceText;
  final when = enteredAt == null ? '' : '${enteredAt.month}/${enteredAt.day} に入力した';
  return switch (r) {
    DrawReflection.maybeIncluded => '$when残高に、この引き落としが含まれている可能性があります。通帳やアプリの残高と比べてください',
    DrawReflection.likelyNotIncluded => '$when残高より後の引き落としです。まだ残高に入っていない見込みです',
    DrawReflection.unknown => enteredAt == null
        ? '残高を入力した記録が無いため、残高に入っているか分かりません'
        : '残高を入力した日と同じ日の引き落としです。入力の前か後か分かりません',
    DrawReflection.maybeDrawn => earlier == null
        ? '前に処理した記録があります。この引き落としが、もう残高に入っていたら「残高はそのまま」を選んでください'
        : isPart
        ? '${monthDay(earlier.at)} に「${earlier.label}」${yen(earlier.amount)} を残高から引いた記録があります。'
            'この引き落としが、もうその中に入っていたら「残高はそのまま」を選んでください'
        : '${monthDay(earlier.at)} に「${earlier.label}」${yen(earlier.amount)} を残高から引いた記録があります（そのときのお知らせは、もうありません）。'
            '同じ引き落としなら「残高はそのまま」を選んでください',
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

/// 確定との差額の 1 行（まだ引いていない差額か、多く引いた分）
@immutable
class DifferenceLine {
  const DifferenceLine({required this.difference, required this.reflection, required this.reflectionText});

  final BillDifference difference;

  /// まだ引いていない差額が、残高に入っているか（多く引いた分では使わない）
  final DrawReflection reflection;
  final String reflectionText;

  /// まだ引いていない差額なら、その確認待ち。多く引いた分なら null
  PendingDraw? get draw => difference.draw;
  OverpaidDraw? get overpaid => difference.overpaid;
  int get amount => difference.amount;
  String get formula => differenceFormulaOf(difference);

  @override
  bool operator ==(Object other) =>
      other is DifferenceLine &&
      other.difference == difference &&
      other.reflection == reflection &&
      other.reflectionText == reflectionText;

  @override
  int get hashCode => Object.hash(difference, reflection, reflectionText);
}

/// 「口座から引き落とし」のシートの状態
@immutable
class DrawSheetState {
  const DrawSheetState({required this.balance, required this.lines, this.differences = const []});

  /// いまの残高（口座）
  final int balance;

  /// 確認待ちの引き落とし（古い順）。確定との差額は [differences] の方
  final List<PendingDrawLine> lines;

  /// 確定との差額（古い順）
  final List<DifferenceLine> differences;

  /// 1 件ずつ並べる差額
  List<DifferenceLine> get largeDifferences => [for (final d in differences) if (!d.difference.isSmall) d];

  /// 1 行にまとめる、小さな差額。⚠️ 引くものと戻すものは別々（差し引きした 1 つの額にしない）
  List<List<DifferenceLine>> get smallDifferences => [
        for (final due in [true, false])
          if ([for (final d in differences) if (d.difference.isSmall && (d.draw != null) == due) d] case final small when small.isNotEmpty) small,
      ];

  bool get isEmpty => lines.isEmpty && differences.isEmpty;

  /// まとめて引けるもの（まだ残高に入っていない見込みのものだけ）
  /// 💡 以前の「すべて引く」は、入力した残高に含まれている可能性があるものまで引いていた
  List<PendingDraw> get notIncluded => [
        for (final l in lines)
          if (l.reflection == DrawReflection.likelyNotIncluded) l.draw,
        for (final d in differences)
          if (d.draw case final draw? when d.reflection == DrawReflection.likelyNotIncluded) draw,
      ];

  /// まとめて「残高はそのまま」にできるもの。⚠️ 残高に入っているか分からない差額・多く引いた分は、1 件ずつ決めてもらう
  List<PendingDraw> get skippable => [
        for (final l in lines) l.draw,
        for (final d in differences)
          if (d.draw case final draw? when !d.difference.isUnsure) draw,
      ];

  int get notIncludedTotal => notIncluded.fold<int>(0, (s, d) => s + d.amount);

  @override
  bool operator ==(Object other) =>
      other is DrawSheetState &&
      other.balance == balance &&
      listEquals(other.lines, lines) &&
      listEquals(other.differences, differences);

  @override
  int get hashCode => Object.hash(balance, Object.hashAll(lines), Object.hashAll(differences));
}

String _reflectionTextOf(HouseholdCalc calc, PendingDraw d) => drawReflectionTextOf(calc.pending.reflectionOf(d), calc.balanceEnteredAt,
    earlier: calc.pending.earlierDrawFor(d),
    isPart: calc.pending.unsureDrawFor(d) != null,
    isDifference: calc.pending.isUnsureDifference(d));

final drawSheetProvider = Provider.autoDispose<DrawSheetState>((ref) {
  final calc = ref.watch(householdCalcProvider), pending = calc.pending;
  final asDifference = {for (final d in pending.billDifferenceList) d.draw?.id};
  return DrawSheetState(
    balance: calc.forecast.effectiveBalance,
    lines: [
      for (final d in pending.pendingDraws)
        if (!asDifference.contains(d.id))
          PendingDrawLine(draw: d, reflection: pending.reflectionOf(d), reflectionText: _reflectionTextOf(calc, d)),
    ],
    differences: [
      for (final d in pending.billDifferenceList)
        if (d.draw case final draw?)
          DifferenceLine(difference: d, reflection: pending.reflectionOf(draw), reflectionText: _reflectionTextOf(calc, draw))
        else
          DifferenceLine(
            difference: d,
            reflection: DrawReflection.unknown,
            reflectionText: d.isUnsure
                ? '引いたあとで残高を入力し直しているので、もう合っているかもしれません。通帳やアプリの残高と比べてください'
                : '確定より多く引いています。残高に戻すか、返金などでこのままでよいか、選んでください',
          ),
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
  UndoNotifier get _undo => _ref.read(undoProvider.notifier);

  /// 金額の入力を読む（カンマ・前後の空白は無視）。読めなければ null
  static int? amountOf(String text) => parseIntInput(text);

  // ───── 引き落とし ─────

  /// いまの残高（口座）
  int get effectiveBalance => _calc.forecast.effectiveBalance;

  List<PendingDraw> pendingDraws() => _calc.pending.pendingDraws;

  List<OverpaidDraw> overpaidDraws() => _calc.pending.overpaidDraws;

  /// まだ確認待ちか（処理したら false）
  bool isPending(String drawId) => pendingDraws().any((d) => d.id == drawId);

  DrawReflection reflectionOf(PendingDraw d) => _calc.pending.reflectionOf(d);

  String reflectionTextOf(PendingDraw d) => _reflectionTextOf(_calc, d);

  /// [d] が確定との差額なら、その式
  String? differenceFormulaFor(PendingDraw d) =>
      switch (_calc.pending.billDifferenceList.where((e) => e.draw?.id == d.id).firstOrNull) { final e? => differenceFormulaOf(e), _ => null };

  /// 引き落とし額の入力を読む。空なら [fallback]（見込みの額）。読めない・負・桁違いなら null
  /// 💡 以前は負の額を受け付け、「引く」と残高が増えた
  static int? drawAmountOf(String text, {required int fallback}) {
    if (text.trim().isEmpty) return fallback;
    final v = amountOf(text);
    if (v == null || v < 0 || yenProblem(v) != null) return null;
    return v;
  }

  // ⚠️ 引く・確認するのは、画面が見せたもの（[PendingDraw] をそのまま渡す）だけ。開いている間に額・日付が変わった・処理が済んだ・
  //   見込みが銀行の確定に置き換わったなら、Repository が断る（GPT 再レビュー R2）。画面では判定しない

  /// 残高を動かさなかったときの知らせ（処理済みか、開いている間に内容が変わった）
  static const String drawChanged = '残高は変えていません。処理済みか、開いている間に内容が変わりました。もう一度確認してください';

  /// 「残高はそのまま（確認した）」。状態を変えたら true（処理済み・内容が変わったなら false）
  bool skipDraw(PendingDraw seen) => _undo.offer('「${seen.label}」を確認済みにしました（残高はそのまま）', () => _repo.skipDraw(seen));

  /// 残高から引く。実際に引いたら true（処理済み・内容が変わったなら何もせず false）。
  /// [reflection] は画面が見せた「残高に含まれているか」。[amount] が見込みの額と違えば、利用者が入力した実際の額として扱う
  bool applyDraw(PendingDraw seen, int amount, {required DrawReflection reflection}) => _undo.offer(
      '「${seen.label}」${yen(amount)} を残高から引きました',
      () => _repo.applyDraw(seen, reflection: reflection, actual: amount == seen.amount ? null : amount));

  /// 確認の画面に並べた、まだ残高に入っていない見込みのもの（[DrawSheetState.notIncluded]）をまとめて引く。
  /// 引けなかったものがあれば知らせる言葉を返す（全部引けたら null）
  String? applyNotIncluded(List<PendingDraw> seen) => _missedText(
      seen.length,
      _undo
          .offerFor((r) => '${r.count}件（${yen(r.amount)}）を残高から引きました',
              () => _repo.applyDraws(seen, reflection: DrawReflection.likelyNotIncluded))
          .count,
      '引きました');

  /// 確認の画面に出したものを、すべて確認済みにする（残高はそのまま）。できなかったものがあれば知らせる言葉を返す
  String? skipAll(List<PendingDraw> seen) => _missedText(
      seen.length, _undo.offerFor((n) => '$n件を確認済みにしました（残高はそのまま）', () => _repo.skipDraws(seen)), '確認済みにしました');

  /// 確定より多く引いた分を残高に戻す。戻したら true（もう戻した・内容が変わったなら何もせず false）
  bool returnOverpaid(OverpaidDraw seen) =>
      _undo.offer('「${seen.label}」${yen(seen.amount)} を残高に戻しました', () => _repo.returnOverpaid(seen));

  /// 確定より多く引いた分は、そのままでよい（もう聞かない）。条件は [returnOverpaid] と同じ
  bool keepOverpaid(OverpaidDraw seen) =>
      _undo.offer('「${seen.label}」${yen(seen.amount)} をそのままにしました', () => _repo.keepOverpaid(seen));

  static String? _missedText(int asked, int done, String verb) => done == asked
      ? null
      : '$asked件のうち$done件を$verb。残りの${asked - done}件は、処理済みか、開いている間に内容が変わりました。もう一度確認してください';

  /// 手入力で引く（通知に無い引き落とし・現金払いなど）。入力に問題があれば理由を返す（引かない）
  String? subtract(String amountText) {
    final amount = amountOf(amountText) ?? 0;
    if (amount <= 0) return '金額を入力してください';
    if (yenProblem(amount) case final problem?) return problem;
    _undo.offer('${yen(amount)} を残高から引きました', () => _repo.subtractFromBalance(amount));
    return null;
  }

  // ───── 入金 ─────

  /// 入金のお知らせのダイアログの選択肢と初期値
  DepositSetup depositSetupOf(DepositNotice notice) {
    final t = _calc.income.transferForDeposit(notice);
    final workplaces = _depositWorkplaces(notice.date);
    // 給料日が入金日に近い給料。⚠️ 2 つ以上あれば、どれかに決めつけない
    final near = [
      for (final c in _calc.income.salariesForDeposit(notice.date))
        if (c.near) SalaryChoice._of(c),
    ];
    // 💡 PayPay の出金の着金と見られるなら、メールに載っていた金額を入れて選んでおく。
    //   ⚠️ 結びつけずに保存すると、振込予定日がまだ先のとき予想でもう一度足されるので、既定で選ぶ
    final initial = t != null
        ? TransferDeposit(t.id)
        : switch (near) {
            [] => const OtherDeposit(),
            [final only] => SalaryDeposit(workplaceId: only.workplaceId, choice: only),
            _ => null,
          };
    final amount = t?.amount ?? (near.length == 1 ? near.single.amount : 0);
    return DepositSetup(
      workplaces: workplaces,
      others: _otherSalaries(notice.date),
      transfer: t == null ? null : (id: t.id, amount: t.amount, acceptedAt: t.acceptedAt),
      initialTarget: initial,
      initialAmountText: amount > 0 ? '$amount' : '',
    );
  }

  /// 手入力の入金のダイアログの選択肢（今日の時点でまだ受け取っていない給料）。初めは「その他」で、「推奨」は付けない
  DepositSetup manualDepositSetup() {
    final now = _calc.now;
    return DepositSetup(
      workplaces: _depositWorkplaces(now, recommend: false),
      others: _otherSalaries(now),
      transfer: null,
      initialTarget: const OtherDeposit(),
      initialAmountText: '',
    );
  }

  List<DepositWorkplace> _depositWorkplaces(DateTime date, {bool recommend = true}) {
    final byWorkplace = <String, List<SalaryCandidate>>{};
    for (final c in _calc.income.salariesForDeposit(date)) {
      byWorkplace.putIfAbsent(c.payday.workplace.id, () => []).add(c);
    }
    return [
      for (final MapEntry(value: list) in byWorkplace.entries)
        if (IncomeCalc.likeliest(list) case final likeliest)
          DepositWorkplace(
            id: list.first.payday.workplace.id,
            name: list.first.payday.workplace.name,
            colorValue: list.first.payday.workplace.colorValue,
            recommended: recommend && list.any((c) => c.near),
            salaries: [for (final c in list) SalaryChoice._of(c)],
            suggested: likeliest == null ? null : SalaryChoice._of(likeliest),
          ),
    ];
  }

  List<SalaryChoice> _otherSalaries(DateTime date) =>
      [for (final c in _calc.income.otherSalariesFor(date)) SalaryChoice._of(c)];

  /// 入金のお知らせを「スキップ」（残高は変えない。同じお知らせは二度と出さない）
  void skipDeposit(String sourceId) => _undo.offer('入金のお知らせをスキップしました', () => _repo.skipDepositNotice(sourceId));

  /// 開いている間にほかの操作（取り込み・別のお知らせ・シフトの変更）で処理が済んだか内容が変わり、残高に足さなかったときの知らせ。
  /// ⚠️ これが返ったら、選択肢・見込みの額が古いのでダイアログを閉じる（入力の直しではない）
  static const String alreadyReceived = '残高には足していません。受け取り済みか、開いている間に内容が変わりました。もう一度確認してください';

  // 何の入金かを、まだ選び終えていないときの理由（選んであれば null）
  static String? _targetProblem(DepositTarget? target) => switch (target) {
        null => '何の入金か選んでください',
        SalaryDeposit(choice: null) => 'どの給料か選んでください',
        _ => null,
      };

  static SeenPayday? _salaryOf(DepositTarget? target) => target is SalaryDeposit ? target.choice?.seen : null;

  /// 入金のお知らせに金額を入れて残高へ足す。足さなかったら理由を返す（入力の問題か [alreadyReceived]）。
  /// [prefilled]: 画面が金額欄に入れておいた額（見込みの手取り・出金の額。入れていなければ null）
  String? applyDeposit(String sourceId, String amountText, {required DepositTarget? target, int? prefilled}) {
    final amount = amountOf(amountText) ?? 0;
    if (amount <= 0) return '入金額を入力してください';
    if (yenProblem(amount) ?? _targetProblem(target) case final problem?) return problem;
    return _undo.offer(
            '${yen(amount)} を残高に足しました',
            () => _repo.applyDepositNotice(sourceId, amount,
                salary: _salaryOf(target),
                transferId: target is TransferDeposit ? target.transferId : null,
                prefilled: prefilled))
        ? null
        : alreadyReceived;
  }

  /// 手入力で入金する。足さなかったら理由を返す（入力の問題か [alreadyReceived]）
  String? addDeposit(String amountText, {DepositTarget? target = const OtherDeposit()}) {
    final amount = amountOf(amountText) ?? 0;
    if (amount <= 0) return '入金額を入力してください';
    if (yenProblem(amount) ?? _targetProblem(target) case final problem?) return problem;
    return _undo.offer('${yen(amount)} を残高に足しました', () => _repo.addDeposit(amount, salary: _salaryOf(target)))
        ? null
        : alreadyReceived;
  }

  // ───── 給料 ─────

  /// 受け取った給料の額を読む。0 以下・桁違い・読めなければ null
  /// 💡 以前は空・0 のまま「受け取った」を押せ、残高は増えずに給料が予想から消えた
  static int? salaryAmountOf(String text) {
    final v = amountOf(text);
    if (v == null || v <= 0 || yenProblem(v) != null) return null;
    return v;
  }

  /// 給料を受け取った → 残高に足して、その月の給料を受け取り済みにする（実給料にも記録）。
  /// もう受け取り済み・給料日や見込みが変わったなら何もせず false。
  /// [amount] が見込みの額と違えば、利用者が入力した実際の額として扱う（見込みが変わっていても、入力した額で受け取る）
  bool receiveSalary(SalaryDue s, int amount) => _undo.offer('「${s.workplaceName}」の給料 ${yen(amount)} を残高に足しました',
      () => _repo.receiveSalary(_seen(s), actual: amount == s.amount ? null : amount));

  /// 給料はもう入力した残高に入っている → 残高は変えず、受け取り済みにする。receiveSalary と同じ条件で false
  bool markSalaryIncluded(SalaryDue s) => _undo.offer(
      '「${s.workplaceName}」の給料を受け取り済みにしました（残高はそのまま）', () => _repo.markSalaryIncluded(_seen(s)));

  static SeenSalary _seen(SalaryDue s) =>
      (workplaceId: s.workplaceId, payMonth: s.payMonth, payDate: s.payDate, amount: s.amount);

  // ───── 以前の版の給料の記録 ─────

  /// 確かめている間に、記録・給料日・実給料が変わって何もしなかったときの知らせ
  static const String recordChanged = '変更していません。開いている間に内容が変わりました。もう一度確認してください';

  /// 本人に選んでもらう内容（確認待ちから開くとき）。もう決まった・確かめる必要が無くなったら null
  SalaryRecordQuestion? recordQuestionOf(UnresolvedReceipt record) =>
      switch (_calc.pending.unresolvedSalaries.where((u) => u.record == record).firstOrNull) {
        null => null,
        final u => SalaryRecordQuestion(u),
      };

  StraySalaryQuestion? strayQuestionOf(SettledReceipt receipt) =>
      switch (_calc.pending.straySalaries.where((s) => s.receipt == receipt).firstOrNull) {
        null => null,
        final s => StraySalaryQuestion(s),
      };

  /// どの給料か決められない記録を、[chosen] の給料を受け取った記録に決める（残高は変えない）。できなければ理由
  String? settleRecord(SalaryRecordQuestion q, List<SalaryChoice> chosen) =>
      _repo.settleSalaryRecord(q.record, [for (final c in chosen) c.seen]) ? null : recordChanged;

  /// 別の月に書かれた実給料を、正しい月へ移す（正しい月にもう額があれば、書かれていた月だけ直す）。
  /// [correctText]: 書かれていた月の正しい額（空なら見込みに戻す）。できなければ理由
  String? moveStray(StraySalaryQuestion q, {String correctText = ''}) {
    final text = correctText.trim();
    final amount = text.isEmpty ? null : amountOf(text);
    if (text.isNotEmpty && (amount == null || amount <= 0)) return '金額を入力してください';
    if (amount != null) {
      if (yenProblem(amount) case final problem?) return problem;
    }
    if (!q.canMove && amount == null) return '正しい額を入力してください';
    return _repo.moveStraySalary(q.receipt, correctAmount: amount) ? null : recordChanged;
  }

  /// 実給料はこのままでよい（もう聞かない）。できなければ理由
  String? keepStray(StraySalaryQuestion q) => _repo.keepStraySalary(q.receipt) ? null : recordChanged;
}
