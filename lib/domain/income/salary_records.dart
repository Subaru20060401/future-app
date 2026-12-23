// 💡 給料の受け取りの記録（HouseholdState.salaryReceipts）を変える、ただ 1 つの場所（docs/salary-month-design.md §3〜§5）。
//   ・正本は salaryReceipts。以前の記録 paidSalaryKeys は、公開中の版で開いても受け取った給料が未受け取りに戻らないように、
//     正本から作り直す写し（⚠️ ここ以外で書かない）
//   ・以前の記録の移行（migrateSalaryRecords）。起動時の読込と取り込みの両方が通る
//   ⚠️ 「まだ正本でない写し」（読込・取り込みの新しい入れ物・取引の写し）にだけ使う。
import '../household/household_state.dart';
import '../household/keys.dart';
import '../models/models.dart';
import '../rules/date_keys.dart';
import 'paydays.dart';

/// [p] を受け取り済みにする
void addSalaryReceipt(HouseholdState s, Payday p, SalaryReceiptKind kind) {
  s.salaryReceipts.add(_settled(p, kind));
  _writeLegacyKeys(s);
}

/// [payMonth]（支払月）**だけ**の受け取りの記録。無ければ null（どちらか決められない記録は、ほかの給料の印でもあるので返さない）
SalaryReceipt? salaryReceiptOf(HouseholdState s, String workplaceId, DateTime payMonth) => s.salaryReceipts
    .where((r) =>
        r.workplaceId == workplaceId &&
        switch (r) {
          SettledReceipt() => r.payMonth == payMonth,
          UnresolvedReceipt() => r.candidates.length == 1 && r.candidates.single == payMonth,
        })
    .firstOrNull;

/// 記録 [from] を [to] に差し替える（空なら消す）。[from] がもう無ければ false
bool replaceSalaryReceipt(HouseholdState s, SalaryReceipt from, List<SalaryReceipt> to) {
  final i = s.salaryReceipts.indexOf(from);
  if (i < 0) return false;
  s.salaryReceipts.replaceRange(i, i + 1, to);
  _writeLegacyKeys(s);
  return true;
}

/// [receipts] が、以前の記録 [key]（勤務先 ID|入金日の月）の月の給料日を全部説明しているか。
/// 勤務先・月が分からなければ true（給料日を数えられない）
bool explainsLegacyKey(Iterable<SalaryReceipt> receipts, String key, Map<Object?, Workplace> workplaces) {
  final split = key.lastIndexOf('|');
  final workplace = split < 0 ? null : workplaces[key.substring(0, split)];
  final month = parseMonthKey(key.substring(split + 1));
  if (workplace == null || month == null) return true;
  return paydaysInCalendarMonth(workplace, month)
      .every((p) => receipts.any((r) => r.covers(workplace.id, p.payMonth, p.date)));
}

void _writeLegacyKeys(HouseholdState s) {
  s.paidSalaryKeys
    ..clear()
    ..addAll([for (final r in s.salaryReceipts) r.legacyKey]);
}

SettledReceipt _settled(Payday p, SalaryReceiptKind kind, {({DateTime month, int amount})? stray}) => SettledReceipt(
    workplaceId: p.workplace.id, payMonth: p.payMonth, workMonth: p.workMonth, payDate: p.date, kind: kind, stray: stray);

// ════════════ 以前の記録の移行 ════════════
// 以前の記録は「勤務先 ID|**入金日**の月」。月末払い・翌営業日などでは同じ月に 2 回入ることがあり、どちらを受け取ったのか
// 記録からは分からない。確実に分かるときだけ決め、分からなければ決めない（UnresolvedReceipt。候補は全部受け取り済みとして扱う）。
//
// 証拠に使うもの:
//   ・入出金の履歴の行の日時（記録した日時）。公開中の版の行には「どの記録の行か」の印が無いので、前後 2 か月の記録と行が
//     同じ月に 1 対 1 でそろっているときだけ使う
//   ・取り込んだファイルを書き出した日時（[writtenBy]。中の記録は、必ずそれより前に付いている）
// ⚠️ 端末の変更時刻（dataUpdatedAt）は使わない。設計では上限に使う予定だったが、公開中の版の取り込みは変更時刻を進めないので、
//   変更時刻より新しい記録が入っていることがある（使うと、受け取った給料を未受け取りに戻しうる）。
// ⚠️ 今の時刻も使わない（どの端末・何度やっても、同じ中身からは同じ結果になる）。

