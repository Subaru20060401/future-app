// 💡 口座のお金の出入りの Repository の抽象（設計 §1・§15 A2。実装は lib/data/repositories）。
//   残高・財布・ATM の引き出し・入出金の履歴・入金（通知・PayPay の出金）・確認待ちの引き落としの処理・
//   給料と予定入金の受け取り・予定支出の「払った」・実給料。
//   ⚠️ 確認待ちは二重に引かない: 同じ ID の引き落としは一度だけ（applyDraw・skipDraw は処理済みなら何もしない）。
//     判定は取引の中で行う（画面・古い画面からの再操作・連打でも二重に引かない）。
//   ⚠️ 入金も二重に足さない: 同じお知らせ・同じ勤務先の同じ月の給料・予定入金の同じ回は一度だけ（false＝何もしなかった）。
//     同じ金額でも別の入金なら、別のお知らせ・手入力・別の予定入金としてそれぞれ足せる。
//   ⚠️ 残高を「増減で」動かす前に、それまでのデビットの利用を残高へ畳み込む（基準日が進むと、それより前のデビットは
//     反映済みとみなされるため）。手で残高を書き直したときは畳み込まずに「済み」とだけ記録する（引くと二重になる）。
//   ⚠️ 受け取り・引き落としの操作には、**画面が見せた内容**（ID・金額・日付）をそのまま渡す（GPT 再レビュー R2）。
//     取引の中で最新の内容と比べ、変わっていれば何もせず false（開いたままの画面の古い金額・古い日付で残高を動かさない）。
//     利用者が実際の額を入力できる操作では、その額を actual として見込みと分けて渡す
//     （見込みが変わっていても、相手（ID・日付）が同じなら入力した額で受け取る・引く）。
import '../models/models.dart';
import '../pending/pending.dart' show DrawReflection, OverpaidDraw, PendingDraw;

export '../pending/pending.dart' show DrawReflection, OverpaidDraw, PendingDraw;

/// 画面が見せた給料日 1 つ（支払月＝どの給料か・入金日。lib/domain/income/paydays.dart）
typedef SeenPayday = ({String workplaceId, DateTime payMonth, DateTime payDate});

/// 画面が見せた給料 1 件（給料日と見込みの額）
typedef SeenSalary = ({String workplaceId, DateTime payMonth, DateTime payDate, int amount});

/// 入出金の取り消しの結果
enum UndoOutcome {
  done,

  /// 残高は戻した。どの月の給料か分からない以前の版の行なので、受け取り済みの印は残した
  doneSalaryStillMarked,

  /// その行がもう無い（取り消し済み）
  notFound,

  /// 何もしていない。この引き落としで多く引いた分を、残高に戻してある（先に、戻した方の行を取り消してもらう）
  returnedFirst,
}

abstract interface class BalanceRepository {
  // ───── 残高・財布 ─────

  /// 手で書いた残高（通帳の値）。その時点までのデビットは「済み」にし、予想の基準日と入力した時刻を今にする
  void updateBalance(int balance);

  /// 財布の現金（口座の予想には入れない）
  void updateWalletCash(int amount);

  /// 口座からの支払いを手で引く。0 円なら何もしない
  void subtractFromBalance(int amount, {String label = '手入力'});

  /// ATM で引き出した＝口座から引いて財布に足す（金額が正のとき。履歴にも残す）
  void addWithdrawal({required DateTime date, required int amount, String memo = ''});

  /// 引き出しを消し、登録したときに動かした分だけ口座と財布を戻す。無い ID なら何もしない
  void removeWithdrawal(String id);

  // ───── 入出金の履歴 ─────

  /// 過去の入金・引き落としを履歴だけに書き足す（残高は変えない）。0 円以下なら何もしない
  void addPastBalanceEntry({
    required BalanceEntryKind kind,
    required String label,
    required int amount,
    required DateTime at,
    String? workplaceId,
  });

  /// 履歴を取り消して残高を戻し、元の通知・確認待ちも未処理に戻す。無い ID なら何もしない。
  /// 記録だけの行（`recordOnly`。「記録を追加」で書き足した行）は、行を消すだけで残高を動かさない。
  /// 給料・予定入金なら、その月の受け取り済みだけを外す（同じ勤務先のほかの月はそのまま）。
  /// 給料の実給料は、受け取ったあとに直していなければ、受け取る前の値に戻す
  UndoOutcome undoBalanceEntry(String entryId);

  // ───── 入金 ─────

  /// 入金を残高へ足す。[salary]: 給料なら、どの給料か（その勤務月の実給料と、受け取り済みにも記録）。
  /// 0 円・もう受け取った給料・もう無い勤務先・給料日が変わったなら何もせず false
  bool addDeposit(int amount, {SeenPayday? salary, String? label});

  /// メールから見つけた入金通知を足す（処理済み・既にあるものは足さない）。足した件数
  int addDepositNotices(Iterable<({String sourceId, DateTime date})> notices);

  /// 入金通知に金額を入れて残高へ反映する（PayPay の出金の着金なら [transferId] を受け取り済みにする）。
  /// [salary]: 給料なら、どの給料か（⚠️ お知らせの日付から決めつけない）。
  /// 処理済み・もう無いお知らせ、もう受け取った・もう無い給料や出金なら何もせず false。
  /// [prefilled]: 画面が金額欄に入れておいた額（選んだ給料の見込み・出金の額）。[amount] がこの額のまま（利用者が直していない）で、
  /// いまの見込み・出金の額と違うなら、古い額なので何もせず false
  bool applyDepositNotice(String sourceId, int amount, {SeenPayday? salary, String? transferId, int? prefilled});

