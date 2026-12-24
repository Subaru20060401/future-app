// 💡 「見込みが変わった理由」で比べる、前回の記録（端末ごと。家計データではない。書き出し・ドライブ同期・診断に入らない）。Phase 7c。
//   ・記録を取り直すのは、本人が「確認した」を押したとき（設計 §13 Q2）
//   ・無いとき（初めて・読めない・古くてどの月も比べられない）と、バックアップから復元したときは、いまの見込みで取り直す
//   ・⚠️ ドライブの自動の同期・画面の作り直しでは取り直さない（別の端末での変更の理由が、見る前に消えるため）
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show ChangeNotifier;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../domain/forecast/forecast_change.dart';
import '../domain/household/household_codec.dart' show StoredValues;
import 'providers.dart';

class ForecastBaseline extends ChangeNotifier {
  /// [_put]: 端末の保存（HouseholdStore.putOwnedValue。書けなければ例外）
  ForecastBaseline(this._put);

  final Future<void> Function(String key, Object value) _put;

  static const kKey = 'local_forecast_baseline';

  ForecastRecord? _record;

  /// 前回の記録（まだ無ければ null）
  ForecastRecord? get record => _record;

  void load(StoredValues pv) {
    final raw = pv.getString(kKey);
    if (raw == null) {
      _record = null;
      return;
    }
    try {
      _record = ForecastRecord.tryParse(jsonDecode(raw));
    } on FormatException {
      _record = null; // 読めない記録は無いのと同じ（取り直す）
    }
  }

  /// 比べられる記録が無ければ、[current] を記録にする
  void keep(ForecastRecord Function() current, {required DateTime month}) {
    if (_record?.covers(month) ?? false) return;
    final r = _record = current();
    // 💡 自動で取る記録は、書けなくても困らない（次に開いたときに取り直す）
    unawaited(_write(r).catchError((_) {}));
    notifyListeners();
  }

  /// 本人が見た見込み [seen] を、次に比べる記録にする。書けなければ例外（記録は変えない）
  /// 💡 押すまでに変わった分は [seen] に入っていないので、次の「変わった理由」に出る
  Future<void> confirm(ForecastRecord seen) async {
    await _write(seen);
    _record = seen;
    notifyListeners();
  }

  /// 家計データがまるごと入れ替わった（復元）ので、前と比べない
  void forget() => _record = null;

  Future<void> _write(ForecastRecord r) => _put(kKey, jsonEncode(r.toJson()));
}

final forecastBaselineProvider = NotifierProvider<ForecastBaselineNotifier, ForecastRecord?>(ForecastBaselineNotifier.new);

class ForecastBaselineNotifier extends Notifier<ForecastRecord?> {
  @override
  ForecastRecord? build() {
    final b = ref.watch(householdSessionProvider).forecastBaseline;
    void onChange() => state = b.record;
    b.addListener(onChange);
    ref.onDispose(() => b.removeListener(onChange));
    return b.record;
  }

  Future<void> confirm(ForecastRecord seen) => ref.read(householdSessionProvider).forecastBaseline.confirm(seen);
}
