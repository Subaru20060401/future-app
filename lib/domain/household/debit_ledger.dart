// 💡 デビットの台帳: 残高（currentBalance）から引いた額の記録（foldedDebitKeys。docs/bill-and-debit-design.md §3）。
//   いまの残高 ＝ currentBalance ＋ 台帳の額 − デビットの利用（どちらも、残高を入力したあとのもの）。
//   台帳へ移す（引く）ときは残高も同じ額だけ動かすので、いつ移しても、いまの残高は変わらない。
//   ⚠️ 「この明細は引いたか」の印として読まない。以前はそうしていて、同じ買い物が別の内容の明細（メール・新しい名前）に替わると
//     もう一度引き、同じ内容の買い物が 2 件あると 1 件しか引かなかった（2026-12-24。F1・F5）
//   ⚠️ キーの形は変えない（paymentDupKey と同じ。公開中の版も読み書きする）。同じ内容の 2 件目からは、最後に #2 を付ける
import '../models/models.dart';
import '../rules/date_keys.dart';
import 'keys.dart';

/// 明細の内容から作る、台帳のキー
String debitKeyOf(Payment p) => paymentDupKey(p.cardName, p.amount, p.paymentDate, p.source);

/// [debits] の 1 件ずつの、台帳のキー（同じ内容の 2 件目からは #2・#3 …）
List<String> debitLedgerKeysOf(Iterable<Payment> debits) {
  final count = <String, int>{};
  return [
    for (final p in debits)
      () {
        final key = debitKeyOf(p);
        final n = count[key] = (count[key] ?? 0) + 1;
        return _numbered(key, n);
      }(),
  ];
}

String _numbered(String key, int n) => n == 1 ? key : '$key#$n';

void _add(Set<String> ledger, String key) {
  for (var n = 1; !ledger.add(_numbered(key, n)); n++) {}
}

int _countOf(Set<String> ledger, String key) {
  var n = 0;
  while (ledger.contains(_numbered(key, n + 1))) {
    n++;
  }
  return n;
}

/// カードの名前を変えたとき、台帳のキーも新しい名前にする。
/// ⚠️ 2 枚のデビットに同じ内容の買い物があると、同じキーになる。1 つにまとめると、1 件分をもう一度引く（番号を付けて残す）
void renameInDebitLedger(Set<String> ledger, String from, String to) {
  for (final key in [for (final k in ledger) if (k.startsWith('$from|')) k]) {
    ledger.remove(key);
    final renamed = '$to|${_unnumbered(key).substring(from.length + 1)}';
    key.endsWith(_kGone) ? _addGone(ledger, renamed) : _add(ledger, renamed);
  }
}

// ── もう引いたあとで、メールの方がなくなった利用 ──
// 💡 Gmail のメールを捨てると、次の取り込みで明細も消える。使ったお金は戻っていないので、引いたままにする（明細を自分で消したときは
//   戻す）。台帳の行は印（~）を付けて残し、同じ明細がまた出てきたら（ゴミ箱から戻したなど）、もう引いてあると分かるようにする。
//   ⚠️ 台帳から外すだけだと、また出てきたときにもう一度引く。残したままだと、なくなったときに残高が増える（2026-12-24）
const _kGone = '~';

void _addGone(Set<String> ledger, String key) {
  for (var n = 1; !ledger.add('${_numbered(key, n)}$_kGone'); n++) {}
}

String _unnumbered(String key) {
  final k = key.endsWith(_kGone) ? key.substring(0, key.length - 1) : key, hash = k.lastIndexOf('#');
  return hash > k.lastIndexOf('|') ? k.substring(0, hash) : k;
}

/// メールの取り込みで明細が入れ替わったあとに呼ぶ。なくなった利用 [gone] の行に印を付け、また出てきたものの印を外す
/// （[left]: いまある明細の全部）。戻り値: [gone] のうち、もう残高から引いてあった利用
Set<Payment> settleGoneInDebitLedger(Set<String> ledger, {required Iterable<Payment> gone, required Iterable<Payment> left}) {
  int rows(String key) => left.where((p) => debitKeyOf(p) == key).length;
  final deducted = Set<Payment>.identity();
  for (final key in {for (final p in gone) debitKeyOf(p)}) {
    final same = gone.where((p) => debitKeyOf(p) == key).iterator;
    for (var n = _countOf(ledger, key), keep = rows(key); n > keep; n--) {
      ledger.remove(_numbered(key, n));
      _addGone(ledger, key);
      if (same.moveNext()) deducted.add(same.current);
    }
  }
  for (final key in {for (final k in ledger) if (k.endsWith(_kGone)) _unnumbered(k)}) {
    for (var n = rows(key) - _countOf(ledger, key); n > 0; n--) {
      final mark = ledger.where((k) => k.endsWith(_kGone) && _unnumbered(k) == key).lastOrNull;
      if (mark == null) break;
      ledger.remove(mark);
      _add(ledger, key);
    }
  }
  return deducted;
}

