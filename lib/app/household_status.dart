// 💡 起動の門・取り込み中の覆い・お知らせの帯が見る、家計の部品の状態（Phase 5-7c-2）。
//   家計の部品をまとめる側（HouseholdSession）の通知を受けて写すだけ。同じ値なら見ている画面は作り直さない。
//   ⚠️ ここで判定を作らない（保存の状態は Store、鍵は ImportGate が決める）
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/stores/household_store.dart' show StartupPhase, StorageIssue;
import 'household_session.dart';
import 'providers.dart';

export '../data/stores/household_store.dart' show StartupPhase, StorageIssue;

/// 起動の段階（読込中・正常・回復待ち・読めなかった）。起動の門（AppGate）と、読めなかったときの画面が見る
final startupPhaseProvider = NotifierProvider<StartupPhaseNotifier, StartupPhase>(StartupPhaseNotifier.new);

class StartupPhaseNotifier extends Notifier<StartupPhase> {
  @override
  StartupPhase build() {
    final session = ref.watch(householdSessionProvider);
    void onChange() => state = session.phase;
    session.addListener(onChange);
    ref.onDispose(() => session.removeListener(onChange));
    return session.phase;
  }

  /// 端末の保存をもう一度読む。読めたら true
  Future<bool> reload() async {
    final session = ref.read(householdSessionProvider);
    try {
      await session.load();
    } catch (_) {
      return false; // 理由はセッションが持つ（診断で種類だけ出す）
    }
    return session.isLoaded;
  }

  /// 読めない理由の説明（値は入らない）
  Future<String> diagnosis() => ref.read(householdSessionProvider).startupDiagnosis();

  /// 端末の保存データを、読めないまま書き出す
  Future<String> exportRaw() => ref.read(householdSessionProvider).exportRawStorage();
}

/// 端末への保存の状態。[issue]: 保存の失敗・回復待ち・回復不能（無ければ null）。
/// [recoveredOnStartup]: 前回止まった保存を、起動時に整った状態へ戻した（一度知らせる）
@immutable
class StorageStatus {
  const StorageStatus({this.issue, this.recoveredOnStartup = false});

  StorageStatus.of(HouseholdSession session)
      : this(issue: session.store.storageIssue, recoveredOnStartup: session.store.recoveredOnStartup);

  final StorageIssue? issue;
  final bool recoveredOnStartup;

  @override
  bool operator ==(Object other) =>
      other is StorageStatus && other.issue == issue && other.recoveredOnStartup == recoveredOnStartup;

  @override
  int get hashCode => Object.hash(issue, recoveredOnStartup);
}

final storageStatusProvider = NotifierProvider<StorageStatusNotifier, StorageStatus>(StorageStatusNotifier.new);

class StorageStatusNotifier extends Notifier<StorageStatus> {
  @override
  StorageStatus build() {
    final session = ref.watch(householdSessionProvider);
    void onChange() => state = StorageStatus.of(session);
    session.addListener(onChange);
    ref.onDispose(() => session.removeListener(onChange));
    return StorageStatus.of(session);
  }

  /// 保存をやり直す。できたら true（取り込み中は false）
  Future<bool> retry() => ref.read(householdSessionProvider).retryStorage();
}

/// 取り込み中なら、いま何をしているか（取り込み中でなければ null）。画面全体の覆いはこれだけを見る
final dataLockLabelProvider = NotifierProvider<DataLockLabelNotifier, String?>(DataLockLabelNotifier.new);

class DataLockLabelNotifier extends Notifier<String?> {
  @override
  String? build() {
    final session = ref.watch(householdSessionProvider);
    void onChange() => state = session.dataLockLabel;
    session.addListener(onChange);
    ref.onDispose(() => session.removeListener(onChange));
    return session.dataLockLabel;
  }
}

/// 別のタブで開いているので、このタブを止めているか（画面全体の覆いが見る）
final stoppedForOtherTabProvider =
    NotifierProvider<StoppedForOtherTabNotifier, bool>(StoppedForOtherTabNotifier.new);

class StoppedForOtherTabNotifier extends Notifier<bool> {
  @override
  bool build() {
    final session = ref.watch(householdSessionProvider);
    void onChange() => state = session.stoppedForOtherTab;
    session.addListener(onChange);
    ref.onDispose(() => session.removeListener(onChange));
    return session.stoppedForOtherTab;
  }

  /// 「このタブで続ける」。読めなければ起動の段階が失敗になり、読込の失敗の画面が出る
  Future<void> continueHere() async {
    try {
      await ref.read(householdSessionProvider).continueInThisTab();
    } catch (_) {} // 理由はセッションが持つ
  }
}

/// 端末に保存できていない変更があるか（止めたタブの覆いで、続けると消えることを知らせる）
final unsavedChangesProvider = NotifierProvider<UnsavedChangesNotifier, bool>(UnsavedChangesNotifier.new);

class UnsavedChangesNotifier extends Notifier<bool> {
  @override
  bool build() {
    final session = ref.watch(householdSessionProvider);
    void onChange() => state = session.store.hasUnsaved;
    session.addListener(onChange);
    ref.onDispose(() => session.removeListener(onChange));
    return session.store.hasUnsaved;
  }
}

/// この端末に自分のデータ（シフトか明細）があるか。ログインの画面で「この端末のデータで続ける」を出すかに使う
final hasLocalDataProvider = Provider<bool>((ref) {
  ref.watch(householdRevisionProvider);
  final state = ref.watch(householdStoreProvider).state;
  return state.shifts.isNotEmpty || state.payments.isNotEmpty;
});
