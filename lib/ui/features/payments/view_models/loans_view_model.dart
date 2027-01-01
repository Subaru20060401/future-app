// 💡 支払い管理の「ローン」タブの ViewModel（Phase 5-5b）。
//   ・一覧の今月の額・残り回数・残債・完済予定はローンのモデルの計算から（予想と同じ）
//   ・追加・編集のダイアログに出す見込み（月額・支払総額・完済予定）も、保存後に予想で使う計算（Loan）そのものから出す
//     ⚠️ 以前は画面が同じ計算を自前で持っていて、端数の丸め方が違った（test/loan_dialog_test.dart）
//   ・追加は頭金も同じ取引で入れる。変更は取引の中で当てる（画面はローンを直接書き換えない。Phase 4-7）
// ⚠️ 行はモデル（Loan）を持たず値を写す。画面がモデルを書き換えないように。
import 'package:flutter/foundation.dart' show immutable, listEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/providers.dart';
import '../../../../app/undo.dart';
import '../../../../domain/models/money.dart';
import '../../../../domain/rules/billing_rules.dart';
import '../../../../domain/rules/value_limits.dart';

/// ローン 1 件（一覧に出す値と、編集の初期値）
@immutable
class LoanLine {
  const LoanLine({
    required this.id,
    required this.name,
    required this.payDay,
    required this.method,
    required this.started,
    required this.remainingCount,
    required this.totalCount,
    required this.startMonth,
    required this.finishMonth,
    required this.thisMonthAmount,
    required this.remainingAmount,
    required this.downPayment,
    required this.hasDownPayment,
    required this.input,
  });

  final String id;
  final String name;
  final int payDay;

  /// '' ＝口座から、それ以外＝そのカードの請求に含める
  final String method;

  /// 今月までに返済が始まっているか
  final bool started;
  final int remainingCount;
  final int totalCount;
  final DateTime startMonth;
  final DateTime finishMonth;

  /// 今月に払う額（返済期間外は 0）
  final int thisMonthAmount;

  /// 残債（これから払う回のぶん）
  final int remainingAmount;
  final int downPayment;
  final bool hasDownPayment;

  /// 編集を開いたときの入力欄の値
  final LoanInput input;

  bool get isFromAccount => method.isEmpty;

  @override
  bool operator ==(Object other) =>
      other is LoanLine &&
      other.id == id &&
      other.name == name &&
      other.payDay == payDay &&
      other.method == method &&
      other.started == started &&
      other.remainingCount == remainingCount &&
      other.totalCount == totalCount &&
      other.startMonth == startMonth &&
      other.finishMonth == finishMonth &&
      other.thisMonthAmount == thisMonthAmount &&
      other.remainingAmount == remainingAmount &&
      other.downPayment == downPayment &&
      other.hasDownPayment == hasDownPayment &&
      other.input == input;

  @override
  int get hashCode => Object.hash(id, name, payDay, method, started, remainingCount, totalCount, startMonth,
      finishMonth, thisMonthAmount, remainingAmount, downPayment, hasDownPayment, input);
}

/// ローンの入力欄の値（文字のまま。読み方は ViewModel 1 か所で決める）
@immutable
class LoanInput {
  const LoanInput({
    this.name = '',
    this.principalText = '',
    this.countText = '120',
    this.rateText = '0.0',
    this.payDayText = '27',
    this.monthlyText = '',
    this.firstText = '',
    required this.startMonth,
    this.method = '',
    this.downText = '',
    this.downDate,
    this.downMethod = '',
  });

  final String name;
  final String principalText;
  final String countText;
  final String rateText;
  final String payDayText;

  /// 2 回目以降の返済額の指定（空欄＝残りを回数で割る）
  final String monthlyText;

  /// 初回だけ違う金額（空欄＝毎月と同じ）
  final String firstText;
  final DateTime startMonth;
  final String method;
  final String downText;
  final DateTime? downDate;
  final String downMethod;

  @override
  bool operator ==(Object other) =>
      other is LoanInput &&
      other.name == name &&
      other.principalText == principalText &&
      other.countText == countText &&
      other.rateText == rateText &&
      other.payDayText == payDayText &&
      other.monthlyText == monthlyText &&
      other.firstText == firstText &&
      other.startMonth == startMonth &&
      other.method == method &&
      other.downText == downText &&
      other.downDate == downDate &&
      other.downMethod == downMethod;

