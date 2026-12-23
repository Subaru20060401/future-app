// 💡 同期の状態の表示（Phase 6d。設計 docs/architecture-plan.md §7）。
//   ⚠️ 「最新」と言うのは、端末の保存・メール・ドライブのうち、使っているものが全部うまくいったときだけ。
//     一部だけうまくいったときは、うまくいっていないものを言う。
//   状態を決めるのは SyncCoordinator。ここは言葉に直すだけ。
import 'package:flutter/foundation.dart' show immutable, listEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../../app/household_status.dart';
import '../../../../app/providers.dart';
import '../../../../app/sync/sync_providers.dart';

/// ok＝うまくいっている、working＝動いている途中、waiting＝待っているだけ（直す必要はない）、problem＝うまくいっていない
enum SyncTone { ok, working, waiting, problem }

/// 本人の操作が要ること
enum SyncAction { none, retry, reconnect, choose }

@immutable
class SyncLine {
  const SyncLine({required this.tone, required this.title, this.details = const []});
  final SyncTone tone;
  final String title;
  final List<String> details;

  @override
  bool operator ==(Object other) =>
      other is SyncLine && other.tone == tone && other.title == title && listEquals(other.details, details);

  @override
  int get hashCode => Object.hash(tone, title, Object.hashAll(details));
}

@immutable
class SyncViewState {
  const SyncViewState({
    required this.used,
    required this.tone,
    required this.label,
    this.detail,
    this.action = SyncAction.none,
    required this.storage,
    required this.gmail,
    required this.drive,
    this.busy = false,
  });

  /// メールかドライブのどちらかを使っているか（どちらも使っていなければ、同期の表示を出さない）
  final bool used;

  /// ひとことの状態
  final SyncTone tone;
  final String label;
  final String? detail;

  /// 本人の操作が要るなら、その種類
  final SyncAction action;

  /// 詳細の行（端末の保存・メール・ドライブ）
  final SyncLine storage, gmail, drive;

  /// 確認している途中か
  final bool busy;

  @override
  bool operator ==(Object other) =>
      other is SyncViewState &&
      other.used == used &&
      other.tone == tone &&
      other.label == label &&
      other.detail == detail &&
      other.action == action &&
      other.storage == storage &&
      other.gmail == gmail &&
      other.drive == drive &&
      other.busy == busy;

  @override
  int get hashCode => Object.hash(used, tone, label, detail, action, storage, gmail, drive, busy);
}

final syncViewProvider = Provider<SyncViewState>((ref) {
  final s = ref.watch(syncStatusProvider);
  final storage = ref.watch(storageStatusProvider);
  final today = ref.watch(todayProvider);
  final mailLines = ref.watch(gmailSyncProvider).results.last;

  String at(DateTime t) {
    final sameDay = t.year == today.year && t.month == today.month && t.day == today.day;
    return DateFormat(sameDay ? 'H:mm' : 'M/d H:mm').format(t);
  }

  SyncLine channel(String name, ChannelStatus c, {required String unused, String? waiting, List<String> more = const []}) {
    if (!c.enabled) return SyncLine(tone: SyncTone.waiting, title: '$name: $unused');
    final last = c.succeededAt == null ? null : '最後に確認できたのは ${at(c.succeededAt!)}';
    if (c.failure != null) {
      return SyncLine(tone: SyncTone.problem, title: '$name: ${c.failure == SyncFailure.auth ? 'Google の連携の更新が必要です' : '確認できませんでした'}', details: [
        ?c.message,
        ?last,
        if (c.retryAt != null) '${at(c.retryAt!)} ごろ、自動でもう一度試します',
      ]);
    }
    if (c.running) return SyncLine(tone: SyncTone.working, title: '$name: 確認しています…', details: [?last]);
    if (waiting != null) return SyncLine(tone: SyncTone.waiting, title: '$name: $waiting', details: [?last]);
    if (c.succeededAt == null) return SyncLine(tone: SyncTone.waiting, title: '$name: まだ確認していません');
    return SyncLine(tone: SyncTone.ok, title: '$name: ${at(c.succeededAt!)} に確認しました', details: more);
  }

  final storageLine = switch (storage.issue) {
    null => const SyncLine(tone: SyncTone.ok, title: 'この端末: 保存済み'),
    StorageIssue.saveFailed => const SyncLine(tone: SyncTone.problem, title: 'この端末: 保存できていない変更があります'),
    _ => const SyncLine(tone: SyncTone.problem, title: 'この端末: 前回止まった保存を元に戻せていません'),
  };
  final gmail = channel('メール', s.gmail, unused: '使っていません', more: mailLines != null && mailLines.ok ? mailLines.detailLines : const []);
  final drive = s.choice != null
      ? const SyncLine(tone: SyncTone.problem, title: 'ドライブ: どちらの内容を残すか選んでください', details: ['選ぶまで、ドライブへの自動の保存を止めています'])
      : channel('ドライブ', s.drive,
          unused: '同期していません',
          waiting: s.waitingForEditing
              ? '別の端末の変更があります。開いている入力が終わったら取り込みます'
              : s.unsent
                  ? 'この端末の変更を、まもなく送ります'
                  : s.drive.unverified
                      ? '送りました。ほかの端末の保存と重ならなかったかは、次の確認で確かめます'
                      : null);

  final used = s.gmail.enabled || s.drive.enabled;
  final (tone, label, detail, action) = _headline(s, storage.issue != null, gmail, drive, at);
  return SyncViewState(
    used: used,
    tone: tone,
    label: label,
    detail: detail,
    action: action,
    storage: storageLine,
    gmail: gmail,
    drive: drive,
    busy: s.gmail.running || s.drive.running,
  );
});

