// 💡 決まった支払い（分割・定期・ローン・予定支出）の Repository（Phase 4-6d。AppState の同じ名前のメソッドの本文を移した）。
//   家計データは Store の取引（transact）の中でだけ変える。保存するかどうかは以前と同じ（shift_repository_local.dart の冒頭）。
import '../../domain/household/bill_links.dart';
import '../../domain/household/commitment_changes.dart';
import '../../domain/household/keys.dart';
import '../../domain/household/repair.dart' as repair;
import '../../domain/household/row_changes.dart';
import '../../domain/household/settled_marks.dart';
import '../../domain/models/models.dart';
import '../../domain/repositories/commitment_repository.dart';
import '../../domain/rules/bill_link.dart';
import '../../domain/rules/billing_rules.dart';
import '../../domain/rules/date_keys.dart';
import '../../domain/rules/installment_rules.dart';
import '../stores/household_store.dart';

class CommitmentRepositoryLocal implements CommitmentRepository {
  /// [_newId]: ID の採番（HouseholdSession.newId。時計と無関係に一意）
  CommitmentRepositoryLocal(this._store, this._newId);

  final HouseholdStore _store;
  final String Function() _newId;

  // ───── 分割払い ─────

  @override
  bool addInstallment({
    required String name,
    required int totalAmount,
    required int count,
    String cardName = '',
    double interestRate = 0,
    DateTime? startDate,
  }) =>
      _store.transact('分割払いを追加', (tx) {
        final s = tx.data;
        final start = startDate ?? _store.clock();
        // 💡 同じ買い物の二重登録を防ぐ（カード・総額・回数・利用日が同じものは足さない。画面が理由を出す）
        if (s.installments.any((i) =>
            i.cardName == cardName &&
            i.totalAmount == totalAmount &&
            i.installmentCount == count &&
            i.startDate != null &&
            dayKey(i.startDate!) == dayKey(start))) {
          tx.unchanged();
          return false;
        }
        changeContents(s, _store.clock(), () => s.installments.add(newInstallment(
              id: _newId(),
              name: name,
              cardName: cardName,
              totalAmount: totalAmount,
              count: count,
              interestRate: interestRate,
              start: start,
            )));
        return true;
      });

  @override
  void editInstallment(String id, {required int count, String? cardName, bool interestFree = false}) =>
      _store.transact('分割払いを変更', (tx) {
        final s = tx.data;
        final i = _indexOf(s.installments, (e) => e.id == id, '分割払い');
        final inst = s.installments[i];
        final card = cardName ?? inst.cardName;
        final plan = installmentPlanOf(s.cardInterestRates, card, BillingRules(s.view()).typeOf(card), inst.totalAmount, count,
            interestFree: interestFree);
        changeCommitments(s, _store.clock(), {id}, () {
          s.installments[i] = inst.copyWith(
              cardName: card,
              installmentCount: count,
              remainingMonths: count,
              interestRate: plan.rate,
              monthlyAmount: plan.monthly);
        });
      });

  @override
  void removeInstallment(String id) =>
      _store.transact('分割払いを削除', (tx) {
        changeCommitments(tx.data, _store.clock(), {id}, () => tx.data.installments.removeWhere((e) => e.id == id));
        forgetInstallmentLinks(tx.data, id);
      });

  // 💡 カード請求を分割払いへ変換（カードからは外す）。金利はそのカードの設定値。
  @override
  void convertPaymentToInstallment(String paymentId, int count) => _store.transact('明細を分割払いへ', (tx) {
        final s = tx.data;
        final idx = s.payments.indexWhere((e) => e.id == paymentId);
        if (idx < 0) return tx.unchanged();
        final p = s.payments[idx];
        final type = BillingRules(s.view()).typeOf(p.cardName);
        if (!canConvertToInstallment(p, type)) return tx.unchanged(); // 最低金額未満・記録のみ・引落確定・デビットは不可
        final rate = effectiveInstallmentRate(s.cardInterestRates, p.cardName, type, count);
        // 再取得で復活しないよう変換済みとして記録。
        //   dupKey は日時・金額が変わると外れるため、sourceId でも記録する。
        //   （例: Amazonは発送メールの受信日時が日付になるので、再同期で時刻がズレうる）
        s.convertedPaymentKeys.add(paymentDupKey(p.cardName, p.amount, p.paymentDate, p.source));
        if (p.sourceId.isNotEmpty) s.convertedSourceIds.add(p.sourceId);
        // ⚠️ 同じ内容の分割があっても足す。明細が別にある＝別の買い物（以前は足さずに明細だけ外していて、
        //   同じ日に同じ額の買い物が 2 つあると 1 つ消えた。2026-12-24）
        final inst = newInstallment(
          id: _newId(),
          name: '${p.cardName} (${dayKey(p.paymentDate)})',
          cardName: p.cardName,
          totalAmount: p.amount,
          count: count,
          interestRate: rate,
          start: p.paymentDate,
        ).copyWith(sourceIds: repair.InstallmentSources.sourcesOf(p, s.payments));
        withLostRows(s, _store.clock(), () {
          changeRows(s, _store.clock(), () {
            s.installments.add(inst);
            inheritLink(s, paymentRef(p), inst.id);
            s.payments.removeWhere((e) => e.id == p.id);
          });
          inheritMark(s, paymentRef(p), installmentPartRef(inst.id, 1)); // もう払った買い物なら、初回も済んでいる
        });
      });