  @override
  int get hashCode => Object.hash(name, principalText, countText, rateText, payDayText, monthlyText, firstText,
      startMonth, method, downText, downDate, downMethod);
}

/// ダイアログに出す見込み（保存後に予想で使う計算と同じ）
@immutable
class LoanPreview {
  const LoanPreview({
    required this.valid,
    required this.count,
    required this.principal,
    required this.first,
    required this.monthly,
    required this.totalRepayment,
    required this.downPayment,
    required this.totalPrice,
    required this.finishMonth,
  });

  /// 保存できるか（名前があり、回数が 1 回以上）
  final bool valid;
  final int count;
  final int principal;

  /// 初回だけ違う金額（0＝毎月と同じ）
  final int first;

  /// 2 回目以降の毎月の額（回数が 0 なら 0）
  final int monthly;
  final int totalRepayment;
  final int downPayment;

  /// 頭金を含めた総額
  final int totalPrice;

  /// 完済予定の月（回数が 0 なら null）
  final DateTime? finishMonth;
}

@immutable
class LoansState {
  const LoansState({required this.lines, required this.cards, required this.thisMonth, required this.today});

  final List<LoanLine> lines;

  /// 引き落とし方法に出すカード（「その他」は除く）
  final List<String> cards;
  final DateTime thisMonth;

  /// 頭金の支払日を選ぶときの初期値
  final DateTime today;

  @override
  bool operator ==(Object other) =>
      other is LoansState &&
      listEquals(other.lines, lines) &&
      listEquals(other.cards, cards) &&
      other.thisMonth == thisMonth &&
      other.today == today;

  @override
  int get hashCode => Object.hash(Object.hashAll(lines), Object.hashAll(cards), thisMonth, today);
}

final loansViewModelProvider = NotifierProvider.autoDispose<LoansViewModel, LoansState>(LoansViewModel.new);

class LoansViewModel extends Notifier<LoansState> {
  @override
  LoansState build() {
    final calc = ref.watch(householdCalcProvider);
    final now = calc.now;
    final thisMonth = DateTime(now.year, now.month);
    return LoansState(
      lines: [for (final l in calc.loans) _lineOf(l, now)],
      cards: [
        for (final c in calc.billing.cardChoices)
          if (c != BillingRules.kOtherCard && calc.billing.typeOf(c).hasBill) c, // デビット・プリペイドでは、返済が予想に入らない
      ],
      thisMonth: thisMonth,
      today: now,
    );
  }

  static LoanLine _lineOf(Loan l, DateTime now) => LoanLine(
        id: l.id,
        name: l.name,
        payDay: l.payDay,
        method: l.method,
        started: !DateTime(now.year, now.month).isBefore(l.startMonth),
        remainingCount: l.remainingCountAt(now),
        totalCount: l.totalCount,
        startMonth: l.startMonth,
        finishMonth: l.finishMonth,
        thisMonthAmount: l.amountIn(DateTime(now.year, now.month)),
        remainingAmount: l.remainingAmountAt(now),
        downPayment: l.downPayment,
        hasDownPayment: l.hasDownPayment,
        input: LoanInput(
          name: l.name,
          principalText: l.principal.toString(),
          countText: l.totalCount.toString(),
          rateText: rateText(l.interestRate), // ⚠️ 丸めない（1.25% を開いて保存すると 1.3% になっていた）
          payDayText: l.payDay.toString(),
          monthlyText: l.monthlyOverride > 0 ? '${l.monthlyOverride}' : '',
          firstText: l.firstPaymentAmount > 0 ? '${l.firstPaymentAmount}' : '',
          startMonth: l.startMonth,
          method: l.method,
          downText: l.downPayment > 0 ? '${l.downPayment}' : '',
          downDate: l.downPaymentDate,
          downMethod: l.downPaymentMethod,
        ),
      );

  /// 新しく足すときの入力欄の値（返済開始は今月）
  LoanInput newInput() => LoanInput(startMonth: state.thisMonth);

