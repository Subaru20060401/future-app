// 💡 カード・銀行・Amazon・PayPay のメールの解析（Phase 4-5 で gmail_service.dart から移した。中身は以前のまま）。
//   純粋な関数: 通信しない・保存しない・時計を読まない（「今」は MailParser に渡す）。
//   ⚠️ 解析の結果は Gmail の解析キャッシュ（GmailCacheEntry）に入る。**解析を変えたら gmail_service.dart の
//     _cacheKey のバージョンを上げる**（古い解析結果が残るため。CLAUDE.md）
//   ⚠️ lib/domain なので dart:* と lib/domain だけを import する。
import 'mail_models.dart';

// 💡 出金メールの本文から取り出す。読めない項目があれば null（推測で埋めない）。
//   本文は表の罫線（|）や改行が混ざるので、空白に寄せてから読む。
// ⚠️ 手数料つきの出金（例: 10100円・手数料 100円）は、メールだけでは
//   口座に入るのが 10100円 か 10000円 か分からない。予想が多めに出ないよう
//   手数料を引いた額にしておく（入金を反映するときに金額は直せる）。
PayPayTransferMail? parsePayPayTransferText(String body, {required String messageId}) {
  // ⚠️ 本文は text/plain と text/html がそのまま連結されて渡ってくる（タグは外れていない）。
  //   HTMLだけのメールだと「振込予定日」と日付が別のセルに分かれてタグが挟まるので、
  //   先にタグを空白に置き換えてから読む。
  final t = body
      .replaceAll(RegExp(r'<style[\s\S]*?</style>', caseSensitive: false), ' ')
      .replaceAll(RegExp(r'<[^>]+>'), ' ')
      .replaceAll('&nbsp;', ' ')
      .replaceAll('|', ' ')
      .replaceAll(RegExp(r'[\s　]+'), ' ');
  if (!t.contains('出金を受け付けました')) return null;

  final accepted = RegExp(r'(\d{4})年(\d{1,2})月(\d{1,2})日 ?(\d{1,2})時(\d{1,2})分(\d{1,2})秒')
      .firstMatch(t);
  if (accepted == null) return null;
  final acceptedAt = DateTime(
    int.parse(accepted.group(1)!),
    int.parse(accepted.group(2)!),
    int.parse(accepted.group(3)!),
    int.parse(accepted.group(4)!),
    int.parse(accepted.group(5)!),
    int.parse(accepted.group(6)!),
  );

  // 金額は受付日時のすぐ後ろにある最初の「◯円」（手数料の円と取り違えない）
  // ⚠️ 実物のHTMLは <span>12000</span><span class="unit">円</span> と分かれていて、
  //   タグを外すと「12000 円」になる。数字と円の間の空白を許す。
  final amountMatch =
      RegExp(r'([\d,]+) ?円').firstMatch(t.substring(accepted.end));
  if (amountMatch == null) return null;
  final gross = int.tryParse(amountMatch.group(1)!.replaceAll(',', ''));
  if (gross == null || gross <= 0) return null;

  final feeMatch = RegExp(r'手数料 ?([\d,]+) ?円').firstMatch(t);
  final fee = feeMatch == null ? 0 : (int.tryParse(feeMatch.group(1)!.replaceAll(',', '')) ?? 0);

  final sched = RegExp(r'振込予定日 ?(\d{4})年(\d{1,2})月(\d{1,2})日').firstMatch(t);
  if (sched == null) return null;
  final scheduledDate = DateTime(
      int.parse(sched.group(1)!), int.parse(sched.group(2)!), int.parse(sched.group(3)!));

  final bankMatch = RegExp(r'出金を受け付けました ?(\S+?銀行)').firstMatch(t);
  final idMatch = RegExp(r'取引番号 ?(\d+)').firstMatch(t);

  return (
    id: idMatch?.group(1) ?? messageId,
    amount: gross - fee,
    fee: fee,
    bank: bankMatch?.group(1) ?? '',
    acceptedAt: acceptedAt,
    scheduledDate: scheduledDate,
  );
}

