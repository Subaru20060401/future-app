// 💡 ホームの並びと表示を変える画面（Phase 7f）。変えたらすぐ、この端末だけに保存する
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../form_parts.dart';
import '../../../theme.dart';
import '../../../tokens.dart';
import '../view_models/home_layout_view_model.dart';

class HomeLayoutScreen extends ConsumerWidget {
  const HomeLayoutScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final layout = ref.watch(homeLayoutProvider);
    final actions = ref.read(homeLayoutActionsProvider);
    // 見出しと項目を 1 本に並べる（見出しをまたいで動かすと、置き場所も変わる）
    final rows = <(HomePlace, HomeSection?)>[
      for (final p in HomePlace.values) ...[
        (p, null),
        for (final s in layout.at(p)) (p, s),
      ],
    ];

    void onReorder(int from, int to) {
      final section = rows[from].$2;
      if (section == null) return;
      final rest = [...rows]..removeAt(from);
      // いちばん上の見出しより上に落としたときは、その見出しのすぐ下
      final at = to.clamp(1, rest.length);
      final place = rest[at - 1].$1;
      final head = rest.indexWhere((r) => r.$1 == place);
      actions.move(section, place, at - head - 1);
    }

    final colors = BackdropColors.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('ホームの並びと表示'),
        actions: [
          TextButton(
            style: backdropButton(context),
            onPressed: layout == HomeLayout.initial ? null : actions.reset,
            child: const Text('初期に戻す'),
          ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: ReorderableListView.builder(
              buildDefaultDragHandles: false,
              padding: const EdgeInsets.fromLTRB(AppSpace.m, AppSpace.s, AppSpace.m, AppSpace.xl),
              header: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('右のつまみを動かすと、並びと置き場所が変わります。この端末だけの設定です。\n'
                      '残高不足・保存や同期の問題などの大事なお知らせは、いつもいちばん上に出ます。', style: AppText.caption.copyWith(color: colors.subtle)),
                  const SizedBox(height: AppSpace.s),
                  Card(
                    margin: EdgeInsets.zero,
                    child: SwitchListTile(
                      title: const Text('「詳しく見る」を開いておく', style: AppText.body),
                      value: layout.moreOpen,
                      onChanged: actions.setMoreOpen,
                    ),
                  ),
                ],
              ),
              itemCount: rows.length,
              onReorderItem: onReorder,
              itemBuilder: (context, i) => switch (rows[i]) {
                (final place, null) => _GroupHeader(place, empty: layout.at(place).isEmpty, key: ValueKey(place)),
                (final place, final section?) => _SectionTile(section, place, index: i, key: ValueKey(section)),
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _GroupHeader extends StatelessWidget {
  const _GroupHeader(this.place, {required this.empty, super.key});

  final HomePlace place;
  final bool empty;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(AppSpace.xs, AppSpace.l, AppSpace.xs, AppSpace.xs),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Semantics(
                header: true,
                child: Text(place.label, style: AppText.bodyBold.copyWith(color: BackdropColors.of(context).title))),
            if (empty) Text('ありません', style: AppText.caption.copyWith(color: BackdropColors.of(context).subtle)),
          ],
        ),
      );
}

class _SectionTile extends ConsumerWidget {
  const _SectionTile(this.section, this.place, {required this.index, super.key});

  final HomeSection section;
  final HomePlace place;
  final int index;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Card(
        margin: const EdgeInsets.symmetric(vertical: 3),
        child: Row(
          children: [
            const SizedBox(width: AppSpace.m),
            Expanded(
              child: Text(section.label,
                  style: AppText.body.copyWith(color: place == HomePlace.hidden ? AppColors.subtle : null)),
            ),
            PopupMenuButton<HomePlace>(
              tooltip: '${section.label}の置き場所',
              initialValue: place,
              icon: Icon(switch (place) {
                HomePlace.shown => Icons.visibility_outlined,
                HomePlace.more => Icons.unfold_more,
                HomePlace.hidden => Icons.visibility_off_outlined,
              }),
              onSelected: (p) {
                if (p != place) ref.read(homeLayoutActionsProvider).move(section, p);
              },
              itemBuilder: (_) => [
                for (final p in HomePlace.values) PopupMenuItem(value: p, child: Text(p.label)),
              ],
            ),
            ReorderableDragStartListener(
              index: index,
              child: const SizedBox(
                width: AppSpace.minTap,
                height: AppSpace.minTap,
                child: Icon(Icons.drag_handle, color: AppColors.subtle, semanticLabel: '並べ替え'),
              ),
            ),
          ],
        ),
      );
}