  /// 入力から見込みを出す（保存後に予想で使う Loan の計算そのもの）
  LoanPreview preview(LoanInput input) {
    final v = _read(input);
    final loan = Loan(
      id: '',
      name: '',
      principal: v.principal,
      totalCount: v.count,
      startMonth: input.startMonth,
      interestRate: v.rate,
      monthlyOverride: v.override,
      firstPaymentAmount: v.first,
      downPayment: v.down,
    );
    return LoanPreview(
      valid: input.name.trim().isNotEmpty && v.count > 0,
      count: v.count,
      principal: v.principal,
      first: v.first,
      monthly: v.count > 0 ? loan.monthlyAmount : 0,
      totalRepayment: v.count > 0 ? loan.totalRepayment : 0,
      downPayment: v.down,
      totalPrice: loan.totalPrice,
      finishMonth: v.count > 0 ? loan.finishMonth : null,
    );
  }

  /// 保存する（[id] が null なら追加）。入力に問題があれば理由を返す（保存しない）
  String? save(String? id, LoanInput input) {
    final v = _read(input);
    if (input.name.trim().isEmpty) return '名前を入力してください';
    if (v.count <= 0) return '返済回数を入力してください';
    if (paymentCountProblem(v.count) case final problem?) return '返済回数は$problem';
    if (v.problem case final problem?) return problem;
    // ⚠️ 以前は額だけのとき、追加では頭金を黙って捨て、編集では見込みに入らないまま保存していた
    if (v.down > 0 && input.downDate == null) return '頭金の支払日を選んでください';
    final repo = ref.read(commitmentRepositoryProvider);
    final start = DateTime(input.startMonth.year, input.startMonth.month);
    if (id == null) {
      final hasDown = v.down > 0; // 頭金も同じ取引で入れる
      repo.addLoan(
        name: input.name,
        principal: v.principal,
        totalCount: v.count,
        startMonth: start,
        interestRate: v.rate,
        payDay: v.payDay,
        method: input.method,
        monthlyOverride: v.override,
        firstPaymentAmount: v.first,
        downPayment: hasDown ? v.down : 0,
        downPaymentDate: hasDown ? input.downDate : null,
        downPaymentMethod: hasDown ? input.downMethod : '',
      );
      return null;
    }
    // ⚠️ 開いている間に消えていたら（ほかの端末の同期・取り込みなど）、何も変えずに知らせる
    if (!ref.read(householdCalcProvider).loans.any((l) => l.id == id)) return 'このローンは削除されています';
    // 💡 書き換えは取引の中で当てる（以前の画面と同じ値を入れる）
    _undo.offer(
        '「${input.name.trim()}」を変更しました',
        () => repo.updateLoan(
            id,
            (l) => l.copyWith(
                name: input.name.trim(),
                principal: v.principal,
                totalCount: v.count,
                startMonth: start,
                interestRate: v.rate,
                payDay: v.payDay,
                method: input.method,
                monthlyOverride: v.override,
                firstPaymentAmount: v.first,
                downPayment: v.down,
                downPaymentDate: input.downDate,
                downPaymentMethod: input.downMethod)));
    return null;
  }

  UndoNotifier get _undo => ref.read(undoProvider.notifier);

  void remove(LoanLine line) =>
      _undo.offer('「${line.name}」を削除しました', () => ref.read(commitmentRepositoryProvider).removeLoan(line.id));

  // 💡 空欄は 0（返済日は 27 日）。読めない・範囲の外の欄があれば [problem]（見込みの計算では 0 として扱い、保存はしない）。
  //   ⚠️ 以前は読めない欄も黙って 0 で保存していた（元金を「1,000,000」と打つと 0 円のローンになった）
  static ({int principal, int count, double rate, int payDay, int override, int first, int down, String? problem}) _read(
      LoanInput i) {
    final principal = readYenInput(i.principalText, label: '借入総額', empty: 0);
    final rate = readRateInput(i.rateText, label: '年利', empty: 0);
    final payDay = readDayInput(i.payDayText, label: '返済日', empty: 27);
    final first = readYenInput(i.firstText, label: '初回の金額', empty: 0);
    final monthly = readYenInput(i.monthlyText, label: '2回目以降の返済額', empty: 0);
    final down = readYenInput(i.downText, label: '頭金', empty: 0);
    return (
      principal: principal.value ?? 0,
      count: parseIntInput(i.countText) ?? 0,
      rate: rate.value ?? 0,
      payDay: payDay.value ?? 27,
      override: monthly.value ?? 0,
      first: first.value ?? 0,
      down: down.value ?? 0,
      problem: principal.problem ?? rate.problem ?? payDay.problem ?? first.problem ?? monthly.problem ?? down.problem,
    );
  }
}