class MailParser {
  MailParser(this.now);

  /// 解析するときの「今」。年の無い日付の年と、日付が読めないときの代わりに使う
  final DateTime now;

  // 💡 カードごとの専用パーサー。キャッシュに入れるため1通→支払い候補のリストにする。
  List<ParsedPayment> parseCardMail(String ruleName, MailText m) {
    final subject = m.subject;
    // 件名が宣伝・キャンペーンなら無条件でスキップ
    if (isPromotional(subject)) return const [];
    final id = m.id;
    final text = '${m.snippet}\n${m.body}';

    switch (ruleName) {
      case '楽天カード':
        // 利用明細（■利用日/■利用金額ブロック）から複数件抽出。
        // 請求予定（お支払金額のご案内）はブロックが無いので自然に0件になる。
        return extractRakutenTransactions(text, id);
      case 'メルカード':
        final p = (subject.contains('ご購入') || text.contains('ご購入'))
            ? extractMercariPurchase(text, id, m.receivedAt)
            : extractMercardUsage(text, id);
        return p != null ? [p] : const [];
      default: // 三井住友 / PayPayカード
        if (ruleName == '三井住友' && !_isTransaction(text)) return const [];
        final amount = _extractAmount(text, ruleName);
        if (amount == null) return const [];
        return [
          ParsedPayment(
            cardName: _resolveCardName(ruleName, text),
            amount: amount,
            date: _extractDate(text, m.receivedAt) ?? m.receivedAt,
            snippet: m.snippet.trim(),
            kind: _detectKind(text),
            sourceId: id,
            note: _extractMerchant(text),
          )
        ];
    }
  }

  // 注文番号 (例: 250-5886779-0244640 / 電子書籍 D01-1728716-8370610)
  final RegExp _amazonOrderNo = RegExp(r'([A-Z]?\d{2,3}-\d{7}-\d{7})');

  // 💡 Amazonのメール1通から「突合の材料」を読む。
  //   c: 0=キャンセル / 1=注文確認 / 2=発送 / 3=デジタル
  AmazonFact parseAmazonMail(int c, MailText m) {
    final received = m.receivedAt.millisecondsSinceEpoch;
    final raw = '${m.snippet}\n${m.body}';
    final text = c == 3 ? normalizeText(raw) : raw;
    final no = _amazonOrderNo.firstMatch(text)?.group(1) ?? '';

    switch (c) {
      case 0: // キャンセル: 注文番号だけ分かればよい
        return AmazonFact(orderNo: no, epochMs: received);
      case 1: // 注文確認: 「合計」を金額とする（取引メールなので誤爆しない）
        return AmazonFact(
          orderNo: no,
          amount: _extractAmount(text, 'Amazonマスター', extraKeywords: const ['合計']) ?? 0,
          epochMs: received,
          snippet: m.snippet.trim(),
        );
      case 2: // 発送: 日付が本命。金額は注文メールが無いときの補完用
        return AmazonFact(
          orderNo: no,
          amount: _extractAmount(text, 'Amazonマスター', extraKeywords: const ['合計']) ?? 0,
          epochMs: received,
        );
      default: // デジタル: 「総計」(ポイント適用後) と注文日
        final am = RegExp(r'総計\s*[:：]?\s*[¥￥]?\s*([0-9,]+)').firstMatch(text);
        final dm =
            RegExp(r'注文日\s*[:：]?\s*(\d{4})年(\d{1,2})月(\d{1,2})日').firstMatch(text);
        return AmazonFact(
          orderNo: no,
          amount: am != null ? (int.tryParse(am.group(1)!.replaceAll(',', '')) ?? 0) : 0,
          epochMs: dm != null
              ? DateTime(int.parse(dm.group(1)!), int.parse(dm.group(2)!),
                      int.parse(dm.group(3)!))
                  .millisecondsSinceEpoch
              : received,
          // 商品名（件名「…でのご注文: タイトル」から）
          note: RegExp(r'ご注文\s*[:：]\s*(.+)')
                  .firstMatch(m.subject)
                  ?.group(1)
                  ?.trim() ??
              '',
        );
    }
  }

