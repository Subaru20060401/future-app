// 💡 支払い管理の「カード」タブ（カードの明細の一覧）の ViewModel（Phase 5-5a）。
//   ・月（利用日・支払日の月）・カード・検索で絞り込み、並べ替えて出す。銀行の引落確定は既定で出さない
//   ・合計と「うち分割」は計算の paymentListTotals 1 か所（画面では足さない）
//   ・明細の操作（利用先のメモ・支払済み・削除・Amazon の付け替え・分割への変更）は Repository の取引
//   ・閉じたら（支払いの画面を離れたら）絞り込みも捨てる（以前の画面と同じ。次に開くと今月・すべてのカードから）
// ⚠️ 行はモデル（Payment）を持たず値を写す。画面がモデルを書き換えないように。
import 'package:flutter/foundation.dart' show immutable, listEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/providers.dart';
import '../../../../app/undo.dart';
import '../../../../domain/household/household_calc.dart';
import '../../../../domain/household/keys.dart' show isAmazonSourceId;
import '../../../../domain/models/money.dart';
import '../../../../domain/rules/billing_rules.dart';
import '../../../../domain/rules/card_type.dart';
import '../../../../domain/rules/installment_rules.dart' as installment_rules;

/// 明細の並べ替え
enum PaymentSort { dateAsc, dateDesc, amountAsc, amountDesc }

/// 明細 1 行（値だけを写す）
@immutable
class PaymentLine {
  const PaymentLine({
    required this.id,
    required this.cardName,
    required this.amount,
    required this.paymentDate,
    required this.source,
    required this.note,
    required this.paid,
    required this.infoOnly,
    required this.canMoveCard,
    required this.canInstallment,
  });

  factory PaymentLine.of(Payment p, CardType type) => PaymentLine(
        id: p.id,
        cardName: p.cardName,
        amount: p.amount,
        paymentDate: p.paymentDate,
        source: p.source,
        note: p.note,
        paid: p.paid,
        infoOnly: p.infoOnly,
        canMoveCard: isAmazonSourceId(p.sourceId),
        canInstallment: installment_rules.canConvertToInstallment(p, type),
      );

  final String id;
  final String cardName;
  final int amount;
  final DateTime paymentDate;
  final PaymentSource source;
  final String note;
  final bool paid;

  /// 記録のみ（他のカードで計上済み。合計にも予想にも入れない）
  final bool infoOnly;

  /// 支払いカードを付け替えられるか（Amazon の明細だけ）
  final bool canMoveCard;

  /// 分割へ変えられるか（金額・カード・明細の種類）
  final bool canInstallment;

  /// 状態を文字で（色や取り消し線だけで伝えない）。ふつうの明細は null
  String? get statusLabel => infoOnly ? '記録のみ' : (paid ? '支払済み' : null);

  @override
  bool operator ==(Object other) =>
      other is PaymentLine &&
      other.id == id &&
      other.cardName == cardName &&
      other.amount == amount &&
      other.paymentDate == paymentDate &&
      other.source == source &&
      other.note == note &&
      other.paid == paid &&
      other.infoOnly == infoOnly &&
      other.canMoveCard == canMoveCard &&
      other.canInstallment == canInstallment;

  @override
  int get hashCode =>
      Object.hash(id, cardName, amount, paymentDate, source, note, paid, infoOnly, canMoveCard, canInstallment);
}

/// 分割の見込み（金利と月額）
typedef InstallmentPlan = ({double rate, bool free, int monthly});

@immutable
class CardPaymentsState {
  const CardPaymentsState({
    required this.month,
    required this.cards,
    required this.filterCard,
    required this.sort,
    required this.showBank,
    required this.search,
    required this.rows,
    required this.shownTotal,
    required this.installmentPart,
  });

  /// 表示している月（利用日・支払日がこの月の明細）
  final DateTime month;

  /// この月に明細があるカード（名前の順）
  final List<String> cards;

  /// 絞り込んでいるカード（null＝すべて）
  final String? filterCard;
  final PaymentSort sort;

  /// 銀行の引落確定も出すか（既定は出さない）
  final bool showBank;
  final String search;

