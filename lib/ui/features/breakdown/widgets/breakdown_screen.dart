import 'package:flutter/material.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../card_styles.dart' show expenseColorValueOf;
import '../../../../widgets/app_sheet.dart';
import '../../../../money_format.dart';
import '../../../tokens.dart';
import '../view_models/breakdown_view_model.dart';

// 月ごとの内訳を円グラフ＋凡例で表示する画面。収入・支出で共用。ViewModel: breakdown_view_model.dart
// 💡 以前は AppState を受け取る関数を引数に持っていた（画面の外で計算を組み立てていた）。収入か支出かだけを受け取る形にした
class BreakdownScreen extends ConsumerStatefulWidget {
  final BreakdownKind kind;

  const BreakdownScreen({super.key, required this.kind});

  @override
  ConsumerState<BreakdownScreen> createState() => _BreakdownScreenState();
}

class _BreakdownScreenState extends ConsumerState<BreakdownScreen> {
  int? _touchedIndex;

  bool get _isIncome => widget.kind == BreakdownKind.income;
  String get _title => _isIncome ? '月ごとの収入' : '月ごとの支出';
  String get _totalLabel => _isIncome ? '給料見込み合計' : '支出合計'; // 例: 「収入合計」「支出合計」
  Color get _accent => _isIncome ? Colors.green : Colors.red;
  String get _centerLabel => _isIncome ? '年収' : '年間支出'; // 円グラフ中央のラベル

  BreakdownViewModel get _vm => ref.read(breakdownViewModelProvider(widget.kind).notifier);

  void _shiftMonth(int delta) {
    _vm.shiftMonth(delta);
    setState(() => _touchedIndex = null);
  }

  Color _colorOf(BreakdownRow e) => Color(e.colorValue ?? expenseColorValueOf(e.expenseKind!, e.label));

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(breakdownViewModelProvider(widget.kind));
    final items = state.rows;
    final total = state.total;
    final month = state.month;