  // ───── 銀行メールの明細を解析（複数カード分）─────
  // 口座引落予定日：YYYY年MM月DD日 を全明細の日付に使い、
  // ◆明細ごとに「引落金額」と「内容(カード名)」を取り出す。
  List<ParsedPayment> parseBankMail(String text, String snippet, String msgId) {
    // 全角数字（１０，０００円）も拾えるよう正規化してから解析
    final t = normalizeText(text);
    final out = <ParsedPayment>[];

    // 引落予定日
    final dm = RegExp(r'口座引落予定日[:：\s]*(\d{4})年(\d{1,2})月(\d{1,2})日').firstMatch(t);
    final date = dm != null
        ? DateTime(int.parse(dm.group(1)!), int.parse(dm.group(2)!), int.parse(dm.group(3)!))
        : now;

    // 各明細: 引落金額 ... 内容
    // ⚠️ 正規化で改行は空白になるので、「内容」は改行では止まらない。括弧・次の明細（◆・引落金額）・
    //   口座引落予定日の手前で止める（止めないと次の明細まで「内容」に入り、カード名を取り違えて後ろの明細が消える）
    final item = RegExp(
        r'引落金額[:：\s]*([0-9,]+)\s*円[\s\S]{0,40}?内容[:：\s]*'
        r'([^（(]+?)(?=\s*(?:[（(◆]|引落金額|口座引落予定日|$))');
    var idx = 0;
    for (final m in item.allMatches(t)) {
      final amount = int.tryParse(m.group(1)!.replaceAll(',', ''));
      if (amount == null) continue;
      final card = _mapCardName(m.group(2)!.trim());
      out.add(ParsedPayment(
        cardName: card,
        amount: amount,
        date: date,
        snippet: '銀行引落確定: $snippet',
        kind: MailKind.bank,
        sourceId: '$msgId#${idx++}', // 明細ごとに一意
      ));
    }
    return out;
  }

  // 銀行メールの「内容」表記をアプリのカード名に正規化
  String _mapCardName(String content) {
    final c = toHalf(content).replaceAll(' ', '');
    final u = c.toUpperCase();
    if (u.contains('PAYPAY') || c.contains('ペイペイ')) return 'PayPayカード';
    if (c.contains('ラクテン') || c.contains('楽天')) return '楽天カード';
    if (u.contains('AMAZON') || c.contains('アマゾン')) return 'Amazonマスター';
    if (c.contains('メル')) return 'メルカード';
    if (c.contains('ミツイスミトモ') || c.contains('三井住友') || u.contains('OLIVE') || c.contains('オリーブ')) {
      return '三井OLIVE';
    }
    return content; // 不明はそのまま
  }

  // vpass/smbc-card は1つの送信元から クレジット/デビット/Vポイントペイ/Amazon が届くため本文で判別
  String _resolveCardName(String ruleName, String text) {
    if (ruleName != '三井住友') return ruleName;
    final t = toHalf(text);
    final u = t.toUpperCase();
    final compact = t.replaceAll(' ', '');
    if (u.contains('AMAZON') || text.contains('アマゾン')) return 'Amazonマスター';
    if (compact.contains('プリペイド') || compact.contains('VポイントPay')) {
      return '三井OLIVE（Vポイントペイ）';
    }
    if (text.contains('デビット')) return '三井OLIVE（デビット）';
    return '三井OLIVE'; // クレジット/Olive
  }

  // 全角英数字を半角へ（Ｏｌｉｖｅ → Olive など）
  static String toHalf(String s) {
    final buf = StringBuffer();
    for (final r in s.runes) {
      if (r >= 0xFF01 && r <= 0xFF5E) {
        buf.writeCharCode(r - 0xFEE0);
      } else if (r == 0x3000) {
        buf.write(' ');
      } else {
        buf.writeCharCode(r);
      }
    }
    return buf.toString();
  }

