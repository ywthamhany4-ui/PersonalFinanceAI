import '../../models/finance_category.dart';
import '../../models/finance_transaction.dart';
import 'api_client.dart';
import '../offline/offline_finance_service.dart';

abstract interface class TransactionsRepository {
  String? get activeUserUid;
  Future<List<FinanceTransaction>> getTransactions();
  Future<List<FinanceCategory>> getCategories();
  Future<void> createTransaction({
    required double amount,
    required String type,
    required int categoryId,
    required String? note,
    required DateTime date,
  });
  Future<void> updateTransaction(int id,
      {required double amount,
      required String type,
      required int categoryId,
      required String? note,
      required DateTime date});
  Future<void> deleteTransaction(int id);
}

class OfflineTransactionsRepository implements TransactionsRepository {
  OfflineTransactionsRepository(this.service);
  final OfflineFinanceService service;
  @override
  String? get activeUserUid => service.activeUserUid;
  @override
  Future<List<FinanceTransaction>> getTransactions() => service.transactions();
  @override
  Future<List<FinanceCategory>> getCategories() => service.cachedCategories();
  @override
  Future<void> createTransaction(
          {required double amount,
          required String type,
          required int categoryId,
          required String? note,
          required DateTime date}) =>
      service.createTransaction(
          amount: amount,
          type: type,
          categoryId: categoryId,
          note: note,
          date: date);
  @override
  Future<void> updateTransaction(int id,
          {required double amount,
          required String type,
          required int categoryId,
          required String? note,
          required DateTime date}) =>
      service.updateTransaction(id,
          amount: amount,
          type: type,
          categoryId: categoryId,
          note: note,
          date: date);
  @override
  Future<void> deleteTransaction(int id) => service.deleteTransaction(id);
}

class ApiTransactionsRepository implements TransactionsRepository {
  ApiTransactionsRepository({ApiClient? apiClient})
      : _api = apiClient ?? ApiClient();
  final ApiClient _api;
  @override
  String? get activeUserUid => null;

  @override
  Future<List<FinanceTransaction>> getTransactions() async {
    final response = await _api.dio.get<List<dynamic>>(
      '/transactions',
      queryParameters: const {'limit': 100, 'offset': 0},
    );
    return (response.data ?? const [])
        .map((item) =>
            FinanceTransaction.fromJson(Map<String, dynamic>.from(item as Map)))
        .toList();
  }

  @override
  Future<List<FinanceCategory>> getCategories() async {
    final response = await _api.dio.get<List<dynamic>>('/categories');
    return (response.data ?? const [])
        .map((item) =>
            FinanceCategory.fromJson(Map<String, dynamic>.from(item as Map)))
        .toList();
  }

  @override
  Future<void> createTransaction({
    required double amount,
    required String type,
    required int categoryId,
    required String? note,
    required DateTime date,
  }) async {
    await _api.dio.post('/transactions', data: {
      'amount': amount.toStringAsFixed(2),
      'type': type,
      'category_id': categoryId,
      'note': note?.trim().isEmpty == true ? null : note?.trim(),
      'transaction_date': date.toIso8601String().split('T').first,
    });
  }

  @override
  Future<void> updateTransaction(int id,
      {required double amount,
      required String type,
      required int categoryId,
      required String? note,
      required DateTime date}) async {
    await _api.dio.patch('/transactions/$id', data: {
      'amount': amount.toStringAsFixed(2),
      'type': type,
      'category_id': categoryId,
      'note': note,
      'transaction_date': date.toIso8601String().split('T').first
    });
  }

  @override
  Future<void> deleteTransaction(int id) =>
      _api.dio.delete<void>('/transactions/$id');
}

String transactionErrorMessage(Object error) {
  if (error is CategoryCatalogException) return error.message;
  return apiFailureMessage(error);
}