/// 以前の記録のうち、正本（salaryReceipts）で説明できないものを移す。何か変えたら true（呼び出し側が保存する）。
/// 何度走らせても結果が同じ。残高・履歴・実給料は変えない。
bool migrateSalaryRecords(HouseholdState s, {DateTime? writtenBy}) {
  final workplaces = {for (final w in s.workplaces) w.id: w};
  var changed = false;

  // ① 正本にあるのに、以前の記録だけ消えている＝以前の版で取り消したか、勤務先を消した。⚠️ 黙って未受け取りに戻さない
  for (var i = s.salaryReceipts.length - 1; i >= 0; i--) {
    final r = s.salaryReceipts[i];
    if (s.paidSalaryKeys.contains(r.legacyKey)) continue;
    changed = true;
    if (!workplaces.containsKey(r.workplaceId)) {
      s.salaryReceipts.removeAt(i);
      continue;
    }
    s.salaryReceipts[i] = UnresolvedReceipt(
      workplaceId: r.workplaceId,
      legacyKey: r.legacyKey,
      candidates: switch (r) {
        SettledReceipt() => List.unmodifiable([r.payMonth]),
        UnresolvedReceipt() => r.candidates,
      },
      reason: UnresolvedReason.undoneElsewhere,
    );
  }

  // ② 以前の記録にしか無いもの（以前の版の記録・以前の版が足した分）
  final known = [...s.salaryReceipts]; // 💡 この回で移した分は証拠に使わない（記録の並び順で結果が変わらないように）
  final explained = {for (final r in known) r.legacyKey};
  for (final key in s.paidSalaryKeys) {
    if (explained.contains(key)) continue;
    changed = true;
    final split = key.lastIndexOf('|');
    final workplace = workplaces[split < 0 ? key : key.substring(0, split)];
    final month = parseMonthKey(key.substring(split + 1));
    s.salaryReceipts.addAll(workplace == null || month == null
        ? [
            UnresolvedReceipt(
                workplaceId: split < 0 ? key : key.substring(0, split),
                legacyKey: key,
                candidates: const [],
                reason: UnresolvedReason.noWorkplace)
          ]
        : _OldRecord(s, workplace, key, month, writtenBy: writtenBy, known: known).migrated());
  }
  if (changed) _writeLegacyKeys(s);
  return changed;
}

/// 決められない記録を、本人が選んだ支払月 [payMonths] に決める（空＝どの給料も受け取っていない）。
/// もう決まった記録がある支払月は、重ねて作らない
List<SettledReceipt> settledByUser(HouseholdState s, UnresolvedReceipt r, Workplace w, List<DateTime> payMonths) {
  final month = parseMonthKey(r.legacyKey.substring(r.legacyKey.lastIndexOf('|') + 1))!;
  final old = _OldRecord(s, w, r.legacyKey, month);
  final chosen = [for (final m in payMonths) paydayOf(w, m)];
  return [
    for (final p in chosen)
      if (!s.salaryReceipts.any((e) => e is SettledReceipt && e.workplaceId == w.id && e.payMonth == p.payMonth))
        old._migratedTo(p, chosen),
  ];
}

/// 以前の記録 1 つと、その証拠
class _OldRecord {
  _OldRecord(this.s, this.workplace, this.key, this.month, {this.writtenBy, this.known = const []});

  final HouseholdState s;
  final Workplace workplace;
  final String key;
  final DateTime month; // 記録が指す、入金日の月
  final DateTime? writtenBy;
  final List<SalaryReceipt> known; // もう正本にある記録

  /// この勤務先の給料として残高に足した履歴の行（書き足しただけの行は除く）
  late final List<BalanceEntry> _rows = [
    for (final e in s.balanceHistory)
      if (e.workplaceId == workplace.id && e.kind == BalanceEntryKind.deposit && !e.recordOnly) e,
  ];

  // その行の記録の月。印のある行は印の月、無い行（公開中の版）は記録した月とみなす
  DateTime _monthOf(BalanceEntry e) => switch (e) {
        BalanceEntry(:final salaryPayMonth?) => _firstOf(paydayOf(workplace, salaryPayMonth).date),
        BalanceEntry(:final paidSalaryKey?) =>
          parseMonthKey(paidSalaryKey.substring(paidSalaryKey.lastIndexOf('|') + 1)) ?? _firstOf(e.at),
        _ => _firstOf(e.at),
      };

  static DateTime _firstOf(DateTime d) => DateTime(d.year, d.month);

  late final List<BalanceEntry> _own = [for (final e in _rows) if (_monthOf(e) == month) e];