  // 💡 解析用に正規化：全角→半角、￥統一、改行・空白を1つにまとめる。
  //   テーブル/HTML由来の余分な空白でラベルと数値が離れる問題を解消し、
  //   全角数字（１０，０００）も拾えるようにする。
  static String normalizeText(String text) => toHalf(text)
      .replaceAll('￥', '¥')
      .replaceAll(RegExp(r'[\s　]+'), ' ');

  // 取引/請求を示す明確なキーワード（宣伝メールには通常含まれない）
  static const List<String> _txnMarkers = [
    'ご利用のお知らせ', 'ご利用日時', 'ご利用内容', 'ご利用金額',
    'カード利用お知らせ', 'カード利用のお知らせ',
    'お支払金額', 'お支払い金額', 'お支払い金額のご案内', '支払い金額',
    '請求金額', 'ご請求金額', '請求予定金額', '請求額',
    '取引内容', '取引金額合計', 'ご購入', '決済でお支払い', '口座引落',
  ];

  bool _isTransaction(String text) {
    final t = toHalf(text);
    return _txnMarkers.any(t.contains);
  }

  // 💡 宣伝・キャンペーンメールの件名キーワード（決済メールの件名には通常入らない）。
  //   本文ではなく「件名」で判定して、正規メールのフッター文での誤除外を防ぐ。
  static const List<String> _promoMarkers = [
    'キャンペーン', 'エントリー', '抽選', '当選', '当たる', 'プレゼント', '招待',
    'クーポン', 'OFF', '進呈', '還元', '損かも', 'お得', '最大', '名さま',
    '入会', 'セール', '受付中', 'おすすめ', '無料', '％', '%',
  ];

  static bool isPromotional(String subject) {
    final s = toHalf(subject);
    return _promoMarkers.any(s.contains);
  }

  // 💡 利用先（店舗名）を抽出。「スカイマーク（買物）」等の括弧パターンを優先。
  String _extractMerchant(String text) {
    final t = normalizeText(text);
    final paren =
        RegExp(r'([^\s（）():：]{2,40})\s*[（(](?:買物|ご利用|利用|物販|サービス|電子マネー)[）)]')
            .firstMatch(t);
    if (paren != null) return paren.group(1)!.trim();
    // 「ご利用先：◯◯」「ご利用店舗：◯◯」
    final label = RegExp(r'ご利用(?:先|店舗|加盟店)[:：]?\s*([^\s0-9¥円]{2,40})').firstMatch(t);
    if (label != null) return label.group(1)!.trim();
    return '';
  }

  // ───── 種別判定（請求確定 or 利用通知）─────
  // 「ご請求を確定するものではございません」等の免責文に引っかからないよう、
  // 具体的な請求ラベル句だけで判定する。
  static const List<String> _billingMarkers = [
    'お支払金額', 'お支払い金額', '月度のお支払', 'ご請求金額', 'ご請求額',
    'お支払い予定金額', 'お支払い金額のご案内', 'ご請求予定金額', '確定のお知らせ',
    '請求予定金額', '請求予定', '請求確定',
  ];

  MailKind _detectKind(String text) {
    for (final marker in _billingMarkers) {
      if (text.contains(marker)) return MailKind.billing;
    }
    return MailKind.usage;
  }

  // ───── 金額抽出 ─────
  // 会員番号などの長い数字を誤検出しないよう、
  // ①「ご利用/ご請求/お支払金額」等のキーワード近くの金額を最優先
  // ②なければカンマ区切り(1,234)の金額を採用（ID等のカンマ無し数字は除外）
  static const int _maxAmount = 100000000; // 1億円を上限に異常値を除外

