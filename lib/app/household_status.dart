// 💡 起動の門・取り込み中の覆い・お知らせの帯が見る、家計の部品の状態（Phase 5-7c-2）。
//   家計の部品をまとめる側（HouseholdSession）の通知を受けて写すだけ。同じ値なら見ている画面は作り直さない。
//   ⚠️ ここで判定を作らない（保存の状態は Store、鍵は ImportGate が決める）
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/stores/persistence_engine.dart';
import 'household_session.dart';
import 'providers.dart';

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

/// この端末に自分のデータ（シフトか明細）があるか。ログインの画面で「この端末のデータで続ける」を出すかに使う
final hasLocalDataProvider = Provider<bool>((ref) {
  ref.watch(householdRevisionProvider);
  final state = ref.watch(householdStoreProvider).state;
  return state.shifts.isNotEmpty || state.payments.isNotEmpty;
});