  /// この記録を付けた日時（確かなときだけ）
  DateTime? get _recordedAt {
    final marked = [for (final e in _own) if (e.paidSalaryKey == key) e];
    if (marked.isNotEmpty) return marked.length == 1 ? marked.single.at : null;
    for (var i = -2; i <= 2; i++) {
      final m = DateTime(month.year, month.month + i);
      final records = s.paidSalaryKeys.contains(salaryPaidKey(workplace.id, m)) ? 1 : 0;
      if (_rows.where((e) => _monthOf(e) == m).length != records) return null;
    }
    return _own.single.at;
  }

  /// [at] に記録したなら、[p] の給料ではありえない（給料日の 4 日以上前）
  static bool _tooEarlyFor(Payday p, DateTime at) => at.isBefore(p.date) && daysApart(at, p.date) > kPaydayTolerance;

  bool _hasOtherRecord(Payday p) {
    final through = s.salaryPaidThroughMonth;
    return (through != null && !_firstOf(p.date).isAfter(_firstOf(through))) ||
        s.paidSalaryKeys.contains(salaryPaidKey(workplace.id, p.date)) ||
        known.any((r) => r.covers(workplace.id, p.payMonth, p.date));
  }

  List<SalaryReceipt> migrated() {
    final inMonth = paydaysInCalendarMonth(workplace, month);
    if (inMonth.isEmpty) {
      // その月に給料日が無い（給料日の設定を変えた・前の給料を翌月に入れた）→ 直前の給料日の分かもしれない
      final before = paydaysBetween(workplace, DateTime(month.year, month.month - 2), DateTime(month.year, month.month, 0));
      return [_unresolved(UnresolvedReason.noPayday, [before.last])];
    }
    final previous = paydayOf(workplace, DateTime(inMonth.first.payMonth.year, inMonth.first.payMonth.month - 1));
    final bounds = [?_recordedAt, ?writtenBy];
    final possible = [for (final p in inMonth) if (!bounds.any((at) => _tooEarlyFor(p, at))) p];
    if (possible.isEmpty) return [_unresolved(UnresolvedReason.beforePayday, [previous, ...inMonth])];

    if (inMonth.length > 1) {
      if (possible.length == 1) return [_migratedTo(possible.single, possible)];
      if (_own.length > 1) return [for (final p in inMonth) _migratedTo(p, inMonth)]; // 2 回とも受け取っている
      return [_unresolved(UnresolvedReason.twoPaydays, inMonth)];
    }
    // 給料日が 1 回の月（ほとんどの勤務先）。そのまま、その給料日の記録とする。
    // ⚠️ ただし、給料日よりずっと前に入れた行しか無い・そういう行があるのに前の給料の記録が無いなら、
    //   前の給料を遅れて入れたのかもしれない
    final only = inMonth.single;
    final early = _own.where((e) => _tooEarlyFor(only, e.at)).length;
    if (early > 0 && (early == _own.length || !_hasOtherRecord(previous))) {
      return [_unresolved(UnresolvedReason.beforePayday, [previous, only])];
    }
    return [_migratedTo(only, inMonth)];
  }

  UnresolvedReceipt _unresolved(UnresolvedReason reason, List<Payday> candidates) => UnresolvedReceipt(
      workplaceId: workplace.id,
      legacyKey: key,
      candidates: List.unmodifiable([for (final p in candidates) p.payMonth]),
      reason: reason);

  SettledReceipt _migratedTo(Payday p, List<Payday> chosen) =>
      _settled(p, SalaryReceiptKind.migrated, stray: _strayOf(p, chosen));

  /// 💡 以前の版は、受け取った額を「入金日の月 − ずれ」の勤務月の実給料に書いていた。[p] の勤務月と違うなら、別の月に入っている。
  ///   いまその月にある実給料が、受け取った行の額と同じときだけ覚えておき、本人に聞く（自動では直さない。
  ///   本人があとから同じ額を入れたのかもしれず、上書きされた元の額はどこにも残っていない）
  ({DateTime month, int amount})? _strayOf(Payday p, List<Payday> chosen) {
    if (chosen.any((c) => c.payMonth == month)) return null; // その月の給料も受け取っている（正しい額かもしれない）
    final wrote = workMonthOf(workplace, month);
    final amount = s.actualSalariesByWp[workplaceSalaryKey(wrote, workplace.id)];
    if (amount == null) return null;
    final last = DateTime(month.year, month.month + 2);
    bool maybeOurs(BalanceEntry e) => e.salaryPayMonth == null && e.paidSalaryKey == null
        ? !_monthOf(e).isBefore(month) && !_monthOf(e).isAfter(last) // 印の無い行（確認待ちは 62 日前の給料まで出る）
        : e.paidSalaryKey == key;
    return _rows.any((e) => e.amount == amount && maybeOurs(e)) ? (month: wrote, amount: amount) : null;
  }
}
