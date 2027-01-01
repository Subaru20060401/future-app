// 💡 複数のタブで開いても、古い中身で上書きしないための仕組み（Phase 6a。設計 docs/architecture-plan.md §15 S2）。
//   各タブは家計データを全部メモリに持ち、保存は全部のキーを書く。別のタブが先に保存していると、知らないまま丸ごと戻してしまう。
//   ・印（saved_store_revision）: 最後に端末の保存を引き受けた・書いたタブと、増える番号。
//     読み込むとき（起動・「このタブで続ける」）に自分の印を付け、保存のたびに新しくする
//   ・保存・復旧点・書き戻しの直前に、端末の印が自分の知っているものか確かめる。違えば何も書かない（TabTakenOverException）
//   ・別のタブが印を書いたら（storage イベント）、保存を待たずにこのタブを止める（onLost）
//   だから、編集・保存できるのは常に 1 つのタブだけになる。
//   💡 決めた理由: 設計の案は「権利を 5 秒ごとに延長する」だったが、印だけで決まるようにした。延長のタイマーが要らず、
//     タブが落ちても権利が残らない。Web Locks が無い環境でも、書く直前の確認で守れる
import 'dart:convert';
import 'dart:math';

import '../../domain/household/backup_format.dart' show kBackupVersion;
import '../../domain/household/household_codec.dart' show HouseholdCodec;
import '../services/key_value_store.dart';
import '../services/tab_storage.dart';

/// 別のタブが端末の保存を引き受けたので、このタブからは書かなかった
class TabTakenOverException implements Exception {
  const TabTakenOverException();
  @override
  String toString() => '別のタブで開いているため、このタブでは保存できません';
}

class TabCoordinator {
  TabCoordinator({TabStorage? tabs, String? tabId})
      : _tabs = tabs ?? TabStorage(),
        _tabId = tabId ?? _randomId();

  static const String kRevisionKey = 'saved_store_revision';

  /// 家計データの変更時刻（保存のたびに書かれる）。
  /// 💡 印を知らない以前の版のタブが書いたことは、これが印の控え（at）と違うことで分かる
  static const String kUpdatedAtKey = HouseholdCodec.updatedAtKey;

  final TabStorage _tabs;
  final String _tabId;

  /// 別のタブに引き継がれたとき（同じ状態で何度も呼ばない）
  void Function()? onLost;

  // 💡 自分の知っている印と、そのときの変更時刻（端末に書いてある文字のまま）。書いている途中・途中で失敗した間は、
  //   前の値と書こうとした値の両方がありうる（自分の書きかけを、別のタブのものと取り違えない）
  Set<String?> _marks = {};
  Set<String?> _stamps = {};
  bool _claimed = false;
  bool _lost = false;
  void Function()? _stopWatching;

  /// 別のタブに引き継がれて止まっているか
  bool get lost => _lost;

  static String _randomId() {
    final r = Random();
    return [for (var i = 0; i < 4; i++) r.nextInt(0x10000).toRadixString(16).padLeft(4, '0')].join();
  }

  /// ほかのタブの保存と重ならないように実行する。⚠️ 重ねて呼ばない
  Future<T> exclusive<T>(Future<T> Function() body) => _tabs.exclusive(body);

  /// 端末の保存を読み直す（開いてからほかのタブが書いた値を取り込む）。ほかのタブが無い環境では何もしない
  Future<void> refresh(KeyValueSession kv) async {
    if (_tabs.shared) await kv.reload();
  }

  /// 端末の保存をこのタブが引き受ける（読み込むときに、[exclusive] の中で呼ぶ）。ほかのタブは次の保存から断られ、画面も止まる。
  /// 💡 印を書けなくても（容量不足など）読み込みは続ける。いまの印を覚えるので、ほかのタブが先に書けば、このタブの保存が断られる
  Future<void> claim(KeyValueSession kv) async {
    if (!_tabs.shared) return; // 引き受ける相手がいない（保存したときの印だけ残す）
    final mark = _tabs.readNow(kRevisionKey, kv.getString);
    final updatedAt = _tabs.readNow(kUpdatedAtKey, kv.getString);
    final next = _nextMark(mark, updatedAt);
    _marks = {await kv.tryPut(kRevisionKey, next) ? next : mark};
    _stamps = {updatedAt};
    _claimed = true;
    _lost = false;
    _stopWatching ??= _tabs.watch({kRevisionKey, kUpdatedAtKey}, () => checkWith(kv));
  }

  /// 端末の保存を書いてよいか確かめる（[exclusive] の中で、書き始める直前に呼ぶ）
  void ensureOwned(KeyValueSession kv) {
    if (!_isOwned(kv)) {
      _markLost();
      throw const TabTakenOverException();
    }
  }

  /// これから書く変更時刻を知らせる（全部のキーを書く直前。途中で失敗しても、書きかけは自分のもの）
  void willWrite(Object? updatedAt) => _stamps.add(updatedAt as String?);

  /// 保存した印を付ける（全部のキーを書いた後に呼ぶ。ほかのタブはこれを見て止まる）。書けなければ例外
  Future<void> stamp(KeyValueSession kv, Object? updatedAt) async {
    final next = _nextMark(_marks.lastOrNull, updatedAt as String?);
    _marks.add(next);
    await kv.put(kRevisionKey, next);
    _marks = {next};
    _stamps = {updatedAt};
  }

  /// 別のタブが引き受けていないかを確かめる（画面に戻ってきたとき。止まっていたタブには storage イベントが届かないことがある）
  void checkWith(KeyValueSession kv) {
    if (!_claimed || _lost) return;
    if (!_isOwned(kv)) _markLost();
  }

  void dispose() {
    _stopWatching?.call();
    _stopWatching = null;
  }

  bool _isOwned(KeyValueSession kv) =>
      !_tabs.shared ||
      (!_lost &&
          _marks.contains(_tabs.readNow(kRevisionKey, kv.getString)) &&
          _stamps.contains(_tabs.readNow(kUpdatedAtKey, kv.getString)));

  void _markLost() {
    if (_lost) return;
    _lost = true;
    onLost?.call();
  }

  // 番号は表示・調査用。同じかどうかは文字全体で比べる（番号が壊れていても 0 から続ける）
  String _nextMark(String? mark, String? updatedAt) {
    var n = 0;
    try {
      n = ((jsonDecode(mark ?? '{}') as Map)['n'] as num?)?.toInt() ?? 0;
    } catch (_) {}
    return jsonEncode({'n': n + 1, 'tab': _tabId, 'schema': kBackupVersion, 'at': updatedAt});
  }
}
