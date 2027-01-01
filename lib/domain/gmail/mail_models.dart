// 💡 メールから読み取ったものの型（Phase 4-5 で gmail_service.dart から移した。中身は以前のまま）。
//   ⚠️ lib/domain なので dart:* と lib/domain だけを import する。Gmail の API の型（gmail.Message）は知らない。
//     本文・件名・受信日時は Service（gmail_service.dart）が取り出して MailText で渡す。

// 💡 メールの種別: 利用通知 / カード請求予定 / 銀行引落確定
enum MailKind { usage, billing, bank }

extension MailKindLabel on MailKind {
  String get label {
    switch (this) {
      case MailKind.bank:
        return '銀行確定';
      case MailKind.billing:
        return '請求予定';
      case MailKind.usage:
        return '利用';
    }
  }
}

// 💡 メールから読み取った「支払い候補」
class ParsedPayment {
  final String cardName;
  final int amount;
  final DateTime date;
  final String snippet;
  final MailKind kind;
  final String sourceId; // メール由来の一意キー（同一メールの重複取得のみ排除）
  final String note; // 利用先（店舗名）など

  ParsedPayment({
    required this.cardName,
    required this.amount,
    required this.date,
    required this.snippet,
    required this.kind,
    required this.sourceId,
    this.note = '',
  });
}

// 💡 Amazonは「注文メールの金額」と「発送メールの日付」を注文番号で突き合わせるため、
//   支払いそのものではなく、メールから読んだ材料をキャッシュする。
class AmazonFact {
  final String orderNo; // 注文番号（空＝読めなかった）
  final int amount; // 0＝このメールからは金額不明
  final int epochMs; // 発送日/注文日
  final String snippet;
  final String note;

  const AmazonFact({
    required this.orderNo,
    this.amount = 0,
    required this.epochMs,
    this.snippet = '',
    this.note = '',
  });

  Map<String, dynamic> toJson() => {
        'o': orderNo,
        'm': amount,
        't': epochMs,
        if (snippet.isNotEmpty)
          's': snippet.length > 120 ? snippet.substring(0, 120) : snippet,
        if (note.isNotEmpty) 'n': note,
      };

  static AmazonFact fromJson(Map<String, dynamic> j) => AmazonFact(
        orderNo: j['o'] as String? ?? '',
        amount: j['m'] as int? ?? 0,
        epochMs: j['t'] as int? ?? 0,
        snippet: j['s'] as String? ?? '',
        note: j['n'] as String? ?? '',
      );
}

// 💡 解析に渡すメール 1 通（Gmail の API の型から取り出した文字と日時）。
//   本文は使うときにだけ取り出す（宣伝メールは件名だけで捨てるので、本文の復号を省く）。
class MailText {
  MailText({
    required this.id,
    required this.subject,
    required this.snippet,
    required String Function() body,
    required this.receivedAt,
  }) : _readBody = body;

  final String id; // メール ID（無ければ空）
  final String subject;
  final String snippet; // 無ければ空
  final DateTime receivedAt; // 受信日時（取れなければ呼び出し側の「今」）
  final String Function() _readBody;
  late final String body = _readBody();
}

// 💡 PayPay残高から銀行への出金（＝口座への入金予定）。
//   「【PayPay】出金を受け付けました」メールから読み取る。
typedef PayPayTransferMail = ({
  String id, // 取引番号（無ければメールID）
  int amount, // 口座に入る見込み額（手数料があれば差し引いた額）
  int fee,
  String bank, // 振込先の銀行名
  DateTime acceptedAt, // 出金を受け付けた日時
  DateTime scheduledDate, // 振込予定日（メールには「◯日前後」とある）
});
