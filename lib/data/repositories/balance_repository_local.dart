// 💡 口座のお金の出入りの Repository（Phase 4-6e。AppState の同じ名前のメソッドの本文を移した）。
//   家計データは Store の取引（transact）の中でだけ変える。保存するかどうかは以前と同じ（shift_repository_local.dart の冒頭）。
//   💡 以前は 1 つの操作の中で別の保存するメソッドを呼んでいた（入金 → 実給料の記録、入金通知 → 入金、予定支出の取り消し →
//     履歴の取り消し など）。ここでは中身を private の手順にして、1 回の取引・1 回の保存にした。
import '../../domain/household/balance_fold.dart';
import '../../domain/household/commitment_changes.dart';
import '../../domain/household/difference_notes.dart';
import '../../domain/household/history_rows.dart';
import '../../domain/household/household_calc.dart';
import '../../domain/household/keys.dart';
import '../../domain/household/settled_marks.dart' show reducePayer;
import '../../domain/income/paydays.dart';
import '../../domain/income/salary_records.dart';
import '../../domain/models/models.dart';
import '../../domain/pending/draw_ids.dart';
import '../../domain/repositories/balance_repository.dart';
import '../../domain/rules/bill_link.dart';
import '../../domain/rules/billing_rules.dart';
import '../../domain/rules/date_keys.dart';
import '../../domain/rules/row_records.dart';
import '../stores/household_store.dart';

class BalanceRepositoryLocal implements BalanceRepository {
  /// [_newId]: ID の採番（HouseholdSession.newId。時計と無関係に一意）
  BalanceRepositoryLocal(this._store, this._newId);

  final HouseholdStore _store;
  final String Function() _newId;

  DateTime _now() => _store.clock();

  // ════════════ 取引の中で使う手順 ════════════

  // 💡 計算（デビットの判定・予想の基準日・勤務先）は lib/domain のもの。呼んだ時点の値で見る。
  HouseholdCalc _calc(HouseholdState s) => HouseholdCalc(s.view(), _now());

  // 💡 残高を増減で動かした（引いた・受け取った・取り消した）ときに、動いた時刻を進める。
  //   予想は「本人が残高を書いた日」から数えるので、ここで動かしても、まだ処理していないものは予想に残る。
  //   ⚠️ 残高を書いた時刻の無い以前のデータは、これまで数えていた日（balanceUpdatedAt）を起点として残す。残さないと、
  //     1 件引いただけで起点が今日まで進み、残りが予想から黙って消える（2026-12-24）。残すのは日付だけ（時刻まで残すと、その日のうちの
  //     デビットの数え方が、動かす前と変わる）
  void _balanceMoved(HouseholdState s) {
    final was = s.balanceUpdatedAt;
    if (was == null) {
      // 💡 一度も入力していない。動かした日を「書いた日」にすると、残りの支払いが、もう入っていることになって見込みから消える（F4）
      if (s.balanceEnteredAt == null) s.balanceStartedAt = _now();
    } else if (s.balanceStartedAt == null) {
      s.balanceEnteredAt ??= DateTime(was.year, was.month, was.day);
    }
    s.balanceUpdatedAt = _now();
  }

  // 💡 残高を「増減で」動かす前に、それまでのデビット利用を残高から引いて、台帳に移す。いまの残高（effectiveBalance）は変わらない。
  //   ⚠️ 手入力の updateBalance では呼ばないこと（通帳の値には、もう入っている）
  void _foldDebits(HouseholdState s) => foldDebits(s, _now());

  void _record(
    HouseholdState s, {
    required BalanceEntryKind kind,
    required String label,
    required int amount,
    String? workplaceId,
    String? sourceKey,
    String? receivedPlannedKey,
    DateTime? salaryPayMonth,
    int? salaryBefore,
  }) {
    s.balanceHistory.insert(
      0,
      BalanceEntry(
        id: _newId(),
        kind: kind,
        label: label,
        amount: amount,
        at: _now(),
        balanceAfter: s.currentBalance,
        workplaceId: workplaceId,
        sourceKey: sourceKey,
        receivedPlannedKey: receivedPlannedKey,
        salaryPayMonth: salaryPayMonth,
        salaryBefore: salaryBefore,
      ),
    );
    trimHistory(s);
  }

  static String _atmKey(String withdrawalId) => 'atm:$withdrawalId';

  static void _putWorkplaceSalary(HouseholdState s, DateTime month, String wpKey, int? amount) {
    final key = workplaceSalaryKey(month, wpKey);
    if (amount == null || amount <= 0) {
      s.actualSalariesByWp.remove(key);
    } else {
      s.actualSalariesByWp[key] = amount;
    }
  }

