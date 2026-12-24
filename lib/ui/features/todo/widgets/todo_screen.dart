// 💡 やること（View）。ViewModel: todo_view_model.dart（絞り込みのラベルは画面だけの状態）
//   済んでいないものを上に、済んだものは下にまとめる。締め切りを過ぎたもの・優先度が高いものは札の文字で示す。
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../../domain/models/calendar_items.dart';
import '../../../../notification_service.dart';
import '../../../../widgets/edit_check.dart';
import '../../../../widgets/swipe_to_delete.dart';
import '../../../components.dart';
import '../../../form_parts.dart';
import '../../../tokens.dart';
import '../view_models/todo_view_model.dart';

const List<String> _presetLabels = ['学校', '就活', 'イベント', 'バイト', 'プライベート'];
const List<int> _reminderOptions = [0, 1, 3, 7]; // 何日前

String _priorityLabel(Priority p) => switch (p) {
      Priority.high => '高',
      Priority.middle => '中',
      Priority.low => '低',
    };

String _repeatLabel(RepeatType r) => switch (r) {
      RepeatType.none => 'なし',
      RepeatType.daily => '毎日',
      RepeatType.weekly => '毎週',
      RepeatType.monthly => '毎月',
    };

String _reminderLabel(int d) => switch (d) {
      0 => '当日',
      1 => '前日',
      7 => '1週間前',
      _ => '$d日前',
    };

class TodoScreen extends ConsumerStatefulWidget {
  const TodoScreen({super.key});

  @override
  ConsumerState<TodoScreen> createState() => _TodoScreenState();
}

class _TodoScreenState extends ConsumerState<TodoScreen> {
  String _filterLabel = ''; // '' = すべて

  void _open([TodoRow? existing]) =>
      showDialog<void>(context: context, builder: (_) => _TodoDialog(existing: existing));

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(todoViewModelProvider);
    final labels = state.labels; // 使われているラベル一覧
    final filter = labels.contains(_filterLabel) ? _filterLabel : ''; // 絞り込んだラベルが無くなったら、すべてに戻す
    final todos = state.filtered(filter);
    final open = [for (final t in todos) if (!t.completed) t];
    final done = [for (final t in todos) if (t.completed) t];

    return Scaffold(
      appBar: AppBar(title: const Text('やること')),
      body: todos.isEmpty
          ? EmptyState(
              icon: Icons.checklist,
              message: 'やることはありません',
              // ⚠️ ブラウザ版は通知を出せない（出ると書かない）
              detail: kIsWeb ? '締め切りと優先度を付けて並べられます' : '締め切りを付けておくと、前日と当日にお知らせします',
              actionLabel: 'やることを追加',
              onAction: _open,
            )
          : PageList(
              bottom: 88, // ＋ ボタンで最後の行が隠れないように
              children: [
                // ラベル絞り込み
                if (labels.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: AppSpace.l),
                    child: Wrap(
                      spacing: AppSpace.s,
                      children: [
                        for (final l in ['', ...labels])
                          ChoiceChip(
                            label: Text(l.isEmpty ? 'すべて' : l),
                            selected: filter == l,
                            onSelected: (_) => setState(() => _filterLabel = l),
                          ),
                      ],
                    ),
                  ),
                for (final t in open) _row(t),
                if (open.isEmpty) const PageNote('残っているやることはありません'),
                if (done.isNotEmpty) ...[
                  GroupHeader('済んだもの（${done.length}件）'),
                  for (final t in done) _row(t),
                ],
              ],
            ),
      floatingActionButton: FloatingActionButton(
        heroTag: 'todo_fab',
        tooltip: '追加',
        onPressed: _open,
        child: const Icon(Icons.add),
      ),
    );
  }

  Widget _row(TodoRow t) {
    final vm = ref.read(todoViewModelProvider.notifier);
    return SwipeToDelete(
      itemKey: Key(t.id),
      onDelete: () => vm.remove(t),
      child: ItemCard(
        leading: Semantics(
          label: '${t.title} を済みにする',
          child: Checkbox(value: t.completed, onChanged: (_) => vm.toggle(t.id)),
        ),
        title: t.title,
        muted: t.completed,
        tags: [
          if (t.overdue) const Tag('期限切れ', color: AppColors.warning, background: AppColors.warningBg),
          if (t.priority == Priority.high && !t.completed)
            const Tag('優先 高', color: AppColors.caution, background: AppColors.cautionBg),
          if (t.label.isNotEmpty) Tag(t.label, color: AppColors.brandDeep),
        ],
        caption: [
          [
            '${DateFormat(t.hasTime ? 'M/d HH:mm' : 'M/d').format(t.deadline)} まで',
            if (t.repeatType != RepeatType.none) _repeatLabel(t.repeatType),
            if (t.reminderDaysBefore.isNotEmpty && !kIsWeb) 'お知らせあり',
          ].join(' ・ '),
          if (t.description.isNotEmpty) t.description,
        ].join('\n'),
        onTap: () => _open(t),
      ),
    );
  }
}

class _TodoDialog extends ConsumerStatefulWidget {
  const _TodoDialog({this.existing});

  final TodoRow? existing;

  @override
  ConsumerState<_TodoDialog> createState() => _TodoDialogState();
}

