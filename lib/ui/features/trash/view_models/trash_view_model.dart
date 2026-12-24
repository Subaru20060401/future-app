// 💡 ゴミ箱（削除した明細）の ViewModel（Phase 5-2）。復元・完全に削除・空にする。
//   ⚠️ 完全に削除しても墓石（削除した記録）は残る＝次の取り込みでも復活しない（CardRepository）
import 'package:flutter/foundation.dart' show immutable, listEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/providers.dart';
import '../../../../app/undo.dart';

@immutable
class TrashRow {
  const TrashRow({required this.id, required this.cardName, required this.amount, required this.date, required this.note});

  final String id;
  final String cardName;
  final int amount;
  final DateTime date;
  final String note;

  @override
  bool operator ==(Object other) =>
      other is TrashRow &&
      other.id == id &&
      other.cardName == cardName &&
      other.amount == amount &&
      other.date == date &&
      other.note == note;

  @override
  int get hashCode => Object.hash(id, cardName, amount, date, note);
}

@immutable
class TrashViewState {
  const TrashViewState(this.rows);

  /// ゴミ箱の明細（削除した順のまま）
  final List<TrashRow> rows;

  @override
  bool operator ==(Object other) => other is TrashViewState && listEquals(other.rows, rows);

  @override
  int get hashCode => Object.hashAll(rows);
}

final trashViewModelProvider = NotifierProvider<TrashViewModel, TrashViewState>(TrashViewModel.new);

class TrashViewModel extends Notifier<TrashViewState> {
  @override
  TrashViewState build() {
    final calc = ref.watch(householdCalcProvider);
    return TrashViewState([
      for (final p in calc.trashedPayments)
        TrashRow(id: p.id, cardName: p.cardName, amount: p.amount, date: p.paymentDate, note: p.note),
    ]);
  }

  /// 支払い管理に戻す（墓石も外す）
  void restore(String id) => ref.read(cardRepositoryProvider).restorePayment(id);

  /// 完全に削除する（墓石は残す）。💡 「復元」の隣にあって押し間違えやすいので、すぐなら元に戻せるようにする
  void deleteForever(String id) =>
      ref.read(undoProvider.notifier).offer('明細を完全に削除しました', () => ref.read(cardRepositoryProvider).deleteFromTrash(id));

  /// ゴミ箱を空にする（墓石は残す）。⚠️ 元に戻せないので、画面で確認してから呼ぶ
  void emptyTrash() => ref.read(cardRepositoryProvider).emptyTrash();
}
