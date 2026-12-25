import 'dart:async';
import 'session_change_notifier.dart';
import '../core/network/api_client.dart';
import '../models/dashboard_summary.dart';
import '../core/offline/offline_finance_service.dart';

abstract interface class DashboardRepository {
  String? get activeUserUid;
  Future<DashboardSummary> load();
}

class OfflineDashboardRepository implements DashboardRepository {
  OfflineDashboardRepository(this.service);
  final OfflineFinanceService service;
  @override
  String? get activeUserUid => service.activeUserUid;
  @override
  Future<DashboardSummary> load() => service.dashboard();
}

class DashboardProvider extends SessionChangeNotifier {
  DashboardProvider({ApiClient? apiClient, DashboardRepository? repository})
      : _api = apiClient ?? ApiClient(),
        _repository = repository {
    final repo = _repository;
    if (repo is OfflineDashboardRepository) {
      _revision = repo.service.dataRevision;
      syncError = repo.service.lastError;
      repo.service.addListener(_onServiceChanged);
    }
  }

  final ApiClient _api;
  final DashboardRepository? _repository;
  String? _ownerUid;
  int _revision = 0;
  int _loadId = 0;
  DateTime? lastUpdated;
  String? syncError;
  bool isLoading = false;
  String? error;
  DashboardSummary? summary;

  void _onServiceChanged() {
    final repo = _repository;
    if (repo is OfflineDashboardRepository &&
        syncError != repo.service.lastError) {
      syncError = repo.service.lastError;
      notifyListeners();
    }
    if (repo is OfflineDashboardRepository &&
        _revision != repo.service.dataRevision) {
      _revision = repo.service.dataRevision;
      unawaited(load(refresh: false));
    }
  }

  Future<void> retry() async {
    final repo = _repository;
    if (repo is OfflineDashboardRepository) {
      unawaited(repo.service.syncNow());
    }
    await load(refresh: false);
  }

  Future<void> load({bool refresh = true}) async {
    final loadId = ++_loadId;
    final uid = _repository?.activeUserUid;
    if (_ownerUid != uid) {
      summary = null;
      error = null;
      _ownerUid = uid;
    }
    isLoading = true;
    error = null;
    notifyListeners();
    try {
      if (_repository != null) {
        final result =
            await _repository.load().timeout(const Duration(seconds: 10));
        if (loadId != _loadId || uid != _repository.activeUserUid) return;
        summary = result;
        final repo = _repository;
        if (repo is OfflineDashboardRepository) {
          lastUpdated = repo.service.successfulSyncForCurrentUser;
          if (refresh) repo.service.requestRefresh();
        }
      } else {
        final response = await _api.dio.get('/dashboard');
        summary = DashboardSummary.fromJson(
            Map<String, dynamic>.from(response.data as Map));
      }
    } catch (failure) {
      if (loadId == _loadId) error = apiFailureMessage(failure);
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
    if (repo is OfflineDashboardRepository) {
      repo.service.removeListener(_onServiceChanged);
    }
    _loadId++;
    super.dispose();
  }
}