  // 金額ラベル（この近くの金額を最優先）。具体的なものを先に並べる
  // 💡「合計」は単独だと宣伝文「合計5,000円以上ご利用で」に誤爆するため共通からは外し、
  //   Amazon取得時のみ extraKeywords で限定的に使う。
  static const List<String> _amountKeywords = [
    'ご利用金額', 'ご請求金額', 'ご請求額', 'お支払金額', 'お支払い金額',
    '請求金額', '請求額', '利用金額', '合計金額', 'お支払い予定金額',
    'ご利用内容', 'ご利用日時', 'ご利用先', // 利用通知メール用
  ];

  // 💡「¥」付き、または「円 / JPY」付きの数字だけを金額とみなす（番号やIDを除外）。
  //   685円 / 3,280円 / ¥685 / ¥3,280 / 1,300.00 JPY にマッチ。
  //   小数部(.00)は非キャプチャで読み飛ばし、整数部だけを採用。
  final RegExp _moneyRegex = RegExp(
      r'¥\s*([0-9]{1,3}(?:,[0-9]{3})+|[0-9]{1,7})(?:\.[0-9]+)?'
      r'|([0-9]{1,3}(?:,[0-9]{3})+|[0-9]{1,7})(?:\.[0-9]+)?\s*(?:円|JPY)',
      caseSensitive: false);

  int? _moneyValue(RegExpMatch m) {
    final s = (m.group(1) ?? m.group(2))!.replaceAll(',', '');
    final n = int.tryParse(s);
    if (n == null || n < 1 || n > _maxAmount) return null;
    return n;
  }

  // パターン群を順に試し、最初に一致した金額（group(1)）を返す
  int? _firstAmount(String t, List<RegExp> patterns) {
    for (final re in patterns) {
      for (final m in re.allMatches(t)) {
        final n = int.tryParse(m.group(1)!.replaceAll(',', ''));
        if (n != null && n >= 1 && n <= _maxAmount) return n;
      }
    }
    return null;
  }

  // 💡 カード別の厳密な金額抽出。
  //   メル/PayPay/楽天は「指定パターンに一致した時のみ」抽出し、それ以外の数字は拾わない。
  //   三井OLIVE系・Amazon等はキーワード近傍方式（誤抽出しにくい）。
  int? _extractAmount(String text, String cardName, {List<String> extraKeywords = const []}) {
    final t = normalizeText(text);

    // ── PayPayカード ──
    //  A(速報): 「利用速報」が目印。時刻直後の金額（13:28 3,000円）
    //  B(通常): ご利用金額/利用金額/お支払金額 の後の「[金額] 円」
    if (cardName.contains('PayPay') || cardName.contains('ペイペイ')) {
      if (t.contains('利用速報')) {
        final a = _firstAmount(t, [RegExp(r'\d{1,2}:\d{2}\s*([0-9,]+)\s*円')]);
        if (a != null) return a;
      }
      return _firstAmount(
          t, [RegExp(r'(?:ご利用金額|利用金額|お支払金額)\s*[:：]?\s*([0-9,]+)\s*円')]);
    }

    // ── それ以外（三井OLIVE系・Amazon等）: キーワード近傍方式 ──
    // （楽天・メルはカード別の専用パーサーで処理するためここには来ない）
    // ラベル直後（空白圧縮後120文字以内）の金額のみ採用。無ければ拾わない。
    for (final kw in [..._amountKeywords, ...extraKeywords]) {
      var from = 0;
      while (true) {
        final idx = t.indexOf(kw, from);
        if (idx < 0) break;
        final end = (idx + kw.length + 120).clamp(0, t.length);
        for (final m in _moneyRegex.allMatches(t.substring(idx, end))) {
          final n = _moneyValue(m);
          if (n != null) return n;
        }
        from = idx + kw.length;
      }
    }
    return null;
  }

  // ════════════ カード専用パーサー ════════════

