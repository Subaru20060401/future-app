import '../../domain/repositories/card_repository.dart';
import '../../domain/rules/billing_rules.dart';
import '../../domain/rules/date_keys.dart';
import '../../money_format.dart';

/// 引かれ方の違う 2 枚（デビットとクレジットなど）を、1 枚にまとめられない理由。まとめられるなら null
String? cardMergeProblem(BillingRules rules, String from, String to) => rules.canMerge(from, to)
    ? null
    : '「$from」は${rules.typeOf(from).label}、「$to」は${rules.typeOf(to).label}です。引かれ方が違うので、まとめていません';

/// 同じ月の請求が片方だけ処理済みで、2 枚のカードを 1 枚にまとめられない理由（カードの設定・請求名の対応づけの画面で使う）
String unsettledBillText(UnsettledBill b) =>
    '「${b.card}」の ${monthDay(b.date)} の引き落とし（${yen(b.amount)}）がまだ処理されていないので、まとめていません。'
    '同じ月の「${b.handled}」は処理済みです。'
    '${b.waiting ? '確認待ちで' : '${monthDay(b.date)} を過ぎると確認待ちに出るので、'}処理してから、もう一度まとめてください';