  // ───── 定期支払い ─────

  @override
  void addSubscription({
    required String title,
    required int amount,
    required int payDay,
    String method = '',
    DateTime? startMonth,
    DateTime? endMonth,
  }) =>
      _store.transact('定期支払いを追加', (tx) {
        final sub = Subscription(
            id: _newId(), title: title, amount: amount, payDay: payDay, method: method, startMonth: startMonth, endMonth: endMonth);
        changeContents(tx.data, _store.clock(), () => tx.data.subscriptions.add(sub));
      });

  @override
  void editSubscription(String id, {required String method, required DateTime? startMonth, required DateTime? endMonth}) =>
      _store.transact('定期支払いを変更', (tx) {
        final subs = tx.data.subscriptions;
        final i = subs.indexWhere((e) => e.id == id);
        if (i < 0) return tx.unchanged();
        changeCommitments(tx.data, _store.clock(), {id},
            () => subs[i] = subs[i].copyWith(method: method, startMonth: startMonth, endMonth: endMonth));
      });

  @override
  void setSubscriptionMethod(String id, String method) => _store.transact('定期支払いの支払い方法', (tx) {
        final subs = tx.data.subscriptions;
        final i = subs.indexWhere((e) => e.id == id);
        if (i < 0) return tx.unchanged();
        changeCommitments(tx.data, _store.clock(), {id}, () => subs[i] = subs[i].copyWith(method: method));
      });

  @override
  void removeSubscription(String id) =>
      _store.transact('定期支払いを削除', (tx) {
        changeCommitments(tx.data, _store.clock(), {id}, () => tx.data.subscriptions.removeWhere((e) => e.id == id));
      });

  // ───── ローン ─────

  @override
  void addLoan({
    required String name,
    required int principal,
    required int totalCount,
    required DateTime startMonth,
    double interestRate = 0,
    int payDay = 27,
    String method = '',
    int monthlyOverride = 0,
    int firstPaymentAmount = 0,
    int downPayment = 0,
    DateTime? downPaymentDate,
    String downPaymentMethod = '',
  }) =>
      _store.transact('ローンを追加', (tx) {
        final s = tx.data;
        final loan = Loan(
          id: _newId(),
          name: name.trim(),
          principal: principal,
          totalCount: totalCount < 1 ? 1 : totalCount,
          startMonth: DateTime(startMonth.year, startMonth.month),
          interestRate: interestRate,
          payDay: payDay.clamp(1, 31),
          method: method,
          monthlyOverride: monthlyOverride,
          firstPaymentAmount: firstPaymentAmount,
          downPayment: downPayment,
          downPaymentDate: downPaymentDate,
          downPaymentMethod: downPaymentMethod,
        );
        changeContents(s, _store.clock(), () => s.loans.add(loan));
        _repairLoanBillingLinks(s);
      });

  @override
  void updateLoan(String id, Loan Function(Loan loan) edit) => _store.transact('ローンを変更', (tx) {
        final i = tx.data.loans.indexWhere((l) => l.id == id);
        if (i < 0) return tx.unchanged();
        final before = tx.data.loans[i], after = edit(before);
        changeCommitments(tx.data, _store.clock(), {id}, () {
          tx.data.loans[i] = after;
          // 日付を直したら、請求の月も直したとおりに決める（カードの設定を変えたときに残した行き先は、前の日付のもの）
          if (after.startMonth != before.startMonth || after.downPaymentDate != before.downPaymentDate) forgetLoanLinks(tx.data, id);
          _repairLoanBillingLinks(tx.data);
        });
      });

