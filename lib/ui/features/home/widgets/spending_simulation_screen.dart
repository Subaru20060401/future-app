// 💡 「買ったらどうなるか」を試す画面（Phase 7e）。⚠️ 計算しない。どこにも記録しない（ViewModel に書く操作が無い）
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../domain/rules/value_limits.dart' show rateText;
import '../../../../money_format.dart';
import '../../../components.dart';
import '../../../theme.dart';
import '../../../tokens.dart';
import '../view_models/free_to_spend_view_model.dart';
import '../view_models/spending_simulation_view_model.dart';

const _weekdays = ['月', '火', '水', '木', '金', '土', '日'];
String _day(DateTime d) => '${d.month}月${d.day}日';
String _dayOfWeek(DateTime d) => '${_day(d)}（${_weekdays[d.weekday - 1]}）';

class SpendingSimulationScreen extends StatelessWidget {
  const SpendingSimulationScreen({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('買ったらどうなるか')),
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 640),
              child: ListView(
                keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                padding: const EdgeInsets.all(AppSpace.m),
                children: const [_InputCard(), _Result()],
              ),
            ),
          ),
        ),
      );
}

class _InputCard extends ConsumerWidget {
  const _InputCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(spendingSimulationProvider);
    final vm = ref.read(spendingSimulationProvider.notifier);
    return SectionCard(
      title: '試す支払い',
      icon: Icons.calculate_outlined,
      subtitle: '試すだけで、どこにも記録しません',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(labelText: '金額', suffixText: '円'),
            onChanged: vm.setAmount,
          ),
          InkWell(
            onTap: () async {
              final picked = await showDatePicker(
                context: context,
                initialDate: s.date,
                firstDate: s.firstDate,
                lastDate: s.lastDate,
              );
              if (picked != null && context.mounted) vm.setDate(picked);
            },
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: AppSpace.minTap, minWidth: double.infinity),
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                runAlignment: WrapAlignment.center,
                spacing: AppSpace.s,
                children: [
                  const Text('使う日', style: AppText.body),
                  Text('${_dayOfWeek(s.date)} ›', style: AppText.body.copyWith(fontWeight: FontWeight.w600)),
                ],
              ),
            ),
          ),
          const Text('払い方', style: AppText.caption),
          const SizedBox(height: AppSpace.xs),
          Wrap(spacing: AppSpace.s, runSpacing: AppSpace.xs, children: [
            for (final (way, label) in const [
              (PayWay.card, 'カード'),
              (PayWay.account, '口座からすぐ'),
              (PayWay.cash, '現金'),
            ])
              ChoiceChip(label: Text(label), selected: s.way == way, onSelected: (_) => vm.setWay(way)),
          ]),
          if (s.way == PayWay.account) const Text('デビットカード・振り込みなど、その日に口座から出るもの', style: AppText.caption),
          if (s.way == PayWay.card && s.cards.isNotEmpty) ...[
            const SizedBox(height: AppSpace.s),
            DropdownButtonFormField<String>(
              key: ValueKey(s.cards.length),
              initialValue: s.card,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'カード'),
              items: [for (final c in s.cards) DropdownMenuItem(value: c, child: Text(c, overflow: TextOverflow.ellipsis))],
              onChanged: (c) => c == null ? null : vm.setCard(c),
            ),
            DropdownButtonFormField<int>(
              initialValue: s.count,
              isExpanded: true,
              decoration: const InputDecoration(labelText: '支払い回数'),
              items: [
                for (final n in SpendingSimulationViewModel.counts)
                  DropdownMenuItem(value: n, child: Text(n == 1 ? '一括' : '$n回の分割')),
              ],
              onChanged: (n) => n == null ? null : vm.setCount(n),
            ),
            if (s.count > 1 && !s.cardIsFree)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('手数料なし', style: AppText.body),
                subtitle: const Text('お店の無金利の分割など', style: AppText.caption),
                value: s.interestFree,
                onChanged: vm.setInterestFree,
              ),
          ],
          if (s.problem case final p?) FormErrorLine(p),
        ],
      ),
    );
  }
}

class _Result extends ConsumerWidget {
  const _Result();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(spendingSimulationProvider);
    final cautions = ref.watch(freeToSpendProvider.select((f) => f.cautions));
    final r = s.impact;
    if (r == null) {
      return Padding(
        padding: const EdgeInsets.all(AppSpace.l),
        child: Text('金額を入れると、引き落としの日と、月末の残高がどう変わるかを出します。',
            style: AppText.caption.copyWith(color: BackdropColors.of(context).subtle), textAlign: TextAlign.center),
      );
    }
    return Semantics(
      liveRegion: true,
      container: true,
      explicitChildNodes: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Verdict(s.verdict!, r),
          for (final c in cautions) StatusBanner(kind: BannerKind.caution, message: c, detail: '下の見込みは参考にしてください'),
          if (s.way == PayWay.cash) ...[
            if (s.showWallet) _WalletCard(r.wallet!),
          ] else ...[
            _DrawsCard(r, s.count),
            _BalanceCard(r),
          ],
        ],
      ),
    );
  }
}

/// ひとことの結論
class _Verdict extends StatelessWidget {
  const _Verdict(this.verdict, this.r);