  // 💡 楽天カード利用明細を解析（1メール→複数件、合計は除外）。
  //   ①プレーンテキストの「■利用日 / ■利用先 / ■利用金額」ラベル
  //   ②HTML表の「<td>日付</td><td>店名</td><td>金額 円</td>」行
  //   の両方から拾い、(日付+金額) で重複を除外する（本文省略で①が欠けても②で補完）。
  List<ParsedPayment> extractRakutenTransactions(String text, String msgId) {
    final t = normalizeText(text);
    final out = <ParsedPayment>[];
    final seen = <String>{};
    var i = 0;

    void add(int y, int mo, int d, String merchant, int amount) {
      if (amount < 1 || amount > _maxAmount) return;
      final key = '$y-$mo-$d|$amount';
      if (!seen.add(key)) return; // 同一メール内の重複（■とHTMLの二重）を除外
      out.add(ParsedPayment(
        cardName: '楽天カード',
        amount: amount,
        date: DateTime(y, mo, d),
        snippet: '楽天利用',
        kind: MailKind.usage,
        sourceId: '$msgId#${i++}',
        note: merchant.trim(),
      ));
    }

    // ① ■ラベル形式
    final block = RegExp(
      r'■\s*利用日\s*[:：]?\s*(\d{4})/(\d{1,2})/(\d{1,2})'
      r'.*?■\s*利用先\s*[:：]?\s*(.+?)\s*■'
      r'.*?利用金額\s*[:：]?\s*([0-9,]+)\s*円',
      dotAll: true,
    );
    for (final m in block.allMatches(t)) {
      final amount = int.tryParse(m.group(5)!.replaceAll(',', ''));
      if (amount == null) continue;
      add(int.parse(m.group(1)!), int.parse(m.group(2)!), int.parse(m.group(3)!),
          m.group(4)!, amount);
    }

    // ② HTML表形式（<td>日付</td><td>店名</td><td>金額 円</td>）
    final htmlRow = RegExp(
      r'<td[^>]*>\s*(\d{4})/(\d{1,2})/(\d{1,2})\s*</td>\s*'
      r'<td[^>]*>\s*([^<]*?)\s*</td>\s*'
      r'<td[^>]*>\s*([0-9,]+)\s*円',
    );
    for (final m in htmlRow.allMatches(t)) {
      final amount = int.tryParse(m.group(5)!.replaceAll(',', ''));
      if (amount == null) continue;
      add(int.parse(m.group(1)!), int.parse(m.group(2)!), int.parse(m.group(3)!),
          m.group(4)!, amount);
    }

    // ③ 【速報版】カード利用のお知らせ（利用先が無く「ご利用日/利用者/ご利用金額」の3列）。
    //   セル内が <span> 等で包まれると②のHTML表パターンが効かないので、
    //   タグを除去した素のテキストから「日付…金額 円」を1件だけ拾う。
    if (out.isEmpty) {
      final plain = _stripTags(t);
      final m = RegExp(
        r'ご利用日[\s\S]{0,60}?(\d{4})/(\d{1,2})/(\d{1,2})[\s\S]{0,60}?([0-9,]+)\s*円',
      ).firstMatch(plain);
      if (m != null) {
        final amount = int.tryParse(m.group(4)!.replaceAll(',', ''));
        if (amount != null) {
          add(int.parse(m.group(1)!), int.parse(m.group(2)!), int.parse(m.group(3)!), '', amount);
        }
      }
    }

    return out;
  }

  // HTMLタグを取り除いて素のテキストにする（構造に依存しない解析用）
  String _stripTags(String html) => html
      .replaceAll(RegExp(r'<(script|style)[^>]*>[\s\S]*?</\1>', caseSensitive: false), ' ')
      .replaceAll(RegExp(r'<[^>]+>'), ' ')
      .replaceAll('&nbsp;', ' ')
      .replaceAll('&amp;', '&')
      .replaceAll(RegExp(r'\s+'), ' ');

