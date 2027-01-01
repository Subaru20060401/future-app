// 💡 メールの解析（lib/domain/gmail/mail_parser.dart）を Gmail の型を通さずに直接試す（Phase 4-5）。
//   期待値は本文を読んで手で決めた（金額はラベルの近く、日付は日付ラベルの近く、カード名は本文の目印から）。
//   ⚠️ ここにある本文は架空の例。実際のメールの写しではない。
import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/domain/gmail/mail_models.dart';
import 'package:my_counter_app/domain/gmail/mail_parser.dart';

/// 解析した「今」。受信日時も同じにして、受信日時と今のどちらを基準にしても同じ答えになる例だけを置く
final now = DateTime(2026, 12, 18, 9);

MailText mail(String subject, String body, {String id = 'm1', String snippet = '', DateTime? at}) =>
    MailText(id: id, subject: subject, snippet: snippet, body: () => body, receivedAt: at ?? now);

void main() {
  final parser = MailParser(now);

  group('三井住友（1 つの送信元からクレジット・デビット・Vポイントペイ・Amazon が届く）', () {
    test('利用通知: 金額はご利用金額の近く、利用先は（買物）の前、日時は時刻まで', () {
      final r = parser.parseCardMail(
        '三井住友',
        mail('ご利用のお知らせ【三井住友カード】',
            'ご利用日時：2026/11/18 12:34\nご利用先：セブンイレブン（買物）\nご利用金額：1,280円\n',
            snippet: '  ご利用のお知らせ  '),
      );
      expect(r, hasLength(1));
      final p = r.single;
      expect(p.cardName, '三井OLIVE'); // 目印（Amazon・デビット・Vポイントペイ）が無ければクレジット
      expect(p.amount, 1280);
      expect(p.date, DateTime(2026, 11, 18, 12, 34));
      expect(p.kind, MailKind.usage);
      expect(p.note, 'セブンイレブン');
      expect(p.snippet, 'ご利用のお知らせ'); // 前後の空白を除く
      expect(p.sourceId, 'm1');
    });

    test('全角の金額とデビット: ３，２００円 → 3,200 円、利用先はご利用先：の後', () {
      final p = parser
          .parseCardMail(
              '三井住友',
              mail('【三井住友カード】ご利用のお知らせ',
                  'Ｏｌｉｖｅ デビット ご利用金額 ３，２００円 ご利用日時 2026年11月3日 10:05 ご利用先：ローソン'))
          .single;
      expect(p.cardName, '三井OLIVE（デビット）');
      expect(p.amount, 3200);
      // 「3日」の後に「日」が挟まるので時刻は読まない（日付だけ）
      expect(p.date, DateTime(2026, 11, 3));
      expect(p.note, 'ローソン');
    });

    test('Amazon の目印があれば Amazonマスター。年の無い日付は今月の前の月までは今年', () {
      final p = parser
          .parseCardMail('三井住友', mail('【重要】ご利用のお知らせ', 'AMAZON.CO.JP ご利用金額：5,000円 ご利用日：11月15日'))
          .single;
      expect(p.cardName, 'Amazonマスター');
      expect(p.amount, 5000);
      expect(p.date, DateTime(2026, 11, 15)); // 12 月に読んだ 11 月 → 今年
    });

    test('年の無い日付で、先月より前の月は来年（12 月に読んだ「1月5日」は来年の 1 月）', () {
      final p = parser
          .parseCardMail('三井住友', mail('ご利用のお知らせ', 'ご利用金額：700円 ご利用日：1月5日'))
          .single;
      expect(p.date, DateTime(2027, 1, 5));
    });

    // ⚠️ 2026-12-18 に直した不具合: 年の無い日付の年を「今」の「先月から 12 か月」で決めていたが、
    //   1 月だけ先月（12 月）を今年の 12 月にしていた。また基準が「今」なので、過去 2 年分の取得で古いメールの年がずれた
    test('1 月に受け取った「12月28日」は去年の 12 月（先月）', () {
      final jan = DateTime(2027, 1, 3, 9);
      final p = MailParser(jan)
          .parseCardMail('三井住友', mail('ご利用のお知らせ', 'ご利用金額：2,000円 ご利用日：12月28日', at: jan))
          .single;
      expect(p.date, DateTime(2026, 12, 28)); // 以前は 2027-12-28（11 か月先）
    });

    test('年の基準は「今」ではなくメールを受け取った日（過去 2 年分の取得）', () {
      // 2026-12-18 に、2025-03-06 に受け取ったメールを読む。受け取った月（3 月）の「先月から 12 か月」は 2025-02〜2026-01
      final p = parser
          .parseCardMail('三井住友',
              mail('ご利用のお知らせ', 'ご利用金額：900円 ご利用日：3月5日', at: DateTime(2025, 3, 6, 8)))
          .single;
      expect(p.date, DateTime(2025, 3, 5)); // 以前は「今」（12 月）から 2027-03-05
    });

    test('「先月から 12 か月」の両端: 2 月に受け取った「1月31日」は今年、1 月に受け取った「11月30日」は今年', () {
      DateTime dateOf(String body, DateTime at) =>
          MailParser(at).parseCardMail('三井住友', mail('ご利用のお知らせ', body, at: at)).single.date;
      expect(dateOf('ご利用金額：100円 ご利用日：1月31日', DateTime(2027, 2, 1)), DateTime(2027, 1, 31));
      expect(dateOf('ご利用金額：100円 ご利用日：11月30日', DateTime(2027, 1, 3)), DateTime(2027, 11, 30));
    });

    test('請求の案内: お支払金額は請求（billing）、Vポイントペイの目印、日付はお支払い日', () {
      final p = parser
          .parseCardMail('三井住友',
              mail('お支払金額のご案内', 'お支払金額：45,600円 お支払い日 2026年12月26日 VポイントPay'))
          .single;
      expect(p.cardName, '三井OLIVE（Vポイントペイ）');
      expect(p.amount, 45600);
      expect(p.date, DateTime(2026, 12, 26));
      expect(p.kind, MailKind.billing);
      expect(p.note, '');
    });

    test('件名が宣伝なら本文を読まずに 0 件', () {
      var reads = 0;
      final m = MailText(
        id: 'promo',
        subject: 'Vポイントキャンペーン実施中',
        snippet: '',
        body: () {
          reads++;
          return 'ご利用金額 1,000円';
        },
        receivedAt: now,
      );
      expect(parser.parseCardMail('三井住友', m), isEmpty);
      expect(reads, 0);
    });

    test('取引の目印が無い本文は 0 件（会員番号などの数字を金額にしない）', () {
      expect(
          parser.parseCardMail('三井住友', mail('ご案内', 'ご請求を確定するものではございません。会員番号 1234567890')), isEmpty);
    });

    test('日付ラベルが無ければ受信日時', () {
      final at = DateTime(2026, 12, 1, 8, 15);
      final p = parser.parseCardMail('三井住友', mail('ご利用のお知らせ', 'ご利用内容 ¥12,345', at: at)).single;
      expect(p.amount, 12345);
      expect(p.date, at);
    });
  });

  group('PayPayカード（決まった形に一致したときだけ金額を読む）', () {
    test('利用速報: 時刻の直後の金額。日付ラベルが無いので受信日時', () {
      final at = DateTime(2026, 11, 19, 13, 30);
      final p = parser
          .parseCardMail('PayPayカード',
              mail('PayPayカード 利用速報', '利用速報 2026/11/19 13:28 3,000円 店舗名 ドラッグストア', at: at))
          .single;
      expect(p.cardName, 'PayPayカード');
      expect(p.amount, 3000);
      expect(p.date, at);
      expect(p.kind, MailKind.usage);
    });

    test('通常の通知: ご利用金額の後の「[金額] 円」、日付はご利用日', () {
      final p = parser
          .parseCardMail('PayPayカード',
              mail('【PayPayカード】ご利用のお知らせ', 'ご利用金額：8,800円 ご利用日：2026年11月10日'))
          .single;
      expect(p.amount, 8800);
      expect(p.date, DateTime(2026, 11, 10));
    });

    test('お支払金額は請求（billing）。日付は支払い日', () {
      final p = parser
          .parseCardMail('PayPayカード',
              mail('PayPayカード お支払金額確定', 'お支払金額 23,450円 支払い日 2026/12/27 請求確定'))
          .single;
      expect(p.amount, 23450);
      expect(p.date, DateTime(2026, 12, 27));
      expect(p.kind, MailKind.billing);
    });

    test('件名が宣伝なら 0 件', () {
      expect(parser.parseCardMail('PayPayカード', mail('PayPayカードのお得なキャンペーン', 'ご利用金額：100円')), isEmpty);
    });
  });

  group('銀行の引落確定（三井住友銀行・複数カードの明細）', () {
    test('明細ごとに 1 件。日付は口座引落予定日、内容の表記をアプリのカード名へ', () {
      final r = parser.parseBankMail(
        '口座引落予定日：2026年12月26日\n'
        '引落金額：12,345円\n内容：ラクテンカード（カ\n'
        '引落金額：６，０００円\n内容：ＰＡＹＰＡＹ（ペイペイ）\n'
        '引落金額：3,000円\n内容：ミツイスミトモカード（カ\n'
        '引落金額：1,500円\n内容：メルペイ（メルカード）\n'
        '引落金額：9,999円\n内容：ジャックス（ショッピング）',
        'スニペット',
        'b1',
      );
      expect([for (final p in r) (p.cardName, p.amount, p.sourceId)], [
        ('楽天カード', 12345, 'b1#0'),
        ('PayPayカード', 6000, 'b1#1'), // 全角の金額も読む
        ('三井OLIVE', 3000, 'b1#2'),
        ('メルカード', 1500, 'b1#3'),
        ('ジャックス', 9999, 'b1#4'), // 知らない表記はそのまま
      ]);
      for (final p in r) {
        expect(p.date, DateTime(2026, 12, 26));
        expect(p.kind, MailKind.bank);
        expect(p.snippet, '銀行引落確定: スニペット');
      }
    });

    // ⚠️ 2026-12-18 に直した不具合: 正規化で改行が空白になり、括弧の無い「内容」が次の明細まで読み込んでいた
    //   （楽天 12,345 円を「PayPayカード」と取り違え、PayPay 6,000 円とジャックス 9,999 円が消えていた）
    test('内容に括弧が無くても次の明細の手前で止まる（◆で区切られた明細）', () {
      final r = parser.parseBankMail(
        '口座引落予定日：2026年12月26日\n◆明細1\n引落金額：12,345円\n内容：ラクテンカード\n'
        '◆明細2\n引落金額：６，０００円\n内容：ＰＡＹＰＡＹ（ペイペイ）\n'
        '◆明細3\n引落金額：3,000円\n内容：ミツイスミトモカード\n'
        '◆明細4\n引落金額：9,999円\n内容：ジャックス',
        '',
        'b4',
      );
      expect([for (final p in r) (p.cardName, p.amount, p.sourceId)], [
        ('楽天カード', 12345, 'b4#0'),
        ('PayPayカード', 6000, 'b4#1'),
        ('三井OLIVE', 3000, 'b4#2'),
        ('ジャックス', 9999, 'b4#3'),
      ]);
    });

    test('内容に括弧が無くても次の明細の手前で止まる（区切りの記号が無い明細）', () {
      final r = parser.parseBankMail(
        '口座引落予定日：2026年12月26日\n引落金額：12,345円\n内容：ラクテンカード\n引落金額：6,000円\n内容：メルペイ',
        '',
        'b5',
      );
      expect([for (final p in r) (p.cardName, p.amount)], [('楽天カード', 12345), ('メルカード', 6000)]);
    });

    test('口座引落予定日が無ければ、解析した「今」', () {
      final p = parser.parseBankMail('引落金額：1,000円 内容：アマゾン', '', 'b2').single;
      expect(p.cardName, 'Amazonマスター');
      expect(p.amount, 1000);
      expect(p.date, now);
    });

    test('引落金額が無ければ 0 件', () {
      expect(parser.parseBankMail('お知らせのみ', '', 'b3'), isEmpty);
    });
  });

  group('Amazon の材料（1 通ずつ）', () {
    test('キャンセル: 注文番号と受信日時だけ', () {
      final f = parser.parseAmazonMail(0, mail('ご注文のキャンセル', '注文番号 250-5886779-0244640 をキャンセルしました'));
      expect(f.orderNo, '250-5886779-0244640');
      expect(f.amount, 0);
      expect(f.epochMs, now.millisecondsSinceEpoch);
    });

    test('注文確認: 金額は「合計」の近く、スニペットは前後の空白を除く', () {
      final f = parser.parseAmazonMail(
          1, mail('Amazon.co.jp ご注文の確認', '注文番号 250-1111111-2222222 合計 ¥3,280 ポイント', snippet: ' 注文 '));
      expect(f.orderNo, '250-1111111-2222222');
      expect(f.amount, 3280);
      expect(f.snippet, '注文');
    });

    test('発送: 金額が無くても注文番号と受信日時は残す', () {
      final at = DateTime(2026, 11, 21, 7);
      final f = parser.parseAmazonMail(2, mail('発送しました', '注文番号 250-5555555-6666666', at: at));
      expect(f.orderNo, '250-5555555-6666666');
      expect(f.amount, 0);
      expect(f.epochMs, at.millisecondsSinceEpoch);
    });

    test('デジタル: 総計（全角の￥・：も読む）と注文日、件名の商品名', () {
      final f = parser.parseAmazonMail(3,
          mail('Amazon.co.jpでのご注文: すごい本', '注文番号 D01-1728716-8370610 注文日：2026年11月7日 総計：￥1,100'));
      expect(f.orderNo, 'D01-1728716-8370610');
      expect(f.amount, 1100);
      expect(f.epochMs, DateTime(2026, 11, 7).millisecondsSinceEpoch); // 受信日時ではなく注文日
      expect(f.note, 'すごい本');
    });
  });

  group('Amazon の突き合わせ（amazonPaymentsOf）', () {
    final d1 = DateTime(2026, 11, 1, 10), d2 = DateTime(2026, 11, 2, 10), d3 = DateTime(2026, 11, 3, 10);
    final d4 = DateTime(2026, 11, 4, 10), d5 = DateTime(2026, 11, 5, 10), d6 = DateTime(2026, 11, 6);
    AmazonFact fact(String no, int amount, DateTime at, {String note = ''}) =>
        AmazonFact(orderNo: no, amount: amount, epochMs: at.millisecondsSinceEpoch, note: note);

    test('キャンセルを除き、金額は注文メールを優先、分割発送は最初の発送日で 1 件、デジタルは総計', () {
      final r = MailParser.amazonPaymentsOf(
        cancelled: [fact('A', 0, d1), fact('G', 0, d1), fact('', 0, d1)],
        orders: [fact('A', 1000, d1), fact('B', 2000, d1), fact('C', 0, d1)],
        shipped: [
          fact('A', 1000, d2), // キャンセル済み → 除く
          fact('B', 2100, d2), // 注文メールの 2,000 円を使う（ポイント適用後）
          fact('B', 2100, d3), // 分割発送の 2 通目 → まとめる
          fact('C', 500, d4), // 注文メールに金額が無い → 発送メールの 500 円
          fact('D', 0, d5), // どちらにも金額が無い → 除く
          fact('', 900, d5), // 注文番号が無い → 除く
        ],
        digital: [
          fact('E', 1100, d6, note: '本'),
          fact('B', 99, d6), // 発送で計上済み → 除く
          fact('F', 0, d6), // 0 円 → 除く
          fact('G', 500, d6), // キャンセル済み → 除く
        ],
      );
      expect([for (final p in r) (p.sourceId, p.amount, p.date)], [
        ('amazon#B', 2000, d2),
        ('amazon#C', 500, d4),
        ('amazon#E', 1100, d6),
      ]);
      expect(r.every((p) => p.cardName == 'Amazonマスター' && p.kind == MailKind.usage), isTrue);
      expect(r[0].snippet, 'Amazon 発送確定 (注文B)');
      expect(r[2].snippet, 'Amazon(電子) 本');
      expect(r[2].note, '本');
    });

    test('材料が無ければ 0 件', () {
      expect(MailParser.amazonPaymentsOf(cancelled: [], orders: [], shipped: [], digital: []), isEmpty);
    });
  });

  group('文字の正規化', () {
    test('全角英数字・全角空白を半角に、￥を¥に、空白の並びを 1 つに', () {
      expect(MailParser.toHalf('Ｏｌｉｖｅ　１２３'), 'Olive 123');
      expect(MailParser.normalizeText('￥１，０００\n\n  円'), '¥1,000 円');
    });

    test('宣伝の判定は件名の全角も半角にしてから', () {
      expect(MailParser.isPromotional('最大１０％還元'), isTrue);
      expect(MailParser.isPromotional('ご利用のお知らせ'), isFalse);
    });
  });
}
