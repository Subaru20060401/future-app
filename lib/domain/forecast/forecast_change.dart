// 💡 月末の見込みが、前回の記録からなぜ変わったか（純粋な計算。docs/architecture-plan.md §9.1）。
//   ・記録（ForecastRecord）＝ 起点と、予想の行を「同じものと分かるキー」でまとめたもの。いまの記録と前回の記録を比べる
//   ・月末 ＝ 起点 ＋ その月までの行の合計 なので、差は必ず「起点の差」と「行の差」に分かれる。
//     ⚠️ 理由の合計は、月末の差と必ず一致させる（説明できない差を黙って捨てない。forecast_change_test で乱数でも確かめる）
//   ・日付を過ぎて反映した行（引いた・受け取った・残高を書き直した）は、起点の差と打ち消し合う。残った分だけを
//     「残高の修正・予想に無かった出入り」にする
import '../rules/date_keys.dart';

/// 予想に出てくる 1 つの動き（カードの請求は、同じ請求のカード払いの定期も合わせて 1 つ）
class ForecastEntry {
  const ForecastEntry({
    required this.key,
    required this.label,
    required this.amount,
    required this.date,
    this.billMonth,
    this.confirmed = false,
    this.items,
  });

  final String key; // 同じものかを見分ける（draw_ids.dart の ID と同じ考え方）
  final String label;
  final int amount; // 入金は ＋、出金は −
  final DateTime date;
  final DateTime? billMonth; // カードなどの請求の月（それ以外は null）
  final bool confirmed; // 銀行の確定・実給料
  /// 請求の中身（名前ごとの合計。出金を正の数で持つ）。中身と額が合わないとき・確定した請求は null
  final Map<String, int>? items;

  Map<String, Object?> toJson() => {
        'key': key,
        'label': label,
        'amount': amount,
        'date': dayKey(date),
        if (billMonth != null) 'billMonth': monthKey(billMonth!),
        if (confirmed) 'confirmed': true,
        if (items != null) 'items': items,
      };

  static ForecastEntry _fromJson(Map<String, dynamic> j) => ForecastEntry(
        key: j['key'] as String,
        label: j['label'] as String,
        amount: j['amount'] as int,
        date: DateTime.parse(j['date'] as String),
        billMonth: readMonthKey(j['billMonth']),
        confirmed: j['confirmed'] == true,
        items: (j['items'] as Map?)?.map((k, v) => MapEntry(k as String, v as int)),
      );
}

/// ある時点の見込み（起点と行）
class ForecastRecord {
  const ForecastRecord({
    required this.at,
    required this.since,
    required this.firstMonth,
    required this.monthCount,
    required this.start,
    required this.entries,
  });

  final DateTime at;
  final DateTime? since; // 残高を書いた日時
  final DateTime firstMonth;
  final int monthCount;
  final int start;
  final List<ForecastEntry> entries;

  bool covers(DateTime month) {
    final i = (month.year - firstMonth.year) * 12 + month.month - firstMonth.month;
    return i >= 0 && i < monthCount;
  }

  /// [month] の月末の見込み（MonthForecast.end と同じ額）
  int endOf(DateTime month) =>
      start + entries.where((e) => _countedBy(e, month)).fold(0, (s, e) => s + e.amount);

  Map<String, Object?> toJson() => {
        'format': 1,
        'at': at.toIso8601String(),
        'since': since?.toIso8601String(),
        'firstMonth': monthKey(firstMonth),
        'monthCount': monthCount,
        'start': start,
        'entries': [for (final e in entries) e.toJson()],
      };

  /// 読めなければ null（記録が無いのと同じ。家計データではないので、取り直せばよい）
  static ForecastRecord? tryParse(Object? raw) {
    try {
      final j = raw as Map<String, dynamic>;
      if (j['format'] != 1) return null;
      final since = j['since'] as String?;
      return ForecastRecord(
        at: DateTime.parse(j['at'] as String),
        since: since == null ? null : DateTime.parse(since),
        firstMonth: readMonthKey(j['firstMonth'])!,
        monthCount: j['monthCount'] as int,
        start: j['start'] as int,
        entries: [for (final e in j['entries'] as List) ForecastEntry._fromJson(e as Map<String, dynamic>)],
      );
    } catch (_) {
      return null;
    }
  }
}

bool _countedBy(ForecastEntry e, DateTime month) => e.date.isBefore(DateTime(month.year, month.month + 1));

enum ChangeKind {
  balance, // 残高の修正・予想に無かった出入り
  added,
  removed,
  changed, // 額が変わった
  moved, // 日付が変わって、月末をまたいだ
  confirmed, // 請求額が銀行の確定で決まった
}

/// 変わった理由の 1 つ。[amount] は月末の見込みへの影響（増えたら ＋）
class ChangeReason {
  const ChangeReason({
    required this.kind,
    required this.label,
    required this.amount,
    this.bill,
    this.before,
    this.after,
    this.from,
    this.to,
  });

  final ChangeKind kind;
  final String label;
  final int amount;
  final ({String label, DateTime date})? bill; // 中身の 1 つなら、どの請求か
  final int? before, after; // 変わる前・後の額（入金は ＋、出金は −。無ければ null）
  final DateTime? from, to; // 変わる前・後の日付
}

