// 💡 「メールの請求名を確認」（銀行の引落確定などの、カードに登録していない請求名の対応づけ）の ViewModel（Phase 5-5b）。
//   初回だけ対応関係を選び、以後の取り込み・他端末への同期でも使う。
//   ・ローンへの対応＝その名前の銀行確定をローンの引き落としとして扱う（手動の予定額を重ねて足さない）
//   ・カードへの対応＝カード名をまとめる（CardRepository.renameOrMergeCard。散らばったカード名を 1 回の取引で張り替える）
import 'package:flutter/foundation.dart' show immutable, listEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/providers.dart';
import '../../../../domain/models/money.dart';
import '../../../../domain/rules/billing_rules.dart';
import '../../../core/unsettled_bill_text.dart';

/// ローンに対応づけた請求名
typedef LinkedBillingName = ({String loanId, String loanName, String name});

/// 対応づけの行き先（ローンかカード）
@immutable
class BillingLinkTarget {
  const BillingLinkTarget({required this.isLoan, required this.id, required this.label, required this.similar});

  final bool isLoan;

  /// ローンの ID、またはカード名
  final String id;
  final String label;

  /// 請求名と名前が似ているか（似ているものを先に出す）
  final bool similar;

  @override
  bool operator ==(Object other) =>
      other is BillingLinkTarget &&
      other.isLoan == isLoan &&
      other.id == id &&
      other.label == label &&
      other.similar == similar;

  @override
  int get hashCode => Object.hash(isLoan, id, label, similar);
}

@immutable
class BillingLinkState {
  const BillingLinkState({required this.unregistered, required this.linked});

  /// まだ対応を選んでいない請求名（明細の多い順）
  final List<({String name, int count})> unregistered;
  final List<LinkedBillingName> linked;

  @override
  bool operator ==(Object other) =>
      other is BillingLinkState && listEquals(other.unregistered, unregistered) && listEquals(other.linked, linked);

  @override
  int get hashCode => Object.hash(Object.hashAll(unregistered), Object.hashAll(linked));
}

final billingLinkViewModelProvider =
    NotifierProvider.autoDispose<BillingLinkViewModel, BillingLinkState>(BillingLinkViewModel.new);

class BillingLinkViewModel extends Notifier<BillingLinkState> {
  @override
  BillingLinkState build() {
    final calc = ref.watch(householdCalcProvider);
    return BillingLinkState(
      unregistered: calc.unregisteredCardNames,
      linked: [
        for (final l in calc.loans)
          for (final name in l.bankBillingNames) (loanId: l.id, loanName: l.name, name: name),
      ],
    );
  }

  /// [name] の対応先の候補（ローン → カードの順。それぞれ名前が似ているものを先に）。
  /// ローンは、その名前の銀行確定があり、口座から落ちるローン（または口座払いの頭金があるローン）だけ
  List<BillingLinkTarget> targetsOf(String name) {
    final calc = ref.read(householdCalcProvider);
    final hasBank = calc.payments.any((p) => p.cardName == name && p.source == PaymentSource.bank);
    final loans = [
      if (hasBank)
        for (final l in calc.loans)
          if (l.isFromAccount || (l.hasDownPayment && l.isDownPaymentFromAccount))
            BillingLinkTarget(
                isLoan: true, id: l.id, label: l.name, similar: BillingRules.billingNamesSimilar(name, l.name)),
    ];
    final cards = [
      for (final c in calc.cardPaymentDays.keys)
        if (c != name)
          BillingLinkTarget(isLoan: false, id: c, label: c, similar: BillingRules.billingNamesSimilar(name, c)),
    ];
    // 💡 似ているものを先に。同じ扱いのものは元の順のまま（安定な並べ替え）
    List<BillingLinkTarget> similarFirst(List<BillingLinkTarget> xs) =>
        [...xs.where((x) => x.similar), ...xs.where((x) => !x.similar)];
    return [...similarFirst(loans), ...similarFirst(cards)];
  }

  /// [name] を [target] に対応づける（ローン＝銀行確定をローンの引き落としとして扱う／カード＝カード名をまとめる）
  /// 対応づけられなければ理由を返す
  String? link(String name, BillingLinkTarget target) {
    if (target.isLoan) {
      ref.read(commitmentRepositoryProvider).linkBankBillingToLoan(name, target.id);
      return null;
    }
    if (cardMergeProblem(ref.read(householdCalcProvider).billing, name, target.id) case final reason?) return reason;
    final blocked = ref.read(cardRepositoryProvider).renameOrMergeCard(name, target.id);
    return blocked == null ? null : unsettledBillText(blocked);
  }

  /// ローンへの対応を外す
  void unlink(String loanId, String name) =>
      ref.read(commitmentRepositoryProvider).unlinkBankBillingFromLoan(loanId, name);
}