/// 公開中の版（形式 3 まで）の台帳を読むとき: もう明細の無い行に、なくなった印を付ける。直したら true。
/// 💡 公開中の版の台帳は「引いた」という印だけなので、メールがなくなっても・消しても、残高は引いたまま。いまの読み方（引いた額として
///   足し戻す）のままだと、新しい版で開いただけで残高が増える（2026-12-24。独立レビュー）
/// ⚠️ 同じ買い物が別の内容の明細に替わったもの（手入力 → メール・時刻の読み直し・カードの名前の変更）は、いまある明細で引いているので、
///   そのまま残す
bool markGoneInOldLedger(Set<String> ledger, Iterable<Payment> payments, {required String Function(String card) cardOf}) {
  final uses = [for (final p in payments) if (p.source != PaymentSource.bank) p];
  final own = {for (final p in uses) debitKeyOf(p)}, taken = Set<Payment>.identity();
  final gone = <String>[];
  for (final key in ledger) {
    final row = key.endsWith(_kGone) ? null : _parse(key);
    if (row == null || row.source == PaymentSource.bank || own.contains(_unnumbered(key))) continue;
    bool replaces(Payment p) {
      if (taken.contains(p) || p.cardName != cardOf(row.card) || p.amount != row.amount) return false;
      if (ledger.contains(debitKeyOf(p))) return false; // 台帳に自分の行があるなら、別に引いてある
      if (p.paymentDate == row.date && p.source == row.source) return true; // 名前を変えた
      return dayKey(p.paymentDate) == dayKey(row.date) && p.source != PaymentSource.manual;
    }

    final now = uses.where(replaces).firstOrNull;
    now == null ? gone.add(key) : taken.add(now);
  }
  for (final key in gone) {
    ledger.remove(key);
    _addGone(ledger, _unnumbered(key));
  }
  return gone.isNotEmpty;
}

/// [paid]（もう残高から引いてある利用）を、台帳に載せる（同じ内容のものが [paid] の件数だけあるように）
void putInDebitLedger(Set<String> ledger, Iterable<Payment> paid) {
  final count = <String, int>{};
  for (final p in paid) {
    final key = debitKeyOf(p);
    count[key] = (count[key] ?? 0) + 1;
    if (_countOf(ledger, key) < count[key]!) _add(ledger, key);
  }
}

/// [paid] を、1 件ずつ台帳から外す（載っているものだけ）
void takeFromDebitLedger(Set<String> ledger, Iterable<Payment> paid) {
  for (final p in paid) {
    final key = debitKeyOf(p), n = _countOf(ledger, key);
    if (n > 0) ledger.remove(_numbered(key, n));
  }
}

/// カード [card] の行のうち、いまの残高に足し戻しているもの（[counted]: その日時の行を数えるか）を消す。戻り値: 消した額の合計
int clearCardInDebitLedger(Set<String> ledger, String card, bool Function(DateTime date) counted) {
  var sum = 0;
  ledger.removeWhere((key) {
    final row = debitLedgerEntryOf(key);
    if (row == null || row.card != card || !counted(row.date)) return false;
    sum += row.amount;
    return true;
  });
  return sum;
}

/// 台帳の 1 行のカード・日時・額。読めない行・メールがなくなった利用の行・銀行の確定の行は null（数えない）。
/// 💡 銀行の確定の行は、公開中の版がデビットの利用として引いたもの。請求の方で、処理済みとして見る（CardBills.settledPartOf）
({String card, DateTime date, int amount})? debitLedgerEntryOf(String key) {
  final row = key.endsWith(_kGone) ? null : _parse(key);
  return row == null || row.source == PaymentSource.bank ? null : (card: row.card, date: row.date, amount: row.amount);
}

({String card, int amount, DateTime date, PaymentSource? source})? _parse(String key) {
  final parts = _unnumbered(key).split('|'); // カード|額|日時|種別（カードの名前に | が入っていても、後ろから読む）
  if (parts.length < 4) return null;
  final amount = int.tryParse(parts[parts.length - 3]), date = DateTime.tryParse(parts[parts.length - 2]);
  if (amount == null || date == null) return null;
  final source = PaymentSource.values.where((v) => '${v.index}' == parts.last).firstOrNull;
  return (card: parts.sublist(0, parts.length - 3).join('|'), amount: amount, date: date, source: source);
}
