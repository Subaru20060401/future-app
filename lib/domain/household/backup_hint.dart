import 'household_data.dart';

/// 消えたら困るくらい入力が貯まっているか（バックアップの案内を出すかどうか）。
/// 💡 使い始めてすぐ・試しに触っただけの人には出さない
bool worthBackingUp(HouseholdData d) =>
    d.payments.length + d.balanceHistory.length + d.shifts.values.fold(0, (n, day) => n + day.length) >= 10;
