// 💡 シフト表の画像から、シフトをまとめて登録する画面（View。Phase 5-4c）。
//   流れ: 画像を選ぶ → 年月・勤務先を指定 → 読み取る（この端末の中／Gemini）
//        → 候補を確認・修正 → 選んだものだけ登録（すぐ「元に戻す」もできる）
//   状態と操作は ShiftImageImportViewModel。ここは出すだけ（画像の選択・入力欄・シートは画面の仕事）。
// ⚠️ 読み取りに失敗・途中終了・形式違いのときは1件も登録しない。
//   閉じたときも既存のシフトは変わらない（登録ボタンを押すまで何も保存しない）。
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../../widgets/app_sheet.dart';
import '../../../../widgets/gemini_settings_sheet.dart';
import '../view_models/shift_form_view_model.dart' show ClockTime;
import '../view_models/shift_image_import_view_model.dart';

class ShiftImageImportScreen extends ConsumerStatefulWidget {
  const ShiftImageImportScreen({super.key, this.initialMonth});

  /// 最初に選ぶ年月（カレンダーで選んだ日など。null＝今月）
  final DateTime? initialMonth;

  @override
  ConsumerState<ShiftImageImportScreen> createState() => _ShiftImageImportScreenState();
}

class _ShiftImageImportScreenState extends ConsumerState<ShiftImageImportScreen> {
  final _person = TextEditingController();
  final _bulkBreak = TextEditingController();

  // 💡 鍵は最初の年月だけ（日は落とす）。閉じたら入力も読み取りの結果も捨てる（autoDispose。開き直すと最初から）
  late final _provider = shiftImageImportViewModelProvider(
      widget.initialMonth == null ? null : DateTime(widget.initialMonth!.year, widget.initialMonth!.month));

  ShiftImageImportViewModel get _vm => ref.read(_provider.notifier);

  @override
  void dispose() {
    _person.dispose();
    _bulkBreak.dispose();
    super.dispose();
  }