class _TodoDialogState extends ConsumerState<_TodoDialog> {
  late final TodoDraft _initial = widget.existing?.draft ?? ref.read(todoViewModelProvider.notifier).newDraft();
  late final _title = TextEditingController(text: _initial.title);
  late final _description = TextEditingController(text: _initial.description);
  late final _label = TextEditingController(text: _initial.label);
  late DateTime _deadline = _initial.deadline;
  late bool _hasTime = _initial.hasTime;
  late Priority _priority = _initial.priority;
  late RepeatType _repeat = _initial.repeatType;
  late final Set<int> _reminders = {..._initial.reminderDaysBefore};
  late final EditCheck _check;
  String? _error;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _check = EditCheck(ref, EditedRow.todo, widget.existing?.id);
  }

  @override
  void dispose() {
    _title.dispose();
    _description.dispose();
    _label.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return; // ⚠️ 通知の許可を待つ間にもう一度押されても、2 件足さない
    if (_title.text.trim().isEmpty) return setState(() => _error = 'タイトルを入力してください');
    // 💡 操作の窓口は待つ前に取る（許可を待つ間に画面が閉じると、その後の ref は使えない）
    final vm = ref.read(todoViewModelProvider.notifier);
    if (!await _check.confirm(context) || !mounted) return;
    _saving = true;
    final draft = TodoDraft(
      title: _title.text.trim(),
      description: _description.text,
      deadline: _deadline,
      hasTime: _hasTime,
      priority: _priority,
      repeatType: _repeat,
      label: _label.text,
      reminderDaysBefore: _reminders,
    );
    // 通知を使うなら権限をリクエスト
    if (_reminders.isNotEmpty) await NotificationService.instance.requestPermission();
    vm.save(widget.existing, draft);
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(widget.existing == null ? 'やることを追加' : 'やることを編集'),
        content: SingleChildScrollView(
          child: FormColumn(
            children: [
              TextField(
                controller: _title,
                decoration: InputDecoration(labelText: 'タイトル', errorText: _error),
                onChanged: (_) {
                  if (_error != null) setState(() => _error = null);
                },
              ),
              TextField(controller: _description, decoration: const InputDecoration(labelText: '詳細')),
              PickField(
                label: '締め切りの日',
                value: DateFormat('yyyy/M/d').format(_deadline),
                onTap: () async {
                  final d = await showDatePicker(
                    context: context,
                    initialDate: _deadline,
                    firstDate: DateTime(2020),
                    lastDate: DateTime(2035),
                  );
                  if (d != null) {
                    setState(() => _deadline = DateTime(d.year, d.month, d.day, _deadline.hour, _deadline.minute));
                  }
                },
              ),
              PickField(
                label: '締め切りの時刻（任意）',
                icon: Icons.schedule,
                value: _hasTime ? TimeOfDay.fromDateTime(_deadline).format(context) : '指定なし',
                onClear: _hasTime ? () => setState(() => _hasTime = false) : null,
                onTap: () async {
                  final t = await showTimePicker(
                    context: context,
                    initialTime: _hasTime ? TimeOfDay.fromDateTime(_deadline) : const TimeOfDay(hour: 9, minute: 0),
                  );
                  if (t != null) {
                    setState(() {
                      _deadline = DateTime(_deadline.year, _deadline.month, _deadline.day, t.hour, t.minute);
                      _hasTime = true;
                    });
                  }
                },
              ),
              const FieldLabel('お知らせ', caption: kIsWeb ? 'アプリ版だけで届きます（ブラウザ版では通知を出せません）' : null),
              Wrap(
                spacing: AppSpace.s,
                children: [
                  for (final d in _reminderOptions)
                    FilterChip(
                      label: Text(_reminderLabel(d)),
                      selected: _reminders.contains(d),
                      onSelected: (on) => setState(() => on ? _reminders.add(d) : _reminders.remove(d)),
                    ),
                ],
              ),
              DropdownButtonFormField<Priority>(
                initialValue: _priority,
                decoration: const InputDecoration(labelText: '優先度'),
                items: [for (final p in Priority.values) DropdownMenuItem(value: p, child: Text(_priorityLabel(p)))],
                onChanged: (v) => setState(() => _priority = v!),
              ),
              DropdownButtonFormField<RepeatType>(
                initialValue: _repeat,
                decoration: const InputDecoration(labelText: 'くり返し', helperText: '済みにすると、次の回が入ります'),
                items: [for (final r in RepeatType.values) DropdownMenuItem(value: r, child: Text(_repeatLabel(r)))],
                onChanged: (v) => setState(() => _repeat = v!),
              ),
              TextField(
                controller: _label,
                decoration: const InputDecoration(labelText: 'ラベル（任意）'),
                onChanged: (_) => setState(() {}),
              ),
              Wrap(
                spacing: AppSpace.s,
                children: [
                  for (final l in _presetLabels)
                    ChoiceChip(
                      label: Text(l),
                      selected: _label.text == l,
                      onSelected: (_) => setState(() => _label.text = _label.text == l ? '' : l),
                    ),
                ],
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('キャンセル')),
          FilledButton(onPressed: _save, child: const Text('保存')),
        ],
      );
}
