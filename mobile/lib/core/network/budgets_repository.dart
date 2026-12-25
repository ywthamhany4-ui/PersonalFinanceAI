import 'package:dio/dio.dart';
import '../../models/finance_budget.dart';
import '../../models/finance_category.dart';
import 'api_client.dart';
import '../offline/offline_finance_service.dart';

abstract interface class BudgetsRepository {
  String? get activeUserUid;
  Future<List<FinanceBudget>> getBudgets();
  Future<List<FinanceCategory>> getCategories();
  Future<void> saveBudget(
      {int? id,
      required double amount,
      required int month,
      required int year,
      required int? categoryId});
  Future<void> deleteBudget(int id);
}

class OfflineBudgetsRepository implements BudgetsRepository {
  OfflineBudgetsRepository(this.service);
  final OfflineFinanceService service;
  @override
  String? get activeUserUid => service.activeUserUid;
  @override
  Future<List<FinanceBudget>> getBudgets() => service.budgets();
  @override
  Future<List<FinanceCategory>> getCategories() =>
      service.cachedCategories().then((items) =>
          items.where((category) => category.type == 'expense').toList());
  @override
  Future<void> saveBudget(
          {int? id,
          required double amount,
          required int month,
          required int year,
          required int? categoryId}) =>
      service.saveBudget(
          id: id,
          amount: amount,
          month: month,
          year: year,
          categoryId: categoryId);
  @override
  Future<void> deleteBudget(int id) => service.deleteBudget(id);
}

class ApiBudgetsRepository implements BudgetsRepository {
  ApiBudgetsRepository({ApiClient? apiClient})
      : _api = apiClient ?? ApiClient();
  final ApiClient _api;
  @override
  String? get activeUserUid => null;

  @override
  Future<List<FinanceBudget>> getBudgets() async {
    final response = await _api.dio.get<List<dynamic>>('/budgets');
    return (response.data ?? const [])
        .map((item) =>
            FinanceBudget.fromJson(Map<String, dynamic>.from(item as Map)))
        .toList(growable: false);
  }

  @override
  Future<List<FinanceCategory>> getCategories() async {
    final response = await _api.dio.get<List<dynamic>>('/categories');
    return (response.data ?? const [])
        .map((item) =>
            FinanceCategory.fromJson(Map<String, dynamic>.from(item as Map)))
        .where((category) => category.type == 'expense')
        .toList(growable: false);
  }

  @override
  Future<void> saveBudget(
      {int? id,
      required double amount,
      required int month,
      required int year,
      required int? categoryId}) async {
    final body = {
      'amount': amount.toStringAsFixed(2),
      'month': month,
      'year': year,
      'category_id': categoryId
    };
    if (id == null) {
      await _api.dio.post('/budgets', data: body);
    } else {
      await _api.dio.patch('/budgets/$id', data: body);
    }
  }

  @override
  Future<void> deleteBudget(int id) async {
    await _api.dio.delete<void>('/budgets/$id');
  }
}

String budgetErrorMessage(Object error) {
  if (error is DioException && error.response?.statusCode == 409) {
    return 'توجد ميزانية بالفعل لهذا الشهر والتصنيف.';
  }
  return apiFailureMessage(error);
}