  Future<void> _pick() async {
    final r = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['jpg', 'jpeg', 'png', 'webp'],
      withData: true,
    );
    if (r == null || r.files.isEmpty || !mounted) return;
    final f = r.files.single;
    _vm.setImage(name: f.name, size: f.size, bytes: f.bytes);
  }

  Future<void> _openGeminiSettings() async {
    await showGeminiSettingsSheet(context);
    if (mounted) await _vm.refreshKey();
  }

  void _register() {
    final out = _vm.register();
    if (out == null) return;
    final messenger = ScaffoldMessenger.of(context);
    Navigator.pop(context);
    messenger.showSnackBar(SnackBar(
      content: Text('${out.added}件のシフトを登録しました'
          '${out.dupSkipped > 0 ? '（重複${out.dupSkipped}件は外しました）' : ''}'),
      duration: const Duration(seconds: 8),
      action: SnackBarAction(
        label: '元に戻す',
        onPressed: () {
          final n = out.undo();
          messenger.showSnackBar(SnackBar(content: Text('$n件の登録を取り消しました')));
        },
      ),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(_provider);
    // 前に使った名前は、欄が空のときだけ入れる（読み込みは開いた後に終わる）
    ref.listen(_provider.select((s) => s.personName), (_, name) {
      if (name != null && _person.text.isEmpty) _person.text = name;
    });
    return Scaffold(
      appBar: AppBar(
        title: const Text('画像からシフト追加'),
        actions: [
          IconButton(
            tooltip: 'Geminiの設定',
            icon: const Icon(Icons.key),
            onPressed: _openGeminiSettings,
          ),
        ],
      ),
      body: s.candidates == null ? _inputView(s) : _reviewView(s),
    );
  }

  // ───── 読み取り前 ─────
  Widget _inputView(ShiftImageImportState s) {
    final image = s.image;
    final error = s.command.error;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text(
          'シフトアプリ（ジョブカンなど）の「確定シフト」のカレンダー画面をスクリーンショットして選んでください。'
          '画像はこの端末の中で読み取り、どこにも送りません。',
          style: TextStyle(fontSize: 12, color: Colors.black54),
        ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          onPressed: s.reading ? null : _pick,
          icon: const Icon(Icons.image_outlined),
          label: Text(image == null ? 'シフト表の画像を選ぶ' : '画像を選び直す'),
        ),
        if (image != null) ...[
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 260),
              child: Image.memory(image.bytes, fit: BoxFit.contain),
            ),
          ),
          Text('${image.name}（${(image.bytes.length / 1024).round()}KB）',
              style: const TextStyle(fontSize: 12, color: Colors.black54)),
        ],
        const SizedBox(height: 16),
        DropdownButtonFormField<DateTime>(
          key: ValueKey(s.month),
          initialValue: s.month,
          decoration: const InputDecoration(labelText: 'シフトの年月', border: OutlineInputBorder()),
          items: [
            for (final m in s.monthChoices)
              DropdownMenuItem(value: m, child: Text(DateFormat('yyyy年M月').format(m))),
          ],
          onChanged: (v) {
            if (v != null) _vm.setMonth(v);
          },
        ),
        const SizedBox(height: 12),
        if (s.workplaces.isEmpty)
          const Text('先に 設定→勤務先の管理 で勤務先を登録してください（時給などはそこから使います）',
              style: TextStyle(color: Colors.red))
        else
          DropdownButtonFormField<String>(
            initialValue: s.workplaceId,
            decoration: const InputDecoration(labelText: '勤務先', border: OutlineInputBorder()),
            items: [
              for (final w in s.workplaces) DropdownMenuItem(value: w.id, child: Text(w.name)),
            ],
            onChanged: _vm.setWorkplace,
          ),
        if (error != null) ...[
          const SizedBox(height: 12),
          Text(error, style: const TextStyle(color: Colors.red)),
        ],
        const SizedBox(height: 16),
        // 💡 おすすめ：端末の中で読む（無料・画像を送らない）。カレンダー形式の画面向け
        FilledButton.icon(
          onPressed: s.readyOnDevice ? _vm.readOnDevice : null,
          icon: s.reading
              ? const SizedBox(
                  width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(Icons.document_scanner_outlined),
          label: Text(s.reading ? '読み取り中…（初回は部品の読み込みで少しかかります）' : 'この端末で読み取る（無料・送信なし）'),
        ),
        if (!s.canReadOnDevice)
          const Padding(
            padding: EdgeInsets.only(top: 4),
            child: Text('この端末では使えません（Web版で使ってください）',
                style: TextStyle(fontSize: 12, color: Colors.black54)),
          ),
        const SizedBox(height: 16),
        // 表の形がばらばらなときだけ使う（AIへ画像を送る）
        ExpansionTile(
          tilePadding: EdgeInsets.zero,
          title: const Text('表の形の画像をAI（Gemini）で読む', style: TextStyle(fontSize: 14)),
          subtitle: const Text('自分のAPIキーが必要。画像をGoogleへ送ります', style: TextStyle(fontSize: 12)),
          children: [
            if (!s.hasGeminiKey)
              Card(
                color: Colors.amber[50],
                child: ListTile(
                  leading: const Icon(Icons.key, color: Colors.orange),
                  title: const Text('GeminiのAPIキーが必要です'),
                  subtitle: const Text('Google AI Studio で発行したキーを入れてください'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: _openGeminiSettings,
                ),
              ),
            const SizedBox(height: 8),
            TextField(
              controller: _person,
              decoration: const InputDecoration(
                labelText: '表の中の自分の名前',
                helperText: '他の人のシフトと取り違えないための目印です',
                border: OutlineInputBorder(),
              ),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.blueGrey[50],
                borderRadius: BorderRadius.circular(8),
              ),
              child: const Text(
                '「AIで読み取る」を押すと、この画像と、名前・年月を Google（Gemini API）へ送ります。'
                '家計のデータやメールは送りません。\n'
                '・無料枠では、送った画像がGoogleのサービス改善に使われることがあります\n'
                '・他の人の名前が写っているときは、自分の行の周りだけ切り出してから選ぶと安心です',
                style: TextStyle(fontSize: 12),
              ),
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: s.readyWithGemini(_person.text) ? () => _vm.readWithGemini(_person.text) : null,
              icon: const Icon(Icons.auto_awesome),
              label: const Text('AIで読み取る'),
            ),
          ],
        ),
      ],
    );
  }

  // ───── 確認・修正 ─────
  Widget _reviewView(ShiftImageImportState s) {
    final candidates = s.candidates!;
    final review = s.review!;
    final person = _person.text.trim();
    return Column(
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
            children: [
              Text(
                  [
                    DateFormat('yyyy年M月').format(s.month),
                    s.workplaceName,
                    if (person.isNotEmpty) person,
                  ].join(' ・ '),
                  style: const TextStyle(fontWeight: FontWeight.bold)),
              const SizedBox(height: 4),
              const Text('画像と見比べて、違うところは直してください。チェックしたものだけ登録します。',
                  style: TextStyle(fontSize: 12, color: Colors.black54)),
              if (s.totalMatched == true) ...[
                const SizedBox(height: 8),
                const _Notice(color: Colors.green, lines: ['画面の「シフト合計時間」と、読み取った合計が一致しました']),
              ],
              if (s.warnings.isNotEmpty) ...[
                const SizedBox(height: 8),
                _Notice(
                  color: Colors.orange,
                  lines: ['読み取りで気になった点', ...s.warnings.map((e) => '・$e')],
                ),
              ],
              if (review.noWage) ...[
                const SizedBox(height: 8),
                const _Notice(color: Colors.red, lines: [
                  'この勤務先に時給が設定されていません。',
                  '設定→勤務先の管理 で時給を入れてから登録してください（給料の見込みが0円になるため）。',
                ]),
              ],
              if (s.image != null)
                ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  title: const Text('元の画像を見る', style: TextStyle(fontSize: 14)),
                  children: [
                    InteractiveViewer(
                      maxScale: 5,
                      child: Image.memory(s.image!.bytes, fit: BoxFit.contain),
                    ),
                  ],
                ),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  TextButton(onPressed: _vm.selectAll, child: const Text('すべて選ぶ')),
                  TextButton(onPressed: _vm.clearSelection, child: const Text('選択を外す')),
                  if (candidates.any((c) => c.needsBreak))
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text('空欄の休憩を', style: TextStyle(fontSize: 13)),
                        SizedBox(
                          width: 56,
                          child: TextField(
                            controller: _bulkBreak,
                            keyboardType: TextInputType.number,
                            textAlign: TextAlign.center,
                            decoration: const InputDecoration(isDense: true, suffixText: '分'),
                          ),
                        ),
                        TextButton(
                          onPressed: () => _vm.fillMissingBreaks(_bulkBreak.text),
                          child: const Text('にする'),
                        ),
                      ],
                    ),
                ],
              ),
              if (candidates.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(24),
                  child: Text('登録できるシフトが見つかりませんでした。名前・年月・画像を確認してください。',
                      textAlign: TextAlign.center),
                ),
              for (var i = 0; i < candidates.length; i++)
                _CandidateTile(
                  c: candidates[i],
                  onToggle: (v) => _vm.toggle(i, v),
                  onEdit: (date, start, end, breakText) =>
                      _vm.editCandidate(i, date: date, start: start, end: end, breakText: breakText),
                ),
            ],
          ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (review.missingBreak > 0)
                  Text('休憩が空欄のシフトが${review.missingBreak}件あります。入れてから登録してください',
                      style: const TextStyle(fontSize: 12, color: Colors.red)),
                Row(
                  children: [
                    TextButton(
                      onPressed: _vm.backToInput,
                      child: const Text('読み取りに戻る'),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: FilledButton(
                        onPressed: review.blocked ? null : _register,
                        child: Text('選んだ${review.chosen}件を登録'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _Notice extends StatelessWidget {
  const _Notice({required this.color, required this.lines});
  final MaterialColor color;
  final List<String> lines;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: color[50],
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final l in lines)
            Text(l, style: TextStyle(fontSize: 12, color: color[900])),
        ],
      ),
    );
  }
}

