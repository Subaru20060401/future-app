// 💡 計算・画面が読む見え方（HouseholdData）に、家計データ（HouseholdState）のどの項目を出しているか（Phase 5）。
//   ViewModel は見え方だけを読む（正本を直接読まない）。画面を移すときに要る項目を足していく。
//   ⚠️ 見え方に足すときは、下の「まだ出していない」から消す（出し忘れ・消し忘れをこのテストで気づく）
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('家計データの項目のうち、見え方にまだ出していないものは決めたものだけ', () {
    final state = File('lib/domain/household/household_state.dart').readAsStringSync().split('class HouseholdState')[1];
    final stateFields = {
      for (final m in RegExp(r'^  (?:final |late )?[\w<>, ?]+ (\w+)(?: =|;)', multiLine: true).allMatches(state)) m.group(1)!,
    };
    final data = File('lib/domain/household/household_data.dart').readAsStringSync();
    final viewFields = {
      for (final m in RegExp(r'^  final [\w<>, ?]+ (\w+);', multiLine: true).allMatches(data)) m.group(1)!,
    };
    expect(viewFields.difference(stateFields), isEmpty, reason: '見え方にだけある項目');
    const notYet = {
      'dataUpdatedAt', // 変更時刻（同期の判定。Phase 5-7・6）
      'todos', // やること（Phase 5-3）
      'calendarAutoSync', 'specialCalendarIds', 'specialCalendarSigs', // カレンダーへの書き出し（Phase 5-4）
      'paymentNotes', 'amazonCardOverrides', 'convertedPaymentKeys', 'convertedSourceIds', // 明細の記録（Phase 5-5）
      'deletedSourceIds', 'deletedDupKeys', 'gmailFirstSyncDone', // Gmail の作り直しの記録（画面では使わない）
      'handledDepositIds', 'walletCash', // 入金のお知らせ・財布（Phase 5-5・5-6）
    };
    expect(stateFields.difference(viewFields), notYet);
  });
}
