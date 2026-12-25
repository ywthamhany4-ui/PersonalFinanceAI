import 'dart:async';
import 'session_change_notifier.dart';
import '../core/network/analytics_repository.dart';
import '../models/analytics_report.dart';

class AnalyticsProvider extends SessionChangeNotifier {
  AnalyticsProvider({AnalyticsRepository? repository})
      : _repository = repository ?? ApiAnalyticsRepository() {
    final now = DateTime.now();
    selectedMonth = DateTime(now.year, now.month);
    final repo = _repository;
    if (repo is OfflineAnalyticsRepository) {
      _dataRevision = repo.service.dataRevision;
      _analyticsRevision = repo.service.analyticsRevision;
      repo.service.addListener(_onServiceChanged);
    }
  }

  final AnalyticsRepository _repository;
  late DateTime selectedMonth;
  AnalyticsReport? report;
  bool isLoading = false;
  String? error;
  String? _ownerUid;
  int _loadId = 0;
  int _dataRevision = 0;
  int _analyticsRevision = 0;

  void _onServiceChanged() {
    final repo = _repository;
    if (repo is! OfflineAnalyticsRepository) return;
    final dataChanged = _dataRevision != repo.service.dataRevision;
    final reportChanged = _analyticsRevision != repo.service.analyticsRevision;
    _dataRevision = repo.service.dataRevision;
    _analyticsRevision = repo.service.analyticsRevision;
    final nextError =
        repo.service.analyticsError(selectedMonth.month, selectedMonth.year);
    if (dataChanged || reportChanged) {
      unawaited(load(refresh: dataChanged));
    } else if (error != nextError && nextError != null) {
      error = nextError;
      notifyListeners();
    }
  }

  Future<void> selectMonth(DateTime value) async {
    final next = DateTime(value.year, value.month);
    if (next.year != selectedMonth.year || next.month != selectedMonth.month) {
      report = null;
    }
    selectedMonth = next;
    await load();
  }

  Future<void> load({bool refresh = true}) async {
    final loadId = ++_loadId;
    final uid = _repository.activeUserUid;
    final month = selectedMonth;
    if (_ownerUid != uid) {
      report = null;
      _ownerUid = uid;
    }
    isLoading = true;
    error = null;
    notifyListeners();
    try {
      final result = await _repository
          .loadReport(month: month.month, year: month.year)
          .timeout(const Duration(seconds: 10));
      if (loadId != _loadId || uid != _repository.activeUserUid) return;
      report = result;
      final repo = _repository;
      if (repo is OfflineAnalyticsRepository) {
        error = repo.service.analyticsError(month.month, month.year);
        if (refresh) {
          unawaited(
              repo.service.requestAnalyticsRefresh(month.month, month.year));
        }
      }
    } catch (e) {
      if (loadId == _loadId) error = analyticsErrorMessage(e);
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
    if (repo is OfflineAnalyticsRepository) {
      repo.service.removeListener(_onServiceChanged);
    }
    _loadId++;
    super.dispose();
  }
}
