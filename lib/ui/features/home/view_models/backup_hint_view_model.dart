// 💡 バックアップの案内（Phase 7h）。ドライブと同期していない人にだけ、ホームの下の方に 1 つ出す
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/device_settings.dart';
import '../../../../app/drive_link.dart';
import '../../../../app/providers.dart';
import '../../../../domain/household/backup_hint.dart';

/// 出すか。💡 閉じた・ファイルに書き出したら、[kBackupHintDays] 日の間は出さない
final backupHintProvider = Provider.autoDispose<bool>((ref) {
  if (ref.watch(driveSyncRecordProvider.select((r) => r.enabled))) return false;
  final until = ref.watch(deviceSettingsProvider.select((s) => s.backupHintHiddenUntil));
  if (until != null && ref.watch(todayProvider).isBefore(until)) return false;
  ref.watch(householdRevisionProvider);
  return worthBackingUp(ref.watch(householdStoreProvider).state);
});

final backupHintActionsProvider = Provider<BackupHintActions>(BackupHintActions.new);

class BackupHintActions {
  const BackupHintActions(this._ref);
  final Ref _ref;

  Future<void> later() => _ref.read(deviceSettingsProvider.notifier).snoozeBackupHint();
}
