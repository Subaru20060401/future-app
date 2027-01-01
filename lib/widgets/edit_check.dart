// 💡 編集している間に、同じものが別の場所で変わっていないかを、保存の直前に確かめる（Phase 6d。設計 §15 A8）。
//   入力の途中は自動の取り込みを待たせているが、別のタブで変えて戻ってきたとき（「このタブで続ける」は、開いている編集画面を残して
//   中身を読み直す）は変わりうる。そのまま保存すると、画面に残っていた古い値で、別のタブの変更が黙って戻る。
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/household_session.dart';
import '../app/providers.dart';
import '../domain/household/household_data.dart';

/// 編集するものの種類
enum EditedRow { workplace, shift, event, todo, loan, installment, subscription, plannedExpense, plannedIncome, payment }

class EditCheck {
  /// ⚠️ 編集を始めたとき（initState・ダイアログを開く前）に作る。[id] が null（新しく足す）なら、いつでも保存してよい
  EditCheck(WidgetRef ref, EditedRow kind, String? id)
      : this._(ref, id == null ? (_) => null : (d) => _rowOf(d, kind, id));

  /// 値を 1 つだけ書き直すダイアログ（残高・予算など）。[read]: その値（JSON にできる形）
  EditCheck.value(WidgetRef ref, Object? Function(HouseholdData d) read) : this._(ref, (d) => jsonEncode(read(d)));

  EditCheck._(WidgetRef ref, this._read) : _session = ref.read(householdSessionProvider) {
    _seen = _now;
  }

  final HouseholdSession _session;
  final String? Function(HouseholdData d) _read;
  late final String? _seen;

  /// いまの中身（比べるための文字）。無ければ null
  String? get _now => _read(_session.store.state);

  /// 保存してよいか。変わっていれば上書きするかを聞き、消えていれば知らせて false
  Future<bool> confirm(BuildContext context) async {
    if (_seen == null) return true;
    final now = _now;
    if (now == _seen) return true;
    return await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(now == null ? 'もう残っていません' : '編集している間に変わりました'),
            content: Text(now == null
                ? '編集している間に、別のタブか端末で削除されました。この内容は保存できません。'
                : '別のタブか端末で、同じものが変更されています。上書きすると、その変更は消えます。\n\n'
                    '変更された内容を見るには、「やめる」を押してから、この編集を開き直してください。'),
            actions: [
              TextButton(onPressed: () => Navigator.pop(context, false), child: Text(now == null ? '閉じる' : 'やめる')),
              if (now != null) FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('上書きする')),
            ],
          ),
        ) ??
        false;
  }
}

/// 編集画面の保存では変わらないもの（自動で付く記録・別の操作で変える退職の印）は除く
String? _rowOf(HouseholdData d, EditedRow kind, String id) {
  String? find<T>(Iterable<T> rows, String Function(T) idOf, Map<String, dynamic> Function(T) json) {
    for (final r in rows) {
      if (idOf(r) == id) return jsonEncode(json(r)..removeWhere((k, _) => _automatic.contains(k)));
    }
    return null;
  }

  return switch (kind) {
    EditedRow.workplace => find(d.workplaces, (r) => r.id, (r) => r.toJson()),
    EditedRow.shift => find(d.shifts.values.expand((l) => l), (r) => r.id, (r) => r.toJson()),
    EditedRow.event => find(d.events.values.expand((l) => l), (r) => r.id, (r) => r.toJson()),
    EditedRow.todo => find(d.todos.values.expand((l) => l), (r) => r.id, (r) => r.toJson()),
    EditedRow.loan => find(d.loans, (r) => r.id, (r) => r.toJson()),
    EditedRow.installment => find(d.installments, (r) => r.id, (r) => r.toJson()),
    EditedRow.subscription => find(d.subscriptions, (r) => r.id, (r) => r.toJson()),
    EditedRow.plannedExpense => find(d.plannedExpenses, (r) => r.id, (r) => r.toJson()),
    EditedRow.plannedIncome => find(d.plannedIncomes, (r) => r.id, (r) => r.toJson()),
    EditedRow.payment => find(d.payments, (r) => r.id, (r) => r.toJson()),
  };
}

const _automatic = {'calendarEventId', 'mailReceivedAt', 'retiredOn'};
