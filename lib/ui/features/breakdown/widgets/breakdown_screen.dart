import 'package:flutter/material.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../card_styles.dart' show expenseColorValueOf;
import '../../../../widgets/app_sheet.dart';
import '../../../../widgets/edit_check.dart';
import '../../../../domain/rules/date_keys.dart';
import '../../../../domain/rules/value_limits.dart';
import '../../../../money_format.dart';
import '../../../components.dart';
import '../../../form_parts.dart';
import '../../../number_dialog.dart';
import '../../../tokens.dart';
import '../view_models/breakdown_view_model.dart';

// 月ごとの内訳を円グラフ＋一覧で表示する画面。収入・支出で共用。ViewModel: breakdown_view_model.dart
// 💡 以前は AppState を受け取る関数を引数に持っていた（画面の外で計算を組み立てていた）。収入か支出かだけを受け取る形にした
//   円の中央はその月の合計（⚠️ 以前は年の合計を出していて、円の分け方と合わず紛らわしかった）。
//   額と割合は一覧の文字で読める（円の中に文字を重ねない）
class BreakdownScreen extends ConsumerStatefulWidget {
  final BreakdownKind kind;

  const BreakdownScreen({super.key, required this.kind});

  @override
  ConsumerState<BreakdownScreen> createState() => _BreakdownScreenState();
}

class _BreakdownScreenState extends ConsumerState<BreakdownScreen> {
  int? _touchedIndex;

