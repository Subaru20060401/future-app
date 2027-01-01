// 💡 カードの支払い方（docs/bill-and-debit-design.md §5）。
//   デビットか・プリペイドか・Amazon が三井住友の請求に入るか・分割の規則は、全部ここから決まる。
//   ⚠️ カードの名前の文字で判定しない（名前は本人が自由に変えられる。「三菱UFJデビット」を「生活用」に変えると、もう引いた利用を
//     翌月のカードの引き落としとしてもう一度引いていた。2026-12-24。F6）。名前を見てよいのは [CardType.ofName] だけ
//     （設定が無いカードの既定。読むときは必ず BillingRules.typeOf を通す）
enum CardType {
  credit('クレジット', 'あとで請求・引き落とし'),
  debit('デビット', '使った時点で口座から引かれる'),
  prepaid('プリペイド', 'チャージ済みの残高から払う'),
  smbc('クレジット（三井住友カード）', 'あとで請求・引き落とし。Amazonマスターの分も、この請求に入ります'),
  amazon('クレジット（Amazonマスター）', 'あとで請求・引き落とし。三井住友カードの引落確定が来た月は、その中に入ります');

  const CardType(this.label, this.note);

  /// 画面に出す名前と、引かれ方の説明
  final String label;
  final String note;

  /// カードの引き落とし（ひと月分の請求）があるか
  bool get hasBill => this != debit && this != prepaid;

  /// まとめて 1 枚にできるか（お金の引かれ方が同じ）
  bool settlesLike(CardType other) => this == other || hasBill && other.hasBill;

  /// 名前から決める既定
  static CardType ofName(String name) {
    if (name.contains('デビット')) return debit;
    if (name.contains('ポイントペイ')) return prepaid;
    if (name.contains('Amazon') || name.contains('アマゾン')) return amazon;
    if (name.contains('OLIVE') || name.contains('三井')) return smbc;
    return credit;
  }
}

/// Amazon の明細を付け替えないときのカード（既定で Amazonマスター として計上する）
const String kAmazonDefaultCard = 'Amazonマスター';
