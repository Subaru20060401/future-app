// 💡 デビットの台帳: 残高（currentBalance）から引いた額の記録（foldedDebitKeys。docs/bill-and-debit-design.md §3）。
//   いまの残高 ＝ currentBalance ＋ 台帳の額 − デビットの利用（どちらも、残高を入力したあとのもの）。
//   台帳へ移す（引く）ときは残高も同じ額だけ動かすので、いつ移しても、いまの残高は変わらない。
//   ⚠️ 「この明細は引いたか」の印として読まない。以前はそうしていて、同じ買い物が別の内容の明細（メール・新しい名前）に替わると
//     もう一度引き、同じ内容の買い物が 2 件あると 1 件しか引かなかった（2026-12-24。F1・F5）
//   ⚠️ キーの形は変えない（paymentDupKey と同じ。公開中の版も読み書きする）。同じ内容の 2 件目からは、最後に #2 を付ける
import '../models/models.dart';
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

/// メールがなくなった利用 [gone] の行に、印を付ける（[left]: いま残っている利用）
void markGoneInDebitLedger(Set<String> ledger, Iterable<Payment> gone, Iterable<Payment> left) {
  for (final key in {for (final p in gone) debitKeyOf(p)}) {
    final rows = left.where((p) => debitKeyOf(p) == key).length;
    for (var n = _countOf(ledger, key); n > rows; n--) {
      ledger.remove(_numbered(key, n));
      _addGone(ledger, key);
    }
  }
}

/// 台帳の額のうち、数えるもの（[counted]＝残高を入力したあとの日時か。[debits]＝そのあとの、いまある利用）
int debitLedgerSum(Set<String> ledger, Iterable<Payment> debits, bool Function(DateTime date) counted) {
  var sum = 0;
  final gone = <String, int>{};
  for (final key in ledger) {
    if (key.endsWith(_kGone)) {
      gone[_unnumbered(key)] = (gone[_unnumbered(key)] ?? 0) + 1;
    } else if (debitLedgerEntryOf(key) case final e? when counted(e.date)) {
      sum += e.amount;
    }
  }
  // なくなった利用と同じものが、また出てきた（台帳の行より多くある）分
  for (final MapEntry(:key, value: marks) in gone.entries) {
    final rows = debits.where((p) => debitKeyOf(p) == key);
    final back = rows.length - _countOf(ledger, key);
    if (back > 0) sum += rows.first.amount * (back < marks ? back : marks);
  }
  return sum;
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

/// 台帳の 1 行の日時と額。読めない行・メールがなくなった利用の行は null（数えない）
({DateTime date, int amount})? debitLedgerEntryOf(String key) {
  if (key.endsWith(_kGone)) return null;
  final parts = key.split('|'); // カード|額|日時|種別（カードの名前に | が入っていても、後ろから読む）
  if (parts.length < 4) return null;
  final amount = int.tryParse(parts[parts.length - 3]), date = DateTime.tryParse(parts[parts.length - 2]);
  return amount == null || date == null ? null : (date: date, amount: amount);
}
