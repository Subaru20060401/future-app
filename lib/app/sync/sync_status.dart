// 💡 自動の同期がいまどうなっているか（Phase 6d。設計 docs/architecture-plan.md §7）。
//   メールとドライブを別々に持つ（片方だけ成功したときに「最新」と言わない）。通信の状態（端末の線）と、API の結果も分ける（§15 Q8）
import 'package:flutter/foundation.dart' show immutable;

import 'drive_sync.dart' show DriveSyncResult;

/// 同期できなかった理由（次に何をすればよいかが変わる分け方）
enum SyncFailure {
  auth, // Google の連携の更新が要る（本人の操作。自動では再試行しない）
  network, // 通信できなかった（つながったら・時間をおいて再試行する）
  busy, // Google の回数の制限（長めに待って再試行する）
  incomplete, // 一部のメールが取れなかった
  other,
}

/// API の失敗の文から、理由を分ける
SyncFailure classifySyncError(String raw) {
  final t = raw.toLowerCase();
  const busy = ['429', 'quota', 'ratelimit', 'rate limit', 'クォータ'];
  if (busy.any(t.contains)) return SyncFailure.busy;
  // 許可が足りない（連携し直すと直る。待っても直らない）
  if (t.contains('insufficient') || t.contains('許可されていません')) return SyncFailure.auth;
  const offline = ['failed to fetch', 'network', 'clientexception', 'socketexception', 'timeout', 'xmlhttprequest', '通信に失敗'];
  if (offline.any(t.contains)) return SyncFailure.network;
  return SyncFailure.other;
}

/// メール・ドライブのどちらか 1 つの状態
@immutable
class ChannelStatus {
  const ChannelStatus({
    this.enabled = false,
    this.running = false,
    this.succeededAt,
    this.failure,
    this.message,
    this.retryAt,
    this.unverified = false,
  });

  /// 使っているか（メール＝連携したことがある、ドライブ＝同期が ON）
  final bool enabled;
  final bool running;

  /// 最後にうまくいった時刻（この画面を開いてから）
  final DateTime? succeededAt;

  /// 直近の結果が失敗なら、その理由と、画面に出せる説明
  final SyncFailure? failure;
  final String? message;

  /// 次に自動で試す時刻（失敗していて、自動で直せるときだけ）
  final DateTime? retryAt;

  /// ドライブへ送れたが、ほかの端末の保存と重ならなかったかを、まだ確かめられていない（「最新」と言わない）
  final bool unverified;

  @override
  bool operator ==(Object other) =>
      other is ChannelStatus &&
      other.enabled == enabled &&
      other.running == running &&
      other.succeededAt == succeededAt &&
      other.failure == failure &&
      other.message == message &&
      other.retryAt == retryAt &&
      other.unverified == unverified;

  @override
  int get hashCode => Object.hash(enabled, running, succeededAt, failure, message, retryAt, unverified);
}

@immutable
class SyncStatus {
  const SyncStatus({
    this.online = true,
    this.gmail = const ChannelStatus(),
    this.drive = const ChannelStatus(),
    this.choice,
    this.waitingForEditing = false,
    this.unsent = false,
  });

  /// 端末がネットにつながっていそうか（⚠️ 同期できたかではない）
  final bool online;
  final ChannelStatus gmail;
  final ChannelStatus drive;

  /// 両方の端末で変わっていて、どちらを残すか選んでもらう必要がある
  final DriveSyncResult? choice;

  /// 別の端末の変更があるが、開いている入力が終わるまで取り込みを待っている
  final bool waitingForEditing;

  /// まだドライブへ送っていない、この端末の変更がある
  final bool unsent;

  @override
  bool operator ==(Object other) =>
      other is SyncStatus &&
      other.online == online &&
      other.gmail == gmail &&
      other.drive == drive &&
      identical(other.choice, choice) &&
      other.waitingForEditing == waitingForEditing &&
      other.unsent == unsent;

  @override
  int get hashCode => Object.hash(online, gmail, drive, choice, waitingForEditing, unsent);
}
