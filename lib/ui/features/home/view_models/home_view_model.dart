// 💡 ホームの ViewModel（Phase 5-6a）。カードごとに小さな Provider に分け、そのカードの値が変わったときだけ描き直す。
//   読む順: いまの残高 → 月末の見込み（根拠）→ 収支の内訳 → 足りない日 → 次の引き落とし → お金の操作。
//   確認待ち・直近の予定は home_notices_view_model.dart、目安（扶養の壁・目標・固定費・予算・年間）は home_guides_view_model.dart。
// ⚠️ 計算しない。金額・日付・確定／見込みは householdCalcProvider（予想の行 1 か所）から受け取って写すだけ。
//   月末の見込み・根拠・収支の内訳・次の引き落とし・最低残高は、どれも同じ予想の行から作られている。
import 'package:flutter/foundation.dart' show immutable, listEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/device_settings.dart';
import '../../../../app/providers.dart';
import '../../../../app/undo.dart';
import '../../../../domain/forecast/forecast.dart';
import '../../../../domain/models/money.dart' show Payment;
import '../../../../domain/rules/value_limits.dart';
import '../../../../money_format.dart';

export '../../../../domain/forecast/forecast.dart' show Certainty;

/// 予想の 1 行（画面に出すものだけを写す）
typedef ForecastRow = ({String label, int amount, DateTime date, Certainty certainty, bool needsReview});

ForecastRow _rowOf(ForecastLine l) =>
    (label: l.label, amount: l.amount, date: l.date, certainty: l.certainty, needsReview: l.needsReview);

/// 残高を入力してからこの日数たったら、古いと知らせる（自由に使える金額は「参考」にする）
const kStaleBalanceDays = 14;

// ───── 画面の枠 ─────

@immutable
class HomeFrameState {
  const HomeFrameState({required this.loaded, required this.isEmpty, required this.noticeCount, required this.today});

  /// 保存データを読み終えたか（読み終えるまで金額を出さない）
  final bool loaded;

  /// 何も入っていない（残高も明細もシフトも無い）→ 最初にやることを案内する
  final bool isEmpty;

  /// 確認待ちの件数（アプリバーの印）
  final int noticeCount;

  /// 今日（日付だけ。最初の案内の「シフトを追加」の日付）
  final DateTime today;

  @override
  bool operator ==(Object other) =>
      other is HomeFrameState &&
      other.loaded == loaded &&
      other.isEmpty == isEmpty &&
      other.noticeCount == noticeCount &&
      other.today == today;

  @override
  int get hashCode => Object.hash(loaded, isEmpty, noticeCount, today);
}

final homeFrameProvider = Provider.autoDispose<HomeFrameState>((ref) {
  final loaded = ref.watch(householdLoadedProvider);
  final calc = ref.watch(householdCalcProvider);
  return HomeFrameState(
    loaded: loaded,
    isEmpty: calc.balanceUpdatedAt == null && calc.currentBalance == 0 && calc.payments.isEmpty && calc.shifts.isEmpty,
    noticeCount: calc.pending.homeNotices.length,
    today: DateTime(calc.now.year, calc.now.month, calc.now.day),
  );
});

// ───── いまの残高 ─────

@immutable
class BalanceCardState {
  const BalanceCardState({
    required this.effectiveBalance,
    required this.enteredBalance,
    required this.debitsAfter,
    required this.walletCash,
    required this.showWallet,
    required this.updatedAt,
    required this.daysSinceUpdate,
  });

  /// いまの口座の残高（入力した残高 − その後のデビット）
  final int effectiveBalance;

  /// 入力した残高
  final int enteredBalance;

  /// 残高を書いた後のデビット（引いて見せている額）
  final int debitsAfter;
  final int walletCash;

  /// 財布の現金を出すか（端末ごとの設定）
  final bool showWallet;

  /// 残高を入力した日時（無ければまだ入力していない）
  final DateTime? updatedAt;
  final int? daysSinceUpdate;

  /// 残高を 2 週間以上書き直していない（予想もずれるので知らせる）
  bool get stale => daysSinceUpdate != null && daysSinceUpdate! >= kStaleBalanceDays;

  @override
  bool operator ==(Object other) =>
      other is BalanceCardState &&
      other.effectiveBalance == effectiveBalance &&
      other.enteredBalance == enteredBalance &&
      other.debitsAfter == debitsAfter &&
      other.walletCash == walletCash &&
      other.showWallet == showWallet &&
      other.updatedAt == updatedAt &&
      other.daysSinceUpdate == daysSinceUpdate;

  @override
  int get hashCode =>
      Object.hash(effectiveBalance, enteredBalance, debitsAfter, walletCash, showWallet, updatedAt, daysSinceUpdate);
}

