// 💡 シフト・予定を追加する画面。カレンダーとホームの両方から開く（Phase 5-4b で ViewModel へ。lib/widgets から移した）。
//   入力中の値はダイアログの State、最初の値・時給の自動入力・保存は ViewModel（shift_form / shift_templates /
//   recurring_shift）。保存はカレンダーにも書く（ViewModel が calendarLinkedActionsProvider を通す）。
// ⚠️ シートやダイアログのビルダーは context を引数で受け取り直していて、外の context を隠す。
//   続きの画面を開くときは、閉じたシートの context ではなく、呼び出し元の hostContext を渡すこと。
//   （外側の引数をわざと hostContext という別名にして、取り違えるとコンパイルで気づけるようにしている）
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../money_format.dart';
import 'shift_image_import_screen.dart';
import '../../../../widgets/app_sheet.dart';
import '../../../../widgets/edit_check.dart';
import '../../events/widgets/event_edit_screen.dart';
import '../view_models/recurring_shift_view_model.dart';
import '../view_models/shift_form_view_model.dart';
import '../view_models/shift_templates_view_model.dart';
import '../../../notice.dart';
import '../../../tokens.dart';
import '../../../components.dart';
import '../../../form_parts.dart';

ClockTime _clockOf(TimeOfDay t) => (hour: t.hour, minute: t.minute);
TimeOfDay _timeOf(ClockTime c) => TimeOfDay(hour: c.hour, minute: c.minute);

void showAddEntrySheet(BuildContext hostContext, DateTime selectedDay) {
  showAppSheet(
      hostContext,
      (context) => SheetBody(
            title: '追加する項目',
            caption: '${selectedDay.month}月${selectedDay.day}日',
            children: [
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const IconBadge(Icons.work_outline),
                title: const Text('シフトを追加'),
                onTap: () {
                  Navigator.pop(context);
                  showAddShiftSheet(hostContext, selectedDay);
                },
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const IconBadge(Icons.repeat),
                title: const Text('繰り返しシフトを追加'),
                subtitle: const Text('毎週○曜などをまとめて登録'),
                onTap: () {
                  Navigator.pop(context);
                  showRecurringShiftDialog(hostContext, selectedDay);
                },
              ),
              // 💡 シフト表の写真から、1か月分をまとめて登録する（Geminiで読み取り）
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const IconBadge(Icons.document_scanner_outlined),
                title: const Text('画像からシフトを追加'),
                subtitle: const Text('シフト表の写真を読み取って、確認してから登録'),
                onTap: () {
                  Navigator.pop(context);
                  Navigator.push(
                    hostContext,
                    MaterialPageRoute(
                      builder: (_) => ShiftImageImportScreen(initialMonth: selectedDay),
                    ),
                  );
                },
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const IconBadge(Icons.event_outlined),
                title: const Text('予定を追加'),
                onTap: () {
                  Navigator.pop(context);
                  openAddEvent(hostContext, selectedDay);
                },
              ),
            ],
          ));
}

// シフト追加：まず「履歴から追加」を出し、なければ/新規は入力ダイアログへ（シフトボード風）
void showAddShiftSheet(BuildContext hostContext, DateTime selectedDay) {
  String hm(ClockTime c) => '${c.hour.toString().padLeft(2, '0')}:${c.minute.toString().padLeft(2, '0')}';
  showAppSheet(
      hostContext,
      (_) => Consumer(
            builder: (context, ref, _) {
              final templates = ref.watch(shiftTemplatesViewModelProvider);
              return SheetBody(
                title: '${selectedDay.month}月${selectedDay.day}日 にシフト追加',
                caption: templates.isEmpty ? null : '履歴から選ぶと、そのまま追加します',
                children: [
                  for (final t in templates)
                    ItemRow(
                      leading: ColorDot(t.colorValue),
                      title: '${hm(t.start)} - ${hm(t.end)}  ${t.workplace}',
                      caption: '時給 ${yen(t.hourlyWage)} ・ 休憩 ${t.breakMinutes}分',
                      action: const Icon(Icons.add_circle_outline, color: AppColors.brandDeep),
                      onTap: () {
                        // ⚠️ 閉じる前に足す（閉じたシートの ref は使えない）
                        ref.read(shiftTemplatesViewModelProvider.notifier).addFrom(t, selectedDay);
                        Navigator.pop(context);
                      },
                    ),
                  const SizedBox(height: AppSpace.m),
                  WideButton('新規にシフトを入力する', onPressed: () {
                    Navigator.pop(context);
                    showShiftInputDialog(hostContext, selectedDay);
                  }),
                ],
              );
            },
          ));
}