(SyncTone, String, String?, SyncAction) _headline(
    SyncStatus s, bool unsaved, SyncLine gmail, SyncLine drive, String Function(DateTime) at) {
  // 本人の操作が要るもの（待っても直らない）を先に
  if (s.choice != null) {
    return (
      SyncTone.problem,
      'この端末と別の端末の両方でデータが変わっています',
      'どちらを残すか選ぶまで、ドライブへの自動の保存を止めています',
      SyncAction.choose,
    );
  }
  final failed = [if (s.gmail.enabled) s.gmail, if (s.drive.enabled) s.drive].where((c) => c.failure != null).toList();
  if (failed.any((c) => c.failure == SyncFailure.auth)) {
    return (
      SyncTone.problem,
      'Google の連携を更新してください',
      '更新するまで、${_names(s, SyncFailure.auth)}を止めています。この端末のデータはそのままです',
      SyncAction.reconnect,
    );
  }
  if (!s.online) return (SyncTone.waiting, unsaved ? 'オフライン' : 'オフライン（この端末には保存済み）', null, SyncAction.none);
  if (failed.isNotEmpty) {
    final retry = [for (final c in failed) ?c.retryAt].fold<DateTime?>(null, (a, b) => a == null || b.isBefore(a) ? b : a);
    final both = failed.length > 1;
    return (
      SyncTone.problem,
      '${both ? 'メールとドライブ' : s.gmail.failure != null ? 'メール' : 'ドライブ'}を確認できませんでした',
      retry == null ? null : '${at(retry)} ごろ、自動でもう一度試します',
      SyncAction.retry,
    );
  }
  final running = s.gmail.running || s.drive.running;
  final times = [if (s.gmail.enabled) s.gmail.succeededAt, if (s.drive.enabled) s.drive.succeededAt];
  final all = times.isNotEmpty && times.every((t) => t != null);
  if (running && !all) return (SyncTone.working, '確認しています…', null, SyncAction.none);
  if (s.waitingForEditing) return (SyncTone.waiting, '別の端末の変更があります', '開いている入力が終わったら取り込みます', SyncAction.none);
  if (!all) return (SyncTone.waiting, 'まだ確認していません', null, SyncAction.none);
  final oldest = times.whereType<DateTime>().reduce((a, b) => a.isBefore(b) ? a : b);
  if (unsaved) return (SyncTone.problem, '保存できていない変更があります', null, SyncAction.none);
  if (s.unsent) return (SyncTone.waiting, 'まもなくドライブへ送ります', null, SyncAction.none);
  if (s.drive.enabled && s.drive.unverified) return (SyncTone.waiting, 'ドライブへ送りました（確認待ち）', null, SyncAction.none);
  return (SyncTone.ok, '最新（${at(oldest)}）', null, SyncAction.none);
}

String _names(SyncStatus s, SyncFailure f) =>
    [if (s.gmail.failure == f) 'メールの取り込み', if (s.drive.failure == f) 'ドライブとの同期'].join('と');

/// 手動の操作（今すぐ確認・連携の更新）
final syncActionsProvider = Provider<SyncActions>(SyncActions.new);

class SyncActions {
  SyncActions(this._ref);
  final Ref _ref;

  /// メールとドライブを今すぐ確認する。連携の更新が要るなら、押した操作の中で求める。
  /// 戻り値: 始められなかった理由（始めたら null。結果は同期の状態に出る）
  Future<String?> syncNow() async {
    final s = _ref.read(syncStatusProvider);
    if (s.gmail.failure == SyncFailure.auth || s.drive.failure == SyncFailure.auth) {
      final r = await _ref.read(gmailLinkProvider).ensureConnected();
      if (r.redirecting) return null; // このあとページが切り替わる
      if (!r.ok) return 'Google の連携を更新できませんでした';
    }
    await _ref.read(syncCoordinatorProvider).syncNow();
    return null;
  }
}
