// 💡 「元に戻す」の計算（Phase 7d。設計 §9.4・§15 A3）。
//   1 回の操作の前と後の家計データの差を、いまのデータに逆向きに当てる。
//   ・操作ごとに「逆の操作」を書かない。削除した明細の墓石・払い済みの印・処理済みの ID・残高と基準日など、同じ操作で一緒に
//     変わったものが漏れなく戻る（足し忘れると、戻した明細が次の取り込みで消える・予想で二重に引く、になる）
//   ・戻すのは、その操作で変えた所だけ。ほかの変更（通知の取り込みで足された明細など）は残す
//   ・⚠️ 変えた所がそのあとで変わっていたら、何も戻さない（新しい方の変更を黙って消さない）
//   ⚠️ HouseholdState に項目を足したら [_parts] にも足す（足し忘れは test/domain/household_change_test.dart が見つける）
import 'dart:convert';

import '../models/models.dart';
import 'household_state.dart';

/// 戻したことで、カレンダーへ書き直すもの（書き出しは lib/app がする）
class RevertedCalendarRows {
  /// 戻した（消したものを足した・変える前に戻した）シフトと、その日のキー
  final List<({String dateKey, ShiftData shift})> shifts = [];

  /// 戻した予定
  final List<EventData> events = [];

  /// 戻したことで無くなったシフト・予定（足す操作を取り消した）のうち、カレンダーに置いてあったものの ID
  final List<String> removedCalendarIds = [];
}

/// 1 回の操作の前と後
class HouseholdChange {
  /// ⚠️ どちらも、もう書き換えない入れ物（正本だったもの）を渡す
  const HouseholdChange(this._before, this._after);

  final HouseholdState _before;
  final HouseholdState _after;

  /// [now]（いまの家計データの写し）から、この操作で変えた分だけを元に戻す。
  /// 戻せなければ null（⚠️ [now] は途中まで変わっていることがあるので、捨てる）
  RevertedCalendarRows? revertIn(HouseholdState now) {
    // 戻したものが指す先が、そのあとで無くなって・変わっていないか（消した勤務先のシフトを戻すと、つながらないシフトになる）
    final workplaces = {for (final w in now.workplaces) w.id};
    if (!_after.workplaces.every((w) => workplaces.contains(w.id))) return null;
    if (!_sameMap(_after.cardAliases, now.cardAliases)) return null;

    final calendar = RevertedCalendarRows();
    try {
      for (final part in _parts) {
        part(_before, _after, now, calendar);
      }
    } on _ChangedSince {
      return null;
    }
    return calendar;
  }
}

class _ChangedSince implements Exception {
  const _ChangedSince();
}

typedef _Part = void Function(
    HouseholdState before, HouseholdState after, HouseholdState now, RevertedCalendarRows calendar);

