// 💡 取り込み中（ドライブ・バックアップ・貼り付け）は、画面全体を覆って操作できなくする。
//   ⚠️ 取り込みの途中で受け付けた変更は、取り込みが失敗して元に戻すときに一緒に消える。
//     「入力できたのに消えた」にしないため、そもそも入力させない（家計の部品の側でも断る）。
//   成功・失敗のどちらでも、鍵が外れるとこの覆いは消えて、そのまま操作できるようになる。
// 💡 別のタブで開いているときも、同じ覆いで止める（Phase 6a）。こちらは待っても終わらないので「このタブで続ける」を出す。
// ⚠️ MaterialApp.builder の中で使うので、鍵の状態（dataLockLabelProvider）だけを見る。下の画面は child のまま通す（作り直さない）。
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/household_status.dart';
import '../ui/tokens.dart';

class DataLockOverlay extends ConsumerWidget {
  const DataLockOverlay({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final label = ref.watch(dataLockLabelProvider);
    final otherTab = ref.watch(stoppedForOtherTabProvider);
    return Stack(
      children: [
        // ⚠️ 覆い（ModalBarrier）が止めるのはタップだけ。キーボードのフォーカスは下に残るので、
        //   Enter・Space で背後のボタンが押せてしまう（GPT 再レビュー 6880887）。
        //   取り込み中は下の画面からフォーカスを外し、キー操作も届かないようにする。
        //   ⚠️ ExcludeFocus は鍵の有無にかかわらず常に置く（入れ替えると下の画面が作り直され、入力中の内容が消える）
        ExcludeFocus(excluding: label != null, child: child),
        if (label != null) Positioned.fill(child: _LockedCover(child: otherTab ? const _OtherTab() : _Importing(label: label))),
      ],
    );
  }
}

class _LockedCover extends StatelessWidget {
  const _LockedCover({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        // 💡 下の画面のボタン・入力欄（開いていたダイアログも含む）へ触れられないようにする
        const ModalBarrier(dismissible: false, color: Color(0x66000000)),
        BlockSemantics(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(AppSpace.l),
              child: Material(
                key: const Key('data-lock-cover'),
                borderRadius: BorderRadius.circular(16),
                color: Colors.white,
                child: Padding(
                  padding: const EdgeInsets.all(AppSpace.l),
                  child: Semantics(liveRegion: true, child: child),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _Importing extends StatelessWidget {
  const _Importing({required this.label});
  final String label;

  @override
  Widget build(BuildContext context) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(width: 32, height: 32, child: CircularProgressIndicator(strokeWidth: 3)),
          const SizedBox(height: AppSpace.m),
          Text('$label…',
              style: AppText.body.copyWith(fontWeight: FontWeight.w600), textAlign: TextAlign.center),
          const SizedBox(height: AppSpace.xs),
          Text('入力した内容が消えないように、終わるまで操作を止めています',
              style: AppText.caption, textAlign: TextAlign.center),
        ],
      );
}

class _OtherTab extends ConsumerStatefulWidget {
  const _OtherTab();

  @override
  ConsumerState<_OtherTab> createState() => _OtherTabState();
}

class _OtherTabState extends ConsumerState<_OtherTab> {
  bool _reading = false;

  Future<void> _continue() async {
    setState(() => _reading = true);
    await ref.read(stoppedForOtherTabProvider.notifier).continueHere();
    if (mounted) setState(() => _reading = false);
  }

  @override
  Widget build(BuildContext context) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.tab, size: 32, color: AppColors.info),
          const SizedBox(height: AppSpace.m),
          Text('別のタブで開いています',
              style: AppText.body.copyWith(fontWeight: FontWeight.w600), textAlign: TextAlign.center),
          const SizedBox(height: AppSpace.xs),
          Text('変更が消えないように、このタブは止めています。続けると、別のタブで保存した最新の内容を読み直します',
              style: AppText.caption, textAlign: TextAlign.center),
          if (ref.watch(unsavedChangesProvider)) ...[
            const SizedBox(height: AppSpace.s),
            Text('⚠️ このタブで最後に変えた内容は、保存できていません。続けると消えます。必要なら、控えてから続けてください',
                style: AppText.caption.copyWith(color: AppColors.expense, fontWeight: FontWeight.w600), textAlign: TextAlign.center),
          ],
          const SizedBox(height: AppSpace.m),
          FilledButton(
            onPressed: _reading ? null : _continue,
            child: Text(_reading ? '読み直しています…' : 'このタブで続ける'),
          ),
        ],
      );
}
