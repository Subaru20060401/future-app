// 💡 使わなかった控え（set_aside_records.dart）の、端末での置き場所。端末ごと（家計データではない。書き出し・ドライブ・診断に入れない）
import 'package:flutter/foundation.dart' show ChangeNotifier;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../domain/household/household_codec.dart' show StoredValues;
import '../domain/household/set_aside_records.dart';
import 'providers.dart';

class SetAside extends ChangeNotifier {
  /// [_put]: 端末の保存（HouseholdStore.putOwnedValue。書けなければ例外）
  SetAside(this._put);

  final Future<void> Function(String key, Object value) _put;

  static const kKey = 'local_set_aside_records';

  SetAsideRecords? _records;
  SetAsideRecords? get records => _records;

  void load(StoredValues pv) => _records = SetAsideRecords.tryParse(pv.getString(kKey));

  /// 取っておく（null なら、なくす）。💡 書けなくても例外にしない（開いている間は選べる）
  Future<void> put(SetAsideRecords? records) async {
    if (records == null && _records == null) return;
    _records = records;
    notifyListeners();
    try {
      await _put(kKey, records?.toJson() ?? '');
    } catch (_) {}
  }
}

final setAsideProvider = NotifierProvider<SetAsideNotifier, SetAsideRecords?>(SetAsideNotifier.new);

class SetAsideNotifier extends Notifier<SetAsideRecords?> {
  @override
  SetAsideRecords? build() {
    final setAside = ref.watch(householdSessionProvider).setAside;
    void onChange() => state = setAside.records;
    setAside.addListener(onChange);
    ref.onDispose(() => setAside.removeListener(onChange));
    return setAside.records;
  }

  /// 控えの記録を戻す（以前の版が書いた中身に、控えを合わせて読み直す）
  Future<void> restore(SetAsideRecords records) =>
      ref.read(householdSessionProvider).importJson(records.text, label: '取っておいた記録を戻しています');

  /// 使わない（なくす）
  Future<void> discard() => ref.read(householdSessionProvider).setAside.put(null);

  /// 戻したときの、いまの残高と今月末の見込み
  ({int balance, int monthEnd}) preview(SetAsideRecords records) {
    final calc = ref.read(householdSessionProvider).calcOf(records.text);
    return (balance: calc.forecast.effectiveBalance, monthEnd: calc.forecast.forecastMonths(count: 1).first.end);
  }
}