void showShiftInputDialog(BuildContext hostContext, DateTime selectedDay) =>
    showShiftFormDialog(hostContext, day: selectedDay);

// 💡 シフトの入力フォーム（追加と編集で共通）。id を渡すと、その日のそのシフトの編集。
//   ⚠️ 以前は追加と編集（calendar_screen）に同じフォームが別々にあり、編集では勤務先を変えても時給が入れ替わらなかった。
Future<void> showShiftFormDialog(BuildContext hostContext, {required DateTime day, String? id}) => showDialog<void>(
      context: hostContext,
      builder: (_) => ShiftFormDialog(day: day, id: id),
    );

class ShiftFormDialog extends ConsumerStatefulWidget {
  const ShiftFormDialog({super.key, required this.day, this.id});

  final DateTime day;
  final String? id;

  @override
  ConsumerState<ShiftFormDialog> createState() => _ShiftFormDialogState();
}

class _ShiftFormDialogState extends ConsumerState<ShiftFormDialog> {
  late final ShiftFormArgs _args = (day: DateTime(widget.day.year, widget.day.month, widget.day.day), id: widget.id);
  late final EditCheck _check;
  late String? _workplaceId;
  late final TextEditingController _title;
  late final TextEditingController _wage;
  late final TextEditingController _break;
  String? _error;
  late TimeOfDay _start;
  late TimeOfDay _end;

  @override
  void initState() {
    super.initState();
    _check = EditCheck(ref, EditedRow.shift, widget.id);
    // 💡 最初の値は開いたときに 1 回だけ読む（入力中のフォームを、家計データの変更で上書きしない）
    final d = ref.read(shiftFormViewModelProvider(_args)).initial;
    _workplaceId = d.workplaceId;
    _title = TextEditingController(text: d.manualName);
    _wage = TextEditingController(text: '${d.hourlyWage}');
    _break = TextEditingController(text: '${d.breakMinutes}');
    _start = _timeOf(d.start);
    _end = _timeOf(d.end);
  }

  @override
  void dispose() {
    _title.dispose();
    _wage.dispose();
    _break.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(shiftFormViewModelProvider(_args));
    final vm = ref.read(shiftFormViewModelProvider(_args).notifier);
    // 消した勤務先を選んだまま開かない（一覧に無い値を選ぶとドロップダウンが壊れる）
    final selected = s.workplaces.any((w) => w.id == _workplaceId) ? _workplaceId : null;
    return AlertDialog(
      title: Text(s.isNew ? 'シフト入力' : 'シフトを編集'),
      content: SingleChildScrollView(
        child: FormColumn(
          children: [
            // 勤務先：登録済みから選択。未登録なら手動入力欄を表示。
            if (s.workplaces.isNotEmpty)
              DropdownButtonFormField<String?>(
                initialValue: selected,
                isExpanded: true,
                decoration: const InputDecoration(labelText: '勤務先'),
                items: [
                  ...s.workplaces.map((w) => DropdownMenuItem<String?>(
                        value: w.id,
                        child: Row(children: [
                          ColorDot(w.colorValue, size: 12),
                          const SizedBox(width: AppSpace.s),
                          Flexible(child: Text(w.name, overflow: TextOverflow.ellipsis)),
                        ]),
                      )),
                  const DropdownMenuItem<String?>(value: null, child: Text('その他（手動入力）')),
                ],
                onChanged: (v) => setState(() {
                  _workplaceId = v;
                  // 選択中の勤務先・勤務日に応じて時給欄を自動入力する
                  final wage = vm.wageFor(v);
                  if (wage != null) _wage.text = '$wage';
                }),
              ),
            if (selected == null)
              TextField(controller: _title, decoration: const InputDecoration(labelText: '勤務先（手動）')),
            TextField(
                controller: _wage, keyboardType: TextInputType.number, decoration: yenInput('時給')),
            TextField(
                controller: _break,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: '休憩', suffixText: '分')),
            _TimeRow(
              start: _start,
              end: _end,
              onStart: (t) => setState(() => _start = t),
              onEnd: (t) => setState(() => _end = t),
            ),
            if (selected != null)
              const Text('※交通費・休日/深夜/残業手当は勤務先の給料情報から自動で計算されます。', style: AppText.caption),
            if (_error != null) FormErrorLine(_error!),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('キャンセル')),
        FilledButton(
          onPressed: () async {
            final notify = noticesOf(context);
            final numbers = readShiftNumbers(_wage.text, _break.text);
            if (numbers.problem case final problem?) {
              return setState(() => _error = problem); // 閉じない（入力を直してもらう）
            }
            if (!await _check.confirm(context) || !context.mounted) return;
            final problem = vm.save(ShiftDraft(
              workplaceId: selected,
              manualName: _title.text,
              hourlyWage: numbers.hourlyWage,
              breakMinutes: numbers.breakMinutes,
              start: _clockOf(_start),
              end: _clockOf(_end),
            ));
            Navigator.pop(context);
            if (problem != null) notify(problem);
          },
          child: const Text('保存'),
        )
      ],
    );
  }
}

