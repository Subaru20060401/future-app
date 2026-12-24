// 💡 カードの締め日・引き落とし日のシートの ViewModel（Phase 5-6b。以前は設定の画面の中）。
//   カードの一覧（設定に登録したカード。登録した順）と、銀行・カード会社のメールに出てくる未確認の請求名。
//   締め日は 31＝月末締め。引き落とし日が土日祝なら翌営業日にずれる（ずらすのは予想の計算。ここでは日だけ持つ）。
// ⚠️ 締め日・引落日は予想の引き落とし日・請求の月を決める。読めない入力を黙って既定の日にしない（下の「直したこと」）。
import 'package:flutter/foundation.dart' show immutable, listEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/providers.dart';
import '../../../../domain/rules/card_type.dart';
import '../../../../domain/rules/value_limits.dart';
import '../../../core/unsettled_bill_text.dart';

/// 設定に登録したカード 1 枚
@immutable
class CardDaysRow {
  const CardDaysRow(
      {required this.name, required this.type, required this.closingDay, required this.paymentDay, required this.icon});

  final String name;
  final CardType type;

  /// 締め日（31＝月末締め）
  final int closingDay;
  final int paymentDay;

  /// 自分の画像（null＝既定のマーク）
  final String? icon;

  bool get monthEnd => closingDay >= 31;

  @override
  bool operator ==(Object other) =>
      other is CardDaysRow &&
      other.name == name &&
      other.type == type &&
      other.closingDay == closingDay &&
      other.paymentDay == paymentDay &&
      other.icon == icon;

  @override
  int get hashCode => Object.hash(name, type, closingDay, paymentDay, icon);
}

@immutable
class CardDaysState {
  const CardDaysState({required this.cards, required this.unregistered});

  final List<CardDaysRow> cards;

  /// 明細に出てくるが、登録したカード・ローンと対応づいていない請求名（名前と明細の件数）
  final List<({String name, int count})> unregistered;

  @override
  bool operator ==(Object other) =>
      other is CardDaysState && listEquals(other.cards, cards) && listEquals(other.unregistered, unregistered);

  @override
  int get hashCode => Object.hash(Object.hashAll(cards), Object.hashAll(unregistered));
}

final cardDaysProvider = Provider.autoDispose<CardDaysState>((ref) {
  final calc = ref.watch(householdCalcProvider);
  return CardDaysState(
    cards: [
      for (final e in calc.cardPaymentDays.entries)
        CardDaysRow(
          name: e.key,
          type: calc.billing.typeOf(e.key),
          closingDay: calc.billing.closingDayOf(e.key),
          paymentDay: e.value,
          icon: calc.cardIcons[e.key],
        ),
    ],
    unregistered: calc.unregisteredCardNames,
  );
});

/// 名前を変えるときの扱い
enum CardRenameKind {
  /// 空・同じ名前 → 何もしない
  nothing,

  /// まだ無い名前へ → 名前を変える
  rename,

  /// 既にあるカードの名前へ → その 1 枚にまとめる（取り消しにくいので確認する）
  merge,
}

final cardDaysActionsProvider = Provider<CardDaysActions>(CardDaysActions.new);

class CardDaysActions {
  CardDaysActions(this._ref);

  final Ref _ref;

  /// 日の入力を読む（前後の空白は無視）。1〜31 でなければ null
  static int? dayOf(String text) => readDayInput(text, label: '日').value;

  bool _exists(String card) => _ref.read(householdCalcProvider).cardPaymentDays.containsKey(card);

  String? _checkDays(String closingText, String paymentText) {
    if (dayOf(closingText) == null) return '締め日は 1〜31 の数字で入力してください（31＝月末締め）';
    if (dayOf(paymentText) == null) return '引き落とし日は 1〜31 の数字で入力してください';
    return null;
  }

  /// カードを追加する。入力に問題があれば理由を返す（何も変えない）
  /// ⚠️ 以前は読めない日を黙って既定（締め日 31・引落日 27）にし、範囲外は 1〜31 に丸めていた。
  ///   既にあるカードの名前を入れると、そのカードの締め日・引落日を黙って上書きしていた
  String? addCard(String nameText, String closingText, String paymentText, {CardType? type}) {
    final name = nameText.trim();
    if (name.isEmpty) return 'カード名を入力してください';
    if (_exists(name)) return 'このカードはもう登録されています（締め日・引落日はカードのメニューから変えられます）';
    final err = _checkDays(closingText, paymentText);
    if (err != null) return err;
    return _save(name, closingText, paymentText, type);
  }

  String? _save(String card, String closingText, String paymentText, CardType? type) {
    final to = type ?? typeOf(card);
    final saved = _ref.read(cardRepositoryProvider)
        .saveCard(card, closingDay: dayOf(closingText)!, paymentDay: dayOf(paymentText)!, type: to);
    return saved ? null : _typeProblem(to);
  }

  /// その名前のカードの支払い方（まだ選んでいないときの既定。名前から決まる）
  CardType typeOf(String nameText) => _ref.read(householdCalcProvider).billing.typeOf(nameText.trim());

  static String _typeProblem(CardType type) => '分割払い・ローンに使っているカードは、${type.label}にできません';

  /// 支払い方・締め日・引き落とし日を変える。入力に問題があれば理由を返す（何も変えない）
  /// ⚠️ 開いている間に一覧から外されていたら、書くと外したカードが戻ってくるので書かない
  String? saveDays(String card, String closingText, String paymentText, {CardType? type}) {
    if (!_exists(card)) return 'このカードは一覧から外されています';
    final err = _checkDays(closingText, paymentText);
    if (err != null) return err;
    return _save(card, closingText, paymentText, type);
  }

  /// アイコンを保存する（null＝既定のマークに戻す）。保存まで成功したら true（失敗したら元のアイコンのまま）
  Future<bool> setIcon(String card, String? pngBase64) => _ref.read(cardRepositoryProvider).setCardIcon(card, pngBase64);

  /// 名前を変えるときの扱い（入力は前後の空白を除いて比べる）
  CardRenameKind renameKindOf(String card, String toText) {
    final to = toText.trim();
    if (to.isEmpty || to == card) return CardRenameKind.nothing;
    return _exists(to) ? CardRenameKind.merge : CardRenameKind.rename;
  }

  /// 名前を変える・まとめる（明細・分割・定期・ローン・予算・重複防止の記録・アイコンも付け替わる）
  /// まとめられなければ理由を返す
  String? rename(String card, String toText) {
    final to = toText.trim();
    if (cardMergeProblem(_ref.read(householdCalcProvider).billing, card, to) case final reason?) return reason;
    final blocked = _ref.read(cardRepositoryProvider).renameOrMergeCard(card, to);
    return blocked == null ? null : unsettledBillText(blocked);
  }

  /// 一覧から外す（明細は消さない）
  void remove(String card) => _ref.read(cardRepositoryProvider).removeCard(card);
}