// 💡 変更時刻（dataUpdatedAt）は戻さない。元に戻すのも新しい変更として保存・同期する
final List<_Part> _parts = [
  // ── シフト・勤務先・実給料 ──
  _shifts,
  _rows((s) => s.workplaces, (w) => w.id, (w) => w.toJson()),
  _map((s) => s.actualSalaries),
  _map((s) => s.actualSalariesByWp),
  _rows((s) => s.salaryReceipts, (r) => jsonEncode(r.toJson()), (r) => r.toJson()),
  _set((s) => s.paidSalaryKeys),
  _value((s) => s.salaryPaidThroughMonth, (s, v) => s.salaryPaidThroughMonth = v),
  // ── 予定・やること・カレンダー ──
  _events,
  _boxes((s) => s.todos, (t) => t.id, (t) => t.toJson()),
  _value((s) => s.calendarAutoSync, (s, v) => s.calendarAutoSync = v),
  _map((s) => s.specialCalendarIds),
  _map((s) => s.specialCalendarSigs),
  // ── カード・明細 ──
  _map((s) => s.cardPaymentDays),
  _map((s) => s.cardClosingDays),
  _map((s) => s.cardIcons),
  _map((s) => s.cardInterestRates),
  _map((s) => s.cardAliases),
  _map((s) => s.bankBillMonths),
  _map((s) => s.cardTypes),
  _map((s) => s.chargeLinks),
  _map((s) => s.settledAt),
  _map((s) => s.rowPayments),
  _map((s) => s.rowTraces),
  _set((s) => s.keptRows),
  _map((s) => s.unsureDraws),
  _map((s) => s.billDifferences),
  _map((s) => s.paymentNotes),
  _map((s) => s.amazonCardOverrides),
  _rows((s) => s.payments, (p) => p.id, (p) => p.toJson()),
  _rows((s) => s.installments, (i) => i.id, (i) => i.toJson()),
  _rows((s) => s.subscriptions, (x) => x.id, (x) => x.toJson()),
  _rows((s) => s.loans, (l) => l.id, (l) => l.toJson()),
  _set((s) => s.foldedDebitKeys),
  _set((s) => s.convertedPaymentKeys),
  _set((s) => s.convertedSourceIds),
  _rows((s) => s.trashedPayments, (p) => p.id, (p) => p.toJson()),
  _set((s) => s.deletedSourceIds),
  _set((s) => s.deletedDupKeys),
  _value((s) => s.gmailFirstSyncDone, (s, v) => s.gmailFirstSyncDone = v),
  // ── 予定の入出金・PayPay・ATM ──
  _rows((s) => s.plannedExpenses, (e) => e.id, (e) => e.toJson()),
  _set((s) => s.paidPlannedExpenseKeys),
  _rows((s) => s.plannedIncomes, (e) => e.id, (e) => e.toJson()),
  _set((s) => s.receivedPlannedKeys),
  _rows((s) => s.pendingDeposits, (d) => d.sourceId, (d) => d.toJson()),
  _set((s) => s.handledDepositIds),
  _rows((s) => s.paypayTransfers, (t) => t.id, (t) => t.toJson()),
  _map((s) => s.receivedTransfers),
  _rows((s) => s.withdrawals, (w) => w.id, (w) => w.toJson()),
  // ── 残高と確認待ち ──
  _value((s) => s.currentBalance, (s, v) => s.currentBalance = v),
  _value((s) => s.walletCash, (s, v) => s.walletCash = v),
  _value((s) => s.balanceUpdatedAt, (s, v) => s.balanceUpdatedAt = v),
  _value((s) => s.balanceEnteredAt, (s, v) => s.balanceEnteredAt = v),
  _value((s) => s.balanceStartedAt, (s, v) => s.balanceStartedAt = v),
  _set((s) => s.handledDrawIds),
  _rows((s) => s.balanceHistory, (e) => e.id, (e) => e.toJson()),
  // ── 予算・目標 ──
  _map((s) => s.budgets),
  _value((s) => s.goalAmount, (s, v) => s.goalAmount = v),
  _value((s) => s.goalDate, (s, v) => s.goalDate = v),
  _value((s) => s.reserveAmount, (s, v) => s.reserveAmount = v),
];

_Part _value<T>(T Function(HouseholdState s) get, void Function(HouseholdState s, T v) set) => (before, after, now, _) {
      final was = get(before), became = get(after);
      if (was == became) return;
      if (get(now) != became) throw const _ChangedSince();
      set(now, was);
    };

_Part _set(Set<String> Function(HouseholdState s) of) => (before, after, now, _) {
      final was = of(before), became = of(after), current = of(now);
      final added = became.difference(was), removed = was.difference(became);
      if (!current.containsAll(added) || removed.any(current.contains)) throw const _ChangedSince();
      current
        ..removeAll(added)
        ..addAll(removed);
    };

_Part _map<V>(Map<String, V> Function(HouseholdState s) of) => (before, after, now, _) {
      final was = of(before), became = of(after), current = of(now);
      for (final k in {...was.keys, ...became.keys}) {
        if (was[k] == became[k]) continue; // 値に null は入らない
        if (current[k] != became[k]) throw const _ChangedSince();
        final old = was[k];
        old == null ? current.remove(k) : current[k] = old;
      }
    };

/// 順番のある一覧（行は ID で見分ける）
_Part _rows<T>(
        List<T> Function(HouseholdState s) of, String Function(T row) idOf, Map<String, dynamic> Function(T row) json) =>
    (before, after, now, _) => _Diff({'': of(before)}, {'': of(after)}, idOf, json).revert({'': of(now)});

/// 日ごとの一覧（"yyyy-MM-dd" → 行）
_Part _boxes<T>(Map<String, List<T>> Function(HouseholdState s) of, String Function(T row) idOf,
        Map<String, dynamic> Function(T row) json) =>
    (before, after, now, _) => _Diff(of(before), of(after), idOf, json).revert(of(now), dropEmpty: true);

// 💡 シフトと予定は、書き出したあとにカレンダーの予定の ID が付く。その違いは「変わった」とみなさず、いまの ID を引き継ぐ
//   （失うと、カレンダーに同じ予定がもう 1 つできる）
void _shifts(HouseholdState before, HouseholdState after, HouseholdState now, RevertedCalendarRows calendar) {
  final d = _Diff<ShiftData>(before.shifts, after.shifts, (s) => s.id, _withoutCalendarId((s) => s.toJson()),
      carry: (was, now) => was.copyWith(calendarEventId: now.calendarEventId));
  d.revert(now.shifts, dropEmpty: true);
  calendar.shifts.addAll([for (final r in d.restored) (dateKey: r.box, shift: r.row)]);
  calendar.removedCalendarIds.addAll(d.dropped.map((s) => s.calendarEventId).nonNulls);
}

