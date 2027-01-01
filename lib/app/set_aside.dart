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

  /// 端末に書けているか（書けていなければ、開いている間しか選べない。画面で知らせる）
  bool get isStored => _isStored;
  bool _isStored = true;

  /// 取っておく（null なら、なくす）。💡 書けなくても例外にしない（開いている間は選べる）
  Future<void> put(SetAsideRecords? records) async {
    if (records == null && _records == null) return;
    _records = records;
    notifyListeners();
    try {
      await _put(kKey, records?.toJson() ?? '');
      _isStored = true;
    } catch (_) {
      _isStored = false;
      notifyListeners();
    }
  }
}

/// 確認を出したときに見せていたもの（どの控えを・家計がどの版のとき）。押したときに、これと同じかを見る。
/// ⚠️ 見ないと、確認を開いている間に同期などで中身が変わったとき、見せていない中身を上書きする・別の控えを消す（2026-12-28。GPT 第 6 回レビュー F3）
typedef SeenSetAside = ({SetAsideRecords records, int revision});

/// 選んだ結果（[changed]: 確認を出したあとで中身が変わったので、何もしなかった）
enum SetAsideResult { done, changed, failed }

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

  /// 確認に出すもの（控えが無ければ null）
  SeenSetAside? see() {
    final session = ref.read(householdSessionProvider);
    return switch (session.setAside.records) { final records? => (records: records, revision: session.store.revision), _ => null };
  }

  // 確認に出したものと同じか。ほかの取り込みの途中なら、このあと変わるので同じとはみなさない。
  // 💡 呼んでから取り込みの鍵を取る（消す）までは同じ同期区間なので、間に変わることはない
  bool _isSame(SeenSetAside seen) {
    final session = ref.read(householdSessionProvider);
    return !session.dataLocked && session.store.revision == seen.revision && identical(session.setAside.records, seen.records);
  }

  /// 控えの記録を戻す（以前の版が書いた中身に、控えを合わせて読み直す）。失敗したら、何も変わらない
  Future<SetAsideResult> restore(SeenSetAside seen) async {
    if (!_isSame(seen)) return SetAsideResult.changed;
    try {
      await ref.read(householdSessionProvider).importJson(seen.records.text, label: '取っておいた記録を戻しています');
      return SetAsideResult.done;
    } catch (_) {
      return SetAsideResult.failed;
    }
  }

  /// 使わない（なくす）
  Future<SetAsideResult> discard(SeenSetAside seen) async {
    if (!_isSame(seen)) return SetAsideResult.changed;
    await ref.read(householdSessionProvider).setAside.put(null);
    return SetAsideResult.done;
  }

  /// 戻したときの、いまの残高と今月末の見込み
  ({int balance, int monthEnd}) preview(SetAsideRecords records) {
    final calc = ref.read(householdSessionProvider).calcOf(records.text);
    return (balance: calc.forecast.effectiveBalance, monthEnd: calc.forecast.forecastMonths(count: 1).first.end);
  }
}
