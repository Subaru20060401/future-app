// 💡 保存データを読めなかったときの画面（起動の段階が failed）の ViewModel（GPT 第 2 回レビュー）。
//   できるのは、もう一度読む・ドライブから復元する・読めない理由を見る・読めないままのデータを書き出す、の 4 つ。
//   （ファイル・貼り付け・自動バックアップからの復元は、設定のバックアップと同じ部品を使う）
//   ⚠️ 家計データの変更・ドライブへの保存・自動の処理は、この間はどれも断られる（HouseholdStore の isLoaded）
import 'package:flutter/foundation.dart' show immutable;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/drive_link.dart';
import '../../../../app/household_status.dart';
import '../../../../app/providers.dart';
import '../../../core/command.dart';

@immutable
class StartupRecoveryState {
  const StartupRecoveryState({this.reload = CommandState.idle, this.drive = CommandState.idle});

  /// もう一度読み込む
  final CommandState reload;

  /// ドライブから復元する
  final CommandState drive;

  bool get busy => reload.isRunning || drive.isRunning;

  @override
  bool operator ==(Object other) => other is StartupRecoveryState && other.reload == reload && other.drive == drive;

  @override
  int get hashCode => Object.hash(reload, drive);
}

final startupRecoveryProvider =
    NotifierProvider<StartupRecoveryViewModel, StartupRecoveryState>(StartupRecoveryViewModel.new);

class StartupRecoveryViewModel extends Notifier<StartupRecoveryState> {
  @override
  StartupRecoveryState build() => const StartupRecoveryState();

  /// もう一度読み込む。読めたら起動の段階が変わり、この画面は消える
  Future<void> reload() async {
    if (state.busy) return;
    state = const StartupRecoveryState(reload: CommandState.running);
    final ok = await ref.read(startupPhaseProvider.notifier).reload();
    state = StartupRecoveryState(
        reload: ok ? const CommandState.done() : const CommandState.failed('まだ読み込めません。端末の保存データはそのままです'));
  }

  /// ドライブの内容で復元する（確認は画面で済ませてから呼ぶ）。連携が切れていれば、この操作の中で求める
  Future<void> restoreFromDrive() async {
    if (state.busy) return;
    state = const StartupRecoveryState(drive: CommandState.running);
    CommandState result;
    try {
      final link = await ref.read(gmailLinkProvider).ensureConnected();
      if (link.redirecting) {
        result = CommandState.idle; // 連携のページへ移動する（戻ってきたら、もう一度押してもらう）
      } else if (!link.ok) {
        result = const CommandState.failed('Googleに連携できませんでした');
      } else {
        final r = await ref.read(driveLinkProvider).replaceWithDrive();
        result = r.ok ? CommandState.done(r.message) : CommandState.failed(r.message);
      }
    } catch (_) {
      result = const CommandState.failed('ドライブから復元できませんでした');
    }
    state = StartupRecoveryState(drive: result);
  }

  /// 読めない理由（どの項目が読めないか。金額・名前は入らない）
  Future<String> diagnosis() => ref.read(startupPhaseProvider.notifier).diagnosis();

  /// 端末の保存データを、読めないまま書き出す
  Future<String> exportRaw() => ref.read(startupPhaseProvider.notifier).exportRaw();
}
