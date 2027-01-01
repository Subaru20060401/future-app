// 💡 予算と目標貯金の Repository（Phase 4-6e。AppState の同じ名前のメソッドの本文を移した）。
import '../../domain/repositories/budget_repository.dart';
import '../stores/household_store.dart';

class BudgetRepositoryLocal implements BudgetRepository {
  BudgetRepositoryLocal(this._store);

  final HouseholdStore _store;

  // 💡 カテゴリ名＝支出の内訳のラベル（カード名など。カード名の変更では CardRepository が付け替える）
  @override
  void setBudget(String category, int amount) => _store.transact('予算', (tx) {
        if (amount <= 0) {
          tx.data.budgets.remove(category);
        } else {
          tx.data.budgets[category] = amount;
        }
      });

  @override
  void setGoal(int amount, DateTime? date) => _store.transact('目標貯金', (tx) {
        tx.data.goalAmount = amount;
        tx.data.goalDate = date;
      });

  @override
  void setReserve(int amount) => _store.transact('確保しておきたい金額', (tx) {
        if (tx.data.reserveAmount == amount) return tx.unchanged();
        tx.data.reserveAmount = amount;
      });
}
