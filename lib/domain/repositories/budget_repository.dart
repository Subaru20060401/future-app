// 💡 予算（支出の内訳のラベルごとの月の上限）と目標貯金の Repository の抽象（実装は lib/data/repositories）。
abstract interface class BudgetRepository {
  /// 0 以下なら予算を外す
  void setBudget(String category, int amount);

  /// 目標額（0 は未設定）と目標の年月（その月末までに達成したい）
  void setGoal(int amount, DateTime? date);
}
