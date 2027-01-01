// 💡 非同期の操作（通信・画像の読み取りなど）の状態: 待機・実行中・失敗・完了（設計 §2「操作は Command」。Phase 5-3b）。
//   ViewModel の不変の状態に持たせ、View はこれを見て「実行中の表示」「失敗の文言」「完了の知らせ」を出す。
//   ・端末の中で同期に終わる操作（取引）には使わない（ふつうのメソッド。5-2 の記録）
//   ・実行中にもう一度押されても走らせない（`isRunning` を見て断る。ViewModel の側で）
//   ⚠️ ViewModel から使うので Flutter の画面の部品（material など）を import しない
import 'package:flutter/foundation.dart' show immutable;

enum CommandStatus { idle, running, failed, done }

@immutable
class CommandState {
  const CommandState._(this.status, this.message);

  static const idle = CommandState._(CommandStatus.idle, null);
  static const running = CommandState._(CommandStatus.running, null);

  /// 失敗した（[message] は画面に出す理由）
  const CommandState.failed(String message) : this._(CommandStatus.failed, message);

  /// 終わった（[message] があれば一度だけ知らせる。無ければ黙って終わる）
  const CommandState.done([String? message]) : this._(CommandStatus.done, message);

  final CommandStatus status;
  final String? message;

  bool get isRunning => status == CommandStatus.running;
  bool get isFailed => status == CommandStatus.failed;
  bool get isDone => status == CommandStatus.done;

  /// 失敗の理由（失敗のときだけ）
  String? get error => isFailed ? message : null;

  @override
  bool operator ==(Object other) => other is CommandState && other.status == status && other.message == message;

  @override
  int get hashCode => Object.hash(status, message);

  @override
  String toString() => 'CommandState($status${message == null ? '' : ', $message'})';
}