  // 💡 入金を口座残高へ加算する（手入力・通知どちらも共通）。⚠️ [amount] は 0 以外（呼ぶ側で確かめる）。
  //   [salary]: どの給料か（_payableSalary で確かめたもの）。その勤務月の実給料と、その支払月の受け取り済みにも記録する
  void _deposit(HouseholdState s, int amount, {Payday? salary, String? sourceKey, String? label}) {
    _foldDebits(s);
    s.currentBalance += amount;
    _balanceMoved(s);
    int? before;
    if (salary != null) {
      before = s.actualSalariesByWp[workplaceSalaryKey(salary.workMonth, salary.workplace.id)];
      _putWorkplaceSalary(s, salary.workMonth, salary.workplace.id, amount);
      addSalaryReceipt(s, salary, SalaryReceiptKind.received);
    }
    _record(
      s,
      kind: BalanceEntryKind.deposit,
      label: salary?.workplace.name ?? label ?? 'その他の入金',
      amount: amount,
      workplaceId: salary?.workplace.id,
      sourceKey: sourceKey,
      salaryPayMonth: salary?.payMonth,
      salaryBefore: before,
    );
  }

  // 💡 画面が選んだ給料日と同じものが、いまの設定にあり、まだ受け取っていなければ返す。
  //   ⚠️ 無い勤務先（開いている間に消した・取り込みで置き換わった）・給料日を変えた・もう受け取った（同じ支払月の給料は一度だけ）は null
  //   ⚠️ 受け取った記録だけを見る。「この月までは受け取り済みとして扱う」（salaryPaidThroughMonth。以前の版からの移行）は
  //     受け取った記録ではないので、過去の月の入金を後から入れるのは断らない
  Payday? _payableSalary(HouseholdState s, SeenPayday seen) {
    final p = _seenPayday(s, seen);
    return p == null || _calc(s).income.hasReceipt(p) ? null : p;
  }

  static Payday? _seenPayday(HouseholdState s, SeenPayday seen) {
    final w = s.workplaces.where((w) => w.id == seen.workplaceId).firstOrNull;
    if (w == null) return null;
    final p = paydayOf(w, seen.payMonth);
    return p.date == seen.payDate ? p : null;
  }

  // 画面が見せた引き落としと同じもの（ID・日付・額）が、いまの確認待ちにあれば返す。
  // ⚠️ 処理済み・元の支払いを消した・日付や額を変えた・見込み（card:）が銀行の確定（bank:）に置き換わったものは null。
  //   比べずに引くと、古い額で引く・同じ請求を見込みと確定で二重に引く（GPT 再レビュー R2）
  // ⚠️ 本人が実際の額を打ったときも、額を比べる。打ったのは、見せた額についての答え。前は額だけ比べずにいて、確認の画面を開いている間に
  //   差額が 4,000 円から 7,000 円に増えても、3,500 円と打つと 7,000 円の全部が済んだことになった（2027-01-01。GPT 第 7 回レビュー G2b）
  static PendingDraw? _seenDraw(List<PendingDraw> pending, PendingDraw seen) =>
      pending.where((d) => d.id == seen.id && d.date == seen.date && d.amount == seen.amount).firstOrNull;

  // 残高から引いて処理済みにする。⚠️ いまの確認待ちにあること（_seenDraw）は呼ぶ側で確かめる
  //   [covers]: 確認待ちに出ていた額（銀行の確定の残りなら、その残り）。本人が直した額（[amount]）と違っても、出ていた分は済んだことにする
  void _applyDraw(HouseholdState s, String id, int amount, String label, {required int covers}) {
    if (amount != 0) {
      _foldDebits(s);
      s.currentBalance -= amount;
      _balanceMoved(s);
      _record(s, kind: BalanceEntryKind.draw, label: label, amount: amount, sourceKey: id);
    } else if (isBillDrawId(id)) {
      // 「実際は 0 円だった」も、引いた額の記録。⚠️ 残さないと「残高に入っている」と確かめたのと区別できず、あとで確定 14,000 円が届いても、
      //   見込みの 10,000 円は入っているとみなして、4,000 円しか聞かない（2027-01-01）
      _record(s, kind: BalanceEntryKind.draw, label: label, amount: 0, sourceKey: id);
    }
    _markDrawHandled(s, id, amount: amount, covers: covers);
  }

  // 💡 予定支出は「払い済み」にもする（予定の一覧と予想から外れる。基準日が進まなくても二重に引かない）
  //   デビットで払う支払いは、どの利用か（引いた額）も残す。届いた明細をもう一度引かない（BillingRules._debitRows）
  //   銀行の確定の一部だけが済んでいて（見込みの方で処理した分など）、残りを処理するときは、どの処理が何円分かも残す。
  //   ⚠️ 残さないと、先に処理した方を取り消しても、まだに戻らない（2026-12-26。R3）
  //   [amount]: 実際に引いた額（引かずに「残高に入っている」と確かめただけなら null）
  void _markDrawHandled(HouseholdState s, String id, {int? amount, required int covers}) {
    if (rowOfDrawId(s.view(), id) case final row?) notePaid(s, _calc(s).bills, row, id, covers: covers, drawn: amount);
    final due = BillingRules(s.view()).debitDueOf(id);
    if (due != null) {
      s.settledAt[id] = debitDueText((card: due.card, amount: amount == null || amount == 0 ? due.amount : amount, date: due.date));
    }
    s.handledDrawIds.add(id);
    final planned = plannedKeyOfDrawId(id);
    if (planned != null) s.paidPlannedExpenseKeys.add(planned);
    linkPlacedRows(s, _now());
  }