// 繰り返しシフト入力（曜日＋期間でまとめて登録）
Future<void> showRecurringShiftDialog(BuildContext hostContext, DateTime selectedDay) => showDialog<void>(
      context: hostContext,
      builder: (_) => RecurringShiftDialog(day: selectedDay),
    );

class RecurringShiftDialog extends ConsumerStatefulWidget {
  const RecurringShiftDialog({super.key, required this.day});

  final DateTime day;

  @override
  ConsumerState<RecurringShiftDialog> createState() => _RecurringShiftDialogState();
}

class _RecurringShiftDialogState extends ConsumerState<RecurringShiftDialog> {
  late final DateTime _day = DateTime(widget.day.year, widget.day.month, widget.day.day);
  late String? _workplaceId;
  late final TextEditingController _title;
  late final TextEditingController _wage;
  late final TextEditingController _break;
  String? _error;
  late TimeOfDay _start;
  late TimeOfDay _end;
  late DateTime _rangeStart;
  late DateTime _rangeEnd;
  late final Set<int> _weekdays; // DateTime.weekday (月=1..日=7)

  static const _weekdayLabels = {7: '日', 1: '月', 2: '火', 3: '水', 4: '木', 5: '金', 6: '土'};

  @override
  void initState() {
    super.initState();
    final s = ref.read(recurringShiftViewModelProvider(_day));
    final d = s.initial;
    _workplaceId = d.workplaceId;
    _title = TextEditingController(text: d.manualName);
    _wage = TextEditingController(text: '${d.hourlyWage}');
    _break = TextEditingController(text: '${d.breakMinutes}');
    _start = _timeOf(d.start);
    _end = _timeOf(d.end);
    _rangeStart = s.rangeStart;
    _rangeEnd = s.rangeEnd;
    _weekdays = {...s.weekdays};
  }

  @override
  void dispose() {
    _title.dispose();
    _wage.dispose();
    _break.dispose();
    super.dispose();
  }

  String _fmtDate(DateTime d) => '${d.year}/${d.month}/${d.day}';

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(recurringShiftViewModelProvider(_day));
    final vm = ref.read(recurringShiftViewModelProvider(_day).notifier);
    final selected = s.workplaces.any((w) => w.id == _workplaceId) ? _workplaceId : null;
    void applyWage() {
      final wage = vm.wageFor(selected, _rangeStart);
      if (wage != null) _wage.text = '$wage';
    }

