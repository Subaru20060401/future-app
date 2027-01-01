// 💡 残高を「増減で」動かす前に、それまでのデビットの利用を残高（currentBalance）から引いて、台帳（debit_ledger.dart）に移す。
//   いまの残高（effectiveBalance）は変わらない。
//   ⚠️ 残高そのものを入力するときは呼ばない（通帳の値には、もう入っている）
import '../forecast/forecast_engine.dart';
import '../models/models.dart';
import 'debit_ledger.dart';
import 'household_calc.dart';
import 'household_state.dart';

/// ⚠️ 残高を動かす前の値で判定する（呼ぶ側は、畳み込んでから動かす）
void foldDebits(HouseholdState s, DateTime now) {
  final forecast = HouseholdCalc(s.view(), now).forecast;
  s.currentBalance = forecast.effectiveBalance;
  putDebitLedger(s, forecast, forecast.debitsSinceEntered);
}

/// 台帳のうち、残高を入力したあとの分を [debits] にそろえる（消した・直した利用の行は、いまの残高に戻したので残さない）
void putDebitLedger(HouseholdState s, ForecastEngine forecast, Iterable<Payment> debits) => s.foldedDebitKeys
  ..removeWhere((k) => switch (debitLedgerEntryOf(k)) { final e? => forecast.afterSnapshot(e.date), null => false })
  ..addAll(debitLedgerKeysOf(debits));
