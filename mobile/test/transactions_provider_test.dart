import 'package:flutter_test/flutter_test.dart';
import 'package:personal_finance_ai/core/network/transactions_repository.dart';
import 'package:personal_finance_ai/models/finance_category.dart';
import 'package:personal_finance_ai/models/finance_transaction.dart';
import 'package:personal_finance_ai/providers/transactions_provider.dart';

class FakeTransactionsRepository implements TransactionsRepository {
  @override
  String? get activeUserUid => 'test-user';
  final List<FinanceTransaction> stored = [];
  int listCalls = 0;
  Map<String, Object?>? lastPayload;

  @override
  Future<List<FinanceTransaction>> getTransactions() async {
    listCalls++;
    return List.of(stored);
  }

  @override
  Future<List<FinanceCategory>> getCategories() async =>
      const [FinanceCategory(id: 3, name: 'طعام', type: 'expense')];

  @override
  Future<void> createTransaction({
    required double amount,
    required String type,
    required int categoryId,
    required String? note,
    required DateTime date,
  }) async {
    lastPayload = {
      'amount': amount,
      'type': type,
      'category_id': categoryId,
      'note': note,
      'date': date,
    };
    stored.add(FinanceTransaction(
      id: 7,
      amount: amount,
      type: type,
      categoryId: categoryId,
      note: note,
      date: date,
    ));
  }

  @override
  Future<void> updateTransaction(int id, {required double amount, required String type, required int categoryId, required String? note, required DateTime date}) async {}

  @override
  Future<void> deleteTransaction(int id) async {}
}

void main() {
  test('loads transactions and refreshes the list after creation', () async {
    final repository = FakeTransactionsRepository();
    final provider = TransactionsProvider(repository: repository);
    await provider.load();
    expect(provider.categories.single.name, 'طعام');
    expect(provider.transactions, isEmpty);

    final saved = await provider.create(
      amount: 125.5,
      type: 'expense',
      categoryId: 3,
      note: 'غداء',
      date: DateTime(2026, 12, 23),
    );
    expect(saved, isTrue);
    expect(repository.lastPayload?['category_id'], 3);
    expect(provider.transactions.single.id, 7);
    expect(repository.listCalls, 2);
    provider.dispose();
  });
}