  static bool _sameDay(DateTime a, DateTime b) => a.year == b.year && a.month == b.month && a.day == b.day;

  // 💡 履歴を取り消して残高を元に戻す（入力ミスの修正用）。元の通知も未処理に戻すので、もう一度入力し直せる。
  //   戻り値: 給料の受け取り済みを外したか（給料の行でなければ false）
  bool _undoEntryAt(HouseholdState s, int i) {
    final e = s.balanceHistory[i];
    // 💡 記録だけの行は、反映していないので打ち消す額も無い。行を消すだけ（基準日も進めない）
    //   ⚠️ 以前は他の行と同じく残高を打ち消していた（引き落とし 8,000 の記録を消すと残高が 8,000 増えた。2026-12-18）
    if (e.recordOnly) {
      s.balanceHistory.removeAt(i);
      return false;
    }
    _foldDebits(s);
    s.currentBalance -= e.signedAmount; // 反映を打ち消す
    _balanceMoved(s);
    final key = e.sourceKey;
    final others = s.balanceHistory.any((o) => o.id != e.id && o.sourceKey == key && o.kind == BalanceEntryKind.draw && !o.recordOnly); // まとめた、もう 1 枚
    final reopens = s.handledDrawIds.contains(key) && !(others && reducePayer(s, key!, e.amount));
    if (!reopens) s.balanceHistory.removeAt(i); // まだに戻す処理の行は、印と一緒に消す（reopenDraw）
    // 💡 ATM 引き出しの取り消し: 財布に足した分も戻し、引き出しの記録も消す（口座だけ戻ると二重になる）
    if (key != null && key.startsWith('atm:')) {
      final wi = s.withdrawals.indexWhere((w) => _atmKey(w.id) == key);
      if (wi >= 0) {
        final w = s.withdrawals.removeAt(wi);
        if (w.movedToWallet) s.walletCash -= w.amount;
      }
    }
    undoReturned(s, _now(), e.id);
    if (key != null && key.isNotEmpty) {
      final planned = plannedKeyOfDrawId(key);
      if (planned != null) s.paidPlannedExpenseKeys.remove(planned); // 予定支出は未払いに戻る
      if (reopens) reopenDraw(s, _now(), key, entry: e.id);
      s.handledDepositIds.remove(key);
      s.pendingDeposits.removeWhere((d) => d.sourceId == key);
      // PayPayの出金を受け取り済みにしていたら、未着に戻す（予想にまた入る）
      s.receivedTransfers.removeWhere((_, src) => src == key);
    }
    // 給料・予定入金の取り消しなら、その月の「受け取り済み」だけを外す（予想と確認待ちに戻る）
    // ⚠️ 以前はその勤務先の全部の月を外していた（前の月までの給料が、確認待ちと予想にもう一度出た。GPT 第 2 回レビュー）
    s.receivedPlannedKeys.remove(e.receivedPlannedKey);
    return _undoSalary(s, e);
  }

  // 給料の行の取り消し: その支払月の受け取りだけを外し、実給料を受け取る前の値に戻す。外したら true
  static bool _undoSalary(HouseholdState s, BalanceEntry e) {
    final wp = e.workplaceId;
    if (wp == null) return false;
    final r = e.salaryPayMonth == null ? _oldEntryReceipt(s, e) : salaryReceiptOf(s, wp, e.salaryPayMonth!);
    if (r == null || !replaceSalaryReceipt(s, r, const [])) return false;
    // 💡 以前の版の行は、書き換える前の実給料を覚えていないので触らない。
    // ⚠️ 受け取ったあとに本人が実給料を直していたら、戻さない（いまの値がこの受け取りの書いた額のときだけ）
    if (e.salaryPayMonth != null && r is SettledReceipt) {
      final written = e.amount > 0 ? e.amount : null;
      if (s.actualSalariesByWp[workplaceSalaryKey(r.workMonth, wp)] == written) {
        _putWorkplaceSalary(s, r.workMonth, wp, e.salaryBefore);
      }
    }
    return true;
  }

