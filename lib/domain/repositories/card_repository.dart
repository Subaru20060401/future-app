// 💡 カードと明細の Repository の抽象（設計 §1・§15 A2。実装は lib/data/repositories）。
//   明細（手入力・メール由来）・ゴミ箱と墓石・メモ・Amazon の付け替え・請求の月・カードの設定（引落日・締め日・画像・金利）・
//   カード名の変更とまとめ。
//   ⚠️ カード名は明細・分割・定期・ローン・予算・墓石のキーに「文字列として」散らばっている。名前を変えるときは
//     renameOrMergeCard 1 回の取引で全部を張り替える（test/card_alias_test.dart で全部の行き先を固定している）。
//   Gmail の作り直し（reconcilePayments）もここ。照合の本体は lib/domain/gmail/reconcile.dart（Phase 4-6f）。
import '../gmail/reconcile.dart';
import '../models/models.dart';
import '../rules/card_type.dart';

/// まだ処理していない請求（[card]）。同じ月の [handled] の請求は処理済み
///   [UnsettledBill.waiting]＝いま確認待ちに出ているか（false なら、引き落とし日を過ぎると出る）
typedef UnsettledBill = ({String card, String handled, DateTime date, int amount, bool waiting});

abstract interface class CardRepository {
  /// 明細を足す（ID は新しく振る。メモは前後の空白を落とす）
  void addPayment({
    required String cardName,
    required int amount,
    required DateTime date,
    PaymentSource source = PaymentSource.manual,
    String note = '',
  });

  /// 支払い済みの印を切り替える（無い ID なら StateError）
  void togglePaid(String id);

  /// ゴミ箱へ移し、墓石（sourceId と重複判定キー）を記録する（Gmail の作り直しで復活させない）。無ければ何もしない
  void removePayment(String id);

  /// ゴミ箱から戻し、墓石も外す（また取り込みの対象にする）。無ければ何もしない
  void restorePayment(String id);

  /// ゴミ箱から完全に消す（墓石は残す＝取り込みでも復活させない）
  void deleteFromTrash(String id);

  /// ゴミ箱を空にする（墓石は残す）
  void emptyTrash();

  /// 利用先のメモを書く。メール由来の明細は sourceId で別にも覚える（作り直しで消えないように）。無い ID なら何もしない
  void setPaymentNote(String paymentId, String note);

  /// Amazon の明細を実際に使ったカードへ付け替える。付け替えたら true。
  /// そのカードに同じ日・同じ金額の本物の明細があれば、二重になるので付け替えを取り消して記録のみにし、false
  bool moveAmazonPaymentTo(String paymentId, String cardName);

  /// 判定できない銀行確定の請求の月を利用者が選ぶ（null で選択を取り消す）
  void setBankBillMonth(Payment p, DateTime? billMonth);

  /// カード名を変える／2 枚を 1 枚にまとめる（[to] が未登録なら名前の変更で、引落日と締め日を引き継ぐ）。
  /// 同じ名前・空の名前なら何もしない。支払い方も引き継ぐ（引かれ方の違う 2 枚は、先に BillingRules.canMerge で断る）。
  /// 同じ月の請求が片方だけ処理済み（引いた・確認した）なら、まとめずに、先に処理してもらう方を返す
  UnsettledBill? renameOrMergeCard(String from, String to);

  void setCardPaymentDay(String cardName, int day);

  /// 締め日（1〜31 に収める。31＝月末）
  void setCardClosingDay(String cardName, int day);

  /// 設定の画面の保存（締め日・引落日・支払い方を 1 回で）。支払い方を変えられなければ、何も変えずに false
  bool saveCard(String cardName, {required int closingDay, required int paymentDay, required CardType type});

  /// 支払い方（クレジット・デビットなど）。分割払い・ローンに使っているカードをデビット・プリペイドにはできない（false。何も変えない）
  bool setCardType(String cardName, CardType type);

  /// カードを設定から外す（明細は消さない）
  void removeCard(String cardName);

  /// 自分の画像を設定する（null・空なら既定のマーク）。保存まで成功したら true。
  /// ⚠️ 保存に失敗したら前の画像に戻して（それも保存して）false
  Future<bool> setCardIcon(String cardName, String? pngBase64);

  /// 分割の年率（%）
  void setInterestRate(String card, double rate);

  /// Gmail の取得結果を正本として、確認できた範囲の自動明細を作り直す（中身は lib/domain/gmail/reconcile.dart）。
  /// 自動明細の (追加, 削除) の件数を返す。
  /// ⚠️ 1 件でも取得に失敗したら呼ばない（呼び出し側が決める）。変わらなくても保存する（以前と同じ）
  ({int added, int removed}) reconcilePayments(Iterable<MailPayment> items,
      {DateTime? since, Map<String, DateTime>? mailReceivedAt});

  /// 初回の全期間取得が済んだ印を付ける（済んでいれば何もしない＝保存しない）
  void markGmailSynced();
}