  bool get _isIncome => widget.kind == BreakdownKind.income;
  Color get _accent => _isIncome ? AppColors.income : AppColors.expense;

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
      appBar: AppBar(title: Text(_isIncome ? '月ごとの収入' : '月ごとの支出')),
      body: PageList(
        children: [
          MonthStepper(
            label: '${month.year}年${month.month}月',
            onBackdrop: true,
            onPrevious: () => _shiftMonth(-1),
            onNext: () => _shiftMonth(1),
          ),
          if (items.isEmpty)
            const EmptyState(icon: Icons.pie_chart_outline, message: 'この月のデータはありません')
          else
            Card(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(AppSpace.l, AppSpace.l, AppSpace.l, AppSpace.s),
                child: Column(
                  children: [
                    _chart(items, total),
                    const SizedBox(height: AppSpace.m),
                    // 額と割合。タップで個々の明細を表示（収入・支出のどちらも）
                    for (final (i, e) in items.indexed) ...[
                      if (i > 0) const Divider(),
                      ItemRow(
                        leading: ColorDot(_colorOf(e).toARGB32()),
                        title: e.label,
                        // 収入: 勤務先のその月の勤務時間
                        caption: (e.workHours ?? 0) > 0 ? '勤務 ${e.workHours!.toStringAsFixed(1)}h' : null,
                        trailing: Text(yen(e.amount), style: AppText.amount),
                        trailingCaption: total > 0 ? '${(e.amount / total * 100).toStringAsFixed(0)}%' : null,
                        action: const Icon(Icons.chevron_right, color: AppColors.subtle),
                        onTap: () => _showDetail(month, e),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          // 追加情報（収入: 総労働時間・給料見込み・実給料）
          if (state.income != null) _IncomeSummaryCard(summary: state.income!, month: month, onEdit: _vm.setActualSalary),
          Card(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: AppSpace.l, vertical: AppSpace.s),
              child: AmountRow(
                label: _isIncome ? '${month.year}年の年収' : '${month.year}年の年間支出',
                caption: _isIncome ? '給料の見込みの合計' : '利用した月で数えた支出の合計',
                amount: state.yearValue,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _chart(List<BreakdownRow> items, int total) => SizedBox(
        height: 208,
        child: Stack(
          alignment: Alignment.center,
          children: [
            PieChart(
              PieChartData(
                sectionsSpace: 2,
                centerSpaceRadius: 72,
                startDegreeOffset: -90, // 真上から時計回りに、大きい順
                pieTouchData: PieTouchData(
                  touchCallback: (event, response) =>
                      setState(() => _touchedIndex = response?.touchedSection?.touchedSectionIndex),
                ),
                sections: [
                  for (final (i, e) in items.indexed)
                    PieChartSectionData(
                      value: e.amount.toDouble(),
                      color: _colorOf(e),
                      showTitle: false,
                      radius: i == _touchedIndex ? 32 : 26,
                    ),
                ],
              ),
            ),
            SizedBox(
              width: 132,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(_isIncome ? '給料見込み合計' : '支出合計', style: AppText.caption),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(yen(total), style: AppText.amountLarge.copyWith(color: _accent)),
                  ),
                ],
              ),
            ),
          ],
        ),
      );

  // 項目をタップ → 個々の明細をシートで表示
  void _showDetail(DateTime month, BreakdownRow e) {
    final rows = _vm.detailsOf(e.label);
    // 💡 カードの中で分割払いがどれくらいを占めるか（1段下の内訳）。
    //   分割は独立した引き落としではなくカードの請求に含まれるため、
    //   カテゴリを分けずにここで割合を見せる。
    final part = e.amount > 0 ? e.installmentPart : null;
    showAppSheet<void>(
      context,
      (context) => SheetBody(
        title: '${e.label}（${month.month}月）',
        trailing: Text(yen(e.amount), style: AppText.amountLarge.copyWith(color: _accent)),
        children: [
          if (part != null) DetailRow('うち分割払い（${(part * 100 / e.amount).round()}%）', yen(part), alignEnd: true),
          if (rows.isEmpty)
            const EmptyState(icon: Icons.receipt_long_outlined, message: '明細はありません')
          else
            for (final (i, r) in rows.indexed) ...[
              if (i > 0 || part != null) const Divider(),
              ItemRow(
                title: r.title,
                caption: r.subtitle.isEmpty ? null : r.subtitle,
                trailing: Text(yen(r.amount), style: AppText.bodyBold),
              ),
            ],
        ],
      ),
    );
  }
}

// 💡 収入の月の補足: 総労働時間・給料見込み・実給料（勤務先ごとにタップで実給料を入力）。以前は収入の画面にあった
class _IncomeSummaryCard extends ConsumerWidget {
  const _IncomeSummaryCard({required this.summary, required this.month, required this.onEdit});

  final IncomeSummary summary;
  final DateTime month;
  final void Function(String workplaceKey, int amount) onEdit;

  void _edit(BuildContext context, WidgetRef ref, WorkplaceIncome w) => showNumberDialog(
        context,
        title: '${w.name} の実給料（${month.month}月）',
        initial: '${w.actual ?? w.estimated}',
        decoration: yenInput('金額'),
        action: '保存',
        check: EditCheck.value(ref, (d) => d.actualSalariesByWp['${monthKey(month)}|${w.key}']),
        submit: (text) {
          final r = readYenInput(text, label: '実給料', empty: 0);
          if (r.value case final v?) onEdit(w.key, v);
          return r.problem;
        },
      );

  @override
  Widget build(BuildContext context, WidgetRef ref) => SectionCard(
        title: '見込みと実給料',
        subtitle: '勤務先をタップすると、振り込まれた額を入れられます',
        child: Column(
          children: [
            DetailRow('総労働時間', '${summary.totalHours.toStringAsFixed(1)} h', alignEnd: true),
            DetailRow('給料見込み（合計）', yen(summary.totalEstimated), alignEnd: true),
            DetailRow('実給料（合計）', summary.anyActual ? yen(summary.totalActual) : '未入力', alignEnd: true),
            // 勤務先ごとに見込み・実給料を入力
            for (final w in summary.workplaces) ...[
              const Divider(),
              ItemRow(
                leading: ColorDot(w.colorValue),
                title: w.name,
                caption: '勤務 ${w.hours.toStringAsFixed(1)}h ・ 見込み ${yen(w.estimated)}',
                trailing: Text(
                  w.actual != null ? '実 ${yen(w.actual!)}' : '実給料 未入力',
                  style: w.actual != null ? AppText.bodyBold : AppText.caption,
                ),
                action: const Icon(Icons.edit_outlined, size: 20, color: AppColors.subtle),
                onTap: () => _edit(context, ref, w),
              ),
            ],
          ],
        ),
      );
}
