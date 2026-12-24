import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../widgets/edit_check.dart';
import '../view_models/event_edit_view_model.dart';
import '../../../notice.dart';
import '../../../tokens.dart';
import '../../../components.dart';
import '../../../form_parts.dart';

// 予定の詳細編集（タイトル/色タグ/終日/開始終了/場所/URL/メモ/通知）。
// iOS純正カレンダーの新規画面を参考にしたレイアウト。ViewModel: event_edit_view_model.dart
// 💡 入力中の値はこの画面の State に置く（最初の値・保存・入力の検査は ViewModel）
class EventEditScreen extends ConsumerStatefulWidget {
  final DateTime day; // 新規時の基準日
  final String? eventId; // null = 新規
  const EventEditScreen({super.key, required this.day, this.eventId});

  @override
  ConsumerState<EventEditScreen> createState() => _EventEditScreenState();
}

class _EventEditScreenState extends ConsumerState<EventEditScreen> {
  late TextEditingController _titleCtrl;
  late TextEditingController _locationCtrl;
  late TextEditingController _urlCtrl;
  late TextEditingController _memoCtrl;
  late int _colorValue;
  late bool _allDay;
  late DateTime _start;
  late DateTime _end;
  int? _notify;
  late final EditCheck _check;

  late final EventEditArgs _args = (eventId: widget.eventId, day: widget.day);

  bool get _isNew => widget.eventId == null;

  // 通知の選択肢（開始の何分前）
  static const _notifyOptions = <int?, String>{
    null: 'なし',
    0: '開始時',
    5: '5分前',
    10: '10分前',
    30: '30分前',
    60: '1時間前',
    1440: '1日前',
  };

  @override
  void initState() {
    super.initState();
    _check = EditCheck(ref, EditedRow.event, widget.eventId);
    // 💡 最初の値は開いたときに 1 回だけ読む（入力中に家計データが変わっても、フォームは上書きしない）
    final d = ref.read(eventEditViewModelProvider(_args)).initial;
    _titleCtrl = TextEditingController(text: d.title);
    _locationCtrl = TextEditingController(text: d.location);
    _urlCtrl = TextEditingController(text: d.url);
    _memoCtrl = TextEditingController(text: d.memo);
    _colorValue = d.colorValue;
    _allDay = d.allDay;
    _start = d.start;
    _end = d.end;
    _notify = d.notifyMinutesBefore;
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _locationCtrl.dispose();
    _urlCtrl.dispose();
    _memoCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickDateTime(bool isStart) async {
    final init = isStart ? _start : _end;
    final d = await showDatePicker(
      context: context,
      initialDate: init,
      firstDate: DateTime(2018),
      lastDate: DateTime(2035, 12, 31),
    );
    if (d == null || !mounted) return;
    TimeOfDay t = TimeOfDay.fromDateTime(init);
    if (!_allDay) {
      final picked = await showTimePicker(context: context, initialTime: t);
      if (picked != null) t = picked;
    }
    setState(() {
      final dt = DateTime(d.year, d.month, d.day, _allDay ? 0 : t.hour, _allDay ? 0 : t.minute);
      if (isStart) {
        final dur = _end.difference(_start);
        _start = dt;
        if (_end.isBefore(_start)) _end = _start.add(dur.isNegative ? const Duration(hours: 1) : dur);
      } else {
        _end = dt;
        if (_end.isBefore(_start)) _start = _end.subtract(const Duration(hours: 1));
      }
    });
  }

  String _fmt(DateTime d) =>
      '${d.year}/${d.month.toString().padLeft(2, '0')}/${d.day.toString().padLeft(2, '0')}';
  String _fmtTime(DateTime d) =>
      '${d.hour}:${d.minute.toString().padLeft(2, '0')}';

  Future<void> _save() async {
    if (!await _check.confirm(context) || !mounted) return;
    final error = ref.read(eventEditViewModelProvider(_args).notifier).save(EventDraft(
      title: _titleCtrl.text,
      location: _locationCtrl.text,
      url: _urlCtrl.text,
      memo: _memoCtrl.text,
      colorValue: _colorValue,
      allDay: _allDay,
      start: _start,
      end: _end,
      notifyMinutesBefore: _notify,
    ));
    if (error != null) {
      showNotice(context, error);
      return;
    }
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    // 💡 開いている間 ViewModel を保つ（autoDispose）。フォームの値はこの画面の State（最初の値は initState で 1 回だけ読む）
    ref.watch(eventEditViewModelProvider(_args));
    return Scaffold(
      appBar: AppBar(
        title: Text(_isNew ? '予定を追加' : '予定の編集'),
        actions: [
          IconButton(tooltip: '保存する', icon: const Icon(Icons.check), onPressed: _save),
        ],
      ),
      body: PageList(
        children: [
          FormCard(children: [
            TextField(
              controller: _titleCtrl,
              decoration: const InputDecoration(labelText: 'タイトル'),
              style: AppText.title,
            ),
            TextField(controller: _locationCtrl, decoration: const InputDecoration(labelText: '場所')),
          ]),
          FormCard(children: [
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('終日'),
              value: _allDay,
              onChanged: (v) => setState(() => _allDay = v),
            ),
            PickField(
              label: '開始',
              value: _allDay ? _fmt(_start) : '${_fmt(_start)}  ${_fmtTime(_start)}',
              onTap: () => _pickDateTime(true),
            ),
            PickField(
              label: '終了',
              value: _allDay ? _fmt(_end) : '${_fmt(_end)}  ${_fmtTime(_end)}',
              onTap: () => _pickDateTime(false),
            ),
          ]),
          FormCard(children: [
            ColorChoice(value: _colorValue, onChanged: (v) => setState(() => _colorValue = v)),
            DropdownButtonFormField<int?>(
              initialValue: _notifyOptions.containsKey(_notify) ? _notify : null,
              isExpanded: true,
              decoration: const InputDecoration(labelText: '通知'),
              items: [
                for (final e in _notifyOptions.entries) DropdownMenuItem(value: e.key, child: Text(e.value)),
              ],
              onChanged: (v) => setState(() => _notify = v),
            ),
          ]),
          FormCard(children: [
            TextField(
              controller: _urlCtrl,
              keyboardType: TextInputType.url,
              decoration: const InputDecoration(labelText: 'URL'),
            ),
            TextField(
              controller: _memoCtrl,
              minLines: 3,
              maxLines: 8,
              decoration: const InputDecoration(labelText: 'メモ', alignLabelWithHint: true),
            ),
          ]),
          Padding(
            padding: const EdgeInsets.all(AppSpace.m),
            child: WideButton('保存する', onPressed: _save),
          ),
        ],
      ),
    );
  }
}