  final SpendingVerdict verdict;
  final SpendingImpact r;

  @override
  Widget build(BuildContext context) {
    final low = r.free.after.low;
    final was = r.shortfall.before;
    return switch (verdict) {
      SpendingVerdict.shortfall => StatusBanner(
          kind: BannerKind.error,
          message: '${_day(r.shortfall.after!.date)}に、残高が ${yen(-r.shortfall.after!.balance)} 足りなくなる見込みです',
          detail: was == null ? null : 'この支払いがなくても、${_day(was.date)}に ${yen(-was.balance)} 足りない見込みです',
        ),
      SpendingVerdict.belowReserve => StatusBanner(
          kind: BannerKind.caution,
          message: '残高は足りますが、${_day(low.date)}に確保しておきたい金額を ${yen(r.free.after.shortage)} 下回ります',
          detail: r.free.before.shortage > 0 ? 'この支払いがなくても、${yen(r.free.before.shortage)} 下回る見込みです' : null,
        ),
      SpendingVerdict.overWallet =>
        const StatusBanner(kind: BannerKind.caution, message: '財布の現金として記録している額より多い支払いです'),
      SpendingVerdict.notCounted => StatusBanner(
          kind: BannerKind.caution,
          message: '${r.firstDraw!.month}月の請求はもう確定しているので、${r.installment == null ? 'この支払い' : '初回の分'}は見込みに入っていません',
          detail: '次の月の請求に入ることがあります。余裕をみてください',
        ),
      SpendingVerdict.enough => StatusBanner(
          kind: BannerKind.info,
          message: r.wallet != null ? '口座の見込みは変わりません' : '翌々月末まで、残高は足りる見込みです',
          detail: r.wallet != null ? '現金で払うので、口座からは出ません' : null,
        ),
    };
  }
}

class _DrawsCard extends StatelessWidget {
  const _DrawsCard(this.r, this.count);

  final SpendingImpact r;
  final int count;

  @override
  Widget build(BuildContext context) => SectionCard(
        title: '口座から出る日',
        icon: Icons.event_outlined,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final d in r.draws) _Line(_dayOfWeek(d.date), MoneyText(-d.amount, signed: true)),
            if (r.draws.isEmpty && !r.billConfirmed) Text('最初の引き落としは ${_dayOfWeek(r.firstDraw!)} で、見込みの範囲より後です', style: AppText.body),
            if (r.later > 0) _Line('翌々月末より後', MoneyText(-r.later, signed: true)),
            if (r.billConfirmed)
              Text('${r.firstDraw!.month}月の請求は銀行で確定しているので、その月の分は見込みに足していません。',
                  style: AppText.caption),
            if (r.installment case final i?) ...[
              const Divider(height: AppSpace.xl),
              _Line('毎月の支払い（$count回）', MoneyText(i.monthly)),
              _Line('支払いの合計', MoneyText(i.total)),
              Text(i.rate == 0 ? '手数料はかかりません' : '手数料は ${yen(i.fee)}（年率 ${rateText(i.rate)}%）', style: AppText.caption),
            ],
          ],
        ),
      );
}

class _BalanceCard extends StatelessWidget {
  const _BalanceCard(this.r);

  final SpendingImpact r;

  @override
  Widget build(BuildContext context) => SectionCard(
        title: '残高の見込み',
        icon: Icons.account_balance_outlined,
        subtitle: 'いま → この支払いをしたとき',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final m in r.months) _Change('${m.month.month}月末の残高', m.before, m.after),
            const Divider(height: AppSpace.xl),
            _Change('いちばん少ない残高（${_day(r.free.after.low.date)}）', r.free.before.low.balance, r.free.after.low.balance),
            _Change('自由に使える金額', r.free.before.free, r.free.after.free),
          ],
        ),
      );
}

class _WalletCard extends StatelessWidget {
  const _WalletCard(this.wallet);

  final ({int before, int after}) wallet;

  @override
  Widget build(BuildContext context) => SectionCard(
        title: '財布の現金',
        icon: Icons.wallet_outlined,
        child: _Change('この支払いをしたあと', wallet.before, wallet.after),
      );
}

/// 見出しと値。幅が足りなければ、値を見出しの下に折り返す（文字を大きくしてもはみ出さない）
class _Line extends StatelessWidget {
  const _Line(this.label, this.value);

  final String label;
  final Widget value;

  @override
  Widget build(BuildContext context) => MergeSemantics(
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(vertical: AppSpace.xs),
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: AppSpace.s,
            children: [Text(label, style: AppText.body), value],
          ),
        ),
      );
}

/// 前 → 後
class _Change extends StatelessWidget {
  const _Change(this.label, this.before, this.after);

  final String label;
  final int before, after;

  @override
  Widget build(BuildContext context) => _Line(
        label,
        Wrap(crossAxisAlignment: WrapCrossAlignment.center, spacing: AppSpace.xs, children: [
          MoneyText(before, style: AppText.body, color: AppColors.subtle),
          const Icon(Icons.arrow_forward, size: 14, color: AppColors.subtle, semanticLabel: 'から'),
          MoneyText(after),
        ]),
      );
}
