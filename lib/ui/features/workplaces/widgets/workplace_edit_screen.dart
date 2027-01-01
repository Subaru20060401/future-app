import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../domain/models/workplace.dart';
import '../../../../money_format.dart';
import '../../../../workplace_styles.dart';
import '../../../components.dart';
import '../../../tokens.dart';
import '../../../../widgets/edit_check.dart';
import '../view_models/workplace_edit_view_model.dart';
import 'wage_period_edit_screen.dart';
import '../../../notice.dart';
import '../../../form_parts.dart';
import '../../../../widgets/app_sheet.dart';

// 勤務先の編集／新規。参考画像2準拠。ViewModel: workplace_edit_view_model.dart
// 💡 入力中の値はこの画面の State に置く（最初の値・保存・削除・入力の検査は ViewModel）
class WorkplaceEditScreen extends ConsumerStatefulWidget {
  final String? workplaceId; // null = 新規
  const WorkplaceEditScreen({super.key, this.workplaceId});

  @override
  ConsumerState<WorkplaceEditScreen> createState() => _WorkplaceEditScreenState();
}

class _WorkplaceEditScreenState extends ConsumerState<WorkplaceEditScreen> {
  late TextEditingController _nameCtrl;
  late TextEditingController _locationCtrl;
  late int _colorValue;
  late String _genre;
  late int _closingDay; // 31 = 月末
  late int _paydayMonthOffset;
  late int _paydayDay;
  late PaydayAdjust _paydayAdjust;
  late List<WagePeriod> _periods;

  late final WorkplaceEditViewModel _vm = ref.read(workplaceEditViewModelProvider(widget.workplaceId).notifier);
  late String _originalName; // 見出しに出す名前（保存されている名前）
  late final EditCheck _check;

  bool get _isNew => widget.workplaceId == null;

  @override
  void initState() {
    super.initState();
    _check = EditCheck(ref, EditedRow.workplace, widget.workplaceId);
    // 💡 最初の値は開いたときに 1 回だけ読む（入力中に家計データが変わっても、フォームは上書きしない）
    final d = ref.read(workplaceEditViewModelProvider(widget.workplaceId)).initial;
    _originalName = d.name;
    _nameCtrl = TextEditingController(text: d.name);
    _locationCtrl = TextEditingController(text: d.location);
    _colorValue = d.colorValue;
    _genre = d.genre;
    _closingDay = d.closingDay;
    _paydayMonthOffset = d.paydayMonthOffset;
    _paydayDay = d.paydayDay;
    _paydayAdjust = d.paydayAdjust;
    _periods = d.periods.toList();
  }

  WorkplaceDraft get _draft => WorkplaceDraft(
        name: _nameCtrl.text,
        location: _locationCtrl.text,
        colorValue: _colorValue,
        genre: _genre,
        closingDay: _closingDay,
        paydayMonthOffset: _paydayMonthOffset,
        paydayDay: _paydayDay,
        paydayAdjust: _paydayAdjust,
        periods: _periods,
      );

  @override
  void dispose() {
    _nameCtrl.dispose();
    _locationCtrl.dispose();
    super.dispose();
  }

  String _fmt(DateTime d) => '${d.year}年${d.month}月${d.day}日';

  // i番目の給料情報の表示用期間ラベル（締日基準で区切られた連続区間）
  String _periodLabel(int i) {
    final start = _periods[i].effectiveFrom;
    final end = (i + 1 < _periods.length)
        ? _periods[i + 1].effectiveFrom?.subtract(const Duration(days: 1))
        : null;
    if (start == null && end == null) return '全期間';
    if (start == null) return '〜${_fmt(end!)}';
    if (end == null) return '${_fmt(start)}〜';
    return '${_fmt(start)}〜${_fmt(end)}';
  }

  String get _closingLabel => _closingDay >= 31 ? '月末' : '$_closingDay日';

  String get _paydayLabel {
    const m = ['当月', '翌月', '翌々月'];
    final mo = (_paydayMonthOffset >= 0 && _paydayMonthOffset < m.length)
        ? m[_paydayMonthOffset]
        : '翌月';
    return '$mo $_paydayDay日（土日祝は${_paydayAdjust.shortLabel}）';
  }