    return Scaffold(
      appBar: AppBar(title: Text(_title)),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          // 月セレクタ
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              IconButton(
                  onPressed: () => _shiftMonth(-1), icon: const Icon(Icons.chevron_left)),
              Text('${month.year}年${month.month}月',
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
              IconButton(
                  onPressed: () => _shiftMonth(1), icon: const Icon(Icons.chevron_right)),
            ],
          ),
          const SizedBox(height: 8),
          // 合計
          Center(
            child: Column(
              children: [
                Text(_totalLabel,
                    style: const TextStyle(fontSize: 13, color: AppColors.subtle)),
                Text(yen(total),
                    style: TextStyle(
                        fontSize: 30,
                        fontWeight: FontWeight.bold,
                        color: _accent)),
              ],
            ),
          ),
          // 追加情報（収入: 総労働時間・給料見込み・実給料）
          if (state.income != null) ...[
            const SizedBox(height: 12),
            _IncomeSummaryCard(summary: state.income!, month: month, onEdit: _vm.setActualSalary),
          ],
          const SizedBox(height: 16),
          if (items.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 60),
              child: Center(
                  child: Text('この月のデータはありません',
                      style: TextStyle(color: AppColors.subtle))),
            )
          else ...[
            // 円グラフ（中央に年収/年支出を表示）
            SizedBox(
              height: 240,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  PieChart(
                    PieChartData(
                      sectionsSpace: 2,
                      centerSpaceRadius: 72,
                      pieTouchData: PieTouchData(
                        touchCallback: (event, response) {
                          setState(() {
                            _touchedIndex =
                                response?.touchedSection?.touchedSectionIndex;
                          });
                        },
                      ),
                      sections: [
                        for (var i = 0; i < items.length; i++)
                          _section(items[i], total, i == _touchedIndex),
                      ],
                    ),
                  ),
                  // 中央のドーナツ穴に年間値を表示
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(_centerLabel,
                          style: const TextStyle(fontSize: 12, color: AppColors.subtle)),
                      const SizedBox(height: 2),
                      Text(yen(state.yearValue),
                          style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.bold,
                              color: _accent)),
                      Text('${month.year}年', style: const TextStyle(fontSize: 12, color: AppColors.subtle)),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            // 凡例（金額・割合）。タップで個々の明細を表示。
            // 💡 収入・支出のどちらも明細を出す
            const Padding(
                padding: EdgeInsets.only(left: 4, bottom: 4),
                child: Text('項目をタップで明細',
                    style: TextStyle(fontSize: 12, color: AppColors.subtle)),
              ),
            ...items.map((e) {
              final pct = total > 0 ? (e.amount / total * 100) : 0;
              return InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: () => _showDetail(month, e),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
                  child: Row(
                    children: [
                      Container(
                          width: 14,
                          height: 14,
                          decoration: BoxDecoration(
                              color: _colorOf(e), shape: BoxShape.circle)),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Builder(builder: (_) {
                          // 凡例の下の補足（収入: 勤務先のその月の勤務時間）
                          final h = e.workHours ?? 0;
                          final sub = h > 0 ? '勤務 ${h.toStringAsFixed(1)}h' : null;
                          if (sub == null) return Text(e.label);
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(e.label),
                              Text(sub, style: const TextStyle(fontSize: 12, color: AppColors.subtle)),
                            ],
                          );
                        }),
                      ),
                      Text(yen(e.amount),
                          style: const TextStyle(fontWeight: FontWeight.bold)),
                      const SizedBox(width: 8),
                      SizedBox(
                        width: 40,
                        child: Text('${pct.toStringAsFixed(0)}%',
                            textAlign: TextAlign.right,
                            style: const TextStyle(fontSize: 12, color: AppColors.subtle)),
                      ),
                      const Icon(Icons.chevron_right, size: 18, color: Colors.grey),
                    ],
                  ),
                ),
              );
            }),
          ],
        ],
      ),
    );
  }

  // カテゴリをタップ → 個々の明細をボトムシートで表示
  void _showDetail(DateTime month, BreakdownRow e) {
    final rows = _vm.detailsOf(e.label);
    showAppSheet(context, dragHandle: true, (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Row(
                children: [
                  Container(
                      width: 14,
                      height: 14,
                      decoration:
                          BoxDecoration(color: _colorOf(e), shape: BoxShape.circle)),
                  const SizedBox(width: 10),
                  Text('${e.label}（${month.month}月）',
                      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                  const Spacer(),
                  Text(yen(e.amount),
                      style: TextStyle(
                          fontSize: 16, fontWeight: FontWeight.bold, color: _accent)),
                ],
              ),
            ),
            // 💡 カードの中で分割払いがどれくらいを占めるか（1段下の内訳）。
            //   分割は独立した引き落としではなくカードの請求に含まれるため、
            //   カテゴリを分けずにここで割合を見せる。
            if (e.installmentPart != null && e.amount > 0)
              Builder(builder: (_) {
                final part = e.installmentPart!;
                final pct = (part * 100 / e.amount).round();
                return Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text('うち分割払い（$pct%）',
                            style: TextStyle(
                                fontSize: 12, color: Colors.deepOrange[700])),
                      ),
                      Text(yen(part),
                          style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                              color: Colors.deepOrange[700])),
                    ],
                  ),
                );
              }),
            const Divider(height: 1),
            Flexible(
              child: rows.isEmpty
                  ? const Padding(
                      padding: EdgeInsets.all(24),
                      child: Text('明細はありません', style: TextStyle(color: AppColors.subtle)))
                  : ListView.separated(
                      shrinkWrap: true,
                      itemCount: rows.length,
                      separatorBuilder: (_, _) => const Divider(height: 1),
                      itemBuilder: (context, i) {
                        final r = rows[i];
                        return ListTile(
                          dense: true,
                          title: Text(r.title),
                          subtitle: r.subtitle.isNotEmpty ? Text(r.subtitle) : null,
                          trailing: Text(yen(r.amount),
                              style: const TextStyle(fontWeight: FontWeight.bold)),
                        );
                      },
                    ),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  PieChartSectionData _section(BreakdownRow item, int total, bool touched) {
    final pct = total > 0 ? item.amount / total * 100 : 0;
    return PieChartSectionData(
      value: item.amount.toDouble(),
      color: _colorOf(item),
      title: pct >= 6 ? '${pct.toStringAsFixed(0)}%' : '',
      radius: touched ? 70 : 60,
      titleStyle: const TextStyle(
          fontSize: 12, fontWeight: FontWeight.bold, color: Colors.white),
    );
  }
}