  // 💡 どの給料かの記録が無い、以前の版の行。残っている証拠から 1 つに決まるときだけ返す（決まらなければ null＝印は残す）。
  //   ・印のある行は、その印から移した記録（印の月に給料日が 2 回あって両方受け取っているなら、決まらない）
  //   ・印の無い行は、受け取ったときに書いた実給料がこの行の額と同じ記録。いくつもあれば、記録した月のもの
  //     （給料日の後すぐに記録するのがふつう）
  static SalaryReceipt? _oldEntryReceipt(HouseholdState s, BalanceEntry e) {
    final wp = e.workplaceId!;
    final old = [
      for (final r in s.salaryReceipts)
        if (r.workplaceId == wp && (r is UnresolvedReceipt || r is SettledReceipt && r.kind == SalaryReceiptKind.migrated)) r,
    ];
    SalaryReceipt? only(Iterable<SalaryReceipt> found) => found.length == 1 ? found.single : null;
    SalaryReceipt? ofKey(String key) => only(old.where((r) => r.legacyKey == key));
    if (e.paidSalaryKey case final key?) return ofKey(key);

    final w = s.workplaces.where((w) => w.id == wp).firstOrNull;
    bool wrote(SalaryReceipt r) => [
          if (r is SettledReceipt) r.workMonth,
          if (r is SettledReceipt && r.stray != null) r.stray!.month,
          // 以前の版が実給料を書いた月（入金日の月 − ずれ）
          if (w != null) workMonthOf(w, parseMonthKey(r.legacyKey.substring(wp.length + 1))!),
        ].any((m) => s.actualSalariesByWp[workplaceSalaryKey(m, wp)] == e.amount);
    return only(old.where(wrote)) ?? ofKey(salaryPaidKey(wp, e.at));
  }

  // ════════════ 残高・財布 ════════════

  @override
  void updateBalance(int balance) => _store.transact('残高を入力', (tx) {
        final s = tx.data;
        s.currentBalance = balance;
        s.balanceUpdatedAt = _now(); // #6 編集日時を記録
        s.balanceEnteredAt = s.balanceUpdatedAt;
        s.balanceStartedAt = null;
        // 💡 手で書いた残高は通帳の値＝その時点までのデビットは既に引かれている（afterSnapshot が外す）。
        //   台帳にも書いておくのは、公開中の版のため（日付の始まりから数えるので、書かないと、その日のうちの利用をもう一度引く）。
        //   これから使う分は、前の残高から引いていても、いま入力した残高からはまだ引いていない（台帳から外す）
        final calc = _calc(s);
        putDebitLedger(s, calc.forecast, [
          for (final p in s.payments)
            if (calc.billing.isDebitUse(p) && !p.paymentDate.isAfter(_now())) p,
        ]);
      });

  @override
  void updateWalletCash(int amount) => _store.transact('財布の現金', (tx) => tx.data.walletCash = amount);

  @override
  void subtractFromBalance(int amount, {String label = '手入力'}) => _store.transact('残高から引く', (tx) {
        if (amount == 0) return tx.unchanged();
        final s = tx.data;
        _foldDebits(s);
        s.currentBalance -= amount;
        _balanceMoved(s);
        _record(s, kind: BalanceEntryKind.draw, label: label, amount: amount);
      });

  // 💡 ATM で引き出した＝口座のお金が財布へ移る。口座残高から引き、財布に足す（入出金の履歴にも残す）。
  //   支出の内訳の「ATM」には、これまでどおり引き出した月の支出として出す。
  //   ⚠️ 財布の現金は口座の予想に入らないので、口座の見込みは引き出した分だけ減る。
  @override
  void addWithdrawal({required DateTime date, required int amount, String memo = ''}) =>
      _store.transact('ATM の引き出し', (tx) {
        final s = tx.data;
        final w = Withdrawal(id: _newId(), date: date, amount: amount, memo: memo, movedToWallet: amount > 0);
        s.withdrawals.add(w);
        if (amount > 0) {
          _foldDebits(s);
          s.currentBalance -= amount;
          s.walletCash += amount;
          _balanceMoved(s);
          _record(s, kind: BalanceEntryKind.draw, label: 'ATM引き出し', amount: amount, sourceKey: _atmKey(w.id));
        }
      });

  // 💡 引き出しを消したら、口座と財布も元に戻す（登録したときに動かした分だけ）。
  @override
  void removeWithdrawal(String id) => _store.transact('ATM の引き出しを削除', (tx) {
        final s = tx.data;
        final i = s.withdrawals.indexWhere((e) => e.id == id);
        if (i < 0) return tx.unchanged();
        final w = s.withdrawals.removeAt(i);
        if (w.movedToWallet) {
          _foldDebits(s);
          s.currentBalance += w.amount;
          s.walletCash -= w.amount;
          _balanceMoved(s);
          s.balanceHistory.removeWhere((e) => e.sourceKey == _atmKey(w.id));
        }
      });

  // ════════════ 入出金の履歴 ════════════