class MonthChange {
  const MonthChange({required this.month, required this.before, required this.after, required this.reasons});
  final DateTime month;
  final int before, after;
  final List<ChangeReason> reasons; // 影響の大きい順
  int get amount => after - before;
}

/// 前回の記録 [before] からいまの記録 [now] まで、[month] の月末の見込みが変わった理由。
/// 前回の記録にその月が無ければ null（比べられない）。
/// [settled]: もう反映した行のキー（ForecastEngine.settledKeys）。[cardName]: カードの名前のまとめ先
MonthChange? forecastChangeIn(DateTime month, ForecastRecord before, ForecastRecord now,
    {required Set<String> settled, required String Function(String) cardName}) {
  if (!before.covers(month) || !now.covers(month)) return null;
  final b = _byKey(before, cardName), n = _byKey(now, cardName);
  final reasons = <ChangeReason>[];
  var balance = now.start - before.start;
  for (final key in {...b.keys, ...n.keys}) {
    final was = b[key], now_ = n[key];
    final wasCounted = was != null && _countedBy(was, month) ? was.amount : 0;
    final nowCounted = now_ != null && _countedBy(now_, month) ? now_.amount : 0;
    if (now_ == null && (settled.contains(key) || _writtenAfter(was!.date, now.since))) {
      balance -= wasCounted; // 反映した → 起点の差と打ち消し合う
      continue;
    }
    final diff = nowCounted - wasCounted;
    if (diff == 0) continue;
    if (was != null && now_ != null && _countedBy(was, month) == _countedBy(now_, month)) {
      reasons.addAll(_itemReasons(was, now_) ??
          [
            ChangeReason(
              kind: now_.confirmed && !was.confirmed && now_.billMonth != null ? ChangeKind.confirmed : ChangeKind.changed,
              label: now_.label,
              amount: diff,
              before: was.amount,
              after: now_.amount,
              from: was.date,
              to: now_.date,
            ),
          ]);
      continue;
    }
    reasons.add(ChangeReason(
      kind: was == null ? ChangeKind.added : (now_ == null ? ChangeKind.removed : ChangeKind.moved),
      label: (now_ ?? was)!.label,
      amount: diff,
      before: was?.amount,
      after: now_?.amount,
      from: was?.date,
      to: now_?.date,
    ));
  }
  if (balance != 0) reasons.add(ChangeReason(kind: ChangeKind.balance, label: '残高の修正・予想に無かった出入り', amount: balance));
  // 影響の大きい順。同じ額なら名前で決める（見るたびに並びが変わらないように）
  reasons.sort((x, y) {
    final c = y.amount.abs().compareTo(x.amount.abs());
    return c != 0 ? c : x.label.compareTo(y.label);
  });
  return MonthChange(month: month, before: before.endOf(month), after: now.endOf(month), reasons: reasons);
}

// 残高を書いた日までに落ちた・入った（予想のゲートと同じ）
bool _writtenAfter(DateTime date, DateTime? since) =>
    since != null && !date.isAfter(DateTime(since.year, since.month, since.day));

// 同じ請求の中身の差。中身と額が合わない・片方でも中身が分からなければ null（請求 1 件の変更として出す）
List<ChangeReason>? _itemReasons(ForecastEntry was, ForecastEntry now) {
  final a = was.items, b = now.items;
  if (a == null || b == null) return null;
  int sum(Map<String, int> m) => m.values.fold(0, (s, v) => s + v);
  if (sum(a) != -was.amount || sum(b) != -now.amount) return null;
  return [
    for (final title in {...a.keys, ...b.keys})
      if ((b[title] ?? 0) - (a[title] ?? 0) case final diff when diff != 0)
        ChangeReason(
          kind: !a.containsKey(title) ? ChangeKind.added : (!b.containsKey(title) ? ChangeKind.removed : ChangeKind.changed),
          label: title,
          amount: -diff,
          bill: (label: now.label, date: now.date),
          before: a[title] == null ? null : -a[title]!,
          after: b[title] == null ? null : -b[title]!,
        ),
  ];
}

// キーでまとめる。💡 カードの名前をまとめた（別の呼び名を付け替えた）だけで「消えた・増えた」と出さないよう、
//   前回の記録のカードの名前も、いまのまとめ先で読み替える
Map<String, ForecastEntry> _byKey(ForecastRecord r, String Function(String) cardName) {
  final out = <String, ForecastEntry>{};
  for (final e in r.entries) {
    final month = e.billMonth;
    final label = month == null ? e.label : cardName(e.label);
    final key = month == null ? e.key : e.key.replaceFirst(':${e.label}:', ':$label:');
    final same = out[key];
    out[key] = same == null
        ? ForecastEntry(
            key: key, label: label, amount: e.amount, date: e.date, billMonth: month, confirmed: e.confirmed, items: e.items)
        : mergeEntries(same, e);
  }
  return out;
}

/// 同じ請求の 2 つの行を 1 つにする（カードの明細と、カード払いの定期など）
ForecastEntry mergeEntries(ForecastEntry a, ForecastEntry b) {
  final ia = a.items, ib = b.items;
  return ForecastEntry(
    key: a.key,
    label: a.label,
    amount: a.amount + b.amount,
    date: a.date,
    billMonth: a.billMonth,
    confirmed: a.confirmed || b.confirmed,
    items: ia == null || ib == null ? null : {...ia, for (final e in ib.entries) e.key: (ia[e.key] ?? 0) + e.value},
  );
}
