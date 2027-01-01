// 💡 取り込み中（ドライブ・バックアップ・貼り付け）の変更の停止（Phase 4-4 で AppState から移した。動作は以前のまま）。
//   取り込みの間（鍵を持っている間）は:
//   ・画面: 全体を「取り込み中」の表示で覆い、操作できなくする（DataLockOverlay）
//   ・家計データの変更（追加・削除・残高の入力など）: 始める前に DataLockedException で断る（ensureEditable）
//   ・自動の処理（Gmail の反映・カレンダーの記録）: 取り込みが終わるまで待ってから行う（runWhenEditable）
//   ・ドライブへの保存・自動バックアップ: 行わない（終わったあとの変更通知でまた予約される）
//   ・二重の取り込み: 後から来た方を断る
//   ⚠️ 変更を受け付けてから巻き戻すと、入力した内容が黙って消える（GPT 再レビューの残件）。
import 'dart:async';

// 💡 取り込み中は家計データの変更を受け付けない。
//   ⚠️ 受け付けてから取り込みの失敗で巻き戻すと「入力できたのに消えた」になる。変更は始める前に断る。
class DataLockedException implements Exception {
  DataLockedException(this.label, {this.message});
  final String label; // いま何をしているか（「ドライブから取り込んでいます」など）
  final String? message; // 終わりを待っても変更できるようにならないとき（別のタブで開いている）の説明
  @override
  String toString() => message ?? '$label。終わるまで変更できません';
}

/// 取り込みの間だけ持つ鍵。持っている処理（取り込み本体）だけが家計データを書き換えられる。
class DataLock {
  DataLock._(this.label, this.message);
  final String label;
  final String? message;
  DataLockedException get _exception => DataLockedException(label, message: message);
}

class ImportGate {
  DataLock? _lock;
  // 💡 取り込みの始まりと終わりで増える。自動の処理は、始めたときの値と比べて「中身が置き換わったか」を知る
  int _generation = 0;
  Completer<void>? _unlocked;

  /// 取り込み中なら true
  bool get locked => _lock != null;

  /// いま何をしているか（取り込み中でなければ null）
  String? get label => _lock?.label;

  int get generation => _generation;

  /// [lock] がいま有効な鍵か
  bool holds(DataLock lock) => identical(lock, _lock);

  /// 鍵を取る。もう取り込み中なら DataLockedException（二重の取り込みを断る）。
  DataLock acquire(String label, {String? message}) {
    final held = _lock;
    if (held != null) throw held._exception;
    final lock = _lock = DataLock._(label, message);
    _generation++;
    _unlocked = Completer<void>();
    return lock;
  }

  /// 鍵を外す。有効な鍵でなければ何もせず false。待っていた自動の処理を動かす。
  bool release(DataLock lock) {
    if (!identical(lock, _lock)) return false;
    _lock = null;
    _generation++; // 失敗で巻き戻した場合も、中身の物は作り直されている
    final waiting = _unlocked;
    _unlocked = null;
    waiting?.complete();
    return true;
  }

  /// 自動の処理の変更は、取り込みが終わるまで待ってから行う（断らずに保留する）。
  /// 💡 「取り込み中でない」の確認と変更を同じ同期区間で行う（間に取り込みが始まらない）。
  Future<T> runWhenEditable<T>(T Function() action) async {
    while (_lock != null) {
      await _unlocked!.future;
    }
    return action();
  }

  /// 取り込み中なら DataLockedException（変更を始める前に断る）
  void ensureEditable() {
    final held = _lock;
    if (held != null) throw held._exception;
  }
}