  // 💡 過去の入金・引き落としを履歴だけに書き足す（残高は変えない）。
  //   履歴機能を付ける前に反映した分を、後から記録として残すために使う。
  @override
  void addPastBalanceEntry({
    required BalanceEntryKind kind,
    required String label,
    required int amount,
    required DateTime at,
    String? workplaceId,
  }) =>
      _store.transact('過去の入出金を記録', (tx) {
        if (amount <= 0) return tx.unchanged();
        final s = tx.data;
        s.balanceHistory.add(BalanceEntry(
          id: _newId(),
          kind: kind,
          label: label,
          amount: amount,
          at: at,
          balanceAfter: s.currentBalance, // 残高は動かさない（記録のみ）
          workplaceId: workplaceId,
          recordOnly: true, // 取り消しても残高を動かさない
        ));
        s.balanceHistory.sort((a, b) => b.at.compareTo(a.at)); // 新しい順
      });

  @override
  UndoOutcome undoBalanceEntry(String entryId) => _store.transact('入出金を取り消す', (tx) {
        final s = tx.data;
        final i = s.balanceHistory.indexWhere((e) => e.id == entryId);
        if (i < 0) {
          tx.unchanged();
          return UndoOutcome.notFound;
        }
        final e = s.balanceHistory[i];
        // ⚠️ 多く引いた分を残高に戻してあるのに、引いた方だけを取り消すと、戻した分だけ残高が多くなる
        if (!e.recordOnly && e.sourceKey != null && hasReturned(s, e.sourceKey!)) {
          tx.unchanged();
          return UndoOutcome.returnedFirst;
        }
        final isSalary = !e.recordOnly && e.workplaceId != null;
        final released = _undoEntryAt(s, i);
        return isSalary && !released
            ? UndoOutcome.doneSalaryStillMarked
            : UndoOutcome.done;
      });

  // ════════════ 入金 ════════════

  @override
  bool addDeposit(int amount, {SeenPayday? salary, String? label}) => _store.transact('入金', (tx) {
        final payday = salary == null ? null : _payableSalary(tx.data, salary);
        if (amount == 0 || (salary != null && payday == null)) {
          tx.unchanged();
          return false;
        }
        _deposit(tx.data, amount, salary: payday, label: label);
        return true;
      });

  @override
  int addDepositNotices(Iterable<({String sourceId, DateTime date})> notices) => _store.transact('入金通知', (tx) {
        final s = tx.data;
        var added = 0;
        for (final n in notices) {
          if (n.sourceId.isEmpty) continue;
          if (s.handledDepositIds.contains(n.sourceId)) continue;
          if (s.pendingDeposits.any((e) => e.sourceId == n.sourceId)) continue;
          s.pendingDeposits.add(DepositNotice(sourceId: n.sourceId, date: n.date));
          added++;
        }
        if (added > 0) {
          s.pendingDeposits.sort((a, b) => a.date.compareTo(b.date));
        } else {
          tx.unchanged();
        }
        return added;
      });

  @override
  bool applyDepositNotice(String sourceId, int amount, {SeenPayday? salary, String? transferId, int? prefilled}) =>
      _store.transact('入金通知を反映', (tx) {
        final s = tx.data;
        final notice = s.pendingDeposits.where((e) => e.sourceId == sourceId).firstOrNull;
        final transfer = s.paypayTransfers.where((t) => t.id == transferId).firstOrNull;
        final payday = salary == null ? null : _payableSalary(s, salary);
        // ⚠️ 同じお知らせは一度だけ。選んだ給料・PayPay の出金を、別のお知らせでもう受け取っていたら足さない
        //   （開いたままのダイアログの金額は、その給料・出金の見込みが入っている。開き直すと「その他」を選べる）
        if (notice == null ||
            s.handledDepositIds.contains(sourceId) ||
            (salary != null && payday == null) ||
            (transferId != null && (transfer == null || s.receivedTransfers.containsKey(transferId)))) {
          tx.unchanged();
          return false;
        }
        // ⚠️ 画面が入れておいた額のまま（利用者が入力していない）なら、いまの見込みと同じかを確かめる
        final expected = transfer?.amount ?? (payday == null ? null : _calc(s).income.amountOf(payday));
        if (prefilled != null && amount == prefilled && expected != null && expected != prefilled) {
          tx.unchanged();
          return false;
        }
        s.pendingDeposits.remove(notice);
        s.handledDepositIds.add(sourceId);
        // 💡 PayPayの出金の着金なら「受け取り済み」にする。
        //   ⚠️ しないと、予定日がまだ先のとき予想でもう一度足してしまう。
        if (transferId != null) s.receivedTransfers[transferId] = sourceId;
        if (amount != 0) {
          _deposit(s, amount,
              salary: payday,
              sourceKey: sourceId,
              label: transferId != null ? 'PayPayからの入金' : null);
        }
        return true;
      });

  @override
  void skipDepositNotice(String sourceId) => _store.transact('入金通知を飛ばす', (tx) {
        final before = tx.data.pendingDeposits.length;
        tx.data.pendingDeposits.removeWhere((e) => e.sourceId == sourceId);
        final marked = tx.data.handledDepositIds.add(sourceId);
        if (!marked && tx.data.pendingDeposits.length == before) tx.unchanged();
      });

