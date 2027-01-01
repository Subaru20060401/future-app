// 💡 支払い管理の画面の枠（上のバーの印）の ViewModel（Phase 5-5b）。
//   ・「メールの請求名を確認」の印＝対応を選んでいない請求名があるか
//   ・ゴミ箱の印＝削除した明細の件数
//   💡 値が変わったときだけ枠を作り直す（中のタブは自分の ViewModel を見る）
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/providers.dart';

/// 上のバーの印
typedef PaymentScreenBadges = ({bool hasUnregisteredNames, int trashCount});

final paymentScreenBadgesProvider = Provider.autoDispose<PaymentScreenBadges>((ref) {
  final calc = ref.watch(householdCalcProvider);
  return (hasUnregisteredNames: calc.unregisteredCardNames.isNotEmpty, trashCount: calc.trashedPayments.length);
});
