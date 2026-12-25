import 'dart:async';
import 'dart:convert';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:dio/dio.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import '../network/api_client.dart';
import '../validation/finance_validation.dart';
import '../../models/analytics_report.dart';
import '../../models/dashboard_summary.dart';
import '../../models/finance_budget.dart';
import '../../models/finance_category.dart';
import '../../models/finance_transaction.dart';
import 'offline_store.dart';
import 'offline_sync_scheduler.dart';
import 'sync_diagnostics.dart';
import 'sync_pause_store.dart';

class _SyncPaused implements Exception {
  const _SyncPaused();
}

typedef UidReader = String? Function();
typedef TokenReader = Future<String?> Function(String uid);
typedef AuthUidChanges = Stream<String?> Function();

class CategoryCatalogException implements Exception {
  const CategoryCatalogException(this.message);
  final String message;
  @override
  String toString() => message;
}

class OfflineFinanceService extends ChangeNotifier {
  OfflineFinanceService({
    required this.store,
    ApiClient? apiClient,
    Connectivity? connectivity,
    UidReader? uidReader,
    TokenReader? tokenReader,
    AuthUidChanges? authUidChanges,
    OfflineSyncScheduler? backgroundScheduler,
    bool backgroundWorker = false,
    SyncDiagnostics? syncDiagnostics,
    SyncPauseStore? syncPauseStore,
    this.syncTimeout = const Duration(minutes: 2),
  })  : _api = apiClient ?? ApiClient(),
        _connectivity = connectivity ?? Connectivity(),
        _uidReader = uidReader,
        _tokenReader = tokenReader,
        _backgroundScheduler = backgroundScheduler,
        _backgroundWorker = backgroundWorker,
        _pauseStore = syncPauseStore ?? FileSyncPauseStore(),
        _syncDiagnostics = syncDiagnostics ?? SyncDiagnostics() {
    _lastObservedUid = activeUserUid;
    final changes = authUidChanges?.call() ??
        (_uidReader == null
            ? FirebaseAuth.instance.authStateChanges().map((user) => user?.uid)
            : null);
    _authSubscription = changes?.listen(
      _onAuthUidChanged,
      onError: (Object error, StackTrace stackTrace) {
        _recordError(error,
            stackTrace: stackTrace, operation: 'observe_auth_state');
      },
    );
  }

  final OfflineStore store;
  final Duration syncTimeout;
  final ApiClient _api;
  final Connectivity _connectivity;
  final UidReader? _uidReader;
  final TokenReader? _tokenReader;
  final OfflineSyncScheduler? _backgroundScheduler;
  final bool _backgroundWorker;
  final SyncDiagnostics _syncDiagnostics;
  final SyncPauseStore _pauseStore;
  bool _syncPaused = true;
  bool _changingPause = false;
  bool _pauseWriteFailed = false;
  int _pauseVersion = 0;
  String? syncPauseError;
  bool get syncPaused => _syncPaused;
  bool get changingSyncPause => _changingPause;
  bool get syncPauseNeedsAttention => syncPauseError != null;
  bool _preservePending() => _syncPaused || _changingPause;
  StreamSubscription<List<ConnectivityResult>>? _connectivitySubscription;
  StreamSubscription<String?>? _authSubscription;
  bool isOnline = false;
  bool isSyncing = false;
  int pendingCount = 0;
  int conflictCount = 0;
  String? lastError;
  String? _syncRunError;
  bool hasClosedDatabaseError = false;
  int dataRevision = 0;
  bool? apiReachable;
  DateTime? lastSuccessfulSync;
  bool syncConfirmedThisSession = false;
  String? _lastSuccessfulSyncUid;
  DateTime? get successfulSyncForCurrentUser =>
      _lastSuccessfulSyncUid == activeUserUid ? lastSuccessfulSync : null;
  DateTime? _lastSyncAttempt;
  Timer? _retryTimer;
  int _retryAttempt = 0;
  bool _retryAllowed = true;
  String? _lastObservedUid;
  Future<void>? _runningSync;
  int _syncAdmissions = 0;
  String? _runningSyncUid;
  CancelToken? _syncCancelToken;
  Future<void> _accountTransition = Future<void>.value();
  bool _disposed = false;

  String? get activeUserUid => _uidReader != null
      ? _uidReader.call()
      : FirebaseAuth.instance.currentUser?.uid;

  Future<void> start() async {
    await _isSyncAllowed();
    try {
      isOnline = _isConnected(await _connectivity.checkConnectivity());
    } catch (_) {
      isOnline = false;
    }
    _connectivitySubscription =
        _connectivity.onConnectivityChanged.listen((results) {
      final connected = _isConnected(results);
      final wasOnline = isOnline;
      isOnline = connected;
      if (!connected) {
        apiReachable = false;
        _retryTimer?.cancel();
      }
      if (!_disposed) notifyListeners();
      if (connected && !wasOnline) unawaited(syncNow());
      if (connected && pendingCount > 0) _scheduleBackgroundSync();
    });
    try {
      await _refreshCounts();
    } catch (error, stackTrace) {
      _recordError(error,
          stackTrace: stackTrace, operation: 'startup_sync_counts');
    }
    if (pendingCount > 0) _scheduleBackgroundSync();
    if (isOnline) unawaited(syncNow());
  }

  Future<void> refreshStatus() => _refreshCounts();

  /// Only an explicit user action may change the persistent pause setting.
  /// Resuming does not itself schedule or start a sync.
  Future<void> setSyncPaused(bool paused) async {
    if (_changingPause) return;
    _changingPause = true;
    _pauseVersion++;
    _syncPaused = true;
    syncPauseError = null;
    _retryTimer?.cancel();
    _queuedSyncUid = null;
    if (paused) _syncCancelToken?.cancel('sync_paused');
    if (!_disposed) notifyListeners();
    try {
      await _pauseStore.setPaused(paused);
      _syncPaused = await _pauseStore.isPaused();
      _pauseWriteFailed = false;
      if (_syncPaused != paused) {
        if (!paused) {
          await _pauseStore.setPaused(true);
          _syncPaused = true;
        }
        syncPauseError = 'تعذر تأكيد إعداد المزامنة. أعد المحاولة.';
      }
    } catch (_) {
      _pauseWriteFailed = true;
      _syncPaused = true;
      syncPauseError =
          'تعذر حفظ إعداد المزامنة. قد تعمل مهمة خلفية مجدولة؛ أعد محاولة الإيقاف.';
    } finally {
      _changingPause = false;
      if (!_disposed) notifyListeners();
    }
  }