  // 💡 口座として追っているのは三井住友銀行だけ（それ以外への出金は残高に関係しない）
  static bool _isTrackedBank(String bank) => bank.contains('三井住友');

  // 💡 Gmailから読んだ出金を足す。
  // ⚠️ 取り込みの「作り直し」はしない（取得に失敗したときに消えないよう、足すだけ）。
  //   同じ取引番号は1件として扱う。古いもの（振込予定日から120日超）は掃除する。
  @override
  void addPayPayTransfers(Iterable<PayPayTransfer> list) => _store.transact('PayPay の出金', (tx) {
        final s = tx.data;
        var changed = false;
        for (final t in list) {
          if (!_isTrackedBank(t.bank)) continue;
          if (s.paypayTransfers.any((e) => e.id == t.id)) continue;
          s.paypayTransfers.add(t);
          changed = true;
        }
        final oldest = _now().subtract(const Duration(days: 120));
        final before = s.paypayTransfers.length;
        s.paypayTransfers.removeWhere((t) => t.scheduledDate.isBefore(oldest));
        // ⚠️ 受け取り済みの記録の掃除だけでは保存しない（掃除も捨てる。次に足すものがあるときに一緒に行う）
        s.receivedTransfers.removeWhere((id, _) => !s.paypayTransfers.any((t) => t.id == id));
        if (!changed && before == s.paypayTransfers.length) tx.unchanged();
      });

  // ════════════ 確認待ちの引き落とし ════════════

  // 💡 確認待ちの引き落としを残高から引く（残高の編集日時も更新するので二重計上しない）。
  // ⚠️ 同じ引き落とし（同じ ID）は一度だけ。処理済みなら何もしない（連打・古い画面からの再操作・
  //   再起動後の再操作で二重に引かない）。判定は画面ではなくここ（取引の中）で、いまの確認待ちと比べて行う。
  @override
  bool applyDraw(PendingDraw seen, {required DrawReflection reflection, int? actual}) =>
      _store.transact('引き落としを引く', (tx) {
        final now = _calc(tx.data).pending;
        final d = _seenDraw(now.pendingDraws, seen);
        if (d == null || now.reflectionOf(d) != reflection) {
          tx.unchanged();
          return false;
        }
        _applyDraw(tx.data, d.id, actual ?? d.amount, d.label, covers: d.amount);
        return true;
      });

  // 引き落としを「確認した」にする（残高は変えない。同じものは二度と出さない）。
  // 💡 入力した残高に含まれている可能性があるときの基本の操作。
  @override
  bool skipDraw(PendingDraw seen) => _skipDraws([seen], unsureToo: true) == 1;

  @override
  ({int count, int amount}) applyDraws(List<PendingDraw> seen, {required DrawReflection reflection}) =>
      _store.transact('引き落としをまとめて引く', (tx) {
        final now = _calc(tx.data).pending;
        // 💡 引く前の確認待ちと比べる（引いても、ほかの引き落としの額・日付は変わらない）
        // ⚠️ 残高に入っているか分からない差額は、まとめては引かない（画面が外していても、ここで断る。2027-01-01。GPT 第 7 回レビュー G4）
        final pending = now.pendingDraws;
        final targets = {
          for (final e in seen)
            if (_seenDraw(pending, e) case final d? when now.reflectionOf(d) == reflection && !now.isUnsureDifference(d)) d.id: d,
        }.values;
        for (final d in targets) {
          _applyDraw(tx.data, d.id, d.amount, d.label, covers: d.amount);
        }
        if (targets.isEmpty) tx.unchanged();
        return (count: targets.length, amount: targets.fold<int>(0, (sum, d) => sum + d.amount));
      });

  // 💡 過去分の一括整理用。1 件ずつの「確認した」と同じ手順（予定支出は払い済みにもする）。
  // ⚠️ 2026-12-18 まで処理済みの印だけを付けていて、予定支出が予想から外れなかった（repair.markHandledPlannedExpensesPaid で直す）
  @override
  int skipDraws(List<PendingDraw> seen) => _skipDraws(seen, unsureToo: false);

  // [unsureToo]: 残高に入っているか分からない差額も（⚠️ 1 件ずつ見て決めたときだけ。まとめて済みにしない）
  int _skipDraws(List<PendingDraw> seen, {required bool unsureToo}) => _store.transact('引き落としを確認', (tx) {
        final now = _calc(tx.data).pending, pending = now.pendingDraws;
        final ids = {
          for (final e in seen)
            if (_seenDraw(pending, e) case final d? when unsureToo || !now.isUnsureDifference(d)) d.id: d.amount,
        };
        ids.forEach((id, amount) => _markDrawHandled(tx.data, id, covers: amount));
        if (ids.isEmpty) tx.unchanged();
        return ids.length;
      });