  // 💡 メルカリ「ご購入ありがとうございます」→ 商品代金 と 商品名 を取得（受信日時を日付に）。
  ParsedPayment? extractMercariPurchase(String text, String msgId, DateTime received) {
    final t = normalizeText(text);
    final am = RegExp(r'(?:支払い金額|商品代金)\s*[:：]?\s*¥\s*([0-9,]+)').firstMatch(t);
    if (am == null) return null;
    final amount = int.tryParse(am.group(1)!.replaceAll(',', ''));
    if (amount == null || amount < 1) return null;
    // 商品名（「= 英語名」やラベルの前で切る）
    var note = RegExp(r'商品名\s*[:：]\s*(.+?)\s*(?:出品者|■|支払|クーポン|$)')
            .firstMatch(t)
            ?.group(1)
            ?.trim() ??
        '';
    if (note.contains('=')) note = note.split('=').first.trim();
    return ParsedPayment(
      cardName: 'メルカード',
      amount: amount,
      date: received,
      snippet: 'メルカリ購入: $note',
      kind: MailKind.usage,
      sourceId: '$msgId#0',
      note: note,
    );
  }

  // 💡 メルカード「ご利用がありました」→ 決済金額・決済日時・店舗名 を取得。
  ParsedPayment? extractMercardUsage(String text, String msgId) {
    final t = normalizeText(text);
    final am = RegExp(r'決済金額\s*¥\s*([0-9,]+)').firstMatch(t);
    if (am == null) return null;
    final amount = int.tryParse(am.group(1)!.replaceAll(',', ''));
    if (amount == null || amount < 1) return null;
    final dtStr =
        RegExp(r'決済日時\s*(\d{4}/\d{1,2}/\d{1,2}\s*\d{1,2}:\d{2})').firstMatch(t)?.group(1);
    final date = (dtStr != null ? _parseDate(dtStr, now) : null) ?? now;
    final store =
        RegExp(r'店舗名\s*(.+?)\s*決済金額').firstMatch(t)?.group(1)?.trim() ?? '';
    return ParsedPayment(
      cardName: 'メルカード',
      amount: amount,
      date: date,
      snippet: 'メルカード利用: $store',
      kind: MailKind.usage,
      sourceId: '$msgId#0',
      note: store,
    );
  }

  // ───── 日付抽出 ─────
  // 「利用日時 / 支払い日 / 口座引落予定日」近くの日付を優先。利用日時は時刻も取得。
  static const List<String> _dateKeywords = [
    'ご利用日時', 'ご利用日', '決済日時', '取引日時', '支払い日', '支払日', '口座引落予定日', 'お支払い日'
  ];

  // ref: 年の無い日付の年を決める基準（メールを受け取った日時）
  DateTime? _extractDate(String text, DateTime ref) {
    final t = normalizeText(text);
    // 日付ラベル近く（空白圧縮後40文字以内）の日付のみ採用。
    // 本文全体の最初の日付を拾うと広告日付や前月分を誤認識するため行わない。
    // （ラベルが無い場合は呼び出し側がメール受信日時で補完する）
    for (final kw in _dateKeywords) {
      final idx = t.indexOf(kw);
      if (idx < 0) continue;
      final end = (idx + kw.length + 40).clamp(0, t.length);
      final d = _parseDate(t.substring(idx, end), ref);
      if (d != null) return d;
    }
    return null;
  }

