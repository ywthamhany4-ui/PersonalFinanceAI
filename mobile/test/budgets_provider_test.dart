import 'package:flutter_test/flutter_test.dart';
import 'package:personal_finance_ai/core/network/budgets_repository.dart';
import 'package:personal_finance_ai/models/finance_budget.dart';
import 'package:personal_finance_ai/models/finance_category.dart';
import 'package:personal_finance_ai/providers/budgets_provider.dart';

class FakeBudgetsRepository implements BudgetsRepository {
  @override
  String? get activeUserUid => 'test-user';
  final List<FinanceBudget> stored = [];
  int listCalls = 0;
  int? deletedId;

  @override
  Future<List<FinanceBudget>> getBudgets() async {
    listCalls++;
    return List.of(stored);
  }

  @override
  Future<List<FinanceCategory>> getCategories() async =>
      const [FinanceCategory(id: 4, name: 'طعام', type: 'expense')];

  @override
  Future<void> saveBudget({int? id, required double amount, required int month, required int year, required int? categoryId}) async {
    final budget = FinanceBudget(
      id: id ?? 9,
      amount: amount,
      month: month,
      year: year,
      categoryId: categoryId,
      spent: 12,
      remaining: amount - 12,
      usagePercent: 12 / amount * 100,
    );
    stored.removeWhere((item) => item.id == budget.id);
    stored.add(budget);
  }

  @override
  Future<void> deleteBudget(int id) async {
    deletedId = id;
    stored.removeWhere((item) => item.id == id);
  }
}

void main() {
  test('creates, reloads and deletes a budget', () async {
    final repository = FakeBudgetsRepository();
    final provider = BudgetsProvider(repository: repository);
    await provider.load();
    expect(provider.categories.single.id, 4);

    final saved = await provider.save(amount: 100, month: 12, year: 2026, categoryId: 4);
    expect(saved, isTrue);
    expect(provider.budgets.single.remaining, 88);
    expect(repository.listCalls, 2);

    final deleted = await provider.delete(9);
    expect(deleted, isTrue);
    expect(repository.deletedId, 9);
    expect(provider.budgets, isEmpty);
    provider.dispose();
  });
}