  @override
  bool returnOverpaid(OverpaidDraw seen) => _store.transact('多く引いた分を残高に戻す', (tx) {
        final s = tx.data;
        if (!_calc(s).pending.overpaidDraws.contains(seen)) {
          tx.unchanged();
          return false;
        }
        _foldDebits(s);
        s.currentBalance += seen.amount;
        _balanceMoved(s);
        _record(s, kind: BalanceEntryKind.deposit, label: seen.label, amount: seen.amount);
        noteReturned(s, seen.rowId, seen.amount, s.balanceHistory.first.id);
        return true;
      });

  @override
  bool keepOverpaid(OverpaidDraw seen) => _store.transact('多く引いた分を確認', (tx) {
        final ok = _calc(tx.data).pending.overpaidDraws.contains(seen);
        ok ? noteKept(tx.data, seen.rowId, seen.amount) : tx.unchanged();
        return ok;
      });

  // 💡 確認待ちと同じ ID で処理するので、確認待ちにも二度と出ない（二重に引かない）。
  @override
  bool payPlannedExpense(String id, int amount, DateTime date, {required bool subtract}) =>
      _store.transact('予定支出を払った', (tx) {
        final s = tx.data;
        final e = s.plannedExpenses.where((x) => x.id == id).firstOrNull;
        final on = e?.dateIn(DateTime(date.year, date.month));
        final drawId = plannedDrawId(id, date);
        final done = s.handledDrawIds.contains(drawId) || s.paidPlannedExpenseKeys.contains(plannedExpenseKey(id, date));
        // ⚠️ 確認のダイアログを開いている間に、消した・額か日付を変えた・もう払い済みにしたなら、何もしない
        if (e == null || on == null || !_sameDay(on, date) || e.amount != amount || done) {
          tx.unchanged();
          return false;
        }
        if (subtract) {
          _applyDraw(s, drawId, e.amount, '${e.title}（予定支出）', covers: e.amount);
        } else {
          _markDrawHandled(s, drawId, covers: e.amount);
        }
        return true;
      });

  // 💡 「払った」で残高から引いていたら、その引いた分も戻す（入出金の履歴の取り消しと同じ）。
  @override
  void unmarkPlannedExpensePaid(String id, DateTime date) => _store.transact('予定支出の払い済みを取り消す', (tx) {
        final s = tx.data;
        final drawId = plannedDrawId(id, date);
        final i = s.balanceHistory.indexWhere((e) => e.sourceKey == drawId);
        if (i >= 0) {
          _undoEntryAt(s, i); // 残高を戻し、未払い・未処理に戻す
          return;
        }
        s.paidPlannedExpenseKeys.remove(plannedExpenseKey(id, date));
        s.handledDrawIds.remove(drawId);
      });

  // ════════════ 給料・予定入金 ════════════

  @override
  bool receiveSalary(SeenSalary seen, {int? actual}) => _store.transact('給料を受け取った', (tx) {
        final payday = _dueSalary(tx.data, seen, amountToo: actual == null);
        if (payday == null) {
          tx.unchanged();
          return false;
        }
        final amount = actual ?? seen.amount;
        if (amount <= 0) {
          addSalaryReceipt(tx.data, payday, SalaryReceiptKind.included);
          return true;
        }
        _deposit(tx.data, amount, salary: payday);
        return true;
      });

  @override
  bool markSalaryIncluded(SeenSalary seen) => _store.transact('給料は残高に入っている', (tx) {
        final payday = _dueSalary(tx.data, seen);
        if (payday == null) {
          tx.unchanged();
          return false;
        }
        addSalaryReceipt(tx.data, payday, SalaryReceiptKind.included);
        return true;
      });

  // 💡 給料は勤務先ごとに、支払月 1 回につき一度。もう受け取った・消した勤務先（開いたままの画面から）は受け取れない。
  // ⚠️ 給料日を変えた・見込みの額が変わった（シフトを直した・取り込んだ）ときも、見直してもらう（[amountToo] なら額も比べる）
  Payday? _dueSalary(HouseholdState s, SeenSalary seen, {bool amountToo = true}) {
    final p = _seenPayday(s, (workplaceId: seen.workplaceId, payMonth: seen.payMonth, payDate: seen.payDate));
    if (p == null) return null;
    final income = _calc(s).income;
    if (income.isReceived(p)) return null;
    return amountToo && income.amountOf(p) != seen.amount ? null : p; // 額は確認待ち（dueSalaries）と同じ見込み
  }

  @override
  bool settleSalaryRecord(UnresolvedReceipt seen, List<SeenPayday> paydays) =>
      _store.transact('給料の記録を確かめた', (tx) {
        final s = tx.data;
        final chosen = [for (final d in paydays) _seenPayday(s, d)];
        final w = s.workplaces.where((w) => w.id == seen.workplaceId).firstOrNull;
        // ⚠️ 記録・給料日が、画面で見たものから変わっていたら何もしない。残高・基準日・履歴は、選んでも変えない
        if (w == null ||
            !s.salaryReceipts.contains(seen) ||
            (paydays.isEmpty && !seen.mayBeNone) ||
            chosen.any((p) => p == null || !seen.candidates.contains(p.payMonth))) {
          tx.unchanged();
          return false;
        }
        return replaceSalaryReceipt(s, seen, settledByUser(s, seen, w, [for (final p in chosen) p!.payMonth]));
      });

