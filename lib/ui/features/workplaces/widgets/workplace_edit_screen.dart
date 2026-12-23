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

  Future<void> _pickColor() async {
    final v = await showDialog<int>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('表示色'),
        children: workplaceColorOptions
            .map((o) => SimpleDialogOption(
                  onPressed: () => Navigator.pop(context, o.color.toARGB32()),
                  child: Row(
                    children: [
                      Container(
                          width: 20,
                          height: 20,
                          decoration:
                              BoxDecoration(color: o.color, shape: BoxShape.circle)),
                      const SizedBox(width: 12),
                      Text(o.name),
                    ],
                  ),
                ))
            .toList(),
      ),
    );
    if (v != null) setState(() => _colorValue = v);
  }

  Future<void> _pickGenre() async {
    final v = await showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('ジャンル'),
        children: workplaceGenres
            .map((g) => SimpleDialogOption(
                onPressed: () => Navigator.pop(context, g), child: Text(g)))
            .toList(),
      ),
    );
    if (v != null) setState(() => _genre = v);
  }

  Future<void> _pickClosingDay() async {
    final v = await showModalBottomSheet<int>(
      context: context,
      builder: (context) => ListView(
        children: [
          ListTile(title: const Text('月末'), onTap: () => Navigator.pop(context, 31)),
          for (var d = 1; d <= 28; d++)
            ListTile(title: Text('$d日'), onTap: () => Navigator.pop(context, d)),
        ],
      ),
    );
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
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                DropdownButton<int>(
                  value: offset,
                  isExpanded: true,
                  items: const [
                    DropdownMenuItem(value: 0, child: Text('当月')),
                    DropdownMenuItem(value: 1, child: Text('翌月')),
                    DropdownMenuItem(value: 2, child: Text('翌々月')),
                  ],
                  onChanged: (v) => setLocal(() => offset = v ?? 1),
                ),
                DropdownButton<int>(
                  value: day,
                  isExpanded: true,
                  items: [
                    for (var d = 1; d <= 31; d++)
                      DropdownMenuItem(value: d, child: Text('$d日')),
                  ],
                  onChanged: (v) => setLocal(() => day = v ?? 25),
                ),
                const SizedBox(height: 12),
                const Text('給料日が土日祝のとき',
                    style: TextStyle(fontSize: 12, color: Colors.grey)),
                RadioGroup<PaydayAdjust>(
                  groupValue: adjust,
                  onChanged: (v) => setLocal(() => adjust = v ?? PaydayAdjust.before),
                  child: Column(children: PaydayAdjust.values.map((a) => RadioListTile<PaydayAdjust>(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      value: a,
                      title: Text(a.label, style: const TextStyle(fontSize: 14)),
                    )).toList()),
                ),
                const Text('例: 25日が土曜 → 前営業日=24日(金) / 翌営業日=27日(月)',
                    style: TextStyle(fontSize: 12, color: Colors.grey)),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('キャンセル')),
            ElevatedButton(onPressed: () => Navigator.pop(context, true), child: const Text('決定')),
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
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error)));
      return;
    }
    Navigator.pop(context);
  }

  Future<bool> _confirm({required String title, required Widget content, required String action, bool danger = false}) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(title),
          content: SingleChildScrollView(child: content),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('キャンセル')),
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(action, style: danger ? const TextStyle(color: AppColors.warning) : null),
            ),
          ],
        ),
      ) ??
      false;

  void _notify(String message) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));

  // 💡 退職済みにしても画面は閉じない（書きかけの入力を黙って捨てない）
  Future<void> _retire(WorkplaceEditState s) async {
    final ok = await _confirm(
      title: '「$_originalName」を退職済みにしますか？',
      action: '退職済みにする',
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text('シフトの登録で選べなくなります。いつでも勤務中に戻せます。', style: AppText.body),
          const SizedBox(height: AppSpace.m),
          const Text('そのまま残るもの', style: AppText.title),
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
    final ok = await _confirm(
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

  Widget _row(String label, Widget value, {VoidCallback? onTap, bool required = false}) {
    return ListTile(
      onTap: onTap,
      title: Row(
        children: [
          Text(label, style: const TextStyle(color: Colors.black54)),
          if (required) ...[
            const SizedBox(width: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
              decoration: BoxDecoration(
                  color: Colors.red, borderRadius: BorderRadius.circular(4)),
              child: const Text('必須',
                  style: TextStyle(color: Colors.white, fontSize: 12)),
            ),
          ],
        ],
      ),
      trailing: onTap != null
          ? Row(mainAxisSize: MainAxisSize.min, children: [
              value,
              const Icon(Icons.chevron_right, color: Colors.grey)
            ])
          : value,
    );
  }

  @override
  Widget build(BuildContext context) {
    // 💡 開いている間 ViewModel を保つ（autoDispose）。フォームの値はこの画面の State（最初の値は initState で 1 回だけ読む）
    final state = ref.watch(workplaceEditViewModelProvider(widget.workplaceId));
    final retiredOn = state.retiredOn;
    final color = Color(_colorValue);
    return Scaffold(
      appBar: AppBar(
        title: Text(_isNew ? '勤務先の追加' : '$_originalNameの編集'),
      ),
      body: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          if (retiredOn != null)
            StatusBanner(
              kind: BannerKind.info,
              message: '退職済み（${_fmt(retiredOn)}）',
              detail: 'シフトの登録では選べません。過去のシフトと、受け取っていない給料はそのまま残っています',
              actionLabel: '勤務中に戻す',
              onAction: _restore,
            ),
          Card(
            child: Column(
              children: [
                ListTile(
                  title: Row(children: [
                    const Text('勤務先', style: TextStyle(color: Colors.black54)),
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                      decoration: BoxDecoration(
                          color: Colors.red, borderRadius: BorderRadius.circular(4)),
                      child: const Text('必須',
                          style: TextStyle(color: Colors.white, fontSize: 12)),
                    ),
                  ]),
                  subtitle: TextField(
                    controller: _nameCtrl,
                    decoration: const InputDecoration(
                        border: InputBorder.none, hintText: '例: コンビニバイト'),
                  ),
                ),
                const Divider(height: 1),
                _row(
                  '表示色',
                  Row(mainAxisSize: MainAxisSize.min, children: [
                    Container(
                        width: 16,
                        height: 16,
                        decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
                    const SizedBox(width: 8),
                    Text(workplaceColorName(_colorValue)),
                  ]),
                  onTap: _pickColor,
                ),
              ],
            ),
          ),
          Card(
            child: Column(
              children: [
                _row('ジャンル', Text(_genre.isEmpty ? '未設定' : _genre), onTap: _pickGenre),
                const Divider(height: 1),
                ListTile(
                  title: const Text('場所', style: TextStyle(color: Colors.black54)),
                  subtitle: TextField(
                    controller: _locationCtrl,
                    decoration: const InputDecoration(
                        border: InputBorder.none, hintText: '例: 東京都新宿区'),
                  ),
                ),
              ],
            ),
          ),
          Card(
            child: Column(
              children: [
                _row('締日', Text(_closingLabel), onTap: _pickClosingDay),
                const Divider(height: 1),
                _row('給料日', Text(_paydayLabel), onTap: _pickPayday),
              ],
            ),
          ),
          const Padding(
            padding: EdgeInsets.fromLTRB(8, 12, 8, 4),
            child: Text('給料情報  ※給料に変更があった場合にここから追加することができます。',
                style: TextStyle(fontSize: 12, color: Colors.black54)),
          ),
          Card(
            child: Column(
              children: [
                for (var i = 0; i < _periods.length; i++) ...[
                  if (i > 0) const Divider(height: 1),
                  ListTile(
                    title: Text(_periodLabel(i), style: const TextStyle(fontSize: 13)),
                    trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                      Text('時給 ${_periods[i].hourlyWage}円'),
                      const Icon(Icons.chevron_right, color: Colors.grey),
                    ]),
                    onTap: () => _editPeriod(i),
                  ),
                ],
                const Divider(height: 1),
                TextButton.icon(
                  onPressed: _addPeriod,
                  icon: const Icon(Icons.add, color: Colors.green),
                  label: const Text('給料情報を追加', style: TextStyle(color: Colors.green)),
                ),
              ],
            ),
          ),
          const Padding(
            padding: EdgeInsets.all(12),
            child: Text('※給料計算で算出された金額は実際の給料金額と差が生じます。',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12, color: Colors.grey)),
          ),
          SizedBox(
            height: 52,
            child: ElevatedButton(
              style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.green, foregroundColor: Colors.white),
              onPressed: _save,
              child: const Text('保存する', style: TextStyle(fontSize: 16)),
            ),
          ),
          if (state.exists && !_isNew) ...[
            if (retiredOn == null) ...[
              const SizedBox(height: AppSpace.s),
              SizedBox(
                height: 52,
                child: OutlinedButton(onPressed: () => _retire(state), child: const Text('退職済みにする')),
              ),
            ],
            const SizedBox(height: AppSpace.s),
            SizedBox(
              height: 52,
              child: TextButton(
                onPressed: state.canDelete ? _delete : null,
                style: TextButton.styleFrom(foregroundColor: AppColors.warning),
                child: const Text('完全に削除する'),
              ),
            ),
            if (!state.canDelete)
              Padding(
                padding: const EdgeInsets.fromLTRB(AppSpace.l, 0, AppSpace.l, AppSpace.l),
                child: Text('${state.usage}があるため、完全には削除できません',
                    textAlign: TextAlign.center, style: AppText.caption),
              ),
          ],
        ],
      ),
    );
  }
}