  /// 絞り込み・並べ替えたあとの明細
  final List<PaymentLine> rows;

  /// 並んでいる明細の合計（記録のみは除く）
  final int shownTotal;

  /// 「うち分割」（カードの請求に足し込む分割。検索中は 0）
  final int installmentPart;

  /// 見出しの合計（＝明細＋分割。分割は合計に含む内数として別の行にも出す）
  int get total => shownTotal + installmentPart;

  bool get searching => search.trim().isNotEmpty;

  @override
  bool operator ==(Object other) =>
      other is CardPaymentsState &&
      other.month == month &&
      listEquals(other.cards, cards) &&
      other.filterCard == filterCard &&
      other.sort == sort &&
      other.showBank == showBank &&
      other.search == search &&
      listEquals(other.rows, rows) &&
      other.shownTotal == shownTotal &&
      other.installmentPart == installmentPart;

  @override
  int get hashCode => Object.hash(month, Object.hashAll(cards), filterCard, sort, showBank, search,
      Object.hashAll(rows), shownTotal, installmentPart);
}

final cardPaymentsViewModelProvider =
    NotifierProvider.autoDispose<CardPaymentsViewModel, CardPaymentsState>(CardPaymentsViewModel.new);

class CardPaymentsViewModel extends Notifier<CardPaymentsState> {
  // 💡 絞り込みは家計データが変わって build が走り直しても保つ（Notifier は作り直されない）
  DateTime? _month;
  String? _filterCard;
  // 💡 最初から日付が新しい順（最近の利用を上に）
  PaymentSort _sort = PaymentSort.dateDesc;
  bool _showBank = false;
  String _search = '';

  @override
  CardPaymentsState build() {
    final calc = ref.watch(householdCalcProvider);
    // 💡 初期は今月（「今日」は時計から）
    _month ??= DateTime(calc.now.year, calc.now.month);
    return _stateOf(calc);
  }

  void _emit() => state = _stateOf(ref.read(householdCalcProvider));

  // ───── 絞り込み・並べ替え ─────

  void previousMonth() {
    _month = DateTime(_month!.year, _month!.month - 1);
    _emit();
  }

  void nextMonth() {
    _month = DateTime(_month!.year, _month!.month + 1);
    _emit();
  }

  /// カードで絞り込む（null＝すべて）
  void setFilterCard(String? card) {
    _filterCard = card;
    _emit();
  }

  void setSort(PaymentSort s) {
    _sort = s;
    _emit();
  }

  void setShowBank(bool v) {
    _showBank = v;
    _emit();
  }

  void setSearch(String q) {
    _search = q;
    _emit();
  }

  // ───── 明細の操作 ─────

  void setNote(String id, String note) => ref.read(cardRepositoryProvider).setPaymentNote(id, note);

  void togglePaid(String id) => ref.read(cardRepositoryProvider).togglePaid(id);

  /// 削除＝ゴミ箱へ（ゴミ箱から戻せる。取り込み直しても復活しない）
  /// 💡 確認は出さない（すぐ元に戻せて、ゴミ箱にも残る）
  void remove(String id) =>
      _undo.offer('明細をゴミ箱に移しました', () => ref.read(cardRepositoryProvider).removePayment(id));

  UndoNotifier get _undo => ref.read(undoProvider.notifier);

  /// Amazon の明細の付け替え先（「その他」は選ばせない）
  List<String> amazonTargets() => [
        for (final c in ref.read(householdCalcProvider).billing.cardChoices)
          if (c != BillingRules.kOtherCard) c,
      ];

  /// Amazon の明細を実際に使ったカードへ付け替える。付け替え先に同じ日・同じ金額の明細があれば
  /// 二重になるので記録のみにして false を返す
  bool moveAmazon(String id, String card) => _undo.offerFor(
      (moved) => moved ? '$card の支出に計上しました' : null, () => ref.read(cardRepositoryProvider).moveAmazonPaymentTo(id, card));