  @override
  bool keepStraySalary(SettledReceipt seen) => _store.transact('実給料はこのまま', (tx) {
        if (replaceSalaryReceipt(tx.data, seen, [seen.withoutStray()])) return true;
        tx.unchanged();
        return false;
      });

  @override
  bool moveStraySalary(SettledReceipt seen, {int? correctAmount}) => _store.transact('実給料を正しい月へ', (tx) {
        final s = tx.data;
        final stray = seen.stray;
        final wp = seen.workplaceId;
        final target = s.actualSalariesByWp[workplaceSalaryKey(seen.workMonth, wp)];
        // ⚠️ 確かめている間に実給料を直した・正しい月にもう額がある（移すと消える）なら何もしない
        if (stray == null ||
            !s.salaryReceipts.contains(seen) ||
            s.actualSalariesByWp[workplaceSalaryKey(stray.month, wp)] != stray.amount ||
            (target != null && correctAmount == null)) {
          tx.unchanged();
          return false;
        }
        if (target == null) _putWorkplaceSalary(s, seen.workMonth, wp, stray.amount);
        _putWorkplaceSalary(s, stray.month, wp, correctAmount);
        return replaceSalaryReceipt(s, seen, [seen.withoutStray()]);
      });

  @override
  void setActualSalaryOfWorkplace(DateTime month, String wpKey, int? amount) =>
      _store.transact('実給料', (tx) => _putWorkplaceSalary(tx.data, month, wpKey, amount));

  @override
  void addPlannedIncome({required String title, required int amount, required DateTime date, bool monthly = false}) =>
      _store.transact('予定入金を追加', (tx) {
        tx.data.plannedIncomes.add(PlannedIncome(id: _newId(), title: title, amount: amount, date: date, monthly: monthly));
      });

  @override
  void updatePlannedIncome(String id, {String? title, int? amount, DateTime? date, bool? monthly}) =>
      _store.transact('予定入金を変更', (tx) {
        final list = tx.data.plannedIncomes;
        final i = list.indexWhere((e) => e.id == id);
        if (i < 0) return tx.unchanged();
        list[i] = list[i].copyWith(title: title, amount: amount, date: date, monthly: monthly);
      });

  @override
  void removePlannedIncome(String id) => _store.transact('予定入金を削除', (tx) {
        tx.data.plannedIncomes.removeWhere((e) => e.id == id);
        tx.data.receivedPlannedKeys.removeWhere((k) => k.startsWith('$id|'));
      });

  // 予定入金を受け取った → 残高に加算して履歴に残す
  // ⚠️ 同じ回（予定入金の ID と月）は一度だけ。判定は画面ではなくここ（取引の中）で行う
  //   （連打・開いたままの画面・再起動後・保存に失敗した後のやり直しで二重に足さない。GPT 第 2 回レビュー）
  @override
  bool receivePlannedIncome(String id, int amount, DateTime date) => _store.transact('予定入金を受け取った', (tx) {
        final s = tx.data;
        final p = _plannedIncomeToReceive(s, id, amount, date);
        if (p == null) {
          tx.unchanged();
          return false;
        }
        final key = plannedIncomeKey(id, date);
        s.receivedPlannedKeys.add(key);
        if (amount > 0) {
          _foldDebits(s);
          s.currentBalance += amount;
          _balanceMoved(s);
          _record(s,
              kind: BalanceEntryKind.deposit,
              label: p.title.isEmpty ? '予定入金' : p.title,
              amount: amount,
              receivedPlannedKey: key);
        }
        return true;
      });

  @override
  bool skipPlannedIncome(String id, int amount, DateTime date) => _store.transact('予定入金を受け取らなかった', (tx) {
        if (_plannedIncomeToReceive(tx.data, id, amount, date) == null) {
          tx.unchanged();
          return false;
        }
        tx.data.receivedPlannedKeys.add(plannedIncomeKey(id, date));
        return true;
      });

  // 画面が見せた額・日付のとおりの、まだ受け取っていない回の予定入金。
  // 消した・受け取り済み（スキップ済み）・額か日付を変えた（同じ月の別の日も）なら null
  static PlannedIncome? _plannedIncomeToReceive(HouseholdState s, String id, int amount, DateTime date) {
    if (s.receivedPlannedKeys.contains(plannedIncomeKey(id, date))) return null;
    final p = s.plannedIncomes.where((e) => e.id == id).firstOrNull;
    final on = p?.dateIn(DateTime(date.year, date.month));
    return on != null && _sameDay(on, date) && p!.amount == amount ? p : null;
  }
}
