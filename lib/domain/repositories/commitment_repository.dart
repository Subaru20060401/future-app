// 💡 決まった支払い（分割・定期・ローン・予定支出）の Repository の抽象（設計 §1・§15 A2。実装は lib/data/repositories）。
//   ⚠️ 予定支出の「払った」（残高から引く）と、その取り消しは残高・確認待ちの処理と同じ取引で行うので、ここには無い
//     （確認待ちと同じ ID で処理して二重に引かない。4-6e で残高の Repository へ）。
import '../models/models.dart';

abstract interface class CommitmentRepository {
  // ───── 分割払い ─────

  /// 分割払いを足す（月額は金利から計算。[startDate] が無ければ今日）。
  /// 同じカード・総額・回数・利用日のものが既にあれば足さないで false（二重登録の防止。保存もしない）
  bool addInstallment({
    required String name,
    required int totalAmount,
    required int count,
    String cardName = '',
    double interestRate = 0,
    DateTime? startDate,
  });

  /// 回数（とカード）を変えて、金利と月額をカードの規則で計算し直す（無い ID なら StateError）。
  /// [interestFree] は「この買い物は手数料なし」（カードの金利を使わず 0%）
  void editInstallment(String id, {required int count, String? cardName, bool interestFree = false});

  void removeInstallment(String id);

  /// カードの明細を分割払いへ移す（明細はカードから外し、取り込みで戻らないよう重複判定キーと sourceId を記録）。
  /// 無い明細・最低金額未満は何もしない。同じ分割が既にあれば分割は足さないが、明細は外す（以前と同じ）
  void convertPaymentToInstallment(String paymentId, int count);

  // ───── 定期支払い ─────

  void addSubscription({
    required String title,
    required int amount,
    required int payDay,
    String method = '',
    DateTime? startMonth,
    DateTime? endMonth,
  });

  /// 支払い方法と、開始月（null は未設定＝どの月にも載せる）・終了月（最後に使う月。null は終了しない）。
  /// 月の 1 日にそろえる。無い ID なら何もしない。⚠️ 開始月より前の終了月は、取引が断る（どの月にも載らなくなる）
  void editSubscription(String id, {required String method, required DateTime? startMonth, required DateTime? endMonth});

  /// 支払い方法（'' は口座振替、ほかはカード名）。無い ID なら何もしない
  void setSubscriptionMethod(String id, String method);

  void removeSubscription(String id);

  // ───── ローン ─────

  /// ローンを足し、銀行確定の行との紐づけを照合し直す（回数は 1 以上・返済日は 1〜31・開始は月の 1 日）。
  /// 頭金も同じ取引で入れる（[downPaymentMethod] は '' = 口座から、カード名 = そのカード）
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
  });

  /// 同じ ID のローンに [edit] を当てて保存し、銀行確定の行との紐づけを照合し直す。
  /// 💡 [edit] は変えた写し（copyWith）を返す。取引の中で呼ぶ（取り込み中なら呼ばずに断る）。
  /// そのローンがもう無ければ（取り込みで置き換わった・消された）何もしない（保存しない）
  void updateLoan(String id, Loan Function(Loan loan) edit);

  void removeLoan(String id);

  /// 銀行確定の請求元の名前をローンに紐づける（同じ請求元は他のローンから外す）。
  /// 口座払いの返済・頭金が無いローンには紐づけない。無い ID なら StateError
  void linkBankBillingToLoan(String name, String loanId);

  /// 紐づけを外し、そのローンへの自動の紐づけもやめる（次の起動・取り込みで戻さない）。無い ID なら StateError
  void unlinkBankBillingFromLoan(String loanId, String name);

  // ───── 予定支出 ─────

  void addPlannedExpense({required String title, required int amount, required DateTime date, bool monthly = false});

  /// 予定支出と、その払い済みの記録を消す
  void removePlannedExpense(String id);

  /// 無い ID なら StateError
  void updatePlannedExpense(String id,
      {required String title, required int amount, required DateTime date, required bool monthly});

  /// 払い済みの印だけを付ける（残高は動かさない。予想から外れる）
  void markPlannedExpensePaid(String id, DateTime date);
}