typedef _EditCandidate = void Function(DateTime date, ClockTime start, ClockTime end, String breakText);

class _CandidateTile extends StatelessWidget {
  const _CandidateTile({required this.c, required this.onToggle, required this.onEdit});
  final CandidateRow c;
  final ValueChanged<bool> onToggle;
  final _EditCandidate onEdit;

  static final _md = DateFormat('M/d(E)', 'ja_JP');
  static final _hm = DateFormat('H:mm');

  @override
  Widget build(BuildContext context) {
    final endText = '${c.overnight ? '翌' : ''}${_hm.format(c.end)}';
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 4),
      child: InkWell(
        onTap: () => _edit(context),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(4, 6, 12, 6),
          child: Row(
            children: [
              Checkbox(value: c.selected, onChanged: (v) => onToggle(v ?? false)),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('${_md.format(c.date)}  ${_hm.format(c.start)}〜$endText',
                        style: const TextStyle(fontWeight: FontWeight.bold)),
                    Text(
                      c.needsBreak ? '休憩: 未入力（タップして入れる）' : '休憩: ${c.breakMinutes}分',
                      style: TextStyle(
                          fontSize: 12, color: c.needsBreak ? Colors.red : Colors.black54),
                    ),
                    Wrap(
                      spacing: 4,
                      runSpacing: 2,
                      children: [
                        if (c.duplicate) const _Tag('登録済みと重複', Colors.grey),
                        if (c.overlapWith != null) _Tag('${c.overlapWith}と時間が重なる', Colors.orange),
                        if (c.uncertain) const _Tag('要確認', Colors.orange),
                        if (c.note.isNotEmpty) _Tag(c.note, Colors.blueGrey),
                      ],
                    ),
                  ],
                ),
              ),
              const Icon(Icons.edit, size: 18, color: Colors.black38),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _edit(BuildContext context) async {
    var start = TimeOfDay.fromDateTime(c.start);
    var end = TimeOfDay.fromDateTime(c.end);
    var date = c.date;
    final breakCtrl = TextEditingController(text: c.breakMinutes?.toString() ?? '');
    final ok = await showAppSheet<bool>(
      context,
      (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) => Padding(
          padding: EdgeInsets.fromLTRB(16, 16, 16, 16 + MediaQuery.of(ctx).viewInsets.bottom),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text('シフトを直す',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
              ListTile(
                title: const Text('日付'),
                trailing: Text(DateFormat('M/d(E)', 'ja_JP').format(date)),
                onTap: () async {
                  final d = await showDatePicker(
                    context: ctx,
                    initialDate: date,
                    firstDate: DateTime(date.year, date.month, 1),
                    lastDate: DateTime(date.year, date.month + 1, 0),
                  );
                  if (d != null) setSheet(() => date = d);
                },
              ),
              ListTile(
                title: const Text('開始'),
                trailing: Text(start.format(ctx)),
                onTap: () async {
                  final t = await showTimePicker(context: ctx, initialTime: start);
                  if (t != null) setSheet(() => start = t);
                },
              ),
              ListTile(
                title: const Text('終了'),
                subtitle: const Text('開始より前なら翌日として扱います', style: TextStyle(fontSize: 12)),
                trailing: Text(end.format(ctx)),
                onTap: () async {
                  final t = await showTimePicker(context: ctx, initialTime: end);
                  if (t != null) setSheet(() => end = t);
                },
              ),
              TextField(
                controller: breakCtrl,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: '休憩（分）', border: OutlineInputBorder()),
              ),
              const SizedBox(height: 12),
              FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('反映')),
            ],
          ),
        ),
      ),
    );
    if (ok == true) {
      onEdit(
        date,
        (hour: start.hour, minute: start.minute),
        (hour: end.hour, minute: end.minute),
        breakCtrl.text,
      );
    }
    // 💡 入力欄はここで片付けない（シートが閉じる動きの途中で使えなくなる）。画面から外れれば一緒に消える
  }
}

class _Tag extends StatelessWidget {
  const _Tag(this.text, this.color);
  final String text;
  final MaterialColor color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        color: color[50],
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(text, style: TextStyle(fontSize: 12, color: color[800])),
    );
  }
}