final balanceCardProvider = Provider.autoDispose<BalanceCardState>((ref) {
  final calc = ref.watch(householdCalcProvider);
  // 💡 財布を出すかだけを見る（背景・通知など別の端末の設定が変わっただけでは描き直さない）
  final showWallet = ref.watch(deviceSettingsProvider.select((s) => s.showWalletCash));
  return BalanceCardState(
    effectiveBalance: calc.forecast.effectiveBalance,
    enteredBalance: calc.currentBalance,
    debitsAfter: calc.forecast.debitsAfterSnapshot(),
    // 💡 財布の現金は計算に使わない（口座の予想に入れない）ので家計データの見え方に無い。正本の Store から読む。
    //   リビジョンが変わると householdCalcProvider が作り直されるので、ここも描き直される
    walletCash: ref.watch(householdStoreProvider).state.walletCash,
    showWallet: showWallet,
    updatedAt: calc.balanceWrittenAt,
    daysSinceUpdate: calc.forecast.daysSinceBalanceUpdate,
  );
});

// ───── 月末の見込み ─────

/// 月末の見込み 1 か月分（タイル・根拠・内訳に使う）
@immutable
class MonthEnd {
  const MonthEnd({required this.month, required this.end});

  /// その月の 1 日
  final DateTime month;
  final int end;

  @override
  bool operator ==(Object other) => other is MonthEnd && other.month == month && other.end == end;

  @override
  int get hashCode => Object.hash(month, end);
}

@immutable
class ForecastCardState {
  const ForecastCardState({required this.months, required this.low});

  /// 今月・来月（・翌々月）。翌々月は端末の設定で出さないことがある
  final List<MonthEnd> months;

  /// いちばん少なくなる日（無ければ null）
  final ({DateTime date, int balance})? low;

  @override
  bool operator ==(Object other) => other is ForecastCardState && listEquals(other.months, months) && other.low == low;

  @override
  int get hashCode => Object.hash(Object.hashAll(months), low);
}

final forecastCardProvider = Provider.autoDispose<ForecastCardState>((ref) {
  final calc = ref.watch(householdCalcProvider);
  final count = ref.watch(deviceSettingsProvider.select((s) => s.showMonthAfterNext)) ? 3 : 2;
  return ForecastCardState(
    months: [for (final m in calc.forecast.forecastMonths(count: count)) MonthEnd(month: m.month, end: m.end)],
    low: calc.forecast.lowestBalanceAhead(),
  );
});

/// 月末の見込みの根拠（起点 → 入金 → 引き落とし → 月末。行の合計が月末の金額に一致する）
@immutable
class ForecastDetailState {
  const ForecastDetailState({
    required this.month,
    required this.offset,
    required this.start,
    required this.enteredBalance,
    required this.debitsAfter,
    required this.previousMonth,
    required this.incomes,
    required this.outgoes,
    required this.installmentPart,
    required this.end,
  });

  final DateTime month;

  /// 0＝今月・1＝来月・2＝翌々月
  final int offset;

  /// 起点（今月は残高−その後のデビット、翌月以降は前月末の見込み）
  final int start;

  /// 今月の起点の内訳（入力した残高と、その後のデビット）
  final int enteredBalance;
  final int debitsAfter;

  /// 翌月以降の起点の月（前月）。今月は null
  final DateTime? previousMonth;

  /// 入金の行・出金の行（日付順。同じ日は作った順のまま）
  final List<ForecastRow> incomes;
  final List<ForecastRow> outgoes;

  /// カードの金額のうち分割払いの分（参考。合計には足さない）
  final int installmentPart;
  final int end;

  @override
  bool operator ==(Object other) =>
      other is ForecastDetailState &&
      other.month == month &&
      other.offset == offset &&
      other.start == start &&
      other.enteredBalance == enteredBalance &&
      other.debitsAfter == debitsAfter &&
      other.previousMonth == previousMonth &&
      listEquals(other.incomes, incomes) &&
      listEquals(other.outgoes, outgoes) &&
      other.installmentPart == installmentPart &&
      other.end == end;

  @override
  int get hashCode => Object.hash(month, offset, start, enteredBalance, debitsAfter, previousMonth,
      Object.hashAll(incomes), Object.hashAll(outgoes), installmentPart, end);
}

