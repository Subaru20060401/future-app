// 💡 「元に戻す」（Phase 7d。設計 §9.4・§15 A3）。
//   ViewModel は、元に戻せる操作を [UndoNotifier.offer] で包んで行う。家計データが変わっていれば、画面の下に
//   「◯◯を削除しました　元に戻す」を出す（出すのは lib/widgets/notice_host.dart の 1 か所。シート・ダイアログの上にも出る）。
//   ・戻すのは、その操作で変えた所だけ（lib/domain/household/household_change.dart）。新しい変更として保存・同期する
//   ・変えた所がそのあとで変わっていれば戻さず、理由を出す
//   ・覚えるのは最後の 1 回だけ。⚠️ 端末には保存しない（開き直したら戻せない）
//   ⚠️ 取り込み・復元・ゴミ箱を空にする・カードの統合・勤務先の削除には使わない（実行の前に確認を出す）
import 'package:flutter/foundation.dart' show immutable;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/stores/household_store.dart';
import 'providers.dart';

/// 画面の下に出す案内（最後にした操作）
@immutable
class UndoOffer {
  const UndoOffer._(this.message, this._change);

  /// 何をしたか（「◯◯を削除しました」）
  final String message;
  final UndoableChange _change;
}

final undoProvider = NotifierProvider<UndoNotifier, UndoOffer?>(UndoNotifier.new);

class UndoNotifier extends Notifier<UndoOffer?> {
  @override
  UndoOffer? build() => null;

  /// 戻せなかったときの知らせ
  static const String changedSince = '元に戻していません。そのあとで内容が変わっています';

  /// [action]（同期で終わる 1 回の操作）を行い、家計データが変わっていれば「[message]　元に戻す」を出す。
  /// 変わらなければ（処理済み・もう無い）何も出さない。[action] の例外はそのまま投げる
  T offer<T>(String message, T Function() action) => offerFor((_) => message, action);

  /// [offer] と同じ。[message] は結果（件数など）から作る。null なら出さない
  T offerFor<T>(String? Function(T result) message, T Function() action) {
    final r = ref.read(householdSessionProvider).store.track(action);
    if (r.change case final change?) {
      if (message(r.result) case final text?) state = UndoOffer._(text, change);
    }
    return r.result;
  }

  /// 元に戻す。戻せたら null、戻せなければ理由（家計データは変えていない）
  String? undo(UndoOffer offer) {
    close(offer);
    final session = ref.read(householdSessionProvider);
    final RevertedCalendarRows? reverted;
    try {
      reverted = session.store.revert(offer._change);
    } on Exception catch (e) {
      return '$e'; // 取り込み中・別のタブが引き受けている など（利用者向けの文）
    }
    if (reverted == null) return changedSince;
    session.calendarExport.writeReverted(reverted);
    return null;
  }

  /// 案内を消す（もう別の案内に替わっていれば何もしない）
  void close(UndoOffer offer) {
    if (identical(state, offer)) state = null;
  }
}
