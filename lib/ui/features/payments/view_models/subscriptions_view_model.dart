// 💡 支払い管理の「定期」タブの ViewModel（Phase 5-5b）。
//   ・開始月・終了月（最初・最後の利用月）と支払い方法から「口座から落ちる月」を出す（BillingRules 1 か所）
//   ・終了した定期は、消さずに「終了」として一覧の下に残す（払っていた月の支出の根拠）
//   ・追加・設定の変更・削除は Repository の取引
// ⚠️ 行はモデル（Subscription）を持たず値を写す。画面がモデルを書き換えないように。
import 'package:flutter/foundation.dart' show immutable, listEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/providers.dart';
import '../../../../app/undo.dart';
import '../../../../domain/models/money.dart' show kManualPayMethod;
import '../../../../domain/rules/value_limits.dart';

/// 支払い方法の種類（'' ＝口座振替、kManualPayMethod＝手動、それ以外＝カード名）
enum SubscriptionMethodKind { account, manual, card }

SubscriptionMethodKind subscriptionMethodKindOf(String method) => method.isEmpty
    ? SubscriptionMethodKind.account
    : (method == kManualPayMethod ? SubscriptionMethodKind.manual : SubscriptionMethodKind.card);

/// 手動で払う、を表す支払い方法の値（画面のチップで使う）
const String manualPayMethod = kManualPayMethod;

/// 定期支払い 1 件（値だけを写す）
@immutable
class SubscriptionLine {
  const SubscriptionLine({
    required this.id,
    required this.title,
    required this.amount,
    required this.payDay,
    required this.method,
    required this.methodLabel,
    required this.startMonth,
    required this.endMonth,
    required this.ended,
  });

  final String id;
  final String title;
  final int amount;
  final int payDay;

  /// '' ＝口座振替、kManualPayMethod＝手動、それ以外＝カード名
  final String method;
  final String methodLabel;

  /// 最初の利用月（null＝以前の版のデータ。どの月にも載せる）
  final DateTime? startMonth;

  /// 最後の利用月（この月も含む。null＝終了しない）
  final DateTime? endMonth;

  /// 終了月を過ぎた
  final bool ended;

  @override
  bool operator ==(Object other) =>
      other is SubscriptionLine &&
      other.id == id &&
      other.title == title &&
      other.amount == amount &&
      other.payDay == payDay &&
      other.method == method &&
      other.methodLabel == methodLabel &&
      other.startMonth == startMonth &&
      other.endMonth == endMonth &&
      other.ended == ended;

  @override
  int get hashCode => Object.hash(id, title, amount, payDay, method, methodLabel, startMonth, endMonth, ended);
}

@immutable
class SubscriptionsState {
  const SubscriptionsState({required this.lines, required this.cards, required this.thisMonth});

  final List<SubscriptionLine> lines;

  /// 支払い方法に出すカード（「その他」も含む。以前と同じ）
  final List<String> cards;

  /// 今月（新規の開始月の初期値・未設定から ◀ ▶ を押したときの出発点）
  final DateTime thisMonth;

  @override
  bool operator ==(Object other) =>
      other is SubscriptionsState &&
      listEquals(other.lines, lines) &&
      listEquals(other.cards, cards) &&
      other.thisMonth == thisMonth;

  @override
  int get hashCode => Object.hash(Object.hashAll(lines), Object.hashAll(cards), thisMonth);
}

final subscriptionsViewModelProvider =
    NotifierProvider.autoDispose<SubscriptionsViewModel, SubscriptionsState>(SubscriptionsViewModel.new);

class SubscriptionsViewModel extends Notifier<SubscriptionsState> {
  @override
  SubscriptionsState build() {
    final calc = ref.watch(householdCalcProvider);
    final lines = [
      for (final s in calc.subscriptions)
        SubscriptionLine(
          id: s.id,
          title: s.title,
          amount: s.amount,
          payDay: s.payDay,
          method: s.method,
          methodLabel: s.methodLabel,
          startMonth: s.startMonth,
          endMonth: s.endMonth,
          ended: s.hasEndedBy(calc.now),
        ),
    ];
    return SubscriptionsState(
      lines: [...lines.where((l) => !l.ended), ...lines.where((l) => l.ended)],
      cards: calc.billing.cardChoices,
      thisMonth: DateTime(calc.now.year, calc.now.month),
    );
  }

  /// [usedMonth] に使ったぶんが口座から落ちる月（月が未設定なら null）
  DateTime? drawMonthOf(String method, DateTime? usedMonth) =>
      ref.read(householdCalcProvider).billing.subscriptionDrawMonthOf(method, usedMonth);

  static String? _periodProblem(DateTime? startMonth, DateTime? endMonth) =>
      startMonth != null && endMonth != null && endMonth.isBefore(startMonth) ? '終了月は、開始月と同じか後の月にしてください' : null;

  /// 定期支払いを足す。入力に問題があれば理由を返す（保存しない）
  /// 💡 以前は名前・金額が空のまま、支払日 0 日や 40 日のままでも保存できた
  String? add({
    required String title,
    required String amountText,
    required String payDayText,
    required String method,
    required DateTime? startMonth,
    DateTime? endMonth,
  }) {
    final amount = parseIntInput(amountText) ?? 0;
    final day = readDayInput(payDayText, label: '支払日');
    if (title.trim().isEmpty) return 'サービス名を入力してください';
    if (amount <= 0) return '金額を入力してください';
    if (yenProblem(amount) case final problem?) return problem;
    final payDay = day.value;
    if (payDay == null) return day.problem;
    if (_periodProblem(startMonth, endMonth) case final problem?) return problem;
    ref.read(commitmentRepositoryProvider).addSubscription(
          title: title.trim(),
          amount: amount,
          payDay: payDay,
          method: method,
          startMonth: startMonth,
          endMonth: endMonth,
        );
    return null;
  }

  /// 支払い方法・開始月（null は未設定＝どの月にも載せる）・終了月（null は終了しない）を変える。
  /// 入力に問題があれば理由を返す（保存しない）
  String? edit(SubscriptionLine line, {required String method, required DateTime? startMonth, required DateTime? endMonth}) {
    if (_periodProblem(startMonth, endMonth) case final problem?) return problem;
    _undo.offer(
        '「${line.title}」を変更しました',
        () => ref
            .read(commitmentRepositoryProvider)
            .editSubscription(line.id, method: method, startMonth: startMonth, endMonth: endMonth));
    return null;
  }

  UndoNotifier get _undo => ref.read(undoProvider.notifier);

  void remove(SubscriptionLine line) =>
      _undo.offer('「${line.title}」を削除しました', () => ref.read(commitmentRepositoryProvider).removeSubscription(line.id));
}
