import 'dart:async';
import '../core/network/transactions_repository.dart';
import 'session_change_notifier.dart';
import '../models/finance_category.dart';
import '../models/finance_transaction.dart';

class TransactionsProvider extends SessionChangeNotifier {
  TransactionsProvider({TransactionsRepository? repository})
      : _repository = repository ?? ApiTransactionsRepository() {
    final repo = _repository;
    if (repo is OfflineTransactionsRepository) {
      _revision = repo.service.dataRevision;
      syncError = repo.service.lastError;
      repo.service.addListener(_onServiceChanged);
    }
  }
  final TransactionsRepository _repository;

  List<FinanceTransaction> transactions = const [];
  List<FinanceCategory> categories = const [];
  bool isLoading = false;
  bool isSaving = false;
  String? error;
  String? saveError;
  String? _ownerUid;
  int _revision = 0;
  int _loadId = 0;
  String? syncError;

  void _onServiceChanged() {
    final repo = _repository;
    if (repo is OfflineTransactionsRepository &&
        syncError != repo.service.lastError) {
      syncError = repo.service.lastError;
      notifyListeners();
    }
    if (repo is OfflineTransactionsRepository &&
        _revision != repo.service.dataRevision) {
      _revision = repo.service.dataRevision;
      unawaited(load(refresh: false));
    }
  }

  Future<void> retry() async {
    final repo = _repository;
    if (repo is OfflineTransactionsRepository) {
      unawaited(repo.service.syncNow());
    }
    await load(refresh: false);
  }

  Future<void> load({bool refresh = true}) async {
    final loadId = ++_loadId;
    final uid = _repository.activeUserUid;
    if (_ownerUid != uid) {
      transactions = const [];
      categories = const [];
      _ownerUid = uid;
    }
    isLoading = true;
    error = null;
    notifyListeners();
    try {
      final results = await Future.wait([
        _repository.getTransactions(),
        _repository.getCategories(),
      ]).timeout(const Duration(seconds: 10));
      if (loadId != _loadId || uid != _repository.activeUserUid) return;
      transactions = results[0] as List<FinanceTransaction>;
      categories = results[1] as List<FinanceCategory>;
      final repo = _repository;
      if (refresh && repo is OfflineTransactionsRepository) {
        repo.service.requestRefresh();
      }
    } catch (e) {
      if (loadId == _loadId) error = transactionErrorMessage(e);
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
    if (repo is OfflineTransactionsRepository) {
      repo.service.removeListener(_onServiceChanged);
    }
    _loadId++;
    super.dispose();
  }

  Future<bool> create({
    required double amount,
    required String type,
    required int categoryId,
    required String? note,
    required DateTime date,
  }) async {
    isSaving = true;
    saveError = null;
    notifyListeners();
    try {
      await _repository.createTransaction(
        amount: amount,
        type: type,
        categoryId: categoryId,
        note: note,
        date: date,
      );
      await load();
      return true;
    } catch (e) {
      saveError = transactionErrorMessage(e);
      return false;
    } finally {
      isSaving = false;
      notifyListeners();
    }
  }

  Future<bool> update(int id,
      {required double amount,
      required String type,
      required int categoryId,
      required String? note,
      required DateTime date}) async {
    isSaving = true;
    saveError = null;
    notifyListeners();
    try {
      await _repository.updateTransaction(id,
          amount: amount,
          type: type,
          categoryId: categoryId,
          note: note,
          date: date);
      await load();
      return true;
    } catch (e) {
      saveError = transactionErrorMessage(e);
      return false;
    } finally {
      isSaving = false;
      notifyListeners();
    }
  }

  Future<bool> delete(int id) async {
    isSaving = true;
    saveError = null;
    notifyListeners();
    try {
      await _repository.deleteTransaction(id);
      await load();
      return true;
    } catch (e) {
      saveError = transactionErrorMessage(e);
      return false;
    } finally {
      isSaving = false;
      notifyListeners();
    }
  }
}