  /// その明細がどの引き落としに入るか（明細の詳細に出す）。銀行の確定・記録のみ・請求の無いカード（デビットなど）は null
  /// 💡 予想・確認待ちと同じ請求から取る（締め日を変えても、処理済みの請求に入っていた明細はその請求のまま）
  ({DateTime? drawDate, String closingLabel})? drawOf(PaymentLine p) {
    final calc = ref.read(householdCalcProvider), billing = calc.billing;
    if (p.source == PaymentSource.bank || p.infoOnly || billing.excludedFromDraw(p.cardName)) return null;
    final payment = calc.payments.where((e) => e.id == p.id).firstOrNull;
    final date = payment == null || !calc.cardPaymentDays.containsKey(p.cardName) ? null : calc.bills.billOf(payment)?.date;
    return (drawDate: date, closingLabel: billing.closingLabelOf(p.cardName));
  }

  /// 分割の見込み（金利はカードの規則と設定から。保存の計算と同じ）
  InstallmentPlan installmentPlanOf(String card, int amount, int count) =>
      installment_rules.installmentPlanOf(ref.read(householdCalcProvider).cardInterestRates, card, typeOf(card), amount, count);

  /// 分割にできる最低の金額（カードの規則）
  int minInstallmentAmountOf(String card) => installment_rules.minInstallmentAmount(typeOf(card));

  /// カードの支払い方
  CardType typeOf(String card) => ref.read(householdCalcProvider).billing.typeOf(card);

  /// 分割の回数の入力に問題があれば理由（分割の規則）
  static String? countProblemOf(int count) => installment_rules.installmentCountProblem(count);

  /// 明細を分割払いへ変える（2 回以上。明細はカードの請求から外し、分割としてカードの請求に足す）
  void convertToInstallment(String id, int count) {
    if (countProblemOf(count) != null) return;
    _undo.offer('明細を$count回の分割払いに変えました',
        () => ref.read(commitmentRepositoryProvider).convertPaymentToInstallment(id, count));
  }

  CardPaymentsState _stateOf(HouseholdCalc calc) {
    final month = _month!;
    bool sameMonth(DateTime d) => d.year == month.year && d.month == month.month;
    var list = [
      for (final p in calc.payments)
        if (sameMonth(p.paymentDate) && (_showBank || p.source != PaymentSource.bank)) p,
    ];
    final cards = list.map((p) => p.cardName).toSet().toList()..sort();
    // ⚠️ この月に無いカードで絞っていたら外す（以前の画面と同じく、月を戻しても元には戻さない）
    if (_filterCard != null && !cards.contains(_filterCard)) _filterCard = null;
    final card = _filterCard;
    if (card != null) list = [for (final p in list) if (p.cardName == card) p];
    list = [for (final p in list) if (_matches(p)) p];
    switch (_sort) {
      case PaymentSort.dateAsc:
        list.sort((a, b) => a.paymentDate.compareTo(b.paymentDate));
      case PaymentSort.dateDesc:
        list.sort((a, b) => b.paymentDate.compareTo(a.paymentDate));
      case PaymentSort.amountAsc:
        list.sort((a, b) => a.amount.compareTo(b.amount));
      case PaymentSort.amountDesc:
        list.sort((a, b) => b.amount.compareTo(a.amount));
    }
    final totals = calc.expense.paymentListTotals(
      month: month,
      shown: list,
      card: card,
      searching: _search.trim().isNotEmpty,
    );
    return CardPaymentsState(
      month: month,
      cards: cards,
      filterCard: card,
      sort: _sort,
      showBank: _showBank,
      search: _search,
      rows: [for (final p in list) PaymentLine.of(p, calc.billing.typeOf(p.cardName))],
      shownTotal: totals.shownTotal,
      installmentPart: totals.installmentPart,
    );
  }

  // 検索語に一致するか（カード名・利用先・金額のどれか。数字だけなら金額の部分一致でも探す＝3000 / 300）
  bool _matches(Payment p) {
    final q = _search.trim();
    if (q.isEmpty) return true;
    final lower = q.toLowerCase();
    if (p.cardName.toLowerCase().contains(lower)) return true;
    if (p.note.toLowerCase().contains(lower)) return true;
    final digits = q.replaceAll(RegExp(r'[^0-9]'), '');
    return digits.isNotEmpty && p.amount.toString().contains(digits);
  }
}
