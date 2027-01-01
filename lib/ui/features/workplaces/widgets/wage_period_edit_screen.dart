import 'package:flutter/material.dart';
import '../../../../domain/models/workplace.dart';
import '../../../../domain/rules/value_limits.dart';
import '../../../../money_format.dart';
import '../../../number_dialog.dart';
import '../../../notice.dart';
import '../../../tokens.dart';
import '../../../components.dart';
import '../../../form_parts.dart';

// 給料情報（1区間）の詳細編集。参考画像3準拠。
// 期間（締日基準・読み取り）／時給／交通費／休日・深夜・残業手当（なし or 倍率）。
class WagePeriodEditScreen extends StatefulWidget {
  final WagePeriod period;
  final String periodLabel; // 表示用の期間ラベル（締日基準で算出済み）
  const WagePeriodEditScreen(
      {super.key, required this.period, required this.periodLabel});

  @override
  State<WagePeriodEditScreen> createState() => _WagePeriodEditScreenState();
}

class _WagePeriodEditScreenState extends State<WagePeriodEditScreen> {
  late TextEditingController _wageCtrl;
  late int _transportPerDay;
  late int _transportMonthlyCap;
  late double _holiday;
  late double _night;
  late double _overtime;

  @override
  void initState() {
    super.initState();
    _wageCtrl = TextEditingController(text: widget.period.hourlyWage.toString());
    _transportPerDay = widget.period.transportPerDay;
    _transportMonthlyCap = widget.period.transportMonthlyCap;
    _holiday = widget.period.holidayMultiplier;
    _night = widget.period.nightMultiplier;
    _overtime = widget.period.overtimeMultiplier;
  }

  @override
  void dispose() {
    _wageCtrl.dispose();
    super.dispose();
  }

  String _multLabel(double m) => m > 1.0 ? '$m倍' : 'なし';

  // 金額（円）の編集ダイアログ。交通費・月上限で共用。
  void _editAmount(String title, int current, ValueChanged<int> onSave) => showNumberDialog(
        context,
        title: title,
        initial: '$current',
        decoration: const InputDecoration(suffixText: '円', labelText: '金額（0=なし）'),
        submit: (text) {
          final r = readYenInput(text, label: '金額', empty: 0);
          if (r.value case final v?) onSave(v);
          return r.problem;
        },
      );

  // 手当（倍率）の編集ダイアログ。なし=1.0、あり=任意倍率。
  Future<void> _editMultiplier(String title, double current, double presetOn,
      ValueChanged<double> onSave) async {
    bool enabled = current > 1.0;
    String? problem;
    final ctrl =
        TextEditingController(text: (current > 1.0 ? current : presetOn).toString());
    final v = await showDialog<double>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setLocal) => AlertDialog(
          title: Text(title),
          content: FormColumn(
            children: [
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('この手当をつける'),
                value: enabled,
                onChanged: (b) => setLocal(() => enabled = b),
              ),
              if (enabled)
                TextField(
                  controller: ctrl,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(
                      labelText: '割増倍率', suffixText: '倍', helperText: '例: 1.25', errorText: problem),
                ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('キャンセル')),
            FilledButton(
              onPressed: () {
                if (!enabled) {
                  Navigator.pop(context, 1.0);
                } else {
                  // ⚠️ 以前は読めない倍率を黙って例の値で保存し、上限も無かった
                  final r = readMultiplierInput(ctrl.text);
                  if (r.value case final m?) {
                    Navigator.pop(context, m);
                  } else {
                    setLocal(() => problem = r.problem);
                  }
                }
              },
              child: const Text('決定'),
            ),
          ],
        ),
      ),
    );
    if (v != null) onSave(v);
  }

  void _save() {
    // 💡 空欄は元の時給のまま。⚠️ 以前は「1,200」のように読めない入力も、黙って元の時給のままにしていた
    final wage = readYenInput(_wageCtrl.text, label: '時給', empty: widget.period.hourlyWage);
    if (wage.problem case final problem?) return showNotice(context, problem);
    final result = widget.period.copyWith(
      hourlyWage: wage.value,
      transportPerDay: _transportPerDay,
      transportMonthlyCap: _transportMonthlyCap,
      holidayMultiplier: _holiday,
      nightMultiplier: _night,
      overtimeMultiplier: _overtime,
    );
    Navigator.pop(context, result);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('時給と手当')),
      body: PageList(
        children: [
          // 期間（読み取り）
          PageNote('${widget.periodLabel}（締日で区切った期間）'),
          FormCard(children: [
            TextField(
              controller: _wageCtrl,
              keyboardType: TextInputType.number,
              decoration: yenInput('時給'),
            ),
          ]),
          CardGroup(
            title: '交通費と手当',
            indent: AppSpace.l,
            children: [
              _valueTile('交通費（一日）', null, _transportPerDay > 0 ? yen(_transportPerDay) : 'なし',
                  () => _editAmount('交通費（一日）', _transportPerDay, (v) => setState(() => _transportPerDay = v))),
              _valueTile('交通費の月上限', null, _transportMonthlyCap > 0 ? yen(_transportMonthlyCap) : 'なし',
                  () => _editAmount('交通費の月上限', _transportMonthlyCap, (v) => setState(() => _transportMonthlyCap = v))),
              _valueTile('休日給料', null, _multLabel(_holiday),
                  () => _editMultiplier('休日給料', _holiday, 1.35, (v) => setState(() => _holiday = v))),
              _valueTile('深夜給料', '22:00〜翌5:00', _multLabel(_night),
                  () => _editMultiplier('深夜給料（22:00〜翌5:00）', _night, 1.25, (v) => setState(() => _night = v))),
              _valueTile('残業手当', '1日8時間を超えたぶん', _multLabel(_overtime),
                  () => _editMultiplier('残業手当（1日8時間超）', _overtime, 1.25, (v) => setState(() => _overtime = v))),
            ],
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(AppSpace.m, AppSpace.l, AppSpace.m, AppSpace.s),
            // ⚠️ ここでは勤務先の画面に渡すだけ。家計データに入るのは、勤務先の「保存する」を押したとき
            child: WideButton('決定', onPressed: _save),
          ),
          const PageNote('勤務先の画面で「保存する」を押したあとに入れるシフトから使います。\n'
              'もう入れてあるシフトの時給は変わりません（カレンダーでシフトを開くと直せます）'),
        ],
      ),
    );
  }

  Widget _valueTile(String label, String? caption, String value, VoidCallback onTap) => ListTile(
        title: Text(label),
        subtitle: caption == null ? null : Text(caption),
        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
          Text(value, style: AppText.bodyBold),
          const SizedBox(width: AppSpace.xs),
          const Icon(Icons.chevron_right, color: AppColors.subtle),
        ]),
        onTap: onTap,
      );
}