final forecastDetailProvider = Provider.autoDispose.family<ForecastDetailState, int>((ref, offset) {
  final calc = ref.watch(householdCalcProvider);
  final months = calc.forecast.forecastMonths(count: offset + 1);
  final f = months[offset];
  // 💡 日付順は linesByDate（同じ日は出金が先、その中は作った順。以前は List.sort で同じ日の順が決まらなかった）
  final lines = linesByDate([f]);
  return ForecastDetailState(
    month: f.month,
    offset: offset,
    start: f.start,
    enteredBalance: calc.currentBalance,
    debitsAfter: calc.forecast.debitsAfterSnapshot(),
    previousMonth: offset == 0 ? null : months[offset - 1].month,
    incomes: [for (final l in lines) if (l.amount > 0) _rowOf(l)],
    outgoes: [for (final l in lines) if (l.amount < 0) _rowOf(l)],
    installmentPart: calc.forecast.installmentPartIn(f),
    end: f.end,
  );
});

// ───── 収支の内訳（今月） ─────

@immutable
class MonthFlowState {
  const MonthFlowState({
    required this.month,
    required this.start,
    required this.incomeTotal,
    required this.outgoTotal,
    required this.end,
    required this.outGroups,
  });

  final DateTime month;

  /// いまの口座残高（💡 財布は口座の予想に入れない）
  final int start;
  final int incomeTotal;

  /// 出金の合計（正の数）
  final int outgoTotal;
  final int end;

  /// 出金の内訳（名前ごと。負の数。予想の行の順）
  final List<({String group, int amount})> outGroups;

  @override
  bool operator ==(Object other) =>
      other is MonthFlowState &&
      other.month == month &&
      other.start == start &&
      other.incomeTotal == incomeTotal &&
      other.outgoTotal == outgoTotal &&
      other.end == end &&
      listEquals(other.outGroups, outGroups);

  @override
  int get hashCode => Object.hash(month, start, incomeTotal, outgoTotal, end, Object.hashAll(outGroups));
}

final monthFlowProvider = Provider.autoDispose<MonthFlowState>((ref) {
  final f = ref.watch(householdCalcProvider).forecast.forecastMonths(count: 1).first;
  return MonthFlowState(
    month: f.month,
    start: f.start,
    incomeTotal: f.incomeTotal,
    outgoTotal: f.outgoTotal,
    end: f.end,
    outGroups: [for (final g in f.grouped()) if (g.amount < 0) g],
  );
});

// ───── 引き落としに足りない日・次の引き落とし・最低残高までの内訳 ─────

/// 引き落としで残高が足りなくなる日（日付・その日の引き落とし・その日の残高）
typedef ShortfallDay = ({DateTime date, int balance, List<String> labels});

bool _sameShortfalls(List<ShortfallDay> a, List<ShortfallDay> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i].date != b[i].date || a[i].balance != b[i].balance || !listEquals(a[i].labels, b[i].labels)) return false;
  }
  return true;
}

@immutable
class ShortfallState {
  const ShortfallState(this.days);

  final List<ShortfallDay> days;

  @override
  bool operator ==(Object other) => other is ShortfallState && _sameShortfalls(other.days, days);

  @override
  int get hashCode => Object.hashAll([for (final d in days) Object.hash(d.date, d.balance, Object.hashAll(d.labels))]);
}

final shortfallProvider = Provider.autoDispose<ShortfallState>(
    (ref) => ShortfallState(ref.watch(householdCalcProvider).forecast.shortfallDaysAhead()));

/// 次の引き落とし（30 日以内）の 1 行
typedef UpcomingDrawRow = ({ForecastRow line, bool short});

@immutable
class UpcomingDrawsState {
  const UpcomingDrawsState(this.rows);

  final List<UpcomingDrawRow> rows;

  @override
  bool operator ==(Object other) => other is UpcomingDrawsState && listEquals(other.rows, rows);

  @override
  int get hashCode => Object.hashAll(rows);
}

final upcomingDrawsProvider = Provider.autoDispose<UpcomingDrawsState>((ref) {
  final calc = ref.watch(householdCalcProvider);
  final shortDates = {for (final d in calc.forecast.shortfallDaysAhead()) d.date};
  return UpcomingDrawsState([
    for (final l in calc.forecast.upcomingOutflows()) (line: _rowOf(l), short: shortDates.contains(l.date)),
  ]);
});

/// 最低残高までの内訳（いつ・何で減って、どこで底を打つか）
@immutable
class LowPointDetailState {
  const LowPointDetailState({required this.low, required this.start, required this.events});

  final ({DateTime date, int balance}) low;

  /// いまの口座の残高
  final int start;

  /// 今日からいちばん少なくなる日までの入出金（日付順。同じ日は出金が先）。その日の入金は、少なくなった後に入るので含めない
  /// （[start] に全部足すと [low] の残高になる）
  final List<({DateTime date, String label, int amount})> events;