void _events(HouseholdState before, HouseholdState after, HouseholdState now, RevertedCalendarRows calendar) {
  final d = _Diff<EventData>(before.events, after.events, (e) => e.id, _withoutCalendarId((e) => e.toJson()),
      carry: (was, now) => was.copyWith(calendarEventId: now.calendarEventId));
  d.revert(now.events, dropEmpty: true);
  calendar.events.addAll(d.restored.map((r) => r.row));
  calendar.removedCalendarIds.addAll(d.dropped.map((e) => e.calendarEventId).nonNulls);
}

Map<String, dynamic> Function(T) _withoutCalendarId<T>(Map<String, dynamic> Function(T) json) =>
    (row) => json(row)..remove('calendarEventId');

/// 行の一覧の、操作の前と後の差
class _Diff<T> {
  _Diff(this._before, Map<String, List<T>> after, this._idOf, this._json, {this._carry}) {
    if (_untouched(_before, after)) return;
    final was = _find(_before), became = _find(after);
    for (final id in {...was.keys, ...became.keys}) {
      final b = was[id], a = became[id];
      if (a != null && b != null && a.box == b.box && _same(a.row, b.row)) continue;
      _changed[id] = (was: b, became: a);
    }
  }

  final Map<String, List<T>> _before;
  final String Function(T row) _idOf;
  final Map<String, dynamic> Function(T row) _json;

  /// 変える前の行に、いまの行から引き継ぐもの
  final T Function(T was, T now)? _carry;

  // 操作で変えた行（足した＝was が null、消した＝became が null）
  final Map<String, ({({String box, T row})? was, ({String box, T row})? became})> _changed = {};

  /// 戻した行
  final List<({String box, T row})> restored = [];

  /// 戻したことで無くなった行（いまの中身）
  final List<T> dropped = [];

  // 💡 取引の写しは、変えていない行を同じもののまま持つ
  static bool _untouched<T>(Map<String, List<T>> a, Map<String, List<T>> b) =>
      a.length == b.length &&
      a.entries.every((e) {
        final other = b[e.key];
        return other != null &&
            other.length == e.value.length &&
            [for (var i = 0; i < other.length; i++) i].every((i) => identical(other[i], e.value[i]));
      });

  // ⚠️ 同じ ID の行が 2 つあると、どちらを変えたのか決められないので戻さない
  Map<String, ({String box, T row})> _find(Map<String, List<T>> boxes) {
    final out = <String, ({String box, T row})>{};
    for (final MapEntry(key: box, value: rows) in boxes.entries) {
      for (final row in rows) {
        if (out.containsKey(_idOf(row))) throw const _ChangedSince();
        out[_idOf(row)] = (box: box, row: row);
      }
    }
    return out;
  }

  bool _same(T a, T b) => identical(a, b) || jsonEncode(_json(a)) == jsonEncode(_json(b));

  void revert(Map<String, List<T>> now, {bool dropEmpty = false}) {
    if (_changed.isEmpty) return;
    final current = _find(now);
    for (final MapEntry(key: id, value: c) in _changed.entries) {
      final became = c.became, n = current[id];
      final untouched = became == null ? n == null : n != null && n.box == became.box && _same(n.row, became.row);
      if (!untouched) throw const _ChangedSince();
    }
    for (final id in _changed.keys) {
      final n = current[id];
      if (n != null) now[n.box]!.removeWhere((r) => _idOf(r) == id);
    }
    // 変える前の順番どおりに入れる（前にあった行のすぐ後。前の行がもう無ければ、後ろにあった行のすぐ前）
    for (final MapEntry(key: box, value: rows) in _before.entries) {
      for (var i = 0; i < rows.length; i++) {
        final id = _idOf(rows[i]);
        if (!_changed.containsKey(id)) continue;
        final n = current[id];
        final row = n == null || _carry == null ? rows[i] : _carry(rows[i], n.row);
        final list = now.putIfAbsent(box, () => []);
        list.insert(_placeOf(rows, i, list), row);
        restored.add((box: box, row: row));
      }
    }
    for (final MapEntry(key: id, value: c) in _changed.entries) {
      if (c.was == null) dropped.add(current[id]!.row);
    }
    if (dropEmpty) now.removeWhere((_, rows) => rows.isEmpty);
  }

  int _placeOf(List<T> rows, int i, List<T> list) {
    for (var j = i - 1; j >= 0; j--) {
      final at = list.indexWhere((r) => _idOf(r) == _idOf(rows[j]));
      if (at >= 0) return at + 1;
    }
    for (var j = i + 1; j < rows.length; j++) {
      final at = list.indexWhere((r) => _idOf(r) == _idOf(rows[j]));
      if (at >= 0) return at;
    }
    return list.length;
  }
}

bool _sameMap<V>(Map<String, V> a, Map<String, V> b) =>
    a.length == b.length && a.entries.every((e) => b[e.key] == e.value);