    return AlertDialog(
      title: const Text('繰り返しシフト'),
      content: SingleChildScrollView(
        child: FormColumn(
          children: [
            if (s.workplaces.isNotEmpty)
              DropdownButtonFormField<String?>(
                initialValue: selected,
                isExpanded: true,
                decoration: const InputDecoration(labelText: '勤務先'),
                items: [
                  ...s.workplaces.map((w) => DropdownMenuItem<String?>(
                        value: w.id,
                        child: Text(w.name),
                      )),
                  const DropdownMenuItem<String?>(value: null, child: Text('その他（手動入力）')),
                ],
                onChanged: (v) => setState(() {
                  _workplaceId = v;
                  final wage = vm.wageFor(v, _rangeStart);
                  if (wage != null) _wage.text = '$wage';
                }),
              ),
            if (selected == null)
              TextField(controller: _title, decoration: const InputDecoration(labelText: '勤務先（手動）')),
            TextField(
                controller: _wage, keyboardType: TextInputType.number, decoration: yenInput('時給')),
            TextField(
                controller: _break,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: '休憩', suffixText: '分')),
            const FieldLabel('曜日'),
            Wrap(
              spacing: AppSpace.xs,
              children: [7, 1, 2, 3, 4, 5, 6].map((wd) {
                final on = _weekdays.contains(wd);
                return FilterChip(
                  label: Text(_weekdayLabels[wd]!),
                  selected: on,
                  onSelected: (_) => setState(() {
                    on ? _weekdays.remove(wd) : _weekdays.add(wd);
                  }),
                );
              }).toList(),
            ),
            _TimeRow(
              start: _start,
              end: _end,
              onStart: (t) => setState(() => _start = t),
              onEnd: (t) => setState(() => _end = t),
            ),
            PickField(
              label: '期間',
              icon: Icons.date_range_outlined,
              value: '${_fmtDate(_rangeStart)} 〜 ${_fmtDate(_rangeEnd)}',
              onTap: () async {
                final picked = await showDateRangePicker(
                  context: context,
                  firstDate: DateTime(2020, 1, 1),
                  lastDate: DateTime(2032, 12, 31),
                  initialDateRange: DateTimeRange(start: _rangeStart, end: _rangeEnd),
                );
                if (picked != null) {
                  setState(() {
                    _rangeStart = picked.start;
                    _rangeEnd = picked.end;
                    applyWage();
                  });
                }
              },
            ),
            if (vm.wageChangesWithin(selected, _rangeStart, _rangeEnd))
              const Text('期間の途中で時給が変わります。時給の欄を変えなければ、その日の時給で追加します。', style: AppText.caption),
            if (_error != null) FormErrorLine(_error!),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('キャンセル')),
        FilledButton(
          onPressed: () {
            final numbers = readShiftNumbers(_wage.text, _break.text);
            if (numbers.problem case final problem?) return setState(() => _error = problem);
            final problem = vm.add(
              ShiftDraft(
                workplaceId: selected,
                manualName: _title.text,
                hourlyWage: numbers.hourlyWage,
                breakMinutes: numbers.breakMinutes,
                start: _clockOf(_start),
                end: _clockOf(_end),
              ),
              weekdays: _weekdays,
              rangeStart: _rangeStart,
              rangeEnd: _rangeEnd,
            );
            if (problem != null) return setState(() => _error = problem);
            Navigator.pop(context); // 件数は「元に戻す」の帯に出る
          },
          child: const Text('まとめて追加'),
        ),
      ],
    );
  }
}

/// 開始と終了の時刻（横に並べる。どちらも押すと選べる）
class _TimeRow extends StatelessWidget {
  const _TimeRow({required this.start, required this.end, required this.onStart, required this.onEnd});

  final TimeOfDay start;
  final TimeOfDay end;
  final ValueChanged<TimeOfDay> onStart;
  final ValueChanged<TimeOfDay> onEnd;

  @override
  Widget build(BuildContext context) {
    Widget field(String label, TimeOfDay value, ValueChanged<TimeOfDay> onChanged) => Expanded(
          child: PickField(
            label: label,
            icon: Icons.schedule,
            value: value.format(context),
            onTap: () async {
              final t = await showTimePicker(context: context, initialTime: value);
              if (t != null) onChanged(t);
            },
          ),
        );
    return Row(children: [field('開始', start, onStart), const SizedBox(width: AppSpace.s), field('終了', end, onEnd)]);
  }
}

void openAddEvent(BuildContext hostContext, DateTime selectedDay) {
  Navigator.push(
    hostContext,
    MaterialPageRoute(builder: (_) => EventEditScreen(day: selectedDay)),
  );
}
