// 💡 使わなかった控え（lib/app/set_aside.dart）を、戻すか・使わないか選んでもらうカード
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/providers.dart';
import '../../../../app/set_aside.dart';
import '../../../../domain/household/set_aside_records.dart';
import '../../../../money_format.dart';

class SetAsideOffer {
  const SetAsideOffer(this._records);
  final SetAsideRecords _records;

  /// 件数と合計
  String get summary => [
        if (_records.rows > 0) '明細 ${_records.rows} 件（合計 ${yen(_records.amount)}）',
        if (_records.others > 0) '支払い方・引き落としなどの記録 ${_records.others} 件',
      ].join('・');
}

final setAsideOfferProvider = Provider.autoDispose<SetAsideOffer?>((ref) => switch (ref.watch(setAsideProvider)) {
      final records? => SetAsideOffer(records),
      _ => null,
    });

final setAsideActionsProvider = Provider<SetAsideActions>(SetAsideActions.new);

/// いまの額と、戻したときの額
typedef Restored = ({int now, int restored});

class SetAsideActions {
  const SetAsideActions(this._ref);
  final Ref _ref;

  /// 戻したときに、いまの残高・今月末の見込みがいくらになるか。読めなければ null（どこにも書かない）
  ({Restored balance, Restored monthEnd})? preview() {
    final records = _ref.read(setAsideProvider);
    if (records == null) return null;
    try {
      final after = _ref.read(setAsideProvider.notifier).preview(records), forecast = _ref.read(householdCalcProvider).forecast;
      return (
        balance: (now: forecast.effectiveBalance, restored: after.balance),
        monthEnd: (now: forecast.forecastMonths(count: 1).first.end, restored: after.monthEnd),
      );
    } catch (_) {
      return null;
    }
  }

  /// 戻せたか（失敗したら、何も変わらない）
  Future<bool> restore() async {
    final records = _ref.read(setAsideProvider);
    if (records == null) return false;
    try {
      await _ref.read(setAsideProvider.notifier).restore(records);
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> discard() => _ref.read(setAsideProvider.notifier).discard();
}