  /// 入金通知を飛ばす（残高は変えない。同じ通知は二度と出さない）
  void skipDepositNotice(String sourceId);

  /// Gmail から読んだ PayPay の出金を足す（三井住友銀行への出金だけ。同じ取引番号は 1 件。古いものは掃除する）
  void addPayPayTransfers(Iterable<PayPayTransfer> list);

  // ───── 確認待ちの引き落とし ─────

  /// 残高から引いて処理済みにする。実際に処理したら true。
  /// [seen] が、いまの確認待ちに同じ ID・日付・額で無ければ何もせず false（処理済み・元の支払いを消した・変えた・
  /// 見込みが銀行の確定に置き換わった）。[actual]: 利用者が入力した実際の額（入力したときも、[seen] の額は比べる。見せた額についての答えなので。
  /// 0 円なら処理済みにだけする。カードの請求・銀行の確定では、0 円だったことも履歴に残す）。
  /// [reflection]: 画面が見せた「残高に含まれているか」。残高が入れ直されて変わっていたら引かない（二重に引くおそれ）
  bool applyDraw(PendingDraw seen, {required DrawReflection reflection, int? actual});

  /// 残高は変えずに処理済み（確認した）にする。状態を変えたら true。[seen] の条件は applyDraw と同じ
  bool skipDraw(PendingDraw seen);

  /// まとめて引く。1 件ずつ applyDraw と同じ条件で比べ、違うものは飛ばす。引いた件数と金額
  ({int count, int amount}) applyDraws(List<PendingDraw> seen, {required DrawReflection reflection});

  /// まとめて処理済みにする（残高は変えない）。1 件ずつ skipDraw と同じ条件。ただし、残高に入っているか分からない差額は残す。処理した件数（0 なら保存しない）
  int skipDraws(List<PendingDraw> seen);

  /// 確定より多く引いた分を、残高に戻す（入金の行として履歴に残す）。画面が見せたもの（[seen]）と違えば、何もせず false
  bool returnOverpaid(OverpaidDraw seen);

  /// 確定より多く引いているが、残高はそのままでよい（もう聞かない）。[seen] の条件は returnOverpaid と同じ
  bool keepOverpaid(OverpaidDraw seen);

  /// 予定支出の [date] の回を払った（[amount]・[date] は画面が見せた額と日付）。[subtract] なら残高から引く
  /// （確認待ちと同じ ID。二重に引かない）。false なら、もう残高に入っているとして払い済みにだけする。
  /// 処理済み・消した・額か日付が変わった予定支出なら何もせず false
  bool payPlannedExpense(String id, int amount, DateTime date, {required bool subtract});

  /// 払い済みを取り消す（残高から引いていたら、その履歴の取り消しで戻す）
  void unmarkPlannedExpensePaid(String id, DateTime date);

  // ───── 給料・予定入金 ─────

  /// 給料を受け取った（残高に足し、受け取り済み・その勤務月の実給料に記録）。
  /// もう受け取った給料・消した勤務先・給料日が変わった・見込みの額が変わったなら何もせず false。
  /// [actual]: 利用者が入力した実際の額（見込みの額は比べない。0 円以下なら受け取り済みにだけする）
  bool receiveSalary(SeenSalary seen, {int? actual});

  /// 給料はもう入力した残高に入っている（残高は変えず受け取り済みにする）。receiveSalary と同じ条件で false
  bool markSalaryIncluded(SeenSalary seen);

  /// どの給料か決められない以前の記録を、本人が選んだ給料日 [paydays] に決める（候補の中から。複数でもよい）。
  /// 空＝どの給料も受け取っていない（[UnresolvedReceipt.mayBeNone] のときだけ）。残高・基準日・履歴は変えない。
  /// 記録・給料日が画面で見たものから変わっていたら何もせず false
  bool settleSalaryRecord(UnresolvedReceipt seen, List<SeenPayday> paydays);

  /// 以前の版が別の月に書いた実給料（[SettledReceipt.stray]）を、そのままにする（もう聞かない）
  bool keepStraySalary(SettledReceipt seen);

  /// 以前の版が別の月に書いた実給料を、正しい勤務月へ移す（正しい月にもう額があれば、そちらは変えない）。
  /// 書かれていた月は [correctAmount] にする（null なら消して見込みに戻す。正しい月に額があるときは、必ず要る）。
  /// 確かめている間に実給料が変わっていたら何もせず false
  bool moveStraySalary(SettledReceipt seen, {int? correctAmount});

  /// 勤務先の実給料（労働月ごと）。null・0 以下なら消す
  void setActualSalaryOfWorkplace(DateTime month, String wpKey, int? amount);

  void addPlannedIncome({required String title, required int amount, required DateTime date, bool monthly = false});

  /// 渡した項目だけ変える。無い ID なら何もしない
  void updatePlannedIncome(String id, {String? title, int? amount, DateTime? date, bool? monthly});

  /// 予定入金と、その受け取り済みの記録を消す
  void removePlannedIncome(String id);

  /// 予定入金の [date] の回を受け取った（残高に足して履歴に残す。0 円以下なら受け取り済みにだけする）。
  /// [amount]・[date] は画面が見せた額と日付。もう受け取った・スキップした回、消した予定、額か日付を変えた予定なら何もせず false
  bool receivePlannedIncome(String id, int amount, DateTime date);

  /// 予定入金の [date] の回を受け取らなかったことにする（残高は変えない）。receivePlannedIncome と同じ条件で false
  bool skipPlannedIncome(String id, int amount, DateTime date);
}