  DateTime? _parseDate(String text, DateTime ref) {
    // 年月日（＋任意で時:分）。時刻があれば取引の識別に使う
    final ymd = RegExp(
            r'(\d{4})[/年.-](\d{1,2})[/月.-](\d{1,2})(?:[\sT]+(\d{1,2}):(\d{2}))?')
        .firstMatch(text);
    if (ymd != null) {
      return DateTime(
        int.parse(ymd.group(1)!),
        int.parse(ymd.group(2)!),
        int.parse(ymd.group(3)!),
        int.tryParse(ymd.group(4) ?? '') ?? 0,
        int.tryParse(ymd.group(5) ?? '') ?? 0,
      );
    }

    final md = RegExp(r'(\d{1,2})月(\d{1,2})日').firstMatch(text);
    if (md != null) {
      final month = int.parse(md.group(1)!);
      final day = int.parse(md.group(2)!);
      // 💡 年の無い「◯月◯日」は、基準（メールを受け取った日）の「先月から 12 か月」に入る年にする。
      //   12 月に受け取った「1月5日」は来年、1 月に受け取った「12月28日」は去年（先月）。
      //   ⚠️ 基準を「今」にすると、過去 2 年分の取得で古いメールの年がずれる
      var year = ref.year;
      if (month < ref.month - 1) {
        year += 1;
      } else if (month > ref.month + 10) {
        year -= 1;
      }
      return DateTime(year, month, day);
    }
    return null;
  }

  // ───── Amazon の突き合わせ ─────
  // 💡 キャンセル（cancelled）・注文確認（orders）・発送（shipped）・デジタル（digital）の材料から、注文ごとの支払い候補を作る。
  //   キャンセルされた注文は除く。金額は注文メール（ポイント適用後）を優先し、無ければ発送メールの「合計」。
  static List<ParsedPayment> amazonPaymentsOf({
    required List<AmazonFact> cancelled,
    required List<AmazonFact> orders,
    required List<AmazonFact> shipped,
    required List<AmazonFact> digital,
  }) {
    // キャンセルされた注文番号
    final cancelledNos = {
      for (final f in cancelled)
        if (f.orderNo.isNotEmpty) f.orderNo
    };

    // 注文メール: 注文番号 → 金額・スニペット
    final byOrder = <String, AmazonFact>{};
    for (final f in orders) {
      if (f.orderNo.isEmpty || f.amount <= 0) continue;
      if (cancelledNos.contains(f.orderNo)) continue;
      byOrder[f.orderNo] = f;
    }

    // 発送メール: 注文番号 → 発送日（メール受信日時）。注文と一致したら確定
    // 💡 分割発送で同じ注文番号が複数届くため、注文番号で1件にまとめる
    final out = <ParsedPayment>[];
    final addedOrders = <String>{};
    for (final f in shipped) {
      if (f.orderNo.isEmpty || cancelledNos.contains(f.orderNo)) continue; // キャンセル分は除外
      if (!addedOrders.add(f.orderNo)) continue; // 同じ注文は1回だけ
      // 金額は注文メール（ポイント適用後）優先。無ければ発送メールの「合計」で補完。
      final amount = byOrder[f.orderNo]?.amount ?? (f.amount > 0 ? f.amount : null);
      if (amount == null) continue; // どちらからも金額が取れない場合のみスキップ
      out.add(ParsedPayment(
        cardName: 'Amazonマスター',
        amount: amount,
        date: DateTime.fromMillisecondsSinceEpoch(f.epochMs), // 発送日＝発送メール日時
        snippet: 'Amazon 発送確定 (注文${f.orderNo})',
        // 💡 支払カードが不明なため「情報のみ」。残高は各カードの請求/引落で計上
        kind: MailKind.usage,
        sourceId: 'amazon#${f.orderNo}', // 注文番号で一意（分割発送は1回に集約）
      ));
    }

    // 💡 電子書籍・デジタル注文（発送が無い＝注文時に課金）。金額は「総計」(ポイント適用後)。
    for (final f in digital) {
      if (f.orderNo.isEmpty || cancelledNos.contains(f.orderNo)) continue;
      if (!addedOrders.add(f.orderNo)) continue;
      if (f.amount < 1) continue;
      out.add(ParsedPayment(
        cardName: 'Amazonマスター',
        amount: f.amount,
        date: DateTime.fromMillisecondsSinceEpoch(f.epochMs),
        snippet: 'Amazon(電子) ${f.note}',
        kind: MailKind.usage,
        sourceId: 'amazon#${f.orderNo}',
        note: f.note,
      ));
    }
    return out;
  }
}