  // 一覧から 1 つ選ぶシート
  Future<T?> _choose<T>(String title, Map<T, String> options, T current) => showAppSheet<T>(
        context,
        (context) => SheetBody(
          title: title,
          children: [
            for (final o in options.entries)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(o.value),
                selected: o.key == current,
                trailing: o.key == current ? const Icon(Icons.check) : null,
                onTap: () => Navigator.pop(context, o.key),
              ),
          ],
        ),
      );

  Future<void> _pickGenre() async {
    final v = await _choose('ジャンル', {for (final g in workplaceGenres) g: g}, _genre);
    if (v != null) setState(() => _genre = v);
  }

  Future<void> _pickClosingDay() async {
    final v = await _choose('締日', {31: '月末', for (var d = 1; d <= 28; d++) d: '$d日'}, _closingDay);
    if (v != null) setState(() => _closingDay = v);
  }

  Future<void> _pickPayday() async {
    int offset = _paydayMonthOffset;
    int day = _paydayDay;
    PaydayAdjust adjust = _paydayAdjust;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setLocal) => AlertDialog(
          title: const Text('給料日'),
          content: SingleChildScrollView(
            child: FormColumn(
              children: [
                DropdownButtonFormField<int>(
                  initialValue: offset,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: '月（締日から見て）'),
                  items: const [
                    DropdownMenuItem(value: 0, child: Text('当月')),
                    DropdownMenuItem(value: 1, child: Text('翌月')),
                    DropdownMenuItem(value: 2, child: Text('翌々月')),
                  ],
                  onChanged: (v) => setLocal(() => offset = v ?? 1),
                ),
                DropdownButtonFormField<int>(
                  initialValue: day,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: '日'),
                  items: [
                    for (var d = 1; d <= 31; d++)
                      DropdownMenuItem(value: d, child: Text('$d日')),
                  ],
                  onChanged: (v) => setLocal(() => day = v ?? 25),
                ),
                const FieldLabel('給料日が土日祝のとき', caption: '例: 25日が土曜 → 前営業日=24日(金) / 翌営業日=27日(月)'),
                RadioGroup<PaydayAdjust>(
                  groupValue: adjust,
                  onChanged: (v) => setLocal(() => adjust = v ?? PaydayAdjust.before),
                  child: Column(children: PaydayAdjust.values.map((a) => RadioListTile<PaydayAdjust>(
                      contentPadding: EdgeInsets.zero,
                      value: a,
                      title: Text(a.label),
                    )).toList()),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('キャンセル')),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('決定')),
          ],
        ),
      ),
    );
    if (ok == true) {
      setState(() {
        _paydayMonthOffset = offset;
        _paydayDay = day;
        _paydayAdjust = adjust;
      });
    }
  }

  // 給料情報の編集（既存をタップ）
  Future<void> _editPeriod(int i) async {
    final edited = await Navigator.push<WagePeriod>(
      context,
      MaterialPageRoute(
        builder: (_) =>
            WagePeriodEditScreen(period: _periods[i], periodLabel: _periodLabel(i)),
      ),
    );
    if (edited != null) {
      setState(() => _periods[i] = edited.copyWith(effectiveFrom: _periods[i].effectiveFrom));
    }
  }

  // 給料情報を追加（変更の有効日を選び、締日基準でスナップ）
  Future<void> _addPeriod() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _vm.today(),
      firstDate: DateTime(2018, 1, 1),
      lastDate: DateTime(2035, 12, 31),
      helpText: '給料が変わる日を選択',
    );
    if (picked == null) return;
    // 締日基準で期間の開始日へスナップし、直近の時給を引き継ぐ（同じ開始日は置き換える）
    setState(() => _periods = WorkplaceEditViewModel.addPeriod(_periods, _closingDay, picked));
  }

  Future<void> _save() async {
    if (!await _check.confirm(context) || !mounted) return;
    final error = _vm.save(_draft);
    if (error != null) {
      showNotice(context, error);
      return;
    }
    Navigator.pop(context);
  }

  void _notify(String message) => showNotice(context, message);

  // 💡 退職済みにしても画面は閉じない（書きかけの入力を黙って捨てない）
  Future<void> _retire(WorkplaceEditState s) async {
    final ok = await confirmAction(
      context,
      title: '「$_originalName」を退職済みにしますか？',
      action: '退職済みにする',
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text('シフトの登録で選べなくなります。いつでも勤務中に戻せます。', style: AppText.body),
          const SizedBox(height: AppSpace.m),
          const Text('そのまま残るもの', style: AppText.bodyBold),
          const Text('・過去のシフトと実給料\n・給料日の設定', style: AppText.body),
          if (s.unpaid.isEmpty)
            const Text('・まだ受け取っていない給料（今はありません）', style: AppText.body)
          else ...[
            const Text('・まだ受け取っていない給料', style: AppText.body),
            for (final p in s.unpaid)
              Padding(
                padding: const EdgeInsets.only(left: AppSpace.l),
                child: Text('${p.date.month}/${p.date.day} 給料日 ${yen(p.amount)}', style: AppText.body),
              ),
          ],
          if (s.futureShifts > 0) ...[
            const SizedBox(height: AppSpace.m),
            StatusBanner(
              kind: BannerKind.caution,
              message: '明日からのシフトが ${s.futureShifts} 件あります',
              detail: '消さずに残すので、給料の見込みに入り続けます。働かないシフトは、カレンダーから削除してください',
            ),
          ],
        ],
      ),
    );
    if (!ok || !mounted) return;
    _notify(_vm.retire() ? '「$_originalName」を退職済みにしました' : '変更できませんでした。もう一度開いて確認してください');
  }

  void _restore() =>
      _notify(_vm.restore() ? '「$_originalName」を勤務中に戻しました' : '変更できませんでした。もう一度開いて確認してください');

  Future<void> _delete() async {
    final ok = await confirmAction(
      context,
      title: '「$_originalName」を完全に削除しますか？',
      content: const Text('この勤務先の設定（給料日・時給）が消えます。元に戻せません。', style: AppText.body),
      action: '完全に削除',
      danger: true,
    );
    if (!ok || !mounted) return;
    if (_vm.delete()) {
      Navigator.pop(context);
    } else {
      _notify('関係するデータがあるため、削除していません');
    }
  }

  @override
  Widget build(BuildContext context) {
    // 💡 開いている間 ViewModel を保つ（autoDispose）。フォームの値はこの画面の State（最初の値は initState で 1 回だけ読む）
    final state = ref.watch(workplaceEditViewModelProvider(widget.workplaceId));
    final retiredOn = state.retiredOn;
    return Scaffold(
      appBar: AppBar(
        title: Text(_isNew ? '勤務先の追加' : '$_originalNameの編集'),
      ),
      body: PageList(
        children: [
          if (retiredOn != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: AppSpace.m),
              child: StatusBanner(
                kind: BannerKind.info,
                message: '退職済み（${_fmt(retiredOn)}）',
                detail: 'シフトの登録では選べません。過去のシフトと、受け取っていない給料はそのまま残っています',
                actionLabel: '勤務中に戻す',
                onAction: _restore,
              ),
            ),
          FormCard(children: [
            TextField(
              controller: _nameCtrl,
              decoration: const InputDecoration(labelText: '勤務先名（必須）', hintText: '例: コンビニバイト'),
            ),
            ColorChoice(value: _colorValue, onChanged: (v) => setState(() => _colorValue = v)),
          ]),
          FormCard(
            title: '締日と給料日',
            caption: '見込みの給料が、いつ口座に入るかに使います',
            children: [
              PickField(label: '締日', value: _closingLabel, icon: Icons.expand_more, onTap: _pickClosingDay),
              PickField(label: '給料日', value: _paydayLabel, icon: Icons.expand_more, onTap: _pickPayday),
            ],
          ),
          Card(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(AppSpace.l, AppSpace.m, AppSpace.l, AppSpace.s),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Semantics(header: true, child: const Text('時給と手当', style: AppText.title)),
                  const Text('時給などが変わったときは、変わった日から追加します。計算した額は、実際の給料と差が出ることがあります', style: AppText.caption),
                  for (var i = 0; i < _periods.length; i++) ...[
                    if (i > 0) const Divider(),
                    ItemRow(
                      title: '時給 ${yen(_periods[i].hourlyWage)}',
                      caption: _periodLabel(i),
                      action: const Icon(Icons.chevron_right, color: AppColors.subtle),
                      onTap: () => _editPeriod(i),
                    ),
                  ],
                  Center(
                    child: TextButton.icon(
                      onPressed: _addPeriod,
                      icon: const Icon(Icons.add),
                      label: const Text('変わった日から追加'),
                    ),
                  ),
                ],
              ),
            ),
          ),
          FormCard(title: 'その他（任意）', children: [
            PickField(
                label: 'ジャンル', value: _genre.isEmpty ? '未設定' : _genre, icon: Icons.expand_more, onTap: _pickGenre),
            TextField(
              controller: _locationCtrl,
              decoration: const InputDecoration(labelText: '場所', hintText: '例: 東京都新宿区'),
            ),
          ]),
          Padding(
            padding: const EdgeInsets.all(AppSpace.m),
            child: Column(
              spacing: AppSpace.s,
              children: [
                WideButton('保存する', onPressed: _save),
                if (state.exists && !_isNew) ...[
                  if (retiredOn == null)
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton(onPressed: () => _retire(state), child: const Text('退職済みにする')),
                    ),
                  TextButton(
                    onPressed: state.canDelete ? _delete : null,
                    style: TextButton.styleFrom(foregroundColor: AppColors.warning),
                    child: const Text('完全に削除する'),
                  ),
                  if (!state.canDelete) PageNote('${state.usage}があるため、完全には削除できません'),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
