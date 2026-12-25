import 'dart:async';
import 'session_change_notifier.dart';
import '../core/network/budgets_repository.dart';
import '../models/finance_budget.dart';
import '../models/finance_category.dart';

class BudgetsProvider extends SessionChangeNotifier {
  BudgetsProvider({BudgetsRepository? repository})
      : _repository = repository ?? ApiBudgetsRepository() {
    final repo = _repository;
    if (repo is OfflineBudgetsRepository) {
      _revision = repo.service.dataRevision;
      repo.service.addListener(_onServiceChanged);
    }
  }
  final BudgetsRepository _repository;

  List<FinanceBudget> budgets = const [];
  List<FinanceCategory> categories = const [];
  bool isLoading = false;
  bool isSaving = false;
  String? error;
  String? mutationError;
  String? _ownerUid;
  int _revision = 0;
  int _loadId = 0;

  void _onServiceChanged() {
    final repo = _repository;
    if (repo is OfflineBudgetsRepository &&
        _revision != repo.service.dataRevision) {
      _revision = repo.service.dataRevision;
      unawaited(load(refresh: false));
    }
  }

  Future<void> load({bool refresh = true}) async {
    final loadId = ++_loadId;
    final uid = _repository.activeUserUid;
    if (_ownerUid != uid) {
      budgets = const [];
      categories = const [];
      _ownerUid = uid;
    }
    isLoading = true;
    error = null;
    notifyListeners();
    try {
      final result = await Future.wait(
              [_repository.getBudgets(), _repository.getCategories()])
          .timeout(const Duration(seconds: 10));
      if (loadId != _loadId || uid != _repository.activeUserUid) return;
      budgets = result[0] as List<FinanceBudget>;
      categories = result[1] as List<FinanceCategory>;
      final repo = _repository;
      if (refresh && repo is OfflineBudgetsRepository) {
        repo.service.requestRefresh();
      }
    } catch (e) {
      if (loadId == _loadId) error = budgetErrorMessage(e);
    } finally {
      if (loadId == _loadId) {
        isLoading = false;
        notifyListeners();
      }
    }
  }

  @override
  void dispose() {
    final repo = _repository;
    if (repo is OfflineBudgetsRepository) {
      repo.service.removeListener(_onServiceChanged);
    }
    _loadId++;
    super.dispose();
  }

  Future<bool> save(
      {int? id,
      required double amount,
      required int month,
      required int year,
      required int? categoryId}) async {
    isSaving = true;
    mutationError = null;
    notifyListeners();
    try {
      await _repository.saveBudget(
          id: id,
          amount: amount,
          month: month,
          year: year,
          categoryId: categoryId);
      await load();
      return true;
    } catch (e) {
      mutationError = budgetErrorMessage(e);
      return false;
    } finally {
      isSaving = false;
      notifyListeners();
    }
  }

  Future<bool> delete(int id) async {
    isSaving = true;
    mutationError = null;
    notifyListeners();
    try {
      await _repository.deleteBudget(id);
      await load();
      return true;
    } catch (e) {
      mutationError = budgetErrorMessage(e);
      return false;
    } finally {
      isSaving = false;
      notifyListeners();
    }
  }
}