// 💡 収入の月の補足: 総労働時間・給料見込み・実給料（勤務先ごとにタップで実給料を入力）。以前は収入の画面にあった
class _IncomeSummaryCard extends StatelessWidget {
  const _IncomeSummaryCard({required this.summary, required this.month, required this.onEdit});

  final IncomeSummary summary;
  final DateTime month;
  final void Function(String workplaceKey, int amount) onEdit;

  Future<void> _edit(BuildContext context, WorkplaceIncome w) async {
    final controller = TextEditingController(text: (w.actual ?? w.estimated).toString());
    final v = await showDialog<int>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('${w.name} の実給料（${month.month}月） を編集'),
        content: TextField(
          controller: controller,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(labelText: '金額(円)'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('キャンセル')),
          ElevatedButton(
            onPressed: () => Navigator.pop(context, int.tryParse(controller.text) ?? 0),
            child: const Text('保存'),
          )
        ],
      ),
    );
    if (v != null) onEdit(w.key, v);
  }

  @override
  Widget build(BuildContext context) {
    Widget headerRow(String label, String value, Color color) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 4),
          child: Row(
            children: [
              Expanded(child: Text(label, style: const TextStyle(color: Colors.black54))),
              Text(value, style: TextStyle(fontWeight: FontWeight.bold, color: color)),
            ],
          ),
        );

    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            headerRow('総労働時間', '${summary.totalHours.toStringAsFixed(1)} h', Colors.black87),
            const Divider(height: 8),
            headerRow('給料見込み（合計）', '¥${yenNum(summary.totalEstimated)}', Colors.green),
            const Divider(height: 8),
            headerRow('実給料（合計）', summary.anyActual ? '¥${yenNum(summary.totalActual)}' : '未入力',
                summary.anyActual ? Colors.blue : Colors.grey),
            const Divider(height: 12),
            const Padding(
              padding: EdgeInsets.only(left: 4, bottom: 4),
              child: Text('バイト別（タップで実給料を入力）', style: TextStyle(fontSize: 12, color: Colors.grey)),
            ),
            // 勤務先ごとに見込み・実給料を入力
            ...summary.workplaces.map((w) => InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: () => _edit(context, w),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
                    child: Row(
                      children: [
                        Container(
                            width: 12,
                            height: 12,
                            decoration: BoxDecoration(color: Color(w.colorValue), shape: BoxShape.circle)),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(w.name, style: const TextStyle(fontSize: 13)),
                              Text('勤務 ${w.hours.toStringAsFixed(1)}h ・ 見込み ¥${yenNum(w.estimated)}',
                                  style: const TextStyle(fontSize: 12, color: Colors.grey)),
                            ],
                          ),
                        ),
                        Text(
                          w.actual != null ? '実 ¥${yenNum(w.actual!)}' : '実給料 未入力',
                          style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.bold,
                              color: w.actual != null ? Colors.blue : Colors.grey),
                        ),
                        const Icon(Icons.edit, size: 16, color: Colors.grey),
                      ],
                    ),
                  ),
                )),
          ],
        ),
      ),
    );
  }
}