  @override
  bool operator ==(Object other) =>
      other is LowPointDetailState && other.low == low && other.start == start && listEquals(other.events, events);

  @override
  int get hashCode => Object.hash(low, start, Object.hashAll(events));
}

/// いちばん少なくなる日が無ければ null
final lowPointDetailProvider = Provider.autoDispose<LowPointDetailState?>((ref) {
  final calc = ref.watch(householdCalcProvider);
  final low = calc.forecast.lowestBalanceAhead();
  if (low == null) return null;
  return LowPointDetailState(
    low: low,
    start: calc.forecast.effectiveBalance,
    events: [
      for (final e in calc.forecast.cashEventsAhead())
        if (e.date.isBefore(low.date) || (e.date == low.date && e.amount < 0)) (date: e.date, label: e.label, amount: e.amount),
    ],
  );
});

// ───── お金の操作の印 ─────

@immutable
class MoneyActionsState {
  const MoneyActionsState({required this.pendingDraws, required this.dueIncomes, required this.showWallet});

  /// 確認待ちの引き落とし（多く引いた分も）・受け取り待ちの予定入金の件数（ボタンの印）
  final int pendingDraws;
  final int dueIncomes;
  final bool showWallet;

  @override
  bool operator ==(Object other) =>
      other is MoneyActionsState &&
      other.pendingDraws == pendingDraws &&
      other.dueIncomes == dueIncomes &&
      other.showWallet == showWallet;

  @override
  int get hashCode => Object.hash(pendingDraws, dueIncomes, showWallet);
}

final moneyActionsProvider = Provider.autoDispose<MoneyActionsState>((ref) {
  final calc = ref.watch(householdCalcProvider);
  return MoneyActionsState(
    pendingDraws: calc.pending.pendingDraws.length + calc.pending.overpaidDraws.length,
    dueIncomes: calc.pending.duePlannedIncomes.length,
    showWallet: ref.watch(deviceSettingsProvider.select((s) => s.showWalletCash)),
  );
});

// ───── 操作 ─────

final homeActionsProvider = Provider<HomeActions>(HomeActions.new);

class HomeActions {
  HomeActions(this._ref);

  final Ref _ref;

  /// 金額の入力を読む（カンマ・前後の空白は無視。負の数も読む）。読めなければ null
  static int? amountOf(String text) => parseIntInput(text);

  /// 口座の残高を書き直す。入力に問題があれば理由を返す（保存しない）
  /// ⚠️ 以前は読めない入力（空・「12,000」のような桁区切り）が 0 円として保存され、残高が黙って 0 になった
  String? updateBalance(String text) {
    final v = amountOf(text);
    if (v == null) return '金額を数字で入力してください';
    if (yenProblem(v) case final problem?) return problem;
    _ref
        .read(undoProvider.notifier)
        .offer('口座の残高を ${yen(v)} にしました', () => _ref.read(balanceRepositoryProvider).updateBalance(v));
    return null;
  }

  /// 財布の現金を書き直す。入力に問題があれば理由を返す（保存しない）
  String? updateWalletCash(String text) {
    final v = amountOf(text);
    if (v == null) return '金額を数字で入力してください';
    if (yenProblem(v) case final problem?) return problem;
    _ref
        .read(undoProvider.notifier)
        .offer('財布の現金を ${yen(v)} にしました', () => _ref.read(balanceRepositoryProvider).updateWalletCash(v));
    return null;
  }

  /// 目標貯金を決める。入力に問題があれば理由を返す（保存しない）
  /// ⚠️ 以前は読めない入力・空で保存すると目標額が 0 になり、目標が黙って消えた（消すのは「目標を削除」）
  String? setGoal(String amountText, DateTime month) {
    final v = amountOf(amountText);
    if (v == null || v <= 0) return '目標額を入力してください';
    if (yenProblem(v) case final problem?) return problem;
    _ref.read(budgetRepositoryProvider).setGoal(v, DateTime(month.year, month.month));
    return null;
  }

  /// 目標貯金を消す
  void clearGoal() => _ref.read(budgetRepositoryProvider).setGoal(0, null);

  /// 請求の月を判定できない銀行確定に、どの月の請求かを記録する。明細が消えていたら false（何もしない）
  bool setBankBillMonth(String paymentId, DateTime billMonth) {
    final Payment? p = _paymentOf(paymentId);
    if (p == null) return false;
    _ref.read(cardRepositoryProvider).setBankBillMonth(p, billMonth);
    return true;
  }

  Payment? _paymentOf(String id) {
    for (final p in _ref.read(householdCalcProvider).payments) {
      if (p.id == id) return p;
    }
    return null;
  }
}