  Future<bool> _isSyncAllowed() async {
    if (_disposed ||
        _changingPause ||
        _pauseWriteFailed ||
        syncPauseError != null) {
      return false;
    }
    final version = _pauseVersion;
    bool paused;
    try {
      paused = await _pauseStore.isPaused();
    } catch (_) {
      paused = true;
    }
    if (_disposed || _changingPause || version != _pauseVersion) return false;
    if (_syncPaused != paused) {
      _syncPaused = paused;
      if (paused) {
        _retryTimer?.cancel();
        _syncCancelToken?.cancel('sync_paused');
      }
      if (!_disposed) notifyListeners();
    }
    return !paused;
  }

  Future<void> _requireSyncAllowed(CancelToken? token) async {
    if (!await _isSyncAllowed() || token?.isCancelled == true) {
      token?.cancel('sync_paused');
      throw const _SyncPaused();
    }
  }

  Future<void> get accountTransitionsSettled => _accountTransition;

  Future<void> waitForSyncIdle() async {
    while (_runningSync != null || _syncAdmissions > 0) {
      final running = _runningSync;
      if (running != null) {
        try {
          await running;
        } catch (_) {}
      } else {
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
    }
  }

  void _onAuthUidChanged(String? nextUid) {
    if (_disposed || nextUid == _lastObservedUid) return;
    _lastObservedUid = nextUid;
    lastError = null;
    syncConfirmedThisSession = false;
    lastSuccessfulSync = null;
    _lastSuccessfulSyncUid = null;
    apiReachable = null;
    _lastSyncAttempt = null;
    _retryTimer?.cancel();
    _retryAttempt = 0;
    if (_runningSyncUid != null && _runningSyncUid != nextUid) {
      _syncCancelToken?.cancel('Firebase account changed');
    }
    _accountTransition = _accountTransition
        .catchError((_) {})
        .then((_) => _finishAccountTransition(nextUid));
  }

  Future<void> _finishAccountTransition(String? targetUid) async {
    final running = _runningSync;
    if (running != null) {
      try {
        await running;
      } catch (_) {
        // syncNow records errors and never lets them escape the transition.
      }
    }
    if (_disposed || targetUid != _lastObservedUid) return;
    try {
      await _refreshCounts();
    } catch (error, stackTrace) {
      _recordError(error,
          stackTrace: stackTrace, operation: 'refresh_account_counts');
    }
    if (targetUid != null && isOnline && targetUid == activeUserUid) {
      unawaited(syncNow());
    }
  }

  bool _isConnected(List<ConnectivityResult> results) =>
      results.any((item) => item != ConnectivityResult.none);

  String _requireUid() {
    final uid = activeUserUid;
    if (uid == null || uid.isEmpty) throw StateError('يجب تسجيل الدخول أولاً');
    return uid;
  }

  Future<Options> _options(String uid,
      {String? idempotencyKey, bool syncRequest = false}) async {
    final String? token;
    if (_tokenReader != null) {
      token = await _tokenReader(uid).timeout(const Duration(seconds: 10));
    } else {
      final user = FirebaseAuth.instance.currentUser;
      if (user == null || user.uid != uid) {
        throw StateError('تغير الحساب قبل المزامنة');
      }
      token = await user.getIdToken().timeout(const Duration(seconds: 10));
    }
    if (token == null || token.isEmpty) {
      throw StateError('تعذر الحصول على Firebase ID Token');
    }
    return Options(
      headers: {
        'Authorization': 'Bearer $token',
        if (idempotencyKey != null) 'Idempotency-Key': idempotencyKey,
      },
      extra: {
        'firebaseUid': uid,
        if (syncRequest) 'syncPauseCheck': _isSyncAllowed,
      },
    );
  }

  Future<List<FinanceTransaction>> transactions() async {
    final uid = _requireUid();
    return _runStore('read_transactions', 'transactions_local',
        () => store.transactions(uid));
  }

  Future<List<FinanceCategory>> cachedCategories() {
    final uid = _requireUid();
    return _runStore(
        'read_categories', 'categories_local', () => store.categories(uid));
  }

  /// View loads never wait for network pagination or token acquisition.
  void requestRefresh() {
    if (_disposed ||
        !isOnline ||
        activeUserUid == null ||
        _runningSync != null) {
      return;
    }
    final previous = _lastSyncAttempt;
    if (previous != null &&
        DateTime.now().difference(previous) < const Duration(seconds: 20)) {
      return;
    }
    unawaited(syncNow());
  }

  Future<List<FinanceBudget>> budgets() async {
    final uid = _requireUid();
    return _runStore('read_budgets', 'budgets_local', () => store.budgets(uid));
  }

  Future<List<FinanceCategory>> categories() async {
    final uid = _requireUid();
    final cached = await _runStore(
        'read_categories', 'categories_local', () => store.categories(uid));
    if (isOnline && await _isSyncAllowed()) {
      try {
        final response = await _api.dio.get<List<dynamic>>('/categories',
            options: await _options(uid, syncRequest: true));
        final values = (response.data ?? const [])
            .map((item) => FinanceCategory.fromJson(
                Map<String, dynamic>.from(item as Map)))
            .toList(growable: false);
        if (values.isNotEmpty) {
          await _runStore('save_categories', 'categories_local',
              () => store.replaceCategoryCache(uid, values));
          return values;
        }
        if (cached.isNotEmpty) return cached;
        throw const CategoryCatalogException(
            'الخادم لا يحتوي تصنيفات بعد. تحقّق من تطبيق ترحيل التصنيفات 0002 و0005.');
      } catch (error, stackTrace) {
        _recordError(error,
            stackTrace: stackTrace, operation: 'read_categories');
        if (cached.isNotEmpty) return cached;
        if (error is CategoryCatalogException) rethrow;
        if (_isDatabaseException(error)) rethrow;
        throw const CategoryCatalogException(
            'تعذر تحميل التصنيفات ولا توجد نسخة محلية. اتصل بالخادم وحاول مرة أخرى.');
      }
    }
    if (cached.isNotEmpty) return cached;
    throw const CategoryCatalogException(
        'لا توجد تصنيفات محفوظة على هذا الجهاز. اتصل بالإنترنت وحمّل التصنيفات أولًا.');
  }

  // Catalog changes are online-only. Financial operations can still use
  // the cached catalog offline.
  Future<void> saveCategory(String name, String type, {int? id}) async {
    final uid = _requireUid();
    if (!isOnline) throw StateError('تعديل التصنيفات يتطلب الاتصال بالإنترنت.');
    final options = await _options(uid);
    if (id == null) {
      await _api.dio.post<dynamic>('/categories',
          data: {'name': name, 'type': type}, options: options);
    } else {
      await _api.dio.patch<dynamic>('/categories/$id',
          data: {'name': name}, options: options);
    }
    if (uid == activeUserUid) await categories();
  }

  Future<void> deleteCategory(int id) async {
    final uid = _requireUid();
    if (!isOnline) throw StateError('حذف التصنيفات يتطلب الاتصال بالإنترنت.');
    if (await _runStore('check_category_references', 'categories_local',
        () => store.hasLocalCategoryReferences(uid, id))) {
      throw StateError('التصنيف مستخدم في معاملات أو ميزانيات محلية.');
    }
    await _api.dio
        .delete<dynamic>('/categories/$id', options: await _options(uid));
    if (uid == activeUserUid) await categories();
  }

  Future<void> _validateBeforeSave(String uid, Map<String, Object?> payload,
      {required bool transaction}) async {
    final categories = await _runStore(
        'validate_categories', 'categories_local', () => store.categories(uid));
    if (uid != activeUserUid) throw StateError('تغير الحساب قبل الحفظ.');
    final issues = transaction
        ? validateTransactionPayload(payload, categories)
        : validateBudgetPayload(payload, categories);
    if (issues.isNotEmpty) throw FinanceValidationException(issues.first);
  }

  /// Read-only, local-only summary. Does not synchronize or expose payloads.
  Future<List<PendingValidationSummary>> pendingValidationReport() async {
    final uid = _requireUid();
    final categories = await _runStore(
        'report_categories', 'categories_local', () => store.categories(uid));
    final rows = await _runStore(
        'report_pending', 'offline_outbox', () => store.outbox(uid));
    final summaries = <PendingValidationSummary>[];
    for (final row in rows) {
      if (uid != activeUserUid) throw StateError('تغير الحساب أثناء المراجعة.');
      if (row['entity'] == 'transaction' && row['action'] == 'delete') {
        final localId = row['local_id'];
        final link = localId is int && localId > 0
            ? await _runStore('report_transaction_link', 'transactions_local',
                () => store.transactionLink(uid, localId))
            : null;
        summaries.add(summarizePendingValidation(row, categories,
            localTransaction: link, localLookupPerformed: true));
      } else {
        summaries.add(summarizePendingValidation(row, categories));
      }
    }
    if (uid != activeUserUid) throw StateError('تغير الحساب أثناء المراجعة.');
    return summaries;
  }

  Future<void> createTransaction(
      {required double amount,
      required String type,
      required int categoryId,
      required String? note,
      required DateTime date}) async {
    final uid = _requireUid();
    final payload = _transactionPayload(amount, type, categoryId, note, date);
    await _validateBeforeSave(uid, payload, transaction: true);
    final operationId = OfflineStore.newOperationId();
    await _runStore('create_transaction', 'transactions_local',
        () => store.addTransaction(uid, payload, operationId));
    _scheduleBackgroundSync(uid);
    await _refreshCounts();
    if (!_disposed) notifyListeners();
    if (isOnline) unawaited(syncNow());
  }

  Future<void> updateTransaction(int localId,
      {required double amount,
      required String type,
      required int categoryId,
      required String? note,
      required DateTime date}) async {
    final uid = _requireUid();
    final payload = _transactionPayload(amount, type, categoryId, note, date);
    await _validateBeforeSave(uid, payload, transaction: true);
    await _runStore(
        'update_transaction',
        'transactions_local',
        () => store.updateTransaction(uid, localId, payload,
            preservePending: _preservePending));
    _scheduleBackgroundSync(uid);
    await _refreshCounts();
    if (!_disposed) notifyListeners();
    if (isOnline) unawaited(syncNow());
  }

  Future<void> deleteTransaction(int localId) async {
    final uid = _requireUid();
    await _runStore(
        'delete_transaction',
        'transactions_local',
        () => store.deleteTransaction(uid, localId,
            preservePending: _preservePending));
    _scheduleBackgroundSync(uid);
    await _refreshCounts();
    if (!_disposed) notifyListeners();
    if (isOnline) unawaited(syncNow());
  }

  Map<String, Object?> _transactionPayload(double amount, String type,
          int categoryId, String? note, DateTime date) =>
      {
        'amount': amount.toStringAsFixed(2),
        'type': type,
        'category_id': categoryId,
        'note': note?.trim().isEmpty == true ? null : note?.trim(),
        'transaction_date': date.toIso8601String().split('T').first,
      };

  Future<void> saveBudget(
      {int? id,
      required double amount,
      required int month,
      required int year,
      required int? categoryId}) async {
    final uid = _requireUid();
    final payload = <String, Object?>{
      'amount': amount.toStringAsFixed(2),
      'month': month,
      'year': year,
      'category_id': categoryId,
    };
    await _validateBeforeSave(uid, payload, transaction: false);
    await _runStore(
        'save_budget',
        'budgets_local',
        () => store.saveBudget(uid, id, payload, OfflineStore.newOperationId(),
            preservePending: _preservePending));
    _scheduleBackgroundSync(uid);
    await _refreshCounts();
    notifyListeners();
    if (isOnline) unawaited(syncNow());
  }

  Future<void> deleteBudget(int id) async {
    final uid = _requireUid();
    await _runStore('delete_budget', 'budgets_local',
        () => store.deleteBudget(uid, id, preservePending: _preservePending));
    _scheduleBackgroundSync(uid);
    await _refreshCounts();
    notifyListeners();
    if (isOnline) unawaited(syncNow());
  }

  Future<DashboardSummary> dashboard() async {
    final uid = _requireUid();
    final local = await _runStore('read_dashboard',
        'transactions_local/budgets_local', () => _localDashboard(uid));
    final snapshot = await _runStore('read_snapshot_status', 'offline_cache',
        () => store.cached(uid, 'finance_snapshot'));
    if (snapshot == null &&
        _lastSuccessfulSyncUid != uid &&
        local.recentTransactions.isEmpty &&
        local.income == 0 &&
        local.expenses == 0 &&
        await store.pendingCount(uid) == 0 &&
        await store.conflictCount(uid) == 0) {
      final cached = await _runStore('read_dashboard_cache', 'offline_cache',
          () => store.cached(uid, 'dashboard'));
      if (cached != null) return DashboardSummary.fromJson(cached);
    }
    return local;
  }

  Future<AnalyticsReport> analytics(
      {required int month, required int year}) async {
    final uid = _requireUid();
    final key = 'analytics-$year-$month';
    final local = await _runStore(
        'read_analytics',
        'transactions_local/categories_local',
        () => _localAnalytics(uid, month, year));
    final transactions = await _runStore('read_analytics_transactions',
        'transactions_local', () => store.transactions(uid));
    final cached = await _runStore(
        'read_analytics_cache', 'offline_cache', () => store.cached(uid, key));
    if ((transactions.isEmpty || _freshAnalytics.contains('$uid:$key')) &&
        cached != null &&
        await store.pendingCount(uid) == 0 &&
        await store.conflictCount(uid) == 0) {
      return AnalyticsReport.fromJson(cached);
    }
    return local;
  }

  final Map<String, Future<void>> _analyticsRefreshes = {};
  final Set<String> _freshAnalytics = {};
  final Map<String, String> analyticsErrors = {};
  int analyticsRevision = 0;

  Future<void> requestAnalyticsRefresh(int month, int year) async {
    if (!await _isSyncAllowed()) return;
    return _requestAnalyticsRefresh(month, year);
  }

  Future<void> _requestAnalyticsRefresh(int month, int year) {
    final uid = activeUserUid;
    if (_disposed || !isOnline || uid == null) return Future<void>.value();
    final key = 'analytics-$year-$month';
    final flight = '$uid:$key';
    final existing = _analyticsRefreshes[flight];
    if (existing != null) return existing;
    final revision = dataRevision;
    late final Future<void> run;
    run = () async {
      try {
        final response = await _api.dio.get<Map<String, dynamic>>(
            '/analytics/report',
            queryParameters: {'month': month, 'year': year},
            options: await _options(uid, syncRequest: true));
        final json = Map<String, dynamic>.from(response.data as Map);
        AnalyticsReport.fromJson(json); // Validate before caching.
        if (uid != activeUserUid || revision != dataRevision) return;
        await _runStore('cache_analytics', 'offline_cache',
            () => store.cache(uid, key, json));
        analyticsErrors.remove(flight);
        _freshAnalytics.add(flight);
        analyticsRevision++;
      } catch (error) {
        if (uid == activeUserUid) analyticsErrors[flight] = _errorText(error);
      } finally {
        _analyticsRefreshes.remove(flight);
        if (!_disposed) notifyListeners();
        if (!_disposed && uid == activeUserUid && revision != dataRevision) {
          unawaited(requestAnalyticsRefresh(month, year));
        }
      }
    }();
    _analyticsRefreshes[flight] = run;
    return run;
  }

  String? analyticsError(int month, int year) =>
      analyticsErrors['$activeUserUid:analytics-$year-$month'];

  Future<DashboardSummary> _localDashboard(String uid) async {
    final now = DateTime.now();
    final transactions = await store.transactions(uid);
    final budgets = await store.budgets(uid);
    var income = 0;
    var expenses = 0;
    for (final item in transactions.where(
        (item) => item.date.year == now.year && item.date.month == now.month)) {
      if (item.type == 'income') income += OfflineStore.cents(item.amount);
      if (item.type == 'expense') expenses += OfflineStore.cents(item.amount);
    }
    final currentBudgets = budgets
        .where((item) => item.year == now.year && item.month == now.month)
        .toList();
    final budgetCents = currentBudgets.fold<int>(
        0, (sum, item) => sum + OfflineStore.cents(item.amount));
    return DashboardSummary.fromJson({
      'income': OfflineStore.amount(income),
      'expenses': OfflineStore.amount(expenses),
      'net_balance': OfflineStore.amount(income - expenses),
      'budget':
          currentBudgets.isEmpty ? null : OfflineStore.amount(budgetCents),
      'budget_remaining': currentBudgets.isEmpty
          ? null
          : OfflineStore.amount(budgetCents - expenses),
      'budget_usage_percent':
          budgetCents == 0 ? 0 : expenses * 100 / budgetCents,
      'recent_transactions': transactions
          .take(5)
          .map((item) => {
                'id': item.id,
                'amount': OfflineStore.amount(OfflineStore.cents(item.amount)),
                'type': item.type,
                'note': item.note,
                'transaction_date':
                    item.date.toIso8601String().split('T').first,
              })
          .toList(),
    });
  }

  Future<AnalyticsReport> _localAnalytics(
      String uid, int month, int year) async {
    final all = await store.transactions(uid);
    final categories = await store.categories(uid);
    final categoryById = {
      for (final category in categories) category.id: category.name
    };
    final monthly = <String, Map<String, int>>{};
    for (final item in all) {
      final key = '${item.date.year}-${item.date.month}';
      final bucket =
          monthly.putIfAbsent(key, () => {'income': 0, 'expenses': 0});
      if (item.type == 'income') {
        bucket['income'] = bucket['income']! + OfflineStore.cents(item.amount);
      }
      if (item.type == 'expense') {
        bucket['expenses'] =
            bucket['expenses']! + OfflineStore.cents(item.amount);
      }
    }
    Map<String, int> period(int y, int m) =>
        monthly['$y-$m'] ?? {'income': 0, 'expenses': 0};
    Map<String, Object?> jsonPeriod(int y, int m) {
      final totals = period(y, m);
      final income = totals['income']!;
      final expenses = totals['expenses']!;
      return {
        'year': y,
        'month': m,
        'income': OfflineStore.amount(income),
        'expenses': OfflineStore.amount(expenses),
        'net_balance': OfflineStore.amount(income - expenses)
      };
    }

    final previousYear = month == 1 ? year - 1 : year;
    final previousMonth = month == 1 ? 12 : month - 1;
    final current = period(year, month);
    final previous = period(previousYear, previousMonth);
    var categoryTotals = <int, int>{};
    for (final item in all.where((item) =>
        item.type == 'expense' &&
        item.date.year == year &&
        item.date.month == month)) {
      categoryTotals[item.categoryId] = (categoryTotals[item.categoryId] ?? 0) +
          OfflineStore.cents(item.amount);
    }
    final categoryJson = categoryTotals.entries
        .map((entry) => {
              'category_id': entry.key,
              'name': categoryById[entry.key] ?? 'تصنيف',
              'total': OfflineStore.amount(entry.value),
            })
        .toList()
      ..sort((a, b) => OfflineStore.cents(b['total'])
          .compareTo(OfflineStore.cents(a['total'])));
    final trend = <Map<String, Object?>>[];
    var y = year;
    var m = month;
    for (var i = 0; i < 6; i++) {
      final values = jsonPeriod(y, m);
      trend.insert(0, values);
      if (m == 1) {
        y--;
        m = 12;
      } else {
        m--;
      }
    }
    final currentIncome = current['income']!;
    final currentExpenses = current['expenses']!;
    final currentNet = currentIncome - currentExpenses;
    final previousNet = previous['income']! - previous['expenses']!;
    return AnalyticsReport.fromJson({
      'currency': 'EGP',
      'selected': jsonPeriod(year, month),
      'previous': jsonPeriod(previousYear, previousMonth),
      'changes': {
        'income': OfflineStore.amount(currentIncome - previous['income']!),
        'expenses':
            OfflineStore.amount(currentExpenses - previous['expenses']!),
        'net_balance': OfflineStore.amount(currentNet - previousNet),
        'expenses_percent': previous['expenses'] == 0
            ? null
            : ((currentExpenses - previous['expenses']!) *
                    100 /
                    previous['expenses']!)
                .toStringAsFixed(2),
      },
      'trend': trend,
      'daily_expenses': [
        for (final entry in _dailyExpenseCents(all, month, year).entries)
          {'date': entry.key, 'expenses': OfflineStore.amount(entry.value)}
      ],
      'expense_categories': categoryJson,
      'top_categories': categoryJson.take(5).toList(),
    });
  }

  Map<String, int> _dailyExpenseCents(
      List<FinanceTransaction> transactions, int month, int year) {
    final totals = <String, int>{};
    for (final item in transactions) {
      if (item.type != 'expense' ||
          item.date.month != month ||
          item.date.year != year) {
        continue;
      }
      final day = item.date.toIso8601String().split('T').first;
      totals[day] = (totals[day] ?? 0) + OfflineStore.cents(item.amount);
    }
    return Map.fromEntries(
        totals.entries.toList()..sort((a, b) => a.key.compareTo(b.key)));
  }

  Future<void> _refreshTransactions(String uid,
      {CancelToken? cancelToken}) async {
    var offset = 0;
    final seenIds = <int>{};
    final pageSignatures = <String>{};
    while (true) {
      if (cancelToken?.isCancelled == true) return;
      final response = await _api.dio.get<List<dynamic>>('/transactions',
          queryParameters: {'limit': 100, 'offset': offset},
          options: await _options(uid, syncRequest: true),
          cancelToken: cancelToken);
      final page = response.data ?? const [];
      final ids = page.map((item) => (item as Map)['id'] as int).toList();
      if (page.isNotEmpty &&
          (!pageSignatures.add(ids.join(',')) ||
              !ids.any((id) => !seenIds.contains(id)))) {
        throw StateError(
            'تكررت صفحة المعاملات؛ توقفت المزامنة لحماية البيانات.');
      }
      seenIds.addAll(ids);
      for (final item in page) {
        if (uid != activeUserUid || cancelToken?.isCancelled == true) return;
        await _runStore(
            'upsert_transaction',
            'transactions_local',
            () => store.upsertTransaction(
                uid, Map<String, dynamic>.from(item as Map)));
      }
      if (page.length < 100 || uid != activeUserUid) break;
      if (seenIds.length < offset + page.length) {
        throw StateError('لم تتقدم صفحات المعاملات بشكل متسق.');
      }
      offset += page.length;
    }
    final categoriesResponse = await _api.dio.get<List<dynamic>>('/categories',
        options: await _options(uid, syncRequest: true),
        cancelToken: cancelToken);
    if (uid != activeUserUid || cancelToken?.isCancelled == true) return;
    await _runStore(
        'refresh_categories',
        'categories_local',
        () => store.putCategories(
            uid,
            (categoriesResponse.data ?? const [])
                .map((item) => FinanceCategory.fromJson(
                    Map<String, dynamic>.from(item as Map)))
                .toList()));
  }

  Future<void> _refreshBudgets(String uid, {CancelToken? cancelToken}) async {
    final response = await _api.dio.get<List<dynamic>>('/budgets',
        options: await _options(uid, syncRequest: true),
        cancelToken: cancelToken);
    for (final item in response.data ?? const []) {
      if (uid != activeUserUid || cancelToken?.isCancelled == true) return;
      await _runStore(
          'upsert_budget',
          'budgets_local',
          () =>
              store.upsertBudget(uid, Map<String, dynamic>.from(item as Map)));
    }
  }

  Future<void> syncNow() async {
    _syncAdmissions++;
    try {
      if (!await _isSyncAllowed()) return;
      await _startSync();
    } finally {
      _syncAdmissions--;
    }
  }

  Future<void> _startSync() {
    final uid = activeUserUid;
    if (_disposed || uid == null || !isOnline) return Future<void>.value();
    final running = _runningSync;
    if (running != null) {
      if (_runningSyncUid == uid) {
        _queuedSyncUid = uid;
        return running;
      }
      _queuedSyncUid = uid;
      _syncCancelToken?.cancel('Firebase account changed');
      return running;
    }

    final cancelToken = CancelToken();
    _retryTimer?.cancel();
    _retryAllowed = true;
    _lastSyncAttempt = DateTime.now();
    final lockOwner = OfflineStore.newOperationId();
    _runningSyncUid = uid;
    _syncCancelToken = cancelToken;
    isSyncing = true;
    syncConfirmedThisSession = false;
    _syncRunError = null;
    hasClosedDatabaseError = false;
    if (!_disposed) notifyListeners();
    late final Future<void> run;
    run =
        store.withLease(() => _runSync(uid, lockOwner, cancelToken)).catchError(
      (Object error, StackTrace stackTrace) {
        _recordError(error,
            stackTrace: stackTrace,
            operation: 'sync_database',
            syncFailure: true);
      },
    ).whenComplete(() {
      if (identical(_runningSync, run)) {
        _runningSync = null;
        _runningSyncUid = null;
        _syncCancelToken = null;
      }
      isSyncing = false;
      if (!_disposed && !_syncPaused && uid == activeUserUid && isOnline) {
        if (lastError == null) {
          _retryAttempt = 0;
        } else if (_retryAllowed) {
          final seconds =
              [30, 60, 120, 300][_retryAttempt < 3 ? _retryAttempt++ : 3];
          _retryTimer = Timer(Duration(seconds: seconds), () {
            if (!_disposed && uid == activeUserUid && isOnline) {
              unawaited(syncNow());
            }
          });
        }
      }
      if (!_disposed) notifyListeners();
      final queuedUid = _queuedSyncUid;
      _queuedSyncUid = null;
      if (!_disposed &&
          queuedUid != null &&
          queuedUid == activeUserUid &&
          isOnline) {
        unawaited(syncNow());
      }
    });
    _runningSync = run;
    return run;
  }

  String? _queuedSyncUid;

  Future<void> _runSync(
      String uid, String lockOwner, CancelToken cancelToken) async {
    var lockAcquired = false;
    var refreshed = false;
    var timedOut = false;
    final deadline = Timer(syncTimeout, () {
      timedOut = true;
      cancelToken.cancel('sync_timeout');
    });
    var checkingPause = false;
    final pauseWatch =
        Timer.periodic(const Duration(milliseconds: 250), (_) async {
      if (checkingPause) return;
      checkingPause = true;
      try {
        if (!await _isSyncAllowed()) cancelToken.cancel('sync_paused');
      } finally {
        checkingPause = false;
      }
    });
    try {
      await _requireSyncAllowed(cancelToken);
      lockAcquired = await store.acquireSyncLock(lockOwner);
      if (!lockAcquired || uid != activeUserUid || cancelToken.isCancelled) {
        return;
      }
      for (final operation in await store.outbox(uid)) {
        if (uid != activeUserUid || cancelToken.isCancelled) break;
        try {
          await _requireSyncAllowed(cancelToken);
          await _sendOperation(uid, operation, cancelToken: cancelToken);
        } on _SyncPaused {
          break;
        } on DioException catch (error) {
          if (CancelToken.isCancel(error) || !await _isSyncAllowed()) break;
          final code = error.response?.statusCode;
          if (code == 409 || code == 404) {
            await store.markConflict(
                operation['operation_id']! as String, _errorText(error));
            continue;
          }
          _recordError(error, syncFailure: true);
          break;
        } catch (error, stackTrace) {
          _recordError(error,
              stackTrace: stackTrace,
              operation: 'sync_outbox',
              syncFailure: true);
          break;
        }
      }
      if (uid == activeUserUid &&
          !cancelToken.isCancelled &&
          await _isSyncAllowed()) {
        await _refreshTransactions(uid, cancelToken: cancelToken);
        await _refreshBudgets(uid, cancelToken: cancelToken);
        if (uid == activeUserUid && !cancelToken.isCancelled) {
          apiReachable = true;
          refreshed = true;
          _freshAnalytics.clear();
          dataRevision++;
        }
      }
    } on _SyncPaused {
      // Paused work remains in the outbox.
    } catch (error, stackTrace) {
      if (uid == activeUserUid &&
          (error is! DioException || !CancelToken.isCancel(error))) {
        _recordError(error,
            stackTrace: stackTrace,
            operation: 'sync_database',
            syncFailure: true);
      }
    } finally {
      pauseWatch.cancel();
      if (lockAcquired) {
        try {
          await store.releaseSyncLock(lockOwner);
        } catch (error, stackTrace) {
          _recordError(error,
              stackTrace: stackTrace,
              operation: 'release_sync_lock',
              syncFailure: true);
        }
      }
      try {
        await _refreshCounts();
      } catch (error, stackTrace) {
        _recordError(error,
            stackTrace: stackTrace,
            operation: 'refresh_sync_counts',
            syncFailure: true);
      }
      deadline.cancel();
      if (uid == activeUserUid) {
        if (_syncPaused || cancelToken.cancelError?.message == 'sync_paused') {
          // Never report success or schedule a retry while paused.
        } else if (timedOut) {
          _recordError(
              StateError('انتهت مهلة المزامنة. العمليات المعلقة محفوظة.'),
              syncFailure: true);
        } else if (!lockAcquired) {
          _recordError(StateError('توجد مزامنة أخرى قيد التنفيذ.'),
              syncFailure: true);
        } else if (refreshed &&
            !cancelToken.isCancelled &&
            _syncRunError == null) {
          if (pendingCount == 0 && conflictCount == 0) {
            final now = DateTime.now();
            await store.cache(uid, 'finance_snapshot',
                {'updated_at': now.toUtc().toIso8601String()});
            lastSuccessfulSync = now;
            _lastSuccessfulSyncUid = uid;
            syncConfirmedThisSession = true;
            lastError = null;
          } else {
            _recordError(
                StateError('توجد عمليات معلقة أو تعارضات تحتاج مراجعة.'),
                syncFailure: true);
          }
        }
      }
    }
  }

  void _scheduleBackgroundSync([String? uid]) {
    final targetUid = uid ?? activeUserUid;
    if (targetUid == null || _backgroundScheduler == null) return;
    unawaited(() async {
      try {
        if (!await _isSyncAllowed()) return;
        await _backgroundScheduler.schedule(targetUid);
      } catch (_) {
        // The outbox remains durable and the foreground retries on next launch.
      }
    }());
  }

  Future<void> _sendOperation(String uid, Map<String, Object?> operation,
      {CancelToken? cancelToken}) async {
    final operationId = operation['operation_id']! as String;
    final attempt = _syncDiagnostics.begin(operationId,
        operation['entity']! as String, operation['action']! as String,
        background: _backgroundWorker);
    Object? failure;
    try {
      await _sendOperationWithDiagnostics(uid, operation, attempt,
          cancelToken: cancelToken);
      _syncDiagnostics.completed(operationId);
    } catch (error) {
      failure = error;
      rethrow;
    } finally {
      attempt.finish(pending: failure != null, localError: failure);
    }
  }

  Future<void> _sendOperationWithDiagnostics(
      String uid, Map<String, Object?> operation, SyncDiagnosticAttempt attempt,
      {CancelToken? cancelToken}) async {
    await _requireSyncAllowed(cancelToken);
    await _requireSyncAllowed(cancelToken);
    final entity = operation['entity']! as String;
    final action = operation['action']! as String;
    final localId = operation['local_id']! as int;
    final operationId = operation['operation_id']! as String;
    final payload = Map<String, dynamic>.from(
        jsonDecode(operation['payload_json']! as String) as Map);
    final row = entity == 'transaction'
        ? await store.transactionRow(uid, localId)
        : await store.budgetRow(uid, localId);
    if (row == null) {
      await _requireSyncAllowed(cancelToken);
      await store.markSynced(
          operationId: operationId,
          uid: uid,
          entity: entity,
          localId: localId,
          action: 'delete');
      return;
    }
    final remoteId = row['remote_id'] as int?;
    final options = await _options(uid,
        idempotencyKey: action == 'create' ? operationId : null,
        syncRequest: true);
    await _requireSyncAllowed(cancelToken);
    final path = entity == 'transaction' ? '/transactions' : '/budgets';
    if (action == 'create') {
      final response = await attempt.request<Map<String, dynamic>>(
          options,
          (diagnosticOptions) => _api.dio.post<Map<String, dynamic>>(path,
              data: payload,
              options: diagnosticOptions,
              cancelToken: cancelToken));
      final body = Map<String, dynamic>.from(response.data as Map);
      await _requireSyncAllowed(cancelToken);
      await store.markSynced(
          operationId: operationId,
          uid: uid,
          entity: entity,
          localId: localId,
          action: action,
          remoteId: (body['id'] as num).toInt(),
          updatedAt: body['updated_at'] as String?);
      return;
    }
    if (remoteId == null) throw StateError('تعذر تحديد السجل البعيد للمزامنة');
    final expected = operation['base_updated_at'] as String?;
    final queryParameters = {
      if (expected != null) 'expected_updated_at': expected
    };
    if (action == 'update') {
      final response = await attempt.request<Map<String, dynamic>>(
          options,
          (diagnosticOptions) => _api.dio.patch<Map<String, dynamic>>(
              '$path/$remoteId',
              data: payload,
              queryParameters: queryParameters,
              options: diagnosticOptions,
              cancelToken: cancelToken));
      final body = Map<String, dynamic>.from(response.data as Map);
      await _requireSyncAllowed(cancelToken);
      await store.markSynced(
          operationId: operationId,
          uid: uid,
          entity: entity,
          localId: localId,
          action: action,
          updatedAt: body['updated_at'] as String?);
    } else {
      await attempt.request<void>(
          options,
          (diagnosticOptions) => _api.dio.delete<void>('$path/$remoteId',
              queryParameters: queryParameters,
              options: diagnosticOptions,
              cancelToken: cancelToken));
      await _requireSyncAllowed(cancelToken);
      await store.markSynced(
          operationId: operationId,
          uid: uid,
          entity: entity,
          localId: localId,
          action: action);
    }
  }

  Future<List<Map<String, Object?>>> getConflicts() async {
    final uid = activeUserUid;
    return uid == null
        ? const []
        : _runStore(
            'read_conflicts', 'offline_outbox', () => store.conflicts(uid));
  }

  Future<void> resolveUsingServer(String operationId) async {
    if (!await _isSyncAllowed()) throw StateError('المزامنة متوقفة مؤقتًا.');
    final uid = _requireUid();
    final operation = await _runStore('read_conflict', 'offline_outbox',
        () => store.outboxItem(operationId, uid));
    if (operation == null) return;
    final entity = operation['entity']! as String;
    final localId = operation['local_id']! as int;
    final local = entity == 'transaction'
        ? await _runStore('read_conflict_transaction', 'transactions_local',
            () => store.transactionRow(uid, localId))
        : await _runStore('read_conflict_budget', 'budgets_local',
            () => store.budgetRow(uid, localId));
    Map<String, dynamic>? remote;
    if (local?['remote_id'] != null) {
      final path = entity == 'transaction' ? '/transactions' : '/budgets';
      try {
        final response = await _api.dio.get<Map<String, dynamic>>(
            '$path/${local!['remote_id']}',
            options: await _options(uid, syncRequest: true));
        remote = Map<String, dynamic>.from(response.data as Map);
      } on DioException catch (error) {
        if (error.response?.statusCode != 404) rethrow;
      }
    }
    await _runStore(
        'resolve_conflict',
        entity == 'transaction' ? 'transactions_local' : 'budgets_local',
        () => store.resolveConflictUsingServer(
            operationId, uid, entity, localId, remote));
    await _refreshCounts();
    notifyListeners();
  }

  Future<void> retryConflict(String operationId) async {
    if (!await _isSyncAllowed()) throw StateError('المزامنة متوقفة مؤقتًا.');
    final uid = _requireUid();
    final operation = await _runStore('read_conflict', 'offline_outbox',
        () => store.outboxItem(operationId, uid));
    if (operation == null) return;
    final entity = operation['entity']! as String;
    final localId = operation['local_id']! as int;
    final local = entity == 'transaction'
        ? await _runStore('read_conflict_transaction', 'transactions_local',
            () => store.transactionRow(uid, localId))
        : await _runStore('read_conflict_budget', 'budgets_local',
            () => store.budgetRow(uid, localId));
    if (local?['remote_id'] == null) {
      throw StateError('لا يمكن إعادة المحاولة دون نسخة خادم');
    }
    final path = entity == 'transaction' ? '/transactions' : '/budgets';
    final response = await _api.dio.get<Map<String, dynamic>>(
        '$path/${local!['remote_id']}',
        options: await _options(uid, syncRequest: true));
    final latest = Map<String, dynamic>.from(response.data as Map);
    await _runStore(
        'retry_conflict',
        'offline_outbox',
        () => store.setPending(operationId,
            baseUpdatedAt: latest['updated_at'] as String?));
    await _refreshCounts();
    notifyListeners();
    await syncNow();
  }

  Future<void> _refreshCounts() async {
    final uid = activeUserUid;
    final pending = uid == null
        ? 0
        : await _runStore(
            'count_pending', 'offline_outbox', () => store.pendingCount(uid));
    final conflicts = uid == null
        ? 0
        : await _runStore('count_conflicts', 'offline_outbox',
            () => store.conflictCount(uid));
    if (uid != activeUserUid) return;
    pendingCount = pending;
    conflictCount = conflicts;
    if (uid != null && _lastSuccessfulSyncUid != uid) {
      final snapshot = await _runStore('read_sync_timestamp', 'offline_cache',
          () => store.cached(uid, 'finance_snapshot'));
      if (uid != activeUserUid) return;
      final date = DateTime.tryParse(snapshot?['updated_at']?.toString() ?? '');
      if (date != null) {
        lastSuccessfulSync = date;
        _lastSuccessfulSyncUid = uid;
      }
    }
    if (uid == null) lastError = null;
    if (!_disposed) notifyListeners();
  }

  String _errorText(Object error) {
    if (error is DioException) return apiFailureMessage(error);
    if (error is CategoryCatalogException) return error.message;
    if (error is StateError) return error.message;
    return 'تعذر إتمام المزامنة (${error.runtimeType}).';
  }

  void _recordError(Object error,
      {StackTrace? stackTrace,
      String operation = 'offline_service',
      bool syncFailure = false}) {
    if (syncFailure && error is DioException) {
      apiReachable = error.response != null;
      if (error.response?.statusCode == 401 ||
          error.response?.statusCode == 403) {
        _retryAllowed = false;
      }
    }
    if (_isDatabaseException(error)) {
      hasClosedDatabaseError = hasClosedDatabaseError ||
          error.toString().toLowerCase().contains('database_closed');
      OfflineStore.logDatabaseFailure(operation, _tableForOperation(operation),
          error, stackTrace ?? StackTrace.current);
    } else if (error is StateError &&
        error.message.toLowerCase().contains('database handle is closing')) {
      hasClosedDatabaseError = true;
    }
    if (syncFailure) {
      _syncRunError = _errorText(error);
      lastError = _syncRunError;
    }
    if (!_disposed) notifyListeners();
  }

  Future<T> _runStore<T>(
      String operation, String table, Future<T> Function() action) async {
    try {
      return await store.withLease(action);
    } catch (error, stackTrace) {
      if (_isDatabaseException(error)) {
        OfflineStore.logDatabaseFailure(operation, table, error, stackTrace);
      }
      rethrow;
    }
  }

  bool _isDatabaseException(Object error) {
    final type = error.runtimeType.toString().toLowerCase();
    return type.contains('databaseexception') || type.contains('sqlite');
  }

  String _tableForOperation(String operation) {
    if (operation.contains('transaction')) return 'transactions_local';
    if (operation.contains('budget')) return 'budgets_local';
    if (operation.contains('categor')) return 'categories_local';
    if (operation.contains('dashboard') || operation.contains('analytics')) {
      return 'offline_cache/transactions_local/budgets_local';
    }
    if (operation.contains('lock')) return 'offline_sync_lock';
    if (operation.contains('outbox')) return 'offline_outbox';
    return 'offline_cache/offline_outbox';
  }

  @override
  void dispose() {
    _disposed = true;
    _retryTimer?.cancel();
    _syncCancelToken?.cancel('Offline finance service disposed');
    _connectivitySubscription?.cancel();
    _authSubscription?.cancel();
    super.dispose();
  }

  Future<void> shutdown() async {
    dispose();
    final running = _runningSync;
    if (running != null) {
      try {
        await running;
      } catch (_) {}
    }
    try {
      await _accountTransition;
    } catch (_) {}
  }
}