  // 💡 銀行確定の行とローンの紐づけを照合し直す（中身は lib/domain/household/repair.dart。起動時・取り込み時と同じ）
  static void _repairLoanBillingLinks(HouseholdState s) =>
      repair.repairLoanBillingLinks(s.payments, s.loans, billing: BillingRules(s.view()));

  @override
  void removeLoan(String id) => _store.transact('ローンを削除', (tx) {
        changeCommitments(tx.data, _store.clock(), {id}, () => tx.data.loans.removeWhere((l) => l.id == id));
        forgetLoanLinks(tx.data, id);
      });

  @override
  void linkBankBillingToLoan(String name, String loanId) => _store.transact('請求元をローンに紐づけ', (tx) {
        final s = tx.data;
        final loan = s.loans[_indexOf(s.loans, (l) => l.id == loanId, 'ローン')];
        if (!loan.isFromAccount && !loan.isDownPaymentFromAccount) return tx.unchanged();
        // 💡 別名をまとめ先に寄せてから、表記の揺れを落としたキーで比べる
        final rules = BillingRules(s.view());
        String keyOf(String n) => BillingRules.billingNameKey(rules.resolveCardName(n));
        final key = keyOf(name);
        s.loans = [
          for (final l in s.loans)
            l.copyWith(bankBillingNames: [
              for (final n in l.bankBillingNames)
                if (keyOf(n) != key) n,
              if (l.id == loanId) name,
            ]),
        ];
      });

  @override
  void unlinkBankBillingFromLoan(String loanId, String name) => _store.transact('請求元の紐づけを外す', (tx) {
        final loans = tx.data.loans;
        final i = _indexOf(loans, (l) => l.id == loanId, 'ローン');
        loans[i] = loans[i].copyWith(
            bankBillingNames: [...loans[i].bankBillingNames]..remove(name),
            autoLinkBankBills: false); // 💡 外したものを次の起動・取り込みで自動的に戻さない
      });

  // ───── 予定支出 ─────
  // 💡 ローンの月々や定期支払いと違い、決まった日に一度だけ出ていく。
  //   引き落としの「n月＝n-1月の利用ぶん」の月ズレは当てはまらないので、その日付の月にそのまま引く。

  @override
  void addPlannedExpense({required String title, required int amount, required DateTime date, bool monthly = false}) =>
      _store.transact('予定支出を追加', (tx) {
        tx.data.plannedExpenses
            .add(PlannedExpense(id: _newId(), title: title.trim(), amount: amount, date: date, monthly: monthly));
      });

  @override
  void removePlannedExpense(String id) => _store.transact('予定支出を削除', (tx) {
        tx.data.plannedExpenses.removeWhere((e) => e.id == id);
        tx.data.paidPlannedExpenseKeys.removeWhere((k) => k.startsWith('$id|'));
      });

  @override
  void updatePlannedExpense(String id,
          {required String title, required int amount, required DateTime date, required bool monthly}) =>
      _store.transact('予定支出を変更', (tx) {
        final list = tx.data.plannedExpenses;
        final i = _indexOf(list, (e) => e.id == id, '予定支出');
        list[i] = list[i].copyWith(title: title.trim(), amount: amount, date: date, monthly: monthly);
      });

  // 支払い済みにする（残高からは既に引かれているので、予想では二重に引かない）
  // 💡 予定日より前に払ったとき用。予定日を過ぎていれば、残高を書き直した時点で
  //   二重計上ゲートが外すので、ここを使わなくても二重にはならない。
  @override
  void markPlannedExpensePaid(String id, DateTime date) =>
      _store.transact('予定支出を払い済みに', (tx) => tx.data.paidPlannedExpenseKeys.add(plannedExpenseKey(id, date)));
}

/// 変える対象の位置。画面に出した後で消えていたら（削除・取り込みの置き換え）StateError。
/// 💡 取引は写しに当てるので、ここで例外になっても家計データは何も変わらない
int _indexOf<T>(List<T> list, bool Function(T) test, String what) {
  final i = list.indexWhere(test);
  if (i < 0) throw StateError('$whatがもうありません');
  return i;
}
